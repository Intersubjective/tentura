import 'dart:convert';

import 'package:drift_postgres/drift_postgres.dart';

import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/util/agent_operation_digest.dart';

import '../database/tentura_db.dart';

const _keyWhere =
    r'grant_id = $1::text::uuid AND tool = $2 AND operation_id = $3';
const _liveFence =
    r"state = 'running' AND fence = $4 AND lease_until > clock_timestamp()";
const _lease = "clock_timestamp() + interval '60 seconds'";

final class AgentOperationRepository implements AgentOperationPort {
  const AgentOperationRepository(this._database);

  final TenturaDb _database;

  @override
  Future<AgentOperationResult?> completedResult(AgentOperationKey key) async {
    final row = await _database
        .customSelect(
          'SELECT result::text AS result FROM public.agent_operation '
          "WHERE $_keyWhere AND state = 'done'",
          variables: _keyVariables(key),
        )
        .getSingleOrNull();
    return row == null ? null : _readResult(row);
  }

  static AgentOperationResult _readResult(QueryRow row) {
    final result = jsonDecode(row.read<String>('result'));
    if (result is! Map<String, Object?>) {
      throw StateError('Invalid stored agent operation result');
    }
    return AgentOperationResult(result);
  }

  @override
  Future<AgentOperationClaim> claim(
    AgentOperationKey key,
    Map<String, Object?> arguments, {
    AgentConfirmationRequest? confirmation,
  }) {
    final hash = agentOperationArgumentHash(arguments);
    return _database.withTransaction(() async {
      final now = confirmation?.now();
      final challenge = switch (confirmation?.requiredPath) {
        final path? when now != null => (
          path: path,
          expiresAt: now.add(_confirmationTtl),
        ),
        _ => null,
      };
      if (confirmation?.proof == null) {
        final inserted = await _database.customUpdate(
          '''
INSERT INTO public.agent_operation
  (grant_id, tool, operation_id, args_hash, state, fence, lease_until,
   confirmation_path, created_at, expires_at)
VALUES (\$1::text::uuid, \$2, \$3, \$4,
        CASE WHEN \$5::text IS NULL THEN 'running' ELSE 'awaiting_confirmation' END,
        CASE WHEN \$5::text IS NULL THEN 1 ELSE 0 END,
        CASE WHEN \$5::text IS NULL THEN $_lease END,
        \$5, coalesce(\$6::timestamptz, clock_timestamp()), \$7)
ON CONFLICT (grant_id, tool, operation_id) DO NOTHING
''',
          variables: [
            ..._keyVariables(key),
            Variable.withString(hash),
            Variable<String>(challenge?.path.value),
            _timestamp(now),
            _timestamp(challenge?.expiresAt),
          ],
        );
        if (inserted == 1) {
          return challenge == null
              ? AgentOperationAcquired(1, const [])
              : AgentOperationAwaitingConfirmation(challenge);
        }
      }

      final current = await _database.customSelect(
        '''
SELECT args_hash::text AS args_hash, state, result::text AS result,
       confirmation_path, expires_at,
       CASE WHEN lease_until > clock_timestamp() THEN
         greatest(1, least(60, ceil(extract(epoch FROM lease_until - clock_timestamp()))))::integer
       END AS retry_after
FROM public.agent_operation
WHERE $_keyWhere
FOR UPDATE
''',
        variables: _keyVariables(key),
      ).getSingleOrNull();
      if (current == null) return const AgentOperationAwaitingConfirmation();
      if (current.read<String>('args_hash') != hash) {
        return const AgentOperationIdReused();
      }
      final storedPath = current.readNullable<String>('confirmation_path');
      switch (current.read<String>('state')) {
        case 'done':
          // Resending the confirming call replays the stored result; the
          // matching hash already bound it to these business arguments.
          return AgentOperationDone(_readResult(current));
        case 'awaiting_confirmation':
          return _resumeConfirmation(key, hash, current, confirmation);
      }
      if (confirmation?.proof != null) {
        return const AgentOperationAwaitingConfirmation();
      }
      final retryAfter = current.readNullable<int>('retry_after');
      if (retryAfter != null) return AgentOperationInProgress(retryAfter);
      // A dispatch that already consumed a challenge may have committed its
      // effect before losing the response. Never dispatch it a second time.
      if (storedPath != null) return const AgentOperationAwaitingConfirmation();
      if (challenge != null) {
        await _database.customUpdate(
          '''
UPDATE public.agent_operation
SET state = 'awaiting_confirmation', lease_until = NULL,
    confirmation_path = \$4, expires_at = \$5, updated_at = clock_timestamp()
WHERE $_keyWhere
''',
          variables: [
            ..._keyVariables(key),
            Variable.withString(challenge.path.value),
            _timestamp(challenge.expiresAt),
          ],
        );
        return AgentOperationAwaitingConfirmation(challenge);
      }
      return _acquire(key);
    });
  }

  Future<AgentOperationClaim> _resumeConfirmation(
    AgentOperationKey key,
    String hash,
    QueryRow current,
    AgentConfirmationRequest? request,
  ) async {
    const refused = AgentOperationAwaitingConfirmation();
    if (request == null) return refused;
    final path = switch (current.readNullable<String>('confirmation_path')) {
      'form' => AgentConfirmationPath.form,
      'confirm_id' => AgentConfirmationPath.confirmId,
      _ => null,
    };
    final expiresAt = current
        .readNullableWithType(PgTypes.timestampWithTimezone, 'expires_at')
        ?.dateTime;
    final now = request.now();
    if (path == null || expiresAt == null || !expiresAt.isAfter(now)) {
      return refused;
    }
    final challenge = (path: path, expiresAt: expiresAt);
    final proof = request.proof;
    if (proof == null) {
      return path == AgentConfirmationPath.form && !request.canPromptForm
          ? refused
          : AgentOperationAwaitingConfirmation(challenge);
    }
    if (!proof.accepts(challenge)) return refused;

    return _acquire(
      key,
      condition: r'''
AND state = 'awaiting_confirmation' AND args_hash = $4
AND confirmation_path = $5 AND expires_at > $6
''',
      variables: [
        Variable.withString(hash),
        Variable.withString(path.value),
        _timestamp(now),
      ],
    );
  }

  Future<AgentOperationClaim> _acquire(
    AgentOperationKey key, {
    String condition = '',
    List<Variable<Object>> variables = const [],
  }) async {
    final row = await _database.customWriteReturning(
      '''
UPDATE public.agent_operation
SET state = 'running', fence = fence + 1, lease_until = $_lease,
    updated_at = clock_timestamp()
WHERE $_keyWhere $condition
RETURNING fence
''',
      variables: [..._keyVariables(key), ...variables],
    );
    if (row.isEmpty) return const AgentOperationAwaitingConfirmation();
    final chunks = await _database.customSelect(
      '''
SELECT DISTINCT chunk_index FROM public.agent_operation_effect
WHERE $_keyWhere
''',
      variables: _keyVariables(key),
    ).get();
    return AgentOperationAcquired(
      row.single.read<int>('fence'),
      chunks.map((row) => row.read<int>('chunk_index')),
    );
  }

  static const _confirmationTtl = Duration(minutes: 10);

  static Variable<PgDateTime> _timestamp(DateTime? date) => Variable(
    date == null ? null : PgDateTime(date),
    PgTypes.timestampWithTimezone,
  );

  @override
  Future<void> commitChunk(
    AgentOperationKey key, {
    required int fence,
    required int chunkIndex,
    required AgentChunkTransaction transact,
    required Future<List<AgentOperationEffect>> Function() mutate,
    required Future<void> Function() settleBudget,
  }) async {
    RangeError.checkNotNegative(chunkIndex, 'chunkIndex');
    if (_database.isInAmbientMutatingTransaction) {
      throw StateError('An agent chunk must own its transaction');
    }
    var wroteChunk = false;
    try {
      await transact(() async {
        if (_database.mutatingTransactionIdentity == null) {
          throw StateError('An agent chunk requires a domain transaction');
        }
        final live = await _database
            .customSelect(
              'SELECT 1 FROM public.agent_operation WHERE $_keyWhere AND $_liveFence',
              variables: [..._keyVariables(key), Variable.withInt(fence)],
            )
            .getSingleOrNull();
        if (live == null) throw const AgentOperationStaleFence();
        if (await _hasChunk(key, chunkIndex)) return;

        final effects = await mutate();
        if (effects.isEmpty) {
          throw ArgumentError('An agent chunk needs at least one effect');
        }
        await settleBudget();

        // Take agent row locks after the tool has taken its domain locks.
        await renewLease(key, fence);
        if (await _hasChunk(key, chunkIndex)) {
          throw const _ChunkAlreadyCommitted();
        }

        await _insertEffects(key, chunkIndex, effects);
        wroteChunk = true;
      });
    } on _ChunkAlreadyCommitted {
      // The transaction rolls back any writes from a duplicate chunk.
      return;
    } on AgentOperationStaleFence {
      rethrow;
    } on AgentChunkRefused {
      rethrow;
    } on Object {
      await _recordChunkFailure(key, fence);
      rethrow;
    }

    // The in-transaction renewal protects a worker lost at commit. Renew
    // again after commit so the recovered deadline covers a full 60 seconds
    // even if the domain commit itself took time.
    if (wroteChunk) await renewLease(key, fence);
  }

  Future<void> _insertEffects(
    AgentOperationKey key,
    int chunkIndex,
    List<AgentOperationEffect> effects,
  ) async {
    for (final (index, effect) in effects.indexed) {
      await _database.customStatement(
        r'''
INSERT INTO public.agent_operation_effect
  (grant_id, tool, operation_id, chunk_index, effect_index, entity_kind, entity_id, outcome)
VALUES ($1::text::uuid, $2, $3, $4, $5, $6, $7, $8)
''',
        [
          key.grantId,
          key.tool,
          key.operationId,
          chunkIndex,
          index,
          effect.kind.name,
          effect.entityId,
          effect.outcome.name,
        ],
      );
    }
  }

  Future<bool> _hasChunk(AgentOperationKey key, int chunkIndex) async =>
      await _database
          .customSelect(
            'SELECT 1 FROM public.agent_operation_effect WHERE $_keyWhere '
            r'AND chunk_index = $4 LIMIT 1',
            variables: [..._keyVariables(key), Variable.withInt(chunkIndex)],
          )
          .getSingleOrNull() !=
      null;

  Future<void> _recordChunkFailure(AgentOperationKey key, int fence) =>
      _database.customUpdate(
        '''
UPDATE public.agent_operation
SET state = CASE WHEN EXISTS (
  SELECT 1 FROM public.agent_operation_effect WHERE $_keyWhere
) THEN 'partial' ELSE 'failed' END,
    lease_until = NULL, updated_at = clock_timestamp()
WHERE $_keyWhere AND fence = \$4 AND state = 'running'
''',
        variables: [..._keyVariables(key), Variable.withInt(fence)],
      );

  @override
  Future<void> renewLease(AgentOperationKey key, int fence) async {
    final updated = await _database.customUpdate(
      '''
UPDATE public.agent_operation
SET lease_until = $_lease, updated_at = clock_timestamp()
WHERE $_keyWhere AND $_liveFence
''',
      variables: [..._keyVariables(key), Variable.withInt(fence)],
    );
    if (updated != 1) throw const AgentOperationStaleFence();
  }

  @override
  Future<List<AgentOperationEffect>> effects(AgentOperationKey key) async {
    final rows = await _database.customSelect(
      '''
SELECT entity_kind, entity_id, outcome FROM public.agent_operation_effect
WHERE $_keyWhere ORDER BY chunk_index, effect_index
''',
      variables: _keyVariables(key),
    ).get();
    return [
      for (final row in rows)
        AgentOperationEffect(
          kind: AgentEffectKind.values.byName(row.read<String>('entity_kind')),
          entityId: row.read<String>('entity_id'),
          outcome: AgentEffectOutcome.values.byName(
            row.read<String>('outcome'),
          ),
        ),
    ];
  }

  @override
  Future<void> complete(
    AgentOperationKey key,
    int fence,
    AgentOperationResult result, {
    String? undoHandle,
    List<AgentOperationEffect> effects = const [],
    int chunkIndex = 0,
  }) async {
    if (effects.isNotEmpty && !_database.isInAmbientMutatingTransaction) {
      throw StateError('Single-batch effects must commit with their mutation');
    }
    final updated = await _database.customUpdate(
      '''
UPDATE public.agent_operation
SET state = 'done', lease_until = NULL, updated_at = clock_timestamp(),
    result = \$5::text::jsonb,
    undo_handle = CASE WHEN tool = 'tentura_connect'
      THEN nullif(current_setting('tentura.new_connection_id', true), '')::uuid
      ELSE \$6::text::uuid END
WHERE $_keyWhere AND $_liveFence
''',
      variables: [
        ..._keyVariables(key),
        Variable.withInt(fence),
        Variable.withString(jsonEncode(result.fields)),
        Variable<String>(undoHandle),
      ],
    );
    if (updated != 1) throw const AgentOperationStaleFence();
    if (effects.isNotEmpty) await _insertEffects(key, chunkIndex, effects);
  }

  @override
  Future<void> releaseForRetry(AgentOperationKey key, int fence) async {
    final updated = await _database.customUpdate(
      '''
UPDATE public.agent_operation
SET state = CASE WHEN confirmation_path IS NULL THEN 'failed'
                 ELSE 'awaiting_confirmation' END,
    lease_until = NULL, updated_at = clock_timestamp()
WHERE $_keyWhere AND $_liveFence
''',
      variables: [..._keyVariables(key), Variable.withInt(fence)],
    );
    if (updated != 1) throw const AgentOperationStaleFence();
  }

  @override
  Future<void> withdraw(AgentOperationKey key, int fence) =>
      _database.customUpdate(
        '''
DELETE FROM public.agent_operation o
WHERE $_keyWhere AND fence = \$4 AND state IN ('running', 'failed')
  AND confirmation_path IS NULL
  AND NOT EXISTS (
    SELECT 1 FROM public.agent_operation_effect e
    WHERE e.grant_id = o.grant_id AND e.tool = o.tool
      AND e.operation_id = o.operation_id
  )
''',
        variables: [..._keyVariables(key), Variable.withInt(fence)],
      );

  List<Variable<Object>> _keyVariables(AgentOperationKey key) => [
    Variable.withString(key.grantId),
    Variable.withString(key.tool),
    Variable.withString(key.operationId),
  ];
}

final class _ChunkAlreadyCommitted implements Exception {
  const _ChunkAlreadyCommitted();
}
