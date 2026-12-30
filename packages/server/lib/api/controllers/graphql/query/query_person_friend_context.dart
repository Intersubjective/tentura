import 'package:tentura_server/domain/use_case/capability_case.dart';

import '../custom_types.dart';
import '../gql_nodel_base.dart';

final class QueryPersonFriendContext extends GqlNodeBase {
  QueryPersonFriendContext({CapabilityCase? capabilityCase})
    : _capabilityCase = capabilityCase ?? GetIt.I<CapabilityCase>();

  final CapabilityCase _capabilityCase;

  static final _subjectUserIds = GraphQLFieldInput(
    'subjectUserIds',
    GraphQLListType(graphQLString.nonNullable()),
  );
  GraphQLObjectField<dynamic, dynamic> get personFriendContextBatch =>
      GraphQLObjectField(
        'personFriendContextBatch',
        GraphQLListType(gqlTypePersonFriendContext.nonNullable()),
        arguments: [_subjectUserIds],
        resolve: (_, args) async {
          final jwt = getCredentials(args);
          final friendIds = (args['subjectUserIds'] as List<dynamic>)
              .cast<String>();
          final rows = await _capabilityCase.fetchFriendContextsBatch(
            viewerId: jwt.sub,
            friendIds: friendIds,
          );
          return rows
              .map(
                (r) => {
                  'subjectId': r.friendId,
                  'activeForwardsToCount': r.activeForwardsToCount,
                  'coInvolvedBeaconsCount': r.coInvolvedBeaconsCount,
                },
              )
              .toList();
        },
      );
}
