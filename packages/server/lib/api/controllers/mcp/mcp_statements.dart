import 'package:tentura_root/consts.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/domain/use_case/feedback_prompt_case.dart';
import 'package:tentura_server/domain/use_case/statement_authoring_case.dart';
import 'package:tentura_server/domain/use_case/statement_review_case.dart';
import 'package:tentura_server/domain/util/agent_operation_digest.dart';

import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

typedef _Json = Map<String, Object?>;
typedef _Cases = ({
  StatementAuthoringCase authoring,
  StatementReviewCase reviews,
});

const _id = {'type': 'string', 'minLength': 1, 'maxLength': 64};
const _string = {'type': 'string'};
const _instant = {'type': 'string', 'format': 'date-time'};
const _wording = {
  'type': 'string',
  'minLength': 1,
  'maxLength': kDescriptionMaxLength,
};
const _receiptSchema = {
  'statementId': _string,
  'revisionId': _string,
  'subjectId': _string,
  'receipt': {
    'enum': ['submitted'],
  },
  'submittedAt': _instant,
  'expiresAt': _instant,
};

const _maxSubmissionKeyLength = 64;
final _idPattern = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

/// What a person sends about others, or does with a statement that concerns
/// them. Deciding on a statement and publishing a self-description are consent
/// and stay in the app, so there is no tool or argument for either.
enum StatementWrite {
  submit(
    'tentura_statement_submit',
    'Send a statement about another person to them',
    fields: {'subject_id': _id, 'text': _wording},
    optional: {'request_id': _id},
    output: _receiptSchema,
  ),
  edit(
    'tentura_statement_edit',
    'Replace the text and Request link of my statement about another person',
    fields: {'statement_id': _id, 'base_revision_id': _id, 'text': _wording},
    optional: {'request_id': _id},
    output: _receiptSchema,
  ),
  withdraw(
    'tentura_statement_withdraw',
    'Withdraw my statement about another person',
    fields: {'statement_id': _id},
    output: {'statementId': _string},
    destructive: true,
  ),
  remove(
    'tentura_statement_remove',
    'Take a statement about me off my profile',
    fields: {'revision_id': _id},
    output: {'revisionId': _string},
    destructive: true,
  ),
  report(
    'tentura_statement_report',
    'Report a statement or a return note to the moderators',
    fields: {
      'revision_id': _id,
      'kind': {
        'enum': ['statement', 'response'],
      },
    },
    output: {'revisionId': _string},
  );

  const StatementWrite(
    this.tool,
    this.title, {
    required this.fields,
    required this.output,
    this.optional = const {},
    this.destructive = false,
  });

  final String tool;
  final String title;
  final Map<String, Object?> fields;
  final Map<String, Object?> optional;
  final Map<String, Object?> output;
  final bool destructive;

  /// Refuses malformed arguments before the operation is claimed or the
  /// person is asked to confirm it.
  void validate(Map<String, Object?> args) => _parse(args);

  Future<_Json> Function(_Cases cases, String user, String submissionKey)
  _parse(
    _Json args,
  ) {
    _checkFields(args, fields, optional);
    switch (this) {
      case submit:
        final subject = _idIn(args, 'subject_id');
        final text = _textIn(args);
        final request = _optionalIdIn(args, 'request_id');
        return (cases, user, submissionKey) async => _receipt(
          await cases.authoring.submit(
            authorId: user,
            subjectId: subject,
            text: text,
            submissionKey: submissionKey,
            requestId: request,
          ),
        );
      case edit:
        final statement = _idIn(args, 'statement_id');
        final base = _idIn(args, 'base_revision_id');
        final text = _textIn(args);
        final request = _optionalIdIn(args, 'request_id');
        return (cases, user, submissionKey) async => _receipt(
          await cases.authoring.edit(
            authorId: user,
            statementId: statement,
            baseRevisionId: base,
            text: text,
            submissionKey: submissionKey,
            requestId: request,
          ),
        );
      case withdraw:
        final statement = _idIn(args, 'statement_id');
        return (cases, user, _) async {
          if (!await cases.authoring.withdraw(
            authorId: user,
            statementId: statement,
          )) {
            throw const IdNotFoundException();
          }
          return {'statementId': statement};
        };
      case remove:
        final revision = _idIn(args, 'revision_id');
        return (cases, user, _) async {
          await cases.reviews.remove(subjectId: user, revisionId: revision);
          return {'revisionId': revision};
        };
      case report:
        final revision = _idIn(args, 'revision_id');
        final kind = args['kind'];
        if (kind != 'statement' && kind != 'response') {
          throw const FormatException('Invalid kind');
        }
        return (cases, user, _) async {
          final send = kind == 'statement'
              ? cases.reviews.reportStatement
              : cases.reviews.reportResponse;
          await send(reporterId: user, revisionId: revision);
          return {'revisionId': revision};
        };
    }
  }

  McpPrincipalTool _build(_Cases cases) => (
    title: title,
    requiredScopes: const ['people.write'],
    readOnlyHint: false,
    openWorldHint: true,
    destructiveHint: destructive,
    inputSchema: {
      'type': 'object',
      'properties': {
        'operation_id': _string,
        ...fields,
        ...optional,
        'confirm': const {'type': 'boolean'},
      },
      'required': ['operation_id', ...fields.keys],
      'additionalProperties': false,
    },
    outputSchema: {
      'type': 'object',
      'properties': output,
      'required': output.keys.toList(),
    },
    invoke: (agent, args) {
      final operation = args['operation'];
      if (operation is! AgentOperationKey) {
        throw StateError('Statement writes need their operation');
      }
      final change = _parse({...args}..remove('operation'));
      return _refusing(
        () => change(
          cases,
          agent.user.id,
          deriveAgentOperationKey(
            operation.grantId,
            operation.tool,
            operation.operationId,
            0,
            _maxSubmissionKeyLength,
          ),
        ),
      );
    },
  );
}

final statementWrites = {
  for (final write in StatementWrite.values) write.tool: write,
};

/// Statements, their review and the Give feedback card, read with the same
/// rules as in the app.
Map<String, McpPrincipalTool> mcpStatements({
  required StatementAuthoringCase authoring,
  required StatementReviewCase reviews,
  required FeedbackPromptCase feedback,
  required Uri publicOrigin,
}) {
  McpPrincipalTool read(
    String title, {
    required Future<_Json> Function(String user, _Json args) answer,
    required _Json output,
    _Json fields = const {},
    _Json optional = const {},
  }) => (
    title: title,
    requiredScopes: const ['tentura.read'],
    readOnlyHint: true,
    openWorldHint: false,
    destructiveHint: false,
    inputSchema: {
      'type': 'object',
      'properties': {...fields, ...optional},
      if (fields.isNotEmpty) 'required': fields.keys.toList(),
      'additionalProperties': false,
    },
    outputSchema: {
      'type': 'object',
      'properties': output,
      'required': output.keys.toList(),
    },
    invoke: (agent, args) {
      _checkFields(args, fields, optional);
      return _refusing(() => answer(agent.user.id, args));
    },
  );

  return {
    'tentura_statements_own': read(
      'My statements and their submission receipts',
      output: _list('statements'),
      answer: (user, _) async => {
        'statements': [
          for (final statement in await authoring.listOwn(authorId: user))
            {
              ..._ids(statement.statementId, statement.revisionId),
              'subjectId': statement.subjectId,
              'text': _by(user, statement.text),
              'status': statement.status.name,
              'earlierPublishedRevisionId':
                  ?statement.earlierPublishedRevisionId,
              'submittedAt': _instantOf(statement.submittedAt),
              'expiresAt': ?_maybeInstant(statement.expiresAt),
              'request': ?_request(
                statement.request?.beaconId,
                statement.request?.title,
              ),
            },
        ],
      },
    ),
    'tentura_statement_shared_requests': read(
      'Requests that my statement about a person may link to',
      fields: const {'subject_id': _id},
      output: _list('requests'),
      answer: (user, args) async => {
        'requests': [
          for (final request in await authoring.listSharedRequests(
            authorId: user,
            subjectId: _idIn(args, 'subject_id'),
          ))
            _request(request.beaconId, request.title),
        ],
      },
    ),
    'tentura_statement_reviews': read(
      'Statements about me, with the link to answer each in Tentura',
      optional: const {'revision_id': _id},
      output: _list('reviews'),
      answer: (user, args) async {
        final revision = _optionalIdIn(args, 'revision_id');
        return {
          'reviews': [
            for (final review
                in revision == null
                    ? await reviews.listReviews(subjectId: user)
                    : [
                        await reviews.readReview(
                          subjectId: user,
                          revisionId: revision,
                        ),
                      ])
              {
                ...visibleStatementJson(review),
                'decision': ?review.decision,
                // Where the notification about this review leads as well.
                'link': publicOrigin
                    .resolve(
                      '/#/home/inbox?statementReview=${review.revisionId}',
                    )
                    .toString(),
              },
          ],
        };
      },
    ),
    'tentura_statement_response': read(
      'The private return note on my statement',
      fields: const {'revision_id': _id},
      output: const {
        'revisionId': _string,
        'subjectId': _string,
        'text': {'type': 'object'},
        'decision': _string,
        'note': {'type': 'object'},
      },
      answer: (user, args) async {
        final response = await reviews.openResponse(
          viewerId: user,
          responseId: _idIn(args, 'revision_id'),
        );
        return {
          'revisionId': response.revisionId,
          'subjectId': response.subjectId,
          'text': _by(response.authorId, response.text),
          'decision': response.outcome.name,
          'note': _by(response.subjectId, response.note),
        };
      },
    ),
    'tentura_person_statements': read(
      'Statements on the profile of a person',
      fields: const {'person_id': _id},
      output: _list('statements'),
      answer: (user, args) async {
        final visible = await reviews.listProfile(
          viewerId: user,
          subjectId: _idIn(args, 'person_id'),
        );
        // Match the profile's two sections without widening visibility or
        // changing newest-first order within either section.
        return {
          'statements': [
            for (final own in [true, false])
              for (final statement in visible)
                if ((statement.authorId == user) == own)
                  visibleStatementJson(statement),
          ],
        };
      },
    ),
    'tentura_feedback_prompt': read(
      'People I may give feedback to after a Request, from my card',
      fields: const {'card_id': _id},
      output: _list('collaborators'),
      answer: (user, args) async {
        final card = await feedback.open(
          accountId: user,
          cardId: _idIn(args, 'card_id'),
        );
        return {'collaborators': card.presentationPayload['collaborators']};
      },
    ),
    for (final write in StatementWrite.values)
      write.tool: write._build((authoring: authoring, reviews: reviews)),
  };
}

_Json _list(String name) => {
  name: const {
    'type': 'array',
    'items': {'type': 'object'},
  },
};

/// A statement as every read tool shows it, with its Request only if the
/// reader found that the viewer may read it.
Map<String, Object?> visibleStatementJson(SearchPassage revision) => {
  ..._ids(revision.statementId, revision.revisionId),
  'authorId': revision.authorId,
  'subjectId': revision.subjectId,
  'text': _by(revision.authorId, revision.text),
  'request': ?_request(revision.requestId, revision.requestTitle),
};

_Json _ids(String statement, String revision) => {
  'statementId': statement,
  'revisionId': revision,
};

/// The read encoder wraps the text as untrusted words of [authorId].
_Json _by(String authorId, String text) => {
  'text': text,
  'authorId': authorId,
  'author': null,
};

_Json? _request(String? id, String? title) =>
    id == null || title == null ? null : {'id': id, 'title': title};

_Json _receipt(StatementReceipt receipt) => {
  ..._ids(receipt.statementId, receipt.revisionId),
  'subjectId': receipt.subjectId,
  'receipt': receipt.status.name,
  'submittedAt': _instantOf(receipt.submittedAt),
  'expiresAt': ?_maybeInstant(receipt.expiresAt),
};

String _instantOf(DateTime at) => at.toUtc().toIso8601String();
String? _maybeInstant(DateTime? at) => at == null ? null : _instantOf(at);

/// A hidden, foreign or unknown ID is refused alike, and so is a person or
/// Request that a statement cannot name.
Future<_Json> _refusing(Future<_Json> Function() action) async {
  try {
    return await action();
  } on RateLimitedException catch (error) {
    throw McpPrivateWriteRefusal({
      'code': 'rate_limited',
      'retry_after_seconds': ?error.retryAfterSeconds,
    });
  } on StatementRevisionStaleException {
    throw const McpPrivateWriteRefusal({'code': 'conflict'});
  } on IdNotFoundException {
    throw const McpPrivateWriteRefusal({'code': 'not_found'});
  } on IdWrongException {
    throw const McpPrivateWriteRefusal({'code': 'not_found'});
  }
}

void _checkFields(_Json args, _Json fields, _Json optional) {
  if (!fields.keys.every(args.containsKey) ||
      !args.keys.every(
        (name) => fields.containsKey(name) || optional.containsKey(name),
      )) {
    throw const FormatException('Unexpected or missing arguments');
  }
}

String _idIn(_Json args, String name) => switch (args[name]) {
  final String id when _idPattern.hasMatch(id) => id,
  _ => throw FormatException('Invalid $name'),
};

String? _optionalIdIn(_Json args, String name) =>
    args.containsKey(name) ? _idIn(args, name) : null;

String _textIn(_Json args) => switch (args['text']) {
  final String text when StatementAuthoringCase.isValidText(text) => text,
  _ => throw const FormatException('Invalid text'),
};
