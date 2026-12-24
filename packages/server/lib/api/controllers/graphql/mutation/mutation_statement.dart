import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/domain/use_case/statement_authoring_case.dart';
import 'package:tentura_server/domain/use_case/statement_review_case.dart';

import '../gql_nodel_base.dart';
import '../input/_input_types.dart';

/// Authoring, review and reporting of statements. The acting person is always
/// the JWT subject, and no result tells an author what became of the text.
final class MutationStatement extends GqlNodeBase {
  MutationStatement({
    StatementAuthoringCase? authoringCase,
    StatementReviewCase? reviewCase,
  }) : _authoringCase = authoringCase ?? GetIt.I<StatementAuthoringCase>(),
       _reviewCase = reviewCase ?? GetIt.I<StatementReviewCase>();

  final StatementAuthoringCase _authoringCase;
  final StatementReviewCase _reviewCase;

  static final _statementId = InputFieldString(fieldName: 'statementId');
  static final _baseRevisionId = InputFieldString(fieldName: 'baseRevisionId');
  static final _revisionId = InputFieldString(fieldName: 'revisionId');
  static final _subjectId = InputFieldString(fieldName: 'subjectId');
  static final _submissionKey = InputFieldString(fieldName: 'submissionKey');
  static final _text = InputFieldString(fieldName: 'text');
  static final _requestId = InputFieldString(fieldName: 'requestId');
  static final _decision = InputFieldString(fieldName: 'decision');
  static final _note = InputFieldString(fieldName: 'note');

  static final _receipt = GraphQLObjectType('StatementReceipt', null)
    ..fields.addAll([
      field('statementId', graphQLString.nonNullable()),
      field('revisionId', graphQLString.nonNullable()),
      field('subjectId', graphQLString.nonNullable()),
      field('receipt', graphQLString.nonNullable()),
      field('submittedAt', graphQLString.nonNullable()),
      field('expiresAt', graphQLString),
    ]);

  List<GraphQLObjectField<dynamic, dynamic>> get all => [
    submit,
    publish,
    edit,
    withdraw,
    decide,
    remove,
    report,
    responseReport,
  ];

  GraphQLObjectField<dynamic, dynamic> get submit => GraphQLObjectField(
    'statementSubmit',
    _receipt.nonNullable(),
    arguments: [
      _subjectId.field,
      _submissionKey.field,
      _text.field,
      _requestId.fieldNullable,
    ],
    resolve: (_, args) async => _receiptOf(
      await _authoringCase.submit(
        authorId: getCredentials(args).sub,
        subjectId: _subjectId.fromArgsNonNullable(args),
        text: _text.fromArgsNonNullable(args),
        submissionKey: _submissionKey.fromArgsNonNullable(args),
        requestId: _requestId.fromArgs(args),
      ),
    ),
  );

  /// Creates a self-description, or replaces the one named together with the
  /// revision that the new text is based on.
  GraphQLObjectField<dynamic, dynamic> get publish => GraphQLObjectField(
    'statementPublish',
    _receipt.nonNullable(),
    arguments: [
      _submissionKey.field,
      _text.field,
      _requestId.fieldNullable,
      _statementId.fieldNullable,
      _baseRevisionId.fieldNullable,
    ],
    resolve: (_, args) async {
      final authorId = getCredentials(args).sub;
      return _receiptOf(
        await _authoringCase.publish(
          authorId: authorId,
          subjectId: authorId,
          text: _text.fromArgsNonNullable(args),
          submissionKey: _submissionKey.fromArgsNonNullable(args),
          requestId: _requestId.fromArgs(args),
          statementId: _statementId.fromArgs(args),
          baseRevisionId: _baseRevisionId.fromArgs(args),
        ),
      );
    },
  );

  /// Replaces the text and the Request link: no `requestId` means no link.
  GraphQLObjectField<dynamic, dynamic> get edit => GraphQLObjectField(
    'statementEdit',
    _receipt.nonNullable(),
    arguments: [
      _statementId.field,
      _baseRevisionId.field,
      _submissionKey.field,
      _text.field,
      _requestId.fieldNullable,
    ],
    resolve: (_, args) async => _receiptOf(
      await _authoringCase.edit(
        authorId: getCredentials(args).sub,
        statementId: _statementId.fromArgsNonNullable(args),
        baseRevisionId: _baseRevisionId.fromArgsNonNullable(args),
        text: _text.fromArgsNonNullable(args),
        submissionKey: _submissionKey.fromArgsNonNullable(args),
        requestId: _requestId.fromArgs(args),
      ),
    ),
  );

  GraphQLObjectField<dynamic, dynamic> get withdraw => GraphQLObjectField(
    'statementWithdraw',
    graphQLBoolean.nonNullable(),
    arguments: [_statementId.field],
    resolve: (_, args) async {
      await _authoringCase.withdraw(
        authorId: getCredentials(args).sub,
        statementId: _statementId.fromArgsNonNullable(args),
      );
      return true;
    },
  );

  GraphQLObjectField<dynamic, dynamic> get decide => GraphQLObjectField(
    'statementDecide',
    graphQLBoolean.nonNullable(),
    arguments: [_revisionId.field, _decision.field, _note.fieldNullable],
    resolve: (_, args) async {
      final subjectId = getCredentials(args).sub;
      await _reviewCase.decide(
        subjectId: subjectId,
        revisionId: _revisionId.fromArgsNonNullable(args),
        outcome:
            StatementOutcome.values.asNameMap()[_decision.fromArgsNonNullable(
              args,
            )] ??
            (throw const IdWrongException(description: 'Unknown decision')),
        note: _note.fromArgs(args),
      );
      return true;
    },
  );

  GraphQLObjectField<dynamic, dynamic> get remove => _onRevision(
    'statementRemove',
    (actorId, revisionId) =>
        _reviewCase.remove(subjectId: actorId, revisionId: revisionId),
  );

  GraphQLObjectField<dynamic, dynamic> get report => _onRevision(
    'statementReport',
    (actorId, revisionId) => _reviewCase.reportStatement(
      reporterId: actorId,
      revisionId: revisionId,
    ),
  );

  /// Reports the return note that the subject attached to a decision.
  GraphQLObjectField<dynamic, dynamic> get responseReport => _onRevision(
    'statementResponseReport',
    (actorId, revisionId) => _reviewCase.reportResponse(
      reporterId: actorId,
      revisionId: revisionId,
    ),
  );

  GraphQLObjectField<dynamic, dynamic> _onRevision(
    String name,
    Future<void> Function(String actorId, String revisionId) action,
  ) => GraphQLObjectField(
    name,
    graphQLBoolean.nonNullable(),
    arguments: [_revisionId.field],
    resolve: (_, args) async {
      await action(
        getCredentials(args).sub,
        _revisionId.fromArgsNonNullable(args),
      );
      return true;
    },
  );

  static Map<String, Object?> _receiptOf(StatementReceipt receipt) => {
    'statementId': receipt.statementId,
    'revisionId': receipt.revisionId,
    'subjectId': receipt.subjectId,
    'receipt': receipt.status.name,
    'submittedAt': receipt.submittedAt.toIso8601String(),
    'expiresAt': receipt.expiresAt?.toIso8601String(),
  };
}
