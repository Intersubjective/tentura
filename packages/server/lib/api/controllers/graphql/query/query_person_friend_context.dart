import 'package:tentura_server/domain/port/friend_context_repository_port.dart';

import '../custom_types.dart';
import '../gql_nodel_base.dart';

final class QueryPersonFriendContext extends GqlNodeBase {
  QueryPersonFriendContext({FriendContextRepositoryPort? contexts})
    : _contexts = contexts ?? GetIt.I<FriendContextRepositoryPort>();

  final FriendContextRepositoryPort _contexts;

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
          final rows = await _contexts.fetchFriendContextsBatch(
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
