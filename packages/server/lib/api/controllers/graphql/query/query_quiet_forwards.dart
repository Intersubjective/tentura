import 'package:tentura_server/domain/use_case/quiet_forwards_case.dart';

import '../custom_types.dart';
import '../gql_nodel_base.dart';
import '../mappers/gql_v2_dto_maps.dart';

/// The caller's own quiet forwards; nobody can ask about somebody else's.
final class QueryQuietForwards extends GqlNodeBase {
  QueryQuietForwards({QuietForwardsCase? useCase})
    : _case = useCase ?? GetIt.I<QuietForwardsCase>();

  final QuietForwardsCase _case;

  List<GraphQLObjectField<dynamic, dynamic>> get all => [quietForwards];

  GraphQLObjectField<dynamic, dynamic> get quietForwards => GraphQLObjectField(
    'silencedForwards',
    gqlTypeQuietForwards.nonNullable(),
    resolve: (_, args) => _case
        .state(userId: getCredentials(args).sub)
        .then(quietForwardsToGqlMap),
  );
}
