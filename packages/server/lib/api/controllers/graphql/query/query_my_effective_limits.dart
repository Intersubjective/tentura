import 'package:tentura_server/domain/port/effective_limits_service.dart';

import '../gql_nodel_base.dart';

final class QueryMyEffectiveLimits extends GqlNodeBase {
  const QueryMyEffectiveLimits();

  static final _limitsType = GraphQLObjectType('EffectiveLimits', null)
    ..fields.addAll([
      field('activePhantomCap', graphQLInt.nonNullable()),
      field('contactCheckDaily', graphQLInt.nonNullable()),
    ]);

  GraphQLObjectField<dynamic, dynamic> get fieldForViewer => GraphQLObjectField(
    'myEffectiveLimits',
    _limitsType.nonNullable(),
    resolve: (_, args) async {
      final viewer = getCredentials(args).sub;
      final limits = await GetIt.I<EffectiveLimitsService>().forOwner(viewer);
      return {
        'activePhantomCap': limits.activePhantomCap,
        'contactCheckDaily': limits.contactCheckDaily,
      };
    },
  );
}
