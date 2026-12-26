import 'dart:async';

import 'package:tentura_server/domain/attention/attention_clear_models.dart';
import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/attention/attention_sweep_models.dart';
import 'package:tentura_server/domain/attention/attention_undo_models.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/agent_attention_port.dart';
import 'package:tentura_server/domain/port/agent_beacon_read_repository_port.dart';
import 'package:tentura_server/domain/port/agent_inbox_port.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/port/attention_ack_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/use_case/attention_clear_case.dart';
import 'package:tentura_server/domain/use_case/attention_settlement_case.dart';
import 'package:tentura_server/domain/use_case/attention_sweep_case.dart';
import 'package:tentura_server/domain/use_case/beacon_people_seen_case.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/feedback_prompt_case.dart';
import 'package:tentura_server/domain/use_case/forward_removal_case.dart';
import 'package:tentura_server/domain/use_case/obligation_reconciliation_case.dart';
import 'package:tentura_server/domain/use_case/offer_accepted_dismissal_case.dart';
import 'package:tentura_server/domain/util/agent_operation_digest.dart';

import 'mcp_registry.dart';
import 'mcp_request_share.dart' show requestShareUnavailable;
import 'mcp_tool_call.dart';

typedef _Json = Map<String, Object?>;

/// Its operation names the call inside the attention domain, whose operation
/// IDs are shared by all accounts.
typedef _Call = ({String user, String operation, _Json args});

/// How a command commits together with its replay record.
enum _Commit {
  /// In one transaction without an actor, as the app's receipt marks run.
  asSystem,

  /// In one transaction naming the person, as the app's other commands run.
  asPerson,

  /// The command commits its own batches and finds its earlier work when it
  /// is repeated, so the record follows it.
  repeatable,
}

const _maxIds = 200;
const _maxNoteLength = 200;
const _maxIdLength = 64;

const _text = {'type': 'string', 'minLength': 1};
const _count = {'type': 'integer', 'minimum': 0};
const _request = {'request_id': _text};
const _card = {'card_id': _text};
const _ids = {
  'ids': {
    'type': 'array',
    'items': _text,
    'minItems': 1,
    'maxItems': _maxIds,
  },
};
const _idList = {
  'type': 'array',
  'items': {'type': 'string'},
};
const _members = {
  'type': 'array',
  'items': {
    'type': 'object',
    'properties': {
      'kind': {
        'enum': ['receipt', 'outcome'],
      },
      'id': _text,
      'reason': _text,
    },
    'required': ['kind', 'id', 'reason'],
  },
};
const _removal = {'decisionId': _text};
const _undoOffer = {'undoToken': _text, 'undoDeadline': _text};

final _surfaces = AttentionSurface.values.asNameMap();
final _settlements = {
  for (final kind in [
    AttentionSettlementKind.resolved,
    AttentionSettlementKind.dismissed,
  ])
    kind.wireName: kind,
};

/// Commands that put the person's own Activity in order: read marks, clears,
/// inbox decisions and dismissed cards. None of them notifies anybody.
Map<String, McpPrincipalTool> mcpAttentionWrites({
  required AgentOperationPort operations,
  required MutatingUnitOfWorkPort work,
  required AgentBeaconReadRepositoryPort beacons,
  required AgentAttentionPort sweeps,
  required AgentInboxPort inbox,
  required ForwardRemovalCase removals,
  required AttentionAckPort marks,
  required AttentionSettlementCase settlement,
  required AttentionClearCase clearing,
  required AttentionSweepCase sweeping,
  required ObligationReconciliationRunner reconciliation,
  required BeaconRoomCase room,
  required BeaconPeopleSeenCase people,
  required OfferAcceptedDismissalCase accepted,
  required FeedbackPromptCase feedback,
}) {
  final tools = <String, McpPrincipalTool>{};

  /// [prepare] checks the arguments before anything is claimed. A refusal
  /// thrown by the effect it returns leaves no operation behind.
  void write(
    String name,
    String title, {
    required _Commit commit,
    required Future<_Json> Function() Function(_Call) prepare,
    _Json properties = const {},
    List<String>? requiredFields,
    _Json output = const {},
    _Json optionalOutput = const {},
    String scope = 'tentura.read',
  }) {
    final required = requiredFields ?? properties.keys.toList();
    tools[name] = (
      title: title,
      requiredScopes: [scope],
      readOnlyHint: false,
      openWorldHint: false,
      destructiveHint: false,
      inputSchema: {
        'type': 'object',
        'properties': {'operation_id': _text, ...properties},
        'required': ['operation_id', ...required],
        'additionalProperties': false,
      },
      outputSchema: {
        'type': 'object',
        'properties': {...output, ...optionalOutput},
        'required': output.keys.toList(),
      },
      invoke: (agent, args) async {
        if (!args.keys.every(
              (key) => key == 'operation_id' || properties.containsKey(key),
            ) ||
            !required.every(args.containsKey)) {
          throw FormatException('Invalid $name arguments');
        }
        final grant = agent.principal.grantId;
        final user = agent.user.id;
        final key = AgentOperationKey(
          grantId: grant,
          tool: name,
          operationId: _string(args, 'operation_id'),
        );
        final effect = prepare((
          user: user,
          operation: deriveAgentOperationKey(
            grant,
            name,
            key.operationId,
            0,
            _maxIdLength,
          ),
          args: args,
        ));
        try {
          final result = await runMcpPrivateWrite(operations, key, args, (
            claim,
          ) async {
            Future<AgentOperationResult> apply() async {
              final result = AgentOperationResult(await effect());
              await operations.complete(key, claim.fence, result);
              return result;
            }

            try {
              return await switch (commit) {
                _Commit.asSystem => work.run(action: apply),
                _Commit.asPerson => work.run(actorUserId: user, action: apply),
                _Commit.repeatable => apply(),
              };
            } on AgentOperationStaleFence {
              rethrow;
            } on Exception catch (error) {
              if (error is McpPrivateWriteRefusal ||
                  error is ExceptionBase ||
                  error is FormatException) {
                await operations.withdraw(key, claim.fence);
              } else {
                await operations.releaseForRetry(key, claim.fence);
              }
              rethrow;
            }
          }, completesInTransaction: true);
          return _withUndoToken(result.fields, user);
        } on AgentOperationStaleFence catch (error) {
          throw McpPrivateWriteRefusal({'code': error.code});
        } on ExceptionBase {
          throw requestShareUnavailable;
        }
      },
    );
  }

  /// A command on one Request the person can read.
  void onRequest(
    String name,
    String title, {
    required Future<_Json> Function(String user, String request) apply,
    _Commit commit = _Commit.asPerson,
    _Json output = const {'requestId': _text},
    String scope = 'tentura.read',
  }) => write(
    name,
    title,
    commit: commit,
    properties: _request,
    output: output,
    scope: scope,
    prepare: (call) {
      final request = _string(call.args, 'request_id');
      return () async {
        if (await beacons.readRequest(
              beaconId: request,
              viewerId: call.user,
            ) ==
            null) {
          throw requestShareUnavailable;
        }
        return apply(call.user, request);
      };
    },
  );

  /// The inbox tools speak of Requests the person can still see there.
  Future<void> requireInboxItem(String user, String request) async {
    if (await inbox.read(userId: user, requestId: request) == null) {
      throw requestShareUnavailable;
    }
  }

  for (final (name, title, mark) in [
    (
      'tentura_attention_mark_seen',
      'Mark my notifications seen by ID, without clearing them',
      marks.markSeen,
    ),
    (
      'tentura_attention_mark_unseen',
      'Remove only the seen mark from my notifications',
      marks.markUnseen,
    ),
    (
      'tentura_attention_mark_unread',
      'Return my cleared notifications to unread',
      marks.markUnread,
    ),
  ]) {
    write(
      name,
      title,
      commit: _Commit.asSystem,
      properties: _ids,
      output: const {'changed': _count},
      prepare: (call) {
        final ids = _receiptIds(call.args);
        return () async => {
          'changed': await mark(accountId: call.user, ids: ids),
        };
      },
    );
  }

  onRequest(
    'tentura_attention_mark_request_seen',
    'Mark my notifications about one Request seen, without clearing them',
    commit: _Commit.asSystem,
    output: const {'changed': _count},
    apply: (user, request) async => {
      'changed': await marks.markSeenForBeacon(
        accountId: user,
        beaconId: request,
      ),
    },
  );

  write(
    'tentura_attention_mark_all_seen',
    'Mark all my notifications seen, or those on one surface, and clear the optional ones',
    commit: _Commit.asSystem,
    properties: {
      'surface': {'enum': _surfaces.keys.toList()},
    },
    requiredFields: const [],
    output: const {'changed': _count},
    prepare: (call) {
      final surface = call.args.containsKey('surface')
          ? _choice(call.args, 'surface', _surfaces)
          : null;
      return () async => {
        'changed': await marks.markAllSeen(call.user, surface: surface),
      };
    },
  );

  // The Request's author, its stewards and the update's author see who has
  // seen an update, as they see who has read the Discussion.
  onRequest(
    'tentura_request_update_seen',
    'Mark the latest update of a Request seen by me',
    scope: 'discussions.write',
    output: const {'seenAt': _text},
    apply: (user, request) async => {
      'seenAt': (await room.markBeaconUpdateSeen(
        beaconId: request,
        userId: user,
      ))['seenAt'],
    },
  );
  onRequest(
    'tentura_request_people_seen',
    'Mark the People list of a Request I run seen by me',
    output: const {'seenAt': _text},
    apply: (user, request) async => {
      'seenAt': (await people.markPeopleSeen(
        beaconId: request,
        userId: user,
      ))['seenAt'],
    },
  );

  write(
    'tentura_attention_settle',
    'Dismiss the card of a help offer that waits for my answer, without answering it',
    commit: _Commit.asSystem,
    properties: {
      'receipt_id': _text,
      'kind': {'enum': _settlements.keys.toList()},
    },
    output: const {'changed': _count},
    prepare: (call) {
      final receipt = _receiptId(call.args['receipt_id']);
      final kind = _choice(call.args, 'kind', _settlements);
      return () async {
        if (await settlement.obligationEndingOtherwise(
              accountId: call.user,
              receiptId: receipt,
              kind: kind,
            ) !=
            null) {
          throw const McpPrivateWriteRefusal({
            'code': 'settlement_not_allowed',
          });
        }
        return {
          'changed': await settlement.settle(
            accountId: call.user,
            receiptId: receipt,
            kind: kind,
          ),
        };
      };
    },
  );

  write(
    'tentura_attention_clear',
    'Clear exactly the notifications captured in a snapshot',
    commit: _Commit.asPerson,
    properties: const {'snapshot_token': _text},
    output: const {
      'operationId': _text,
      'appliedReceiptIds': _idList,
      'skippedReceiptIds': _idList,
      'deniedReceiptIds': _idList,
      'status': _text,
    },
    optionalOutput: _undoOffer,
    prepare: (call) {
      final token = _string(call.args, 'snapshot_token');
      _checkToken(AttentionClearSnapshotToken.tryDecode(token));
      return () async {
        final result = await clearing.clear(
          accountId: call.user,
          operationId: call.operation,
          snapshotToken: token,
        );
        return {
          'operationId': result.operationId,
          'appliedReceiptIds': result.appliedReceiptIds,
          'skippedReceiptIds': result.skippedReceiptIds,
          'deniedReceiptIds': result.deniedReceiptIds,
          'status': result.status.name,
          'undoDeadline': ?result.undoDeadline?.toUtc().toIso8601String(),
        };
      };
    },
  );

  write(
    'tentura_attention_dismiss_all',
    'Dismiss every optional notification and answered card in my Activity',
    commit: _Commit.repeatable,
    properties: const {
      'include_outcomes': {'type': 'boolean'},
      'max_batches': {'type': 'integer', 'minimum': 1},
      'sweep_id': _text,
    },
    requiredFields: const [],
    output: const {
      'operationId': _text,
      'appliedReceiptIds': _idList,
      'appliedOutcomeBeaconIds': _idList,
      'skipped': _members,
      'failed': _members,
      'pendingCount': _count,
      'status': _text,
    },
    optionalOutput: _undoOffer,
    prepare: (call) {
      final args = call.args;
      final sweep = args.containsKey('sweep_id')
          ? _string(args, 'sweep_id', maxLength: _maxIdLength)
          : null;
      final outcomes = args['include_outcomes'] ?? true;
      final batches = args['max_batches'];
      // What a sweep covers was captured when it started.
      if (outcomes is! bool ||
          batches is! int? ||
          (batches != null && batches < 1) ||
          (sweep != null && args.containsKey('include_outcomes'))) {
        throw const FormatException('Invalid sweep');
      }
      return () async {
        if (sweep != null && !await sweeps.ownsSweep(call.user, sweep)) {
          throw const McpPrivateWriteRefusal({'code': 'not_found'});
        }
        final result = await sweeping.dismissAll(
          accountId: call.user,
          operationId: sweep ?? call.operation,
          maxBatches: batches,
          includeOutcomes: outcomes,
        );
        _Json member(AttentionSweepMember member) => _member(
          member.kind.wireName,
          member.id,
          (member.reason ?? AttentionSweepSkipReason.refused).wireName,
        );
        return {
          'operationId': result.operationId,
          'appliedReceiptIds': result.appliedReceiptIds,
          'appliedOutcomeBeaconIds': result.appliedOutcomeBeaconIds,
          'skipped': result.skipped.map(member).toList(),
          'failed': result.failed.map(member).toList(),
          'pendingCount': result.pending.length,
          'status': result.status.name,
          'undoDeadline': ?result.undoDeadline?.toUtc().toIso8601String(),
        };
      };
    },
  );

  write(
    'tentura_attention_undo',
    'Undo a clear or Dismiss all within 30 seconds',
    commit: _Commit.repeatable,
    properties: const {'target_operation_id': _text, 'undo_token': _text},
    output: const {
      'operationId': _text,
      'restoredReceiptIds': _idList,
      'restoredOutcomeBeaconIds': _idList,
      'skipped': _members,
      'failed': _members,
      'status': _text,
    },
    optionalOutput: const {'refusal': _text},
    prepare: (call) {
      final target = _string(
        call.args,
        'target_operation_id',
        maxLength: _maxIdLength,
      );
      final token = _string(call.args, 'undo_token');
      _checkToken(AttentionUndoToken.tryDecode(token));
      return () async {
        final result = await sweeping.undo(
          accountId: call.user,
          operationId: target,
          undoToken: token,
        );
        _Json member(AttentionUndoMember member) => _member(
          member.kind,
          member.id,
          (member.reason ?? AttentionUndoSkipReason.refused).wireName,
        );
        return {
          'operationId': result.operationId,
          'restoredReceiptIds': result.restoredReceiptIds,
          'restoredOutcomeBeaconIds': result.restoredOutcomeBeaconIds,
          'skipped': result.skipped.map(member).toList(),
          'failed': result.failed.map(member).toList(),
          'status': result.status.name,
          'refusal': ?result.refusal?.wireName,
        };
      };
    },
  );

  write(
    'tentura_attention_reconcile',
    'Repair what my Requests ask of me and read the resulting counters',
    commit: _Commit.repeatable,
    output: const {
      'createdObligationCount': _count,
      'settledObligationCount': _count,
      'unrepairableObligationCount': _count,
      'summary': {'type': 'object'},
    },
    prepare: (call) => () async {
      final result = await reconciliation.reconcileAccount(
        accountId: call.user,
      );
      final summary = result.summary;
      return {
        'createdObligationCount': result.createdObligationCount,
        'settledObligationCount': result.settledObligationCount,
        'unrepairableObligationCount': result.unrepairableObligationCount,
        'summary': <String, Object?>{
          'unreadTotal': summary.historySummary.unreadTotal,
          'needsYouTotal': summary.historySummary.needsYouTotal,
          'myDeskDot': summary.myDeskDot,
          'myDeskCount': summary.myDeskCount,
          'forYouDot': summary.forYouDot,
          'forYouSweepEligible': summary.forYouSweepEligible,
          'forYouReceiptSweepEligible': summary.forYouReceiptSweepEligible,
        },
      };
    },
  );

  write(
    'tentura_inbox_set_status',
    'Watch a Request forwarded to me, return it to unanswered or reject it privately',
    commit: _Commit.asPerson,
    scope: 'requests.write',
    properties: {
      ..._request,
      'status': {
        'enum': [
          for (final status in [
            AgentInboxStatus.needsMe,
            AgentInboxStatus.watching,
            AgentInboxStatus.rejected,
          ])
            status.name,
        ],
      },
      'private_note': const {'type': 'string', 'maxLength': _maxNoteLength},
    },
    requiredFields: const ['request_id', 'status'],
    output: const {'requestId': _text, 'status': _text},
    optionalOutput: _removal,
    prepare: (call) {
      final user = call.user;
      final request = _string(call.args, 'request_id');
      final note = switch (call.args['private_note']) {
        null => null,
        final String note when note.runes.length <= _maxNoteLength => note,
        _ => throw const FormatException('Invalid private_note'),
      };
      final status = _choice(
        call.args,
        'status',
        AgentInboxStatus.values.asNameMap(),
      );
      if (note != null && status != AgentInboxStatus.rejected) {
        throw const FormatException('Invalid inbox decision');
      }
      final decide = switch (status) {
        AgentInboxStatus.rejected => () async => (await removals.remove(
          userId: user,
          beaconId: request,
          privateNote: note,
        )).decisionId,
        AgentInboxStatus.watching => () async {
          if (!await inbox.watch(userId: user, requestId: request)) {
            throw requestShareUnavailable;
          }
          return null;
        },
        AgentInboxStatus.needsMe => () async {
          // A dismissed item gives back the marks of its removal too.
          if (!await removals.returnToInbox(userId: user, beaconId: request) &&
              !await inbox.returnToNeedsMe(userId: user, requestId: request)) {
            throw requestShareUnavailable;
          }
          return null;
        },
        _ => throw const FormatException('Invalid inbox decision'),
      };
      return () async {
        await requireInboxItem(user, request);
        return {
          'requestId': request,
          'status': status.name,
          'decisionId': ?await decide(),
        };
      };
    },
  );
  write(
    'tentura_inbox_not_for_me',
    'Remove a Request forwarded to me as not for me, or say so about a removal I made',
    commit: _Commit.asPerson,
    scope: 'requests.write',
    properties: const {..._request, 'decision_id': _text},
    requiredFields: const [],
    output: _removal,
    prepare: (call) {
      final args = call.args;
      if (args.containsKey('request_id') == args.containsKey('decision_id')) {
        throw const FormatException('Expected request_id or decision_id');
      }
      if (args.containsKey('decision_id')) {
        final decision = _string(args, 'decision_id');
        return () async {
          final removal = await removals.markNotForMe(
            userId: call.user,
            decisionId: decision,
          );
          if (removal == null) throw requestShareUnavailable;
          return {'decisionId': removal.decisionId};
        };
      }
      final request = _string(args, 'request_id');
      return () async {
        await requireInboxItem(call.user, request);
        final removal = await removals.removeAsNotForMe(
          userId: call.user,
          beaconId: request,
        );
        return {'decisionId': removal.decisionId};
      };
    },
  );
  write(
    'tentura_inbox_removal_undo',
    'Take back one removal from my inbox by its decision ID',
    commit: _Commit.asPerson,
    scope: 'requests.write',
    properties: const {'decision_id': _text},
    output: _removal,
    prepare: (call) {
      final decision = _string(call.args, 'decision_id');
      return () async {
        if (!await removals.undo(userId: call.user, decisionId: decision)) {
          throw requestShareUnavailable;
        }
        return {'decisionId': decision};
      };
    },
  );
  write(
    'tentura_inbox_tombstone_dismiss',
    'Put away the card of a Request that ended or that I have answered',
    commit: _Commit.asPerson,
    properties: _request,
    output: const {'requestId': _text},
    prepare: (call) {
      final request = _string(call.args, 'request_id');
      return () async {
        if (!await inbox.dismissCard(userId: call.user, requestId: request)) {
          throw requestShareUnavailable;
        }
        return {'requestId': request};
      };
    },
  );
  onRequest(
    'tentura_offer_accepted_dismiss',
    'Put away the card that says my help was accepted',
    apply: (user, request) async {
      await accepted.dismiss(beaconId: request, userId: user);
      return {'requestId': request};
    },
  );

  for (final (name, title, putAway) in [
    (
      'tentura_feedback_prompt_later',
      'Hide my Give feedback card for three days',
      feedback.later,
    ),
    (
      'tentura_feedback_prompt_dismiss',
      'Put away my Give feedback card for good',
      feedback.dismiss,
    ),
  ]) {
    write(
      name,
      title,
      commit: _Commit.asPerson,
      properties: _card,
      output: const {'action_id': _text},
      prepare: (call) {
        final card = _string(call.args, 'card_id');
        return () => _onCard(
          () async => {
            'action_id': await putAway(
              accountId: call.user,
              cardId: card,
              actionKey: call.operation,
            ),
          },
        );
      },
    );
  }
  write(
    'tentura_feedback_prompt_undo',
    'Bring back a Give feedback card within 10 seconds',
    commit: _Commit.asPerson,
    properties: const {..._card, 'action_id': _text},
    output: const {
      'undone': {'type': 'boolean'},
    },
    prepare: (call) {
      final card = _string(call.args, 'card_id');
      final action = _string(call.args, 'action_id');
      return () => _onCard(
        () async => {
          'undone': await feedback.undo(
            accountId: call.user,
            cardId: card,
            actionId: action,
          ),
        },
      );
    },
  );
  return tools;
}

/// A card that is unknown, somebody else's or no longer pending.
Future<_Json> _onCard(Future<_Json> Function() effect) async {
  try {
    return await effect();
  } on IdNotFoundException {
    throw const McpPrivateWriteRefusal({'code': 'not_found'});
  }
}

_Json _member(String kind, String id, String reason) => {
  'kind': kind,
  'id': id,
  'reason': reason,
};

/// The operation log keeps no token; one is offered with its deadline only.
_Json _withUndoToken(_Json fields, String user) => {
  ...fields,
  if (fields case {
    'operationId': final String operation,
    'undoDeadline': String _,
  })
    'undoToken': AttentionUndoToken(
      accountId: user,
      operationId: operation,
    ).encode(),
};

String _string(_Json args, String name, {int? maxLength}) =>
    switch (args[name]) {
      final String value
          when value.isNotEmpty &&
              (maxLength == null || value.length <= maxLength) =>
        value,
      _ => throw FormatException('Invalid $name'),
    };

T _choice<T>(_Json args, String name, Map<String, T> choices) =>
    choices[args[name]] ?? (throw FormatException('Invalid $name'));

String _receiptId(Object? value) => switch (value) {
  final String id when id.trim().isNotEmpty && id.length <= 256 => id,
  _ => throw const McpPrivateWriteRefusal({'code': 'invalid_receipt_id'}),
};

List<String> _receiptIds(_Json args) => switch (args['ids']) {
  final List<Object?> ids when ids.isNotEmpty && ids.length <= _maxIds => [
    for (final id in ids) _receiptId(id),
  ],
  _ => throw const FormatException('Expected 1 to $_maxIds ids'),
};

void _checkToken(Object? token) {
  if (token == null) throw const FormatException('Invalid token');
}
