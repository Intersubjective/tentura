import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/entity/constellation_activity.dart';
import 'package:tentura_server/domain/use_case/constellation_activity_case.dart';

import '../custom_types.dart';
import '../gql_nodel_base.dart';
import '../input/_input_types.dart';
import '../mappers/constellation_gql_maps.dart';

/// Root query field [constellationActivity]: who was active where on the JWT
/// viewer's Field, live or replayed. There is no free time window.
final class QueryConstellationActivity extends GqlNodeBase {
  QueryConstellationActivity({ConstellationActivityCase? case_})
    : _case = case_ ?? GetIt.I<ConstellationActivityCase>();

  final ConstellationActivityCase _case;

  static final _beaconIds = InputFieldStringList(fieldName: 'beaconIds');

  static final _replay = InputFieldBool(fieldName: 'replay');

  List<GraphQLObjectField<dynamic, dynamic>> get all => [
    constellationActivity,
  ];

  GraphQLObjectField<dynamic, dynamic> get constellationActivity =>
      GraphQLObjectField(
        'constellationActivity',
        gqlTypeConstellationActivity.nonNullable(),
        arguments: [_beaconIds.fieldNonNullable, _replay.field],
        resolve: (_, args) async {
          final viewerId = getCredentials(args).sub;
          final ids = {
            for (final id in _beaconIds.fromArgsNonNullable(args))
              if (id.trim().isNotEmpty) id,
          };
          if (ids.length > kConstellationActivityByIdsCap) {
            throw ArgumentError.value(
              ids.length,
              'beaconIds',
              'at most $kConstellationActivityByIdsCap',
            );
          }
          final activity = await _case.activityOn(
            viewerId: viewerId,
            beaconIds: ids,
            window: _replay.fromArgsNonNullable(args)
                ? ConstellationActivityWindow.replay
                : ConstellationActivityWindow.live,
          );
          return constellationActivityToGqlMap(
            asOf: activity.asOf,
            events: activity.events,
          );
        },
      );
}
