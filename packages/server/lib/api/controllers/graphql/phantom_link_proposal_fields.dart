import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';

import 'gql_nodel_base.dart';
import 'input/_input_types.dart';

final class PhantomLinkProposalFields extends GqlNodeBase {
  const PhantomLinkProposalFields();

  PhantomMergeCase get _case => GetIt.I<PhantomMergeCase>();

  static final _proposalType = GraphQLObjectType('PhantomLinkProposal', null)
    ..fields.add(field('id', graphQLString.nonNullable()));

  static final _id = InputFieldString(fieldName: 'id');
  static final _confirm = InputFieldBool(fieldName: 'confirm');

  GraphQLObjectField<dynamic, dynamic> get read => GraphQLObjectField(
    'phantomLinkProposals',
    GraphQLListType(_proposalType.nonNullable()).nonNullable(),
    resolve: (_, args) async => [
      for (final id in await _case.pendingLinkProposalIds(
        getCredentials(args).sub,
      ))
        {'id': id},
    ],
  );

  GraphQLObjectField<dynamic, dynamic> get answer => GraphQLObjectField(
    'phantomLinkProposalAnswer',
    graphQLBoolean.nonNullable(),
    arguments: [_id.field, _confirm.field],
    resolve: (_, args) => _case.answerLinkProposal(
      id: _id.fromArgsNonNullable(args),
      userId: getCredentials(args).sub,
      confirm: _confirm.fromArgsNonNullable(args),
    ),
  );
}
