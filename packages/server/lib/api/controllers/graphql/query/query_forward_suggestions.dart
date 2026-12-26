import 'package:tentura_server/domain/use_case/forward_suggestions_case.dart';

import '../custom_types.dart';
import '../gql_nodel_base.dart';
import '../input/_input_types.dart';
import 'query_field_search.dart';

final class QueryForwardSuggestions extends GqlNodeBase {
  QueryForwardSuggestions({ForwardSuggestionsCase? useCase})
    : _case = useCase ?? GetIt.I<ForwardSuggestionsCase>();

  final ForwardSuggestionsCase _case;
  static final _beaconId = InputFieldString(fieldName: 'beaconId');
  static final _query = InputFieldString(fieldName: 'query');

  List<GraphQLObjectField<dynamic, dynamic>> get all => [
    GraphQLObjectField(
      'forwardSuggestions',
      gqlTypeForwardSuggestions.nonNullable(),
      arguments: [
        _beaconId.field,
        _query.fieldNullable,
        InputFieldContext.field,
      ],
      resolve: (_, args) async {
        final (:query, :found) = await _case.suggest(
          viewerId: getCredentials(args).sub,
          beaconId: _beaconId.fromArgsNonNullable(args),
          typedQuery: _query.fromArgs(args),
          context: InputFieldContext.fromArgs(args) ?? '',
        );
        return {
          'query': query,
          'people': found.people.map(fieldSearchPersonToGql).toList(),
          'availability': found.availability.name,
        };
      },
    ),
  ];
}
