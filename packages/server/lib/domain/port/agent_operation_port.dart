import 'package:tentura_root/domain/contact_import_limits.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../attention/attention_clear_models.dart';
import '../attention/attention_sweep_models.dart';
import '../attention/attention_undo_models.dart';
import '../entity/author_invite.dart';
import '../entity/beacon_plan.dart';
import '../entity/fact_copy_outcome.dart';
import '../entity/post_bud.dart';
import 'agent_inbox_port.dart';
import 'statement_repository_port.dart';

final _uuid = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$');
final _entityId = RegExp(r'^[A-Z]{1,4}[0-9a-f]{12}$');
final _tool = RegExp(r'^[a-z][a-z0-9_]{0,95}$');
final _operationId = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
final _opaqueId = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
final _resultField = RegExp(r'^(?:[a-z][a-z0-9_]*_)?(?:id|ids|count)$');

/// Whether the operation log can keep [value] as an entity ID.
bool isAgentEntityId(String value) =>
    _entityId.hasMatch(value) || _uuid.hasMatch(value);

final class AgentOperationKey {
  AgentOperationKey({
    required this.grantId,
    required this.tool,
    required this.operationId,
  }) {
    if (!_uuid.hasMatch(grantId) ||
        !_tool.hasMatch(tool) ||
        !_operationId.hasMatch(operationId)) {
      throw const FormatException('Invalid agent operation key');
    }
  }

  final String grantId;
  final String tool;
  final String operationId;
}

sealed class AgentOperationClaim {
  const AgentOperationClaim();
}

final class AgentOperationAcquired extends AgentOperationClaim {
  AgentOperationAcquired(this.fence, Iterable<int> completedChunks)
    : completedChunks = Set.unmodifiable(completedChunks);

  final int fence;
  final Set<int> completedChunks;

  /// The first chunk index no earlier lease of this operation committed.
  int get nextChunk =>
      completedChunks.fold(0, (next, index) => index < next ? next : index + 1);
}

final class AgentOperationInProgress extends AgentOperationClaim {
  const AgentOperationInProgress(this.retryAfterSeconds);
  final int retryAfterSeconds;
}

final class AgentOperationDone extends AgentOperationClaim {
  const AgentOperationDone(this.result);
  final AgentOperationResult result;
}

final class AgentOperationIdReused extends AgentOperationClaim {
  const AgentOperationIdReused();
}

final class AgentOperationAwaitingConfirmation extends AgentOperationClaim {
  const AgentOperationAwaitingConfirmation([this.challenge]);

  final AgentConfirmationChallenge? challenge;
}

enum AgentConfirmationPath {
  form('form'),
  confirmId('confirm_id');

  const AgentConfirmationPath(this.value);
  final String value;
}

typedef AgentConfirmationChallenge = ({
  AgentConfirmationPath path,
  DateTime expiresAt,
});

sealed class AgentConfirmationProof {
  const AgentConfirmationProof();

  bool accepts(AgentConfirmationChallenge challenge);
}

final class AgentConfirmIdProof extends AgentConfirmationProof {
  const AgentConfirmIdProof();

  @override
  bool accepts(AgentConfirmationChallenge challenge) =>
      challenge.path == AgentConfirmationPath.confirmId;
}

final class AgentFormProof extends AgentConfirmationProof {
  const AgentFormProof(this._verify);

  final bool Function(DateTime expiresAt) _verify;

  @override
  bool accepts(AgentConfirmationChallenge challenge) =>
      challenge.path == AgentConfirmationPath.form &&
      _verify(challenge.expiresAt);
}

typedef AgentConfirmationRequest = ({
  DateTime Function() now,
  AgentConfirmationPath? requiredPath,
  bool canPromptForm,
  AgentConfirmationProof? proof,
});

/// Thrown by a chunk's mutation when an existing limit refuses the effect
/// before anything is written: the chunk rolls back and the operation stays
/// live for the caller's next chunk.
final class AgentChunkRefused implements Exception {
  const AgentChunkRefused(this.code, {this.retryAfterSeconds});

  final String code;
  final int? retryAfterSeconds;
}

final class AgentOperationStaleFence implements Exception {
  const AgentOperationStaleFence();
  String get code => 'stale_fence';
}

enum AgentEffectKind {
  user,
  phantom,
  contact,
  tag,
  request,
  post,
  message,
  invitation,
  anchor,
  tie,
  vote,
  admission,
  item,
  profile,
}

enum AgentEffectOutcome {
  created,
  updated,
  deleted,
  skipped,
  failed,
  linked,
  unlinked,
  revoked,
  accepted,
  declined,
  queued,
}

final class AgentOperationEffect {
  AgentOperationEffect({
    required this.kind,
    required this.entityId,
    required this.outcome,
  }) {
    if (!isAgentEntityId(entityId)) {
      throw const FormatException('Invalid agent effect entity ID');
    }
  }

  final AgentEffectKind kind;
  final String entityId;
  final AgentEffectOutcome outcome;
}

/// The durable result is an audit summary, not arbitrary tool output.
/// Keep only IDs, counts, bounded row indexes, revisions, canonical read
/// receipt or expiry timestamps, Plan and author-invite enums and invitation fingerprints.
/// Reconciling Activity adds receipt IDs, counters and its own closed words,
/// and statements add what their author's receipt says, never the wording.
final class AgentOperationResult {
  AgentOperationResult(Map<String, Object?> fields)
    : fields = Map.unmodifiable({
        for (final MapEntry(key: field, :value) in fields.entries)
          field: _validateField(field, value),
      });

  final Map<String, Object> fields;

  /// Tool responses may include data the durable audit must never store.
  factory AgentOperationResult.fromToolOutput(Map<String, Object?> output) =>
      AgentOperationResult({
        for (final MapEntry(key: field, :value) in output.entries)
          field: ?_auditField(field, value),
      });

  static Object _validateField(String field, Object? value) =>
      _auditField(field, value) ??
      _auditActivityField(field, value) ??
      _auditStatementField(field, value) ??
      (throw const FormatException('Invalid agent audit result field'));

  static Object? _auditField(String field, Object? value) {
    if (field == 'outcome' &&
            (FactCopyOutcome.values.any((e) => e.name == value) ||
                PostBudInviteOutcome.values.any((e) => e.name == value) ||
                PlanSaveOutcomeKind.values.any((e) => e.name == value)) ||
        field == 'status' &&
            (AuthorInviteStatus.values.any((e) => e.name == value) ||
                BeaconStatus.values.any((e) => e.name == value))) {
      return value;
    }
    if (const {
          'changed_email_rows',
          'shared_address_rows',
          'cap_reached_rows',
        }.contains(field) &&
        value is List<Object?> &&
        value.length <= kContactImportMaxRows &&
        value.every((i) => i is int && i >= 0 && i < kContactImportMaxRows)) {
      return List<Object?>.unmodifiable(value);
    }
    if (field == 'invitation_digest' &&
        value is String &&
        RegExp(r'^[0-9a-f]{64}$').hasMatch(value)) {
      return value;
    }
    if (field == 'revision' && value is String) {
      final revision = int.tryParse(value);
      if (revision != null && revision >= 0 && revision.toString() == value) {
        return value;
      }
    }
    if ((field == 'seen_at' || field == 'expires_at') && _isTimestamp(value)) {
      return value;
    }
    final fieldKind = switch (field) {
      'revisionSeq' => 'count',
      'theirActorIds' || 'theirStepIds' => 'ids',
      _ => _resultField.stringMatch(field)?.split('_').last,
    };
    return switch ((fieldKind, value)) {
      ('id', final String id) when isAgentEntityId(id) => id,
      ('ids', final List<Object?> ids)
          when ids.every((id) => id is String && isAgentEntityId(id)) =>
        List<Object?>.unmodifiable(ids),
      ('count', final int count) when count >= 0 => count,
      _ => null,
    };
  }

  static bool _isTimestamp(Object? value) =>
      value is String &&
      value.length <= 27 &&
      DateTime.tryParse(value)?.toUtc().toIso8601String() == value;

  /// What reconciling Activity did, spelled as the app's own operations
  /// spell it. Titles, notes and undo tokens have no field here.
  static Object? _auditActivityField(String field, Object? value) => switch ((
    field,
    value,
  )) {
    (
      'changed' ||
          'pendingCount' ||
          'createdObligationCount' ||
          'settledObligationCount' ||
          'unrepairableObligationCount',
      final int count,
    )
        when count >= 0 =>
      count,
    ('operationId' || 'requestId' || 'decisionId', final String id)
        when _opaqueId.hasMatch(id) =>
      id,
    (
      'appliedReceiptIds' ||
          'skippedReceiptIds' ||
          'deniedReceiptIds' ||
          'appliedOutcomeBeaconIds' ||
          'restoredReceiptIds' ||
          'restoredOutcomeBeaconIds',
      final List<Object?> ids,
    )
        when ids.every((id) => id is String && _opaqueId.hasMatch(id)) =>
      List<Object?>.unmodifiable(ids),
    ('seenAt' || 'undoDeadline', final String at) when _isTimestamp(at) => at,
    ('status', final String status)
        when AttentionClearStatus.values.any((e) => e.name == status) ||
            AgentInboxStatus.values.any((e) => e.name == status) =>
      status,
    ('refusal', final String refusal)
        when AttentionUndoRefusal.values.any(
          (e) => e.wireName == refusal,
        ) =>
      refusal,
    ('skipped' || 'failed', final List<Object?> members)
        when members.every(_isActivityMember) =>
      List<Object?>.unmodifiable(members),
    ('summary', final Map<String, Object?> summary)
        when summary.values.every((v) => v is bool || v is int) =>
      Map<String, Object?>.unmodifiable(summary),
    _ => null,
  };

  /// The receipt of a statement and what became of its feedback card.
  static Object? _auditStatementField(String field, Object? value) => switch ((
    field,
    value,
  )) {
    ('statementId' || 'revisionId' || 'subjectId', final String id)
        when _opaqueId.hasMatch(id) =>
      id,
    ('receipt', final String status)
        when OwnStatementStatus.values.any((e) => e.name == status) =>
      status,
    ('submittedAt' || 'expiresAt', final String at) when _isTimestamp(at) => at,
    ('undone', final bool undone) => undone,
    _ => null,
  };

  static bool _isActivityMember(Object? member) => switch (member) {
    {
      'kind': final String kind,
      'id': final String id,
      'reason': final String reason,
    } =>
      member.length == 3 &&
          AttentionSweepMemberKind.values.any((e) => e.wireName == kind) &&
          _opaqueId.hasMatch(id) &&
          (AttentionSweepSkipReason.values.any((e) => e.wireName == reason) ||
              AttentionUndoSkipReason.values.any((e) => e.wireName == reason)),
    _ => false,
  };
}

typedef AgentChunkTransaction =
    Future<void> Function(
      Future<void> Function() body,
    );

abstract interface class AgentOperationPort {
  /// Reads a finished result without claiming or changing the operation.
  Future<AgentOperationResult?> completedResult(AgentOperationKey key);

  Future<AgentOperationClaim> claim(
    AgentOperationKey key,
    Map<String, Object?> arguments, {
    AgentConfirmationRequest? confirmation,
  });

  /// [transact] starts and commits a top-level domain transaction. It can
  /// acquire the tool's domain locks before invoking the body. Mutation and
  /// settlement callbacks must use that transaction and record an outcome for
  /// each attempted effect, including skips.
  /// A mutation refused by a limit throws [AgentChunkRefused], which is
  /// rethrown after the rollback without failing the operation.
  Future<void> commitChunk(
    AgentOperationKey key, {
    required int fence,
    required int chunkIndex,
    required AgentChunkTransaction transact,
    required Future<List<AgentOperationEffect>> Function() mutate,
    required Future<void> Function() settleBudget,
  });

  /// Extends a live claim's lease from inside the domain transaction doing
  /// its work, so a long write keeps its claim; the operation row then stays
  /// locked until that transaction ends. Take it after the tool's domain
  /// locks. Throws [AgentOperationStaleFence] once the claim is lost.
  Future<void> renewLease(AgentOperationKey key, int fence);

  /// Committed effects in input order, including chunks from a previous lease.
  Future<List<AgentOperationEffect>> effects(AgentOperationKey key);

  Future<void> complete(
    AgentOperationKey key,
    int fence,
    AgentOperationResult result, {
    String? undoHandle,
    List<AgentOperationEffect> effects = const [],
    int chunkIndex = 0,
  });

  /// Makes a claim that dispatched no effect eligible for retry.
  Future<void> releaseForRetry(AgentOperationKey key, int fence);

  /// Removes a claim refused because its target is unavailable to the caller,
  /// before any effect, so the refusal leaves no operation behind. A claim
  /// taken over by a newer fence is left alone.
  Future<void> withdraw(AgentOperationKey key, int fence);
}
