import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/custom_types.dart';

void main() {
  test(
    'V2 introspection exposes a non-null Boolean phantom removal flag',
    () async {
      final graphQL = GraphQL(
        GraphQLSchema(
          queryType: GraphQLObjectType('Query', null)
            ..fields.add(
              GraphQLObjectField(
                'field',
                gqlTypeConstellationField,
                resolve: (_, args) => null,
              ),
            ),
        ),
        customTypes: customTypes,
      );
      final result =
          await graphQL.parseAndExecute('''
query {
  __type(name: "ConstellationPhantom") {
    fields { name type { name kind ofType { name kind } } }
  }
}
''')
              as Map<String, dynamic>;
      expect(result['errors'], isNull);
      final definition = result['__type'] as Map<String, dynamic>;
      final fields = (definition['fields'] as List)
          .cast<Map<String, dynamic>>();
      final flag = fields.singleWhere(
        (field) => field['name'] == 'removalRequested',
      );
      expect(flag['type'], {
        'name': null,
        'kind': 'NON_NULL',
        'ofType': {'name': 'Boolean', 'kind': 'SCALAR'},
      });
    },
  );
}
