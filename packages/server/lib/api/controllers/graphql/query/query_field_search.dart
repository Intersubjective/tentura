import 'package:tentura_server/domain/port/field_search_repository_port.dart';
import 'package:tentura_server/domain/use_case/field_search_case.dart';

import '../custom_types.dart';
import '../gql_nodel_base.dart';
import '../input/_input_types.dart';

final class QueryFieldSearch extends GqlNodeBase {
  QueryFieldSearch({FieldSearchCase? useCase})
    : _case = useCase ?? GetIt.I<FieldSearchCase>();

  final FieldSearchCase _case;
  static final _query = InputFieldString(fieldName: 'query');
  static final _cursor = InputFieldString(fieldName: 'cursor');

  List<GraphQLObjectField<dynamic, dynamic>> get all => [
    GraphQLObjectField(
      'fieldSearch',
      gqlTypeFieldSearchResult.nonNullable(),
      arguments: [
        _query.field,
        InputFieldContext.fieldNonNullable,
        _cursor.fieldNullable,
      ],
      resolve: (_, args) async {
        final (
          :matches,
          :availability,
          :emptyReason,
          :nextCursor,
        ) = await _case.search(
          viewerId: getCredentials(args).sub,
          query: _query.fromArgsNonNullable(args),
          context: InputFieldContext.fromArgsNonNullable(args),
          cursor: _cursor.fromArgs(args),
        );
        return {
          'people': matches.people.map(fieldSearchPersonToGql).toList(),
          'requests': [
            for (final (:item, :reason) in matches.requests)
              {
                'id': item.id,
                'authorId': item.authorId,
                'title': item.title,
                'status': item.status,
                'hidden': item.hidden,
                'lastActivityAt': item.lastActivityAt.toIso8601String(),
                'reason': reason.name,
              },
          ],
          'posts': [
            for (final (:item, :reason) in matches.posts)
              {
                'id': item.id,
                'authorId': item.authorId,
                'rootExcerpt': item.rootExcerpt,
                'status': item.status,
                'hidden': item.hidden,
                'lastActivityAt': item.lastActivityAt.toIso8601String(),
                'reason': reason.name,
                'expiresAt': item.expiresAt?.toIso8601String(),
              },
          ],
          'availability': availability.name,
          'emptyReason': emptyReason?.name,
          'nextCursor': nextCursor,
        };
      },
    ),
  ];
}

Map<String, dynamic> fieldSearchPersonToGql(FieldSearchPersonMatch match) {
  final (item: person, :reason, :quote) = match;
  return {
    'id': person.id,
    'displayName': person.displayName,
    'handle': person.handle,
    'reason': reason.name,
    'quote': quote == null
        ? null
        : {
            'source': quote.statement.source.name,
            'statementId': quote.statement.statementId,
            'revisionId': quote.statement.revisionId,
            'authorId': quote.statement.authorId,
            'text': quote.statement.text,
            'highlights': [
              for (final span in quote.highlights)
                {'start': span.start, 'end': span.end, 'kind': span.kind},
            ],
          },
  };
}
