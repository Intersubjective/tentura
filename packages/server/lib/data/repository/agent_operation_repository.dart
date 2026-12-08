import 'dart:convert';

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
  Future<AgentOperationClaim> claim(
    AgentOperationKey key,
    Map<String, Object?> arguments,
  ) {
    final hash = agentOperationArgumentHash(arguments);
    return _database.withTransaction(() async {
      final inserted = await _database.customUpdate(
        r'''
INSERT INTO public.agent_operation
  (grant_id, tool, operation_id, args_hash, state, fence, lease_until)
VALUES ($1::text::uuid, $2, $3, $4, 'running', 1, '''
        '$_lease) ON CONFLICT (grant_id, tool, operation_id) DO NOTHING',
        variables: [..._keyVariables(key), Variable.withString(hash)],
      );
      if (inserted == 1) return AgentOperationAcquired(1, const []);

      final current = await _database.customSelect(
        '''
SELECT args_hash::text AS args_hash, state, result::text AS result,
       CASE WHEN lease_until > clock_timestamp() THEN
         greatest(1, least(60, ceil(extract(epoch FROM lease_until - clock_timestamp()))))::integer
       END AS retry_after
FROM public.agent_operation
WHERE $_keyWhere
FOR UPDATE
''',
        variables: _keyVariables(key),
      ).getSingle();
      if (current.read<String>('args_hash') != hash) {
        return const AgentOperationIdReused();
      }
      switch (current.read<String>('state')) {
        case 'done':
          final result = jsonDecode(current.read<String>('result'));
          if (result is! Map<String, Object?>) {
            throw StateError('Invalid stored agent operation result');
          }
          return AgentOperationDone(AgentOperationResult(result));
        case 'awaiting_confirmation':
          return const AgentOperationAwaitingConfirmation();
      }
      final retryAfter = current.readNullable<int>('retry_after');
      if (retryAfter != null) return AgentOperationInProgress(retryAfter);

      final reclaimed = await _database.customWriteReturning(
        '''
UPDATE public.agent_operation
SET state = 'running', fence = fence + 1, lease_until = $_lease,
    updated_at = clock_timestamp()
WHERE $_keyWhere
RETURNING fence
''',
        variables: _keyVariables(key),
      );
      final chunks = await _database.customSelect(
        '''
SELECT DISTINCT chunk_index FROM public.agent_operation_effect
WHERE $_keyWhere
''',
        variables: _keyVariables(key),
      ).get();
      return AgentOperationAcquired(
        reclaimed.single.read<int>('fence'),
        chunks.map((row) => row.read<int>('chunk_index')),
      );
    });
  }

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
        await _renewLease(key, fence);
        if (await _hasChunk(key, chunkIndex)) {
          throw const _ChunkAlreadyCommitted();
        }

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
        wroteChunk = true;
      });
    } on _ChunkAlreadyCommitted {
      // The transaction rolls back any writes from a duplicate chunk.
      return;
    } on AgentOperationStaleFence {
      rethrow;
    } on Object {
      await _recordChunkFailure(key, fence);
      rethrow;
    }

    // The in-transaction renewal protects a worker lost at commit. Renew
    // again after commit so the recovered deadline covers a full 60 seconds
    // even if the domain commit itself took time.
    if (wroteChunk) await _renewLease(key, fence);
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

  Future<void> _renewLease(AgentOperationKey key, int fence) async {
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
  Future<void> complete(
    AgentOperationKey key,
    int fence,
    AgentOperationResult result, {
    String? undoHandle,
  }) async {
    final updated = await _database.customUpdate(
      '''
UPDATE public.agent_operation
SET state = 'done', lease_until = NULL, updated_at = clock_timestamp(),
    result = \$5::text::jsonb, undo_handle = \$6::text::uuid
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
  }

  List<Variable<Object>> _keyVariables(AgentOperationKey key) => [
    Variable.withString(key.grantId),
    Variable.withString(key.tool),
    Variable.withString(key.operationId),
  ];
}

final class _ChunkAlreadyCommitted implements Exception {
  const _ChunkAlreadyCommitted();
}
