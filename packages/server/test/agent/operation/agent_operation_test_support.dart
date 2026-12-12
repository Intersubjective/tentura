import 'dart:async';

import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/agent_operation_repository.dart';
import 'package:tentura_server/data/repository/owner_graph_unit_of_work.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';

/// Test seam for the write tool's calls into the production operation layer.
/// Bind a test-only adapter to the actual API when it exists. The adapter
/// forwards inputs and translates outcomes without deciding how to resume or
/// which effects to persist.
typedef OpenOperationDriver =
    FutureOr<OperationDriver> Function(
      TenturaDb database,
      OperationIdentity identity,
    );

typedef OperationIdentity = ({
  String userId,
  String grantId,
  String tool,
  String operationId,
});

typedef OperationEffect = ({
  String entityKind,
  String entityId,
  String outcome,
});

abstract interface class OperationDriver {
  Future<OperationClaim> claim(Map<String, Object?> arguments);

  Future<void> commit({
    required int fence,
    required int chunkIndex,
    required Future<List<OperationEffect>> Function() mutate,
    required Future<void> Function() settleBudget,
  });

  Future<void> complete(int fence, Map<String, Object?> result);
}

final class OperationClaim {
  const OperationClaim(
    this.status, {
    this._fence,
    this._retryAfterSeconds,
    this._result,
    this._completedChunks,
  });

  final String status;
  final int? _fence;
  final int? _retryAfterSeconds;
  final Map<String, Object?>? _result;
  final Iterable<int>? _completedChunks;

  int get fence => _fence ?? (throw StateError('Expected a claim fence'));
  int get retryAfterSeconds =>
      _retryAfterSeconds ?? (throw StateError('Expected a retry hint'));
  Map<String, Object?> get result =>
      _result ?? (throw StateError('Expected a result from replay'));
  Iterable<int> get completedChunks =>
      _completedChunks ?? (throw StateError('Expected recorded chunks'));
}

/// A refusal from the production writer, translated by the test adapter.
final class OperationRefusal implements Exception {
  const OperationRefusal(this.code);

  final String code;
}

final class RepositoryOperationDriver implements OperationDriver {
  RepositoryOperationDriver(TenturaDb database, OperationIdentity identity)
    : _store = AgentOperationRepository(database),
      _transactions = OwnerGraphUnitOfWork(database),
      _actor = identity.userId,
      _key = AgentOperationKey(
        grantId: identity.grantId,
        tool: identity.tool,
        operationId: identity.operationId,
      );

  final AgentOperationPort _store;
  final OwnerGraphUnitOfWork _transactions;
  final String _actor;
  final AgentOperationKey _key;

  @override
  Future<OperationClaim> claim(Map<String, Object?> arguments) async =>
      switch (await _store.claim(_key, arguments)) {
        AgentOperationAcquired(:final fence, :final completedChunks) =>
          OperationClaim(
            'claimed',
            fence: fence,
            completedChunks: completedChunks,
          ),
        AgentOperationInProgress(:final retryAfterSeconds) => OperationClaim(
          'in_progress',
          retryAfterSeconds: retryAfterSeconds,
        ),
        AgentOperationDone(:final result) => OperationClaim(
          'done',
          result: result.fields,
        ),
        AgentOperationIdReused() => const OperationClaim('operation_id_reused'),
        AgentOperationAwaitingConfirmation() => const OperationClaim(
          'awaiting_confirmation',
        ),
      };

  @override
  Future<void> commit({
    required int fence,
    required int chunkIndex,
    required Future<List<OperationEffect>> Function() mutate,
    required Future<void> Function() settleBudget,
  }) async {
    try {
      await _store.commitChunk(
        _key,
        fence: fence,
        chunkIndex: chunkIndex,
        transact: (body) => _transactions.run({_actor}, _actor, (_) => body()),
        mutate: () async => [
          for (final effect in await mutate())
            AgentOperationEffect(
              kind: AgentEffectKind.values.byName(effect.entityKind),
              entityId: effect.entityId,
              outcome: AgentEffectOutcome.values.byName(effect.outcome),
            ),
        ],
        settleBudget: settleBudget,
      );
    } on AgentOperationStaleFence catch (error) {
      throw OperationRefusal(error.code);
    }
  }

  @override
  Future<void> complete(int fence, Map<String, Object?> result) =>
      _store.complete(_key, fence, AgentOperationResult(result));
}
