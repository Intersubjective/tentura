part of '_input_types.dart';

abstract class InputFieldForwardRecipientReasons {
  static final field = GraphQLFieldInput(
    _fieldKey,
    GraphQLListType(type),
    defaultsToNull: true,
  );

  static final type = GraphQLInputObjectType(
    'ForwardRecipientReasonInput',
    inputFields: [
      GraphQLInputObjectField('recipientId', graphQLString.nonNullable()),
      GraphQLInputObjectField(
        'slugs',
        GraphQLListType(graphQLString.nonNullable()),
      ),
    ],
  );

  static const _fieldKey = 'recipientReasons';
}
