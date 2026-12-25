import 'package:tentura_root/consts.dart' show kTitleMaxLength, kTitleMinLength;

import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/port/dev_puppet_repository_port.dart';
import 'package:tentura_server/domain/port/dev_request_deadline_port.dart';
import 'package:tentura_server/domain/use_case/closure_expiry_fixture_case.dart';
import 'package:tentura_server/domain/use_case/dev_account_case.dart';
import 'package:tentura_server/domain/use_case/dev_request_deadline_case.dart';

import 'mcp_registry.dart';
import 'mcp_tool_call.dart' show McpOperatorToolRefusal;

const mcpDeveloperInstructions = '''
Use dev_user_create to create puppets. Reuse the same run_id and key to find the
same puppet on retry, or use dev_users_list to list puppets in a run.
Pass the puppet's user ID as act_as when a tool needs an acting user.
Use dev_login_link to open the app in the browser as that puppet.

For UI tests: prepare data through dev tools; perform and check the behaviour under test through the UI.
''';

const _identifierPattern = r'^[a-z0-9._%+-]+$';
final _identifier = RegExp(_identifierPattern);
const _identifierSchema = {'type': 'string', 'pattern': _identifierPattern};
const _puppetSchema = {
  'type': 'object',
  'properties': {
    'user_id': {'type': 'string'},
    'run_id': _identifierSchema,
    'key': _identifierSchema,
  },
  'required': ['user_id', 'run_id', 'key'],
};

const _userIdInputSchema = {
  'type': 'object',
  'properties': {
    'user_id': {'type': 'string', 'minLength': 1},
  },
  'required': ['user_id'],
  'additionalProperties': false,
};

const _lapse = 'lapse';
const _earlyClose = 'early_close';
const _beforeDue = 'before_due';
const _afterDue = 'after_due';
const _deadlineNoticeSchema = {
  'type': 'array',
  'items': {
    'type': 'object',
    'properties': {
      'account_id': {'type': 'string'},
      'kind': {'type': 'string'},
      'source_event_key': {
        'type': ['string', 'null'],
      },
    },
    'required': ['account_id', 'kind', 'source_event_key'],
  },
};

Map<String, McpTool> mcpDevUserTools(
  DevAccountCase accounts, {
  required Map<String, McpTool> evidenceTools,
  required Future<Uri> Function(String) issueLoginUrl,
  required Future<void> Function(String) eraseUser,
  required Future<void> Function(String actorId, String postId) expirePost,
  required Future<void> Function(
    String actorId,
    String requestId,
    ClosureFixtureMode mode,
  )
  adjustClosure,
  required Future<DevDeadlineEvidence> Function(
    String,
    String,
    DevDeadlinePhase,
  )
  advanceDeadline,
  required Future<void> Function(
    String actorId,
    String requestId,
    String userId,
  )
  blockParticipant,
}) => {
  ...evidenceTools,
  'dev_user_create': (
    title: 'Create a dev puppet account',
    requiredScopes: const [],
    readOnlyHint: false,
    openWorldHint: false,
    destructiveHint: false,
    inputSchema: const {
      'type': 'object',
      'properties': {
        'run_id': _identifierSchema,
        'key': _identifierSchema,
        'display_name': {'type': 'string', 'minLength': 1, 'maxLength': 128},
        'invited_by': {'type': 'string', 'minLength': 1},
      },
      'required': ['run_id', 'key', 'display_name'],
      'additionalProperties': false,
    },
    outputSchema: _puppetSchema,
    invoke: (arguments) async {
      if (arguments.keys.any(
        (key) => !const {
          'run_id',
          'key',
          'display_name',
          'invited_by',
        }.contains(key),
      )) {
        throw const FormatException('Unknown dev account argument');
      }
      final runId = _parseIdentifier(arguments['run_id']);
      final key = _parseIdentifier(arguments['key']);
      final displayName = arguments['display_name'];
      if (displayName is! String ||
          displayName.trim().isEmpty ||
          displayName.runes.length > 128 ||
          displayName.contains('\u0000')) {
        throw const FormatException('Invalid display name');
      }
      final invitedBy = switch (arguments['invited_by']) {
        null when !arguments.containsKey('invited_by') => null,
        final String id when id.isNotEmpty && !id.contains('\u0000') => id,
        _ => throw const FormatException('Invalid inviter ID'),
      };
      final trimmed = displayName.trim();
      final nameLength = trimmed.runes.length;
      if (nameLength < kTitleMinLength || nameLength > kTitleMaxLength) {
        throw McpOperatorToolRefusal(
          'invalid_display_name',
          'Display name must be $kTitleMinLength–$kTitleMaxLength characters long',
        );
      }
      try {
        return _encode(
          await accounts.create(
            runId: runId,
            key: key,
            displayName: trimmed,
            invitedBy: invitedBy,
          ),
        );
      } on IdWrongException catch (error) {
        throw McpOperatorToolRefusal(
          'invalid_display_name',
          error.description ?? 'Invalid display name',
        );
      }
    },
  ),
  'dev_users_list': (
    title: 'List dev puppet accounts',
    requiredScopes: const [],
    readOnlyHint: true,
    openWorldHint: false,
    destructiveHint: false,
    inputSchema: const {
      'type': 'object',
      'properties': {'run_id': _identifierSchema},
      'additionalProperties': false,
    },
    outputSchema: const {
      'type': 'object',
      'properties': {
        'users': {'type': 'array', 'items': _puppetSchema},
      },
      'required': ['users'],
    },
    invoke: (arguments) async {
      if (arguments.keys.any((key) => key != 'run_id')) {
        throw const FormatException('Unknown list argument');
      }
      final runId = arguments.isEmpty
          ? null
          : _parseIdentifier(arguments['run_id']);
      final puppets = await accounts.list(runId: runId);
      return {'users': puppets.map(_encode).toList()};
    },
  ),
  'dev_login_link': (
    title: 'Create a one-time browser login link for a dev puppet',
    requiredScopes: const [],
    readOnlyHint: false,
    openWorldHint: false,
    destructiveHint: false,
    inputSchema: _userIdInputSchema,
    outputSchema: const {
      'type': 'object',
      'properties': {
        'url': {'type': 'string', 'format': 'uri'},
      },
      'required': ['url'],
    },
    invoke: (arguments) async {
      final userId = _parseUserId(arguments);
      return {'url': (await issueLoginUrl(userId)).toString()};
    },
  ),
  'dev_user_erase': (
    title: 'Erase a dev puppet account',
    requiredScopes: const [],
    readOnlyHint: false,
    openWorldHint: false,
    destructiveHint: true,
    inputSchema: _userIdInputSchema,
    outputSchema: const {
      'type': 'object',
      'properties': {
        'user_id': {'type': 'string'},
      },
      'required': ['user_id'],
    },
    invoke: (arguments) async {
      final userId = _parseUserId(arguments);
      await eraseUser(userId);
      return {'user_id': userId};
    },
  ),
  'dev_closure_expire': (
    title: 'Age or expire a Request closure as its puppet author',
    requiredScopes: const [],
    readOnlyHint: false,
    openWorldHint: false,
    destructiveHint: false,
    inputSchema: const {
      'type': 'object',
      'properties': {
        'act_as': {'type': 'string', 'minLength': 1},
        'request_id': {'type': 'string', 'minLength': 1},
        'mode': {
          'type': 'string',
          'enum': [_lapse, _earlyClose],
        },
      },
      'required': ['act_as', 'request_id'],
      'additionalProperties': false,
    },
    outputSchema: const {
      'type': 'object',
      'properties': {
        'request_id': {'type': 'string'},
      },
      'required': ['request_id'],
    },
    invoke: (arguments) async {
      final actor = arguments['act_as'];
      final requestId = arguments['request_id'];
      final hasMode = arguments.containsKey('mode');
      if (arguments.length != (hasMode ? 3 : 2) ||
          actor is! String ||
          actor.trim().isEmpty ||
          actor.contains('\u0000') ||
          requestId is! String ||
          requestId.trim().isEmpty ||
          requestId.contains('\u0000')) {
        throw const FormatException('Invalid closure expiry arguments');
      }
      final mode = switch (hasMode ? arguments['mode'] : _lapse) {
        _lapse => ClosureFixtureMode.lapse,
        _earlyClose => ClosureFixtureMode.earlyClose,
        _ => throw const FormatException('Invalid closure expiry mode'),
      };
      try {
        await adjustClosure(actor, requestId, mode);
      } on ExceptionBase catch (error) {
        switch (error) {
          case ClosureException(closureCode: ClosureExceptionCode.notAuthor):
            throw const McpOperatorToolRefusal(
              'not_author',
              'Only the Request author can expire its closure window',
            );
          case ClosureException(closureCode: ClosureExceptionCode.wrongStatus):
            throw const McpOperatorToolRefusal(
              'closure_not_evaluating',
              'Request must have an evaluating closure',
            );
          case IdNotFoundException() || BeaconNotRequestException():
            throw const McpOperatorToolRefusal(
              'request_not_found',
              'Request not found',
            );
          default:
            rethrow;
        }
      }
      return {'request_id': requestId};
    },
  ),
  'dev_post_expire': (
    title: 'Expire one Post as its puppet author',
    requiredScopes: const [],
    readOnlyHint: false,
    openWorldHint: false,
    destructiveHint: true,
    inputSchema: const {
      'type': 'object',
      'properties': {
        'act_as': {'type': 'string', 'minLength': 1},
        'post_id': {'type': 'string', 'minLength': 1},
      },
      'required': ['act_as', 'post_id'],
      'additionalProperties': false,
    },
    outputSchema: const {
      'type': 'object',
      'properties': {
        'post_id': {'type': 'string'},
      },
      'required': ['post_id'],
    },
    invoke: (arguments) async {
      final actor = arguments['act_as'];
      final postId = arguments['post_id'];
      if (arguments.length != 2 ||
          actor is! String ||
          actor.trim().isEmpty ||
          actor.contains('\u0000') ||
          postId is! String ||
          postId.trim().isEmpty ||
          postId.contains('\u0000')) {
        throw const FormatException('Invalid Post expiry arguments');
      }
      try {
        await expirePost(actor, postId);
      } on ExceptionBase catch (error) {
        switch (error) {
          case PostCloseForbiddenException():
            throw const McpOperatorToolRefusal(
              'not_author',
              'Only the Post author can expire it',
            );
          case IdNotFoundException() || BeaconStructuralOnlyException():
            throw const McpOperatorToolRefusal(
              'post_not_found',
              'Post not found',
            );
          case PostNotOpenException():
            throw const McpOperatorToolRefusal(
              'post_not_open',
              'Post must be open',
            );
          default:
            rethrow;
        }
      }
      return {'post_id': postId};
    },
  ),
  'dev_participant_blocked': (
    title: 'Set one Request participant to the dormant Blocked state for QA',
    requiredScopes: const [],
    readOnlyHint: false,
    openWorldHint: false,
    destructiveHint: false,
    inputSchema: const {
      'type': 'object',
      'properties': {
        'act_as': {'type': 'string', 'minLength': 1},
        'request_id': {'type': 'string', 'minLength': 1},
        'user_id': {'type': 'string', 'minLength': 1},
      },
      'required': ['act_as', 'request_id', 'user_id'],
      'additionalProperties': false,
    },
    outputSchema: const {
      'type': 'object',
      'properties': {
        'request_id': {'type': 'string'},
        'user_id': {'type': 'string'},
      },
      'required': ['request_id', 'user_id'],
    },
    invoke: (arguments) async {
      if (arguments.length != 3) {
        throw const FormatException('Invalid participant fixture arguments');
      }
      final actor = _parseParticipantFixtureId(arguments['act_as']);
      final requestId = _parseParticipantFixtureId(arguments['request_id']);
      final userId = _parseParticipantFixtureId(arguments['user_id']);
      await blockParticipant(actor, requestId, userId);
      return {'request_id': requestId, 'user_id': userId};
    },
  ),
  'dev_request_deadline_advance': (
    title: 'Advance one Request deadline and observe its notifications',
    requiredScopes: const [],
    readOnlyHint: false,
    openWorldHint: false,
    destructiveHint: false,
    inputSchema: const {
      'type': 'object',
      'properties': {
        'act_as': {'type': 'string', 'minLength': 1},
        'request_id': {'type': 'string', 'minLength': 1},
        'phase': {
          'type': 'string',
          'enum': [_beforeDue, _afterDue],
        },
      },
      'required': ['act_as', 'request_id', 'phase'],
      'additionalProperties': false,
    },
    outputSchema: const {
      'type': 'object',
      'properties': {
        'request_id': {'type': 'string'},
        'notifications_before': _deadlineNoticeSchema,
        'notifications_after': _deadlineNoticeSchema,
      },
      'required': ['request_id', 'notifications_before', 'notifications_after'],
    },
    invoke: (arguments) async {
      final actor = arguments['act_as'];
      final requestId = arguments['request_id'];
      if (arguments.length != 3 ||
          actor is! String ||
          actor.trim().isEmpty ||
          actor.contains('\u0000') ||
          requestId is! String ||
          requestId.trim().isEmpty ||
          requestId.contains('\u0000')) {
        throw const FormatException('Invalid deadline arguments');
      }
      final phase = switch (arguments['phase']) {
        _beforeDue => DevDeadlinePhase.beforeDue,
        _afterDue => DevDeadlinePhase.afterDue,
        _ => throw const FormatException('Invalid deadline phase'),
      };
      try {
        final (:before, :after) = await advanceDeadline(
          actor,
          requestId,
          phase,
        );
        return {
          'request_id': requestId,
          'notifications_before': before.map(_encodeDeadlineNotice).toList(),
          'notifications_after': after.map(_encodeDeadlineNotice).toList(),
        };
      } on IdNotFoundException {
        throw const McpOperatorToolRefusal(
          'request_not_found',
          'Request not found',
        );
      } on ClosureException catch (error) {
        if (error.closureCode == ClosureExceptionCode.notAuthor) {
          throw const McpOperatorToolRefusal(
            'not_author',
            'Only the Request author can advance its deadline',
          );
        }
        if (error.closureCode == ClosureExceptionCode.wrongStatus) {
          throw const McpOperatorToolRefusal(
            'request_not_open',
            'Request must be open',
          );
        }
        rethrow;
      }
    },
  ),
};

Map<String, Object?> _encodeDeadlineNotice(DevDeadlineNotice notice) => {
  'account_id': notice.accountId,
  'kind': notice.kind,
  'source_event_key': notice.sourceEventKey,
};

String _parseParticipantFixtureId(Object? value) => switch (value) {
  final String id when id.trim().isNotEmpty && !id.contains('\u0000') => id,
  _ => throw const FormatException('Invalid participant fixture ID'),
};

String _parseUserId(Map<String, Object?> arguments) {
  final userId = arguments['user_id'];
  if (arguments.length != 1 ||
      userId is! String ||
      userId.trim().isEmpty ||
      userId.contains('\u0000')) {
    throw const FormatException('Invalid user id');
  }
  return userId;
}

String _parseIdentifier(Object? input) => switch (input) {
  final String id when _identifier.hasMatch(id) => id,
  _ => throw const FormatException('Invalid run ID or puppet key'),
};

Map<String, Object?> _encode(DevPuppetAccount puppet) => {
  'user_id': puppet.userId,
  'run_id': puppet.runId,
  'key': puppet.key,
};
