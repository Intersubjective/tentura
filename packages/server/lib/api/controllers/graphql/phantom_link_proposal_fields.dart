import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';

import 'gql_nodel_base.dart';
import 'input/_input_types.dart';

final class PhantomLinkProposalFields extends GqlNodeBase {
  const PhantomLinkProposalFields();

  PhantomMergeCase get _case => GetIt.I<PhantomMergeCase>();

  static final _proposalType = GraphQLObjectType('PhantomLinkProposal', null)
    ..fields.add(field('id', graphQLString.nonNullable()));

  static final _reviewOwnerType = GraphQLObjectType('JoinerReviewOwner', null)
    ..fields.addAll([
      field('id', graphQLString.nonNullable()),
      field('title', graphQLString.nonNullable()),
    ]);

  static final _reviewProposalType =
      GraphQLObjectType('JoinerReviewProposal', null)
        ..fields.addAll([
          field('id', graphQLString.nonNullable()),
          field('ownerTitle', graphQLString.nonNullable()),
        ]);

  static final _reviewType = GraphQLObjectType('JoinerReview', null)
    ..fields.addAll([
      field('count', graphQLInt.nonNullable()),
      field(
        'owners',
        GraphQLListType(_reviewOwnerType.nonNullable()).nonNullable(),
      ),
      field(
        'pendingProposals',
        GraphQLListType(_reviewProposalType.nonNullable()).nonNullable(),
      ),
    ]);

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

  GraphQLObjectField<dynamic, dynamic> get joinerReview => GraphQLObjectField(
    'joinerReview',
    _reviewType.nonNullable(),
    resolve: (_, args) async {
      final review = await _case.joinerReview(getCredentials(args).sub);
      return {
        'count': review.owners.length,
        'owners': [
          for (final owner in review.owners)
            {'id': owner.id, 'title': owner.title},
        ],
        'pendingProposals': [
          for (final proposal in review.pendingProposals)
            {'id': proposal.id, 'ownerTitle': proposal.ownerTitle},
        ],
      };
    },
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

  GraphQLObjectField<dynamic, dynamic> get removeMe => GraphQLObjectField(
    'phantomLinkProposalRemoveMe',
    graphQLBoolean.nonNullable(),
    resolve: (_, args) => _case.removeFromMaps(getCredentials(args).sub),
  );
}
