import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/beacon_room_record.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/policy/baton_selection_policy.dart';
import 'package:tentura_server/domain/port/beacon_room_repository_port.dart';
import 'package:tentura_server/domain/port/room_baton_repository_port.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/polling_case.dart';
import 'package:tentura_server/domain/use_case/room_baton_case.dart';

import 'mcp_read_output.dart';
import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const mcpDiscussionActName = 'tentura_discussion_act';
const _string = {'type': 'string', 'minLength': 1};
const _bool = {'type': 'boolean'};
const _ask = {
  'body': {'type': 'string', 'maxLength': kMaxRoomMessageBodyLength},
  'candidates': {
    'type': 'array',
    'minItems': BatonSelectionPolicy.minCandidates,
    'maxItems': BatonSelectionPolicy.maxCandidates,
    'items': {
      'type': 'object',
      'properties': {
        'user_id': _string,
        'tier': {
          'type': 'integer',
          'minimum': BatonSelectionPolicy.minTier,
          'maximum': BatonSelectionPolicy.maxTier,
          'default': BatonSelectionPolicy.minTier,
        },
      },
      'required': ['user_id'],
      'additionalProperties': false,
    },
  },
};
const _invalid = McpPrivateWriteRefusal({'code': 'invalid_discussion_action'});
const _unavailable = McpPrivateWriteRefusal({'code': 'discussion_unavailable'});
final _scopes = RoomHistoryScope.values.asNameMap();

enum _Action {
  react('react', {
    'message_id': _string,
    'emoji': {'type': 'string', 'minLength': 1, 'maxLength': 32},
    'scope': {
      'enum': ['discussion', 'questions'],
    },
  }),
  createPoll('poll_create', {
    'question': _string,
    'variants': {'type': 'array', 'items': _string, 'minItems': 2},
    'poll_type': {'type': 'string', 'enum': BeaconRoomCase.pollTypes},
    'is_anonymous': _bool,
    'allow_revote': _bool,
  }),
  vote('poll_vote', {
    'polling_id': _string,
    'variant_ids': {'type': 'array', 'items': _string, 'minItems': 1},
    'score': {'type': 'integer'},
  }),
  createBaton('baton_create', {..._ask, 'reply_to_message_id': _string}),
  updateBaton('baton_update', {..._ask, 'baton_id': _string}),
  cancelBaton('baton_cancel', {'baton_id': _string}),
  respond('baton_respond', {
    'baton_id': _string,
    'can_help': _bool,
    'partner_user_id': _string,
  }),
  partnerRespond('baton_partner_respond', {
    'baton_id': _string,
    'inviter_user_id': _string,
    'accept': _bool,
  }),
  select('baton_select', {'baton_id': _string, 'user_id': _string}),
  markRead('mark_read', {}),
  nowLine('now_line', {
    'text': {
      'type': 'string',
      'minLength': 1,
      'maxLength': kBeaconRoomCurrentLineMaxLength,
    },
    'base_revision': {'type': 'integer', 'minimum': 0},
  }),
  semanticDone('semantic_done', {'message_id': _string});

  const _Action(this.wireName, this.properties);
  final String wireName;
  final Map<String, Map<String, Object>> properties;

  static final byName = {for (final action in values) action.wireName: action};
}

/// Cancelling a Baton closes the ask and its answers for good. The tool's
/// other actions are not destructive, so its hint cannot say this; the
/// dispatcher asks for the confirmation a negative action needs.
bool mcpDiscussionActIsNegative(Map<String, Object?> args) =>
    args['action'] == _Action.cancelBaton.wireName;

/// The outward dispatcher commits these writes with the operation result.
McpPrincipalTool mcpDiscussionAct(
  BeaconRoomCase room,
  BeaconRoomRepositoryPort messages,
  PollingCase polling,
  RoomBatonCase batons,
  RoomBatonRepositoryPort batonRecords,
) => (
  title:
      'React, create a poll, vote, manage or answer a baton, mark a discussion read, '
      'set the next step or mark a message done',
  requiredScopes: const ['discussions.write'],
  readOnlyHint: false,
  openWorldHint: true,
  destructiveHint: false,
  inputSchema: {
    'type': 'object',
    'properties': {
      'request_id': _string,
      'action': {'enum': _Action.byName.keys.toList()},
      for (final action in _Action.values) ...action.properties,
      'operation_id': _string,
      'confirm': _bool,
    },
    'required': const ['request_id', 'action'],
    'additionalProperties': false,
  },
  outputSchema: const {
    'type': 'object',
    'properties': {
      'polling_id': _string,
      'baton_id': _string,
      'message_id': _string,
      'performed_count': {'type': 'integer'},
      'seen_at': {'type': 'string', 'format': 'date-time'},
      'current_line': {'type': 'string'},
      'current_line_revision': {'type': 'integer'},
    },
  },
  invoke: (agent, args) async {
    final user = agent.principal.userId;
    final action = _Action.byName[args['action']];
    final request = args['request_id'];
    if (action == null ||
        request is! String ||
        request.isEmpty ||
        args.keys.any(
          (key) =>
              key != 'action' &&
              key != 'request_id' &&
              !action.properties.containsKey(key),
        )) {
      throw _invalid;
    }

    Future<String> checkBaton(String id) async {
      final baton = await batonRecords.getById(id);
      if (baton == null || baton.beaconId != request) throw _unavailable;
      return baton.messageId;
    }

    try {
      switch ((action, args)) {
        case (
              _Action.react,
              {'message_id': final String id, 'emoji': final String emoji},
            )
            when id.isNotEmpty && emoji.isNotEmpty && emoji.runes.length <= 32:
          final scope = _scopes[args['scope'] ?? 'discussion'];
          if (scope == null) throw _invalid;
          await room.reactionToggle(
            beaconId: request,
            messageId: id,
            userId: user,
            emoji: emoji,
            scope: scope,
          );
        case (
          _Action.createPoll,
          {
            'question': final String question,
            'variants': final List<Object?> variants,
          },
        ):
          final options = variants.whereType<String>().toList();
          if (options.length != variants.length) throw _invalid;
          final type = _optional<String>(args, 'poll_type');
          final anonymous = _optional<bool>(args, 'is_anonymous');
          final revote = _optional<bool>(args, 'allow_revote');
          final message = await messages.withAgentMessageWrite(
            grantId: agent.principal.grantId,
            target: (id: request, isEdit: false),
            write: () => room.createPoll(
              beaconId: request,
              userId: user,
              question: question,
              variants: options,
              pollType: type,
              isAnonymous: anonymous,
              allowRevote: revote,
            ),
          );
          return {
            'polling_id': message['linkedPollingId'],
            'message_id': message['id'],
          };
        case (
              _Action.vote,
              {
                'polling_id': final String id,
                'variant_ids': final List<Object?> variants,
              },
            )
            when id.isNotEmpty:
          final ids = variants.whereType<String>().toList();
          final score = _optional<int>(args, 'score');
          if (ids.isEmpty ||
              ids.length != variants.length ||
              ids.any((id) => id.isEmpty)) {
            throw _invalid;
          }
          await polling.vote(
            authorId: user,
            pollingId: id,
            variantIds: ids,
            score: score,
            discussionId: request,
          );
        case (
          _Action.createBaton,
          {'body': final String body, 'candidates': final List<Object?> items},
        ):
          final baton = await messages.withAgentMessageWrite(
            grantId: agent.principal.grantId,
            target: (id: request, isEdit: false),
            write: () => batons.create(
              actorId: user,
              beaconId: request,
              text: body,
              candidates: items.map(_candidate).toList(),
              replyToMessageId: _optionalId(args, 'reply_to_message_id'),
            ),
          );
          return {'baton_id': baton.id, 'message_id': baton.messageId};
        case (
              _Action.updateBaton,
              {
                'baton_id': final String id,
                'body': final String body,
                'candidates': final List<Object?> items,
              },
            )
            when id.isNotEmpty:
          final messageId = await checkBaton(id);
          await messages.withAgentMessageWrite(
            grantId: agent.principal.grantId,
            target: (id: messageId, isEdit: true),
            write: () => batons.update(
              actorId: user,
              batonId: id,
              text: body,
              candidates: items.map(_candidate).toList(),
            ),
          );
        case (_Action.cancelBaton, {'baton_id': final String id})
            when id.isNotEmpty:
          await checkBaton(id);
          await batons.cancel(actorId: user, batonId: id);
        case (
              _Action.respond,
              {'baton_id': final String id, 'can_help': final bool canHelp},
            )
            when id.isNotEmpty:
          final partner = _optionalId(args, 'partner_user_id');
          await checkBaton(id);
          await batons.respond(
            actorId: user,
            batonId: id,
            canHelp: canHelp,
            partnerUserId: partner,
          );
        case (
              _Action.partnerRespond,
              {
                'baton_id': final String id,
                'inviter_user_id': final String inviter,
                'accept': final bool accept,
              },
            )
            when id.isNotEmpty && inviter.isNotEmpty:
          await checkBaton(id);
          await batons.partnerRespond(
            actorId: user,
            batonId: id,
            inviterUserId: inviter,
            accept: accept,
          );
        case (_Action.select, {'baton_id': final String id}) when id.isNotEmpty:
          final taker = _optionalId(args, 'user_id');
          await checkBaton(id);
          await batons.select(actorId: user, batonId: id, userId: taker);
        case (_Action.markRead, _):
          final receipt = await room.markThreadSeen(
            beaconId: request,
            userId: user,
            threadId: 'general',
          );
          return {'seen_at': receipt['seenAt']};
        case (
              _Action.nowLine,
              {'text': final String text, 'base_revision': final int base},
            )
            when base >= 0:
          final state = await room.updateRoomNowLine(
            beaconId: request,
            userId: user,
            text: text,
            baseRevision: base,
          );
          return {
            'current_line': state['currentLine'],
            'current_line_revision': state['currentLineRevision'],
          };
        case (_Action.semanticDone, {'message_id': final String id})
            when id.isNotEmpty:
          await room.roomMessageMarkSemanticDone(
            beaconId: request,
            userId: user,
            messageId: id,
          );
        default:
          throw _invalid;
      }
    } on BeaconRoomNowLineConflictException catch (conflict) {
      // The caller may coordinate this Request: the line is theirs to see.
      // Another coordinator may have written it, so it is untrusted text.
      throw McpPrivateWriteRefusal(
        encodeMcpReadOutput({
          'code': 'conflict',
          'current_line': {
            'text': conflict.currentLine,
            'authorId': conflict.updatedBy,
            'author': null,
          },
          'current_line_revision': conflict.currentRevision,
        }, agent.principal),
      );
    } on BatonInvalidCandidatesException {
      throw _invalid;
    } on BatonMessageNotEligibleException {
      // A reply target that is missing or out of scope must not be disclosed.
      if (args.containsKey('reply_to_message_id')) throw _unavailable;
      throw _invalid;
    } on InvalidPollException {
      throw _invalid;
    } on PollDuplicateVariantException {
      throw _invalid;
    } on PollVoteRejected {
      throw _invalid;
    } on RateLimitedException catch (error) {
      throw McpPrivateWriteRefusal({
        'code': 'rate_limited',
        'retry_after_seconds': error.retryAfterSeconds ?? 1,
      });
    } on ExceptionBase {
      throw _unavailable;
    }
    return {'performed_count': 1};
  },
);

({String userId, int tier}) _candidate(Object? item) {
  if (item
      case final Map<String, Object?> fields && {'user_id': final String id}
      when id.isNotEmpty &&
          fields.keys.every((k) => k == 'user_id' || k == 'tier')) {
    return (
      userId: id,
      tier: _optional<int>(fields, 'tier') ?? BatonSelectionPolicy.minTier,
    );
  }
  throw _invalid;
}

String? _optionalId(Map<String, Object?> args, String key) {
  final id = _optional<String>(args, key);
  if (id == '') throw _invalid;
  return id;
}

T? _optional<T extends Object>(Map<String, Object?> args, String key) {
  if (!args.containsKey(key)) return null;
  final value = args[key];
  if (value is! T) throw _invalid;
  return value;
}
