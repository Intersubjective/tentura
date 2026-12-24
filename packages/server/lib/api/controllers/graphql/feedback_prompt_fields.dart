import 'package:tentura_server/domain/use_case/feedback_prompt_case.dart';

import 'gql_nodel_base.dart';
import 'input/_input_types.dart';

/// The picker of a "Give feedback" card and what its owner does with the card.
/// The owner is always the JWT subject.
final class FeedbackPromptFields extends GqlNodeBase {
  const FeedbackPromptFields();

  FeedbackPromptCase get _case => GetIt.I<FeedbackPromptCase>();

  static final _cardId = InputFieldString(fieldName: 'cardId');
  static final _actionKey = InputFieldString(fieldName: 'actionKey');
  static final _actionId = InputFieldString(fieldName: 'actionId');

  static final _collaborator =
      GraphQLObjectType('FeedbackPromptCollaborator', null)
        ..fields.addAll([
          field('userId', graphQLString.nonNullable()),
          field('displayName', graphQLString.nonNullable()),
          field('imageId', graphQLString),
          field('submitted', graphQLBoolean.nonNullable()),
        ]);

  static final _detail = GraphQLObjectType('FeedbackPromptDetail', null)
    ..fields.add(
      field(
        'collaborators',
        GraphQLListType(_collaborator.nonNullable()).nonNullable(),
      ),
    );

  GraphQLObjectField<dynamic, dynamic> get detail => GraphQLObjectField(
    'feedbackPromptDetail',
    _detail.nonNullable(),
    arguments: [_cardId.field],
    resolve: (_, args) async {
      final card = await _case.open(
        accountId: getCredentials(args).sub,
        cardId: _cardId.fromArgsNonNullable(args),
      );
      return {'collaborators': card.presentationPayload['collaborators']};
    },
  );

  GraphQLObjectField<dynamic, dynamic> get later => GraphQLObjectField(
    'feedbackPromptLater',
    graphQLString.nonNullable(),
    arguments: [_cardId.field, _actionKey.field],
    resolve: (_, args) => _case.later(
      accountId: getCredentials(args).sub,
      cardId: _cardId.fromArgsNonNullable(args),
      actionKey: _actionKey.fromArgsNonNullable(args),
    ),
  );

  GraphQLObjectField<dynamic, dynamic> get dismiss => GraphQLObjectField(
    'feedbackPromptDismiss',
    graphQLString.nonNullable(),
    arguments: [_cardId.field, _actionKey.field],
    resolve: (_, args) => _case.dismiss(
      accountId: getCredentials(args).sub,
      cardId: _cardId.fromArgsNonNullable(args),
      actionKey: _actionKey.fromArgsNonNullable(args),
    ),
  );

  GraphQLObjectField<dynamic, dynamic> get undo => GraphQLObjectField(
    'feedbackPromptUndo',
    graphQLBoolean.nonNullable(),
    arguments: [_cardId.field, _actionId.field],
    resolve: (_, args) => _case.undo(
      accountId: getCredentials(args).sub,
      cardId: _cardId.fromArgsNonNullable(args),
      actionId: _actionId.fromArgsNonNullable(args),
    ),
  );
}
