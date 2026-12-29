import 'package:tentura_server/domain/use_case/invite_seed_attestation_case.dart';

import '../gql_nodel_base.dart';
import '../input/_input_types.dart';

final class MutationInviteSeedPrompt extends GqlNodeBase {
  MutationInviteSeedPrompt({
    InviteSeedAttestationCase? inviteSeedAttestationCase,
  }) : _inviteSeedAttestationCase =
           inviteSeedAttestationCase ?? GetIt.I<InviteSeedAttestationCase>();

  final InviteSeedAttestationCase _inviteSeedAttestationCase;

  static final _subjectId = InputFieldString(fieldName: 'subjectId');

  List<GraphQLObjectField<dynamic, dynamic>> get all => [
    inviteSeedPromptAnswer,
    inviteSeedPromptSkip,
  ];

  GraphQLObjectField<dynamic, dynamic> get inviteSeedPromptAnswer =>
      GraphQLObjectField(
        'inviteSeedPromptAnswer',
        graphQLBoolean.nonNullable(),
        arguments: [_subjectId.field],
        resolve: (_, args) async {
          final jwt = getCredentials(args);
          await _inviteSeedAttestationCase.answer(
            actorId: jwt.sub,
            subjectId: _subjectId.fromArgsNonNullable(args),
            slugs: null,
          );
          return true;
        },
      );

  GraphQLObjectField<dynamic, dynamic> get inviteSeedPromptSkip =>
      GraphQLObjectField(
        'inviteSeedPromptSkip',
        graphQLBoolean.nonNullable(),
        arguments: [_subjectId.field],
        resolve: (_, args) async {
          final jwt = getCredentials(args);
          await _inviteSeedAttestationCase.skip(
            actorId: jwt.sub,
            subjectId: _subjectId.fromArgsNonNullable(args),
          );
          return true;
        },
      );
}
