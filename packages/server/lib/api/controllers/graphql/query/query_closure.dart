import 'package:tentura_server/domain/use_case/closure_case.dart';

import '../../closure_projection.dart';
import '../closure_gql_errors.dart';
import '../custom_types.dart';
import '../gql_nodel_base.dart';

final class QueryClosure extends GqlNodeBase {
  QueryClosure({ClosureCase? closureCase})
    : _closureCase = closureCase ?? GetIt.I<ClosureCase>();

  final ClosureCase _closureCase;

  final _beaconId = GraphQLFieldInput(
    'beaconId',
    graphQLString.nonNullable(),
  );

  List<GraphQLObjectField<dynamic, dynamic>> get all => [
    closureState,
    closureResultForViewer,
  ];

  GraphQLObjectField<dynamic, dynamic> get closureState => GraphQLObjectField(
    'closureState',
    gqlTypeClosureState.nonNullable(),
    arguments: [_beaconId],
    resolve: (_, args) => mapClosureErrors(
      () => _closureCase
          .state(
            viewerId: getCredentials(args).sub,
            beaconId: args[_beaconId.name]! as String,
          )
          .then(closureStateFields),
    ),
  );

  GraphQLObjectField<dynamic, dynamic> get closureResultForViewer =>
      GraphQLObjectField(
        'closureResultForViewer',
        gqlTypeClosureResult,
        arguments: [_beaconId],
        resolve: (_, args) => mapClosureErrors(
          () => _closureCase
              .resultForViewer(
                viewerId: getCredentials(args).sub,
                beaconId: args[_beaconId.name]! as String,
              )
              .then(closureResultFields),
        ),
      );
}
