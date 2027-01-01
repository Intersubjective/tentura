import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/domain/use_case/statement_authoring_case.dart';
import 'package:tentura_server/domain/use_case/statement_review_case.dart';

import '../gql_nodel_base.dart';
import '../input/_input_types.dart';

/// What the signed-in author, subject or profile viewer may read. A linked
/// Request has both an ID and a title, or neither.
final class QueryStatement extends GqlNodeBase {
  QueryStatement({
    StatementAuthoringCase? authoringCase,
    StatementReviewCase? reviewCase,
  }) : _authoringCase = authoringCase ?? GetIt.I<StatementAuthoringCase>(),
       _reviewCase = reviewCase ?? GetIt.I<StatementReviewCase>();

  final StatementAuthoringCase _authoringCase;
  final StatementReviewCase _reviewCase;

  static final _subjectId = InputFieldString(fieldName: 'subjectId');
  static final _revisionId = InputFieldString(fieldName: 'revisionId');
  static final _responseId = InputFieldString(fieldName: 'responseId');

  static final _ownStatement = GraphQLObjectType('OwnStatement', null)
    ..fields.addAll([
      field('statementId', graphQLString.nonNullable()),
      field('revisionId', graphQLString.nonNullable()),
      field('subjectId', graphQLString.nonNullable()),
      field('text', graphQLString.nonNullable()),
      field('status', graphQLString.nonNullable()),
      field('decision', graphQLString),
      field('earlierPublishedRevisionId', graphQLString),
      field('submittedAt', graphQLString.nonNullable()),
      field('expiresAt', graphQLString),
      field('requestId', graphQLString),
      field('requestTitle', graphQLString),
    ]);

  static final _sharedRequest = GraphQLObjectType('StatementRequest', null)
    ..fields.addAll([
      field('id', graphQLString.nonNullable()),
      field('title', graphQLString.nonNullable()),
    ]);

  static final _profileStatement = GraphQLObjectType('ProfileStatement', null)
    ..fields.addAll(_visibleFields);

  static final _statementReview = GraphQLObjectType('StatementReview', null)
    ..fields.addAll([
      ..._visibleFields,
      // Null while the revision awaits a decision.
      field('decision', graphQLString),
    ]);

  static final _statementResponse = GraphQLObjectType('StatementResponse', null)
    ..fields.addAll([
      field('revisionId', graphQLString.nonNullable()),
      field('subjectId', graphQLString.nonNullable()),
      field('text', graphQLString.nonNullable()),
      field('decision', graphQLString.nonNullable()),
      field('note', graphQLString.nonNullable()),
    ]);

  static List<GraphQLObjectField<dynamic, dynamic>> get _visibleFields => [
    field('statementId', graphQLString.nonNullable()),
    field('revisionId', graphQLString.nonNullable()),
    field('authorId', graphQLString.nonNullable()),
    field('subjectId', graphQLString.nonNullable()),
    field('text', graphQLString.nonNullable()),
    field('requestId', graphQLString),
    field('requestTitle', graphQLString),
  ];

  List<GraphQLObjectField<dynamic, dynamic>> get all => [
    ownList,
    sharedRequests,
    reviewList,
    reviewDetail,
    responseDetail,
    profileList,
    profileDetail,
  ];

  GraphQLObjectField<dynamic, dynamic> get ownList => GraphQLObjectField(
    'statementOwnList',
    GraphQLListType(_ownStatement.nonNullable()).nonNullable(),
    resolve: (_, args) async => [
      for (final statement in await _authoringCase.listOwn(
        authorId: getCredentials(args).sub,
      ))
        {
          'statementId': statement.statementId,
          'revisionId': statement.revisionId,
          'subjectId': statement.subjectId,
          'text': statement.text,
          'status': statement.status.name,
          'decision': statement.decision?.name,
          'earlierPublishedRevisionId': statement.earlierPublishedRevisionId,
          'submittedAt': statement.submittedAt.toIso8601String(),
          'expiresAt': statement.expiresAt?.toIso8601String(),
          'requestId': statement.request?.beaconId,
          'requestTitle': statement.request?.title,
        },
    ],
  );

  GraphQLObjectField<dynamic, dynamic> get sharedRequests => GraphQLObjectField(
    'statementSharedRequests',
    GraphQLListType(_sharedRequest.nonNullable()).nonNullable(),
    arguments: [_subjectId.field],
    resolve: (_, args) async => [
      for (final request in await _authoringCase.listSharedRequests(
        authorId: getCredentials(args).sub,
        subjectId: _subjectId.fromArgsNonNullable(args),
      ))
        {'id': request.beaconId, 'title': request.title},
    ],
  );

  GraphQLObjectField<dynamic, dynamic> get reviewList => GraphQLObjectField(
    'statementReviewList',
    GraphQLListType(_statementReview.nonNullable()).nonNullable(),
    resolve: (_, args) async => [
      for (final revision in await _reviewCase.listReviews(
        subjectId: getCredentials(args).sub,
      ))
        _review(revision),
    ],
  );

  GraphQLObjectField<dynamic, dynamic> get reviewDetail => GraphQLObjectField(
    'statementReviewDetail',
    _statementReview.nonNullable(),
    arguments: [_revisionId.field],
    resolve: (_, args) async => _review(
      await _reviewCase.readReview(
        subjectId: getCredentials(args).sub,
        revisionId: _revisionId.fromArgsNonNullable(args),
      ),
    ),
  );

  /// The return note on a statement by the signed-in author, with the wording
  /// that was reviewed. Takes the ID of its Activity item or of the revision.
  GraphQLObjectField<dynamic, dynamic> get responseDetail => GraphQLObjectField(
    'statementResponseDetail',
    _statementResponse.nonNullable(),
    arguments: [_responseId.field],
    resolve: (_, args) async {
      final response = await _reviewCase.openResponse(
        viewerId: getCredentials(args).sub,
        responseId: _responseId.fromArgsNonNullable(args),
      );
      return {
        'revisionId': response.revisionId,
        'subjectId': response.subjectId,
        'text': response.text,
        'decision': response.outcome.name,
        'note': response.note,
      };
    },
  );

  GraphQLObjectField<dynamic, dynamic> get profileList => GraphQLObjectField(
    'statementProfileList',
    GraphQLListType(_profileStatement.nonNullable()).nonNullable(),
    arguments: [_subjectId.field],
    resolve: (_, args) async => [
      for (final revision in await _reviewCase.listProfile(
        viewerId: getCredentials(args).sub,
        subjectId: _subjectId.fromArgsNonNullable(args),
      ))
        _visible(revision),
    ],
  );

  GraphQLObjectField<dynamic, dynamic> get profileDetail => GraphQLObjectField(
    'statementProfileDetail',
    _profileStatement.nonNullable(),
    arguments: [_revisionId.field],
    resolve: (_, args) async => _visible(
      await _reviewCase.readProfile(
        viewerId: getCredentials(args).sub,
        revisionId: _revisionId.fromArgsNonNullable(args),
      ),
    ),
  );

  static Map<String, Object?> _visible(VisibleStatementRevision revision) => {
    'statementId': revision.statementId,
    'revisionId': revision.revisionId,
    'authorId': revision.authorId,
    'subjectId': revision.subjectId,
    'text': revision.text,
    'requestId': revision.requestId,
    'requestTitle': revision.requestTitle,
  };

  static Map<String, Object?> _review(VisibleStatementRevision revision) => {
    ..._visible(revision),
    'decision': revision.decision,
  };
}
