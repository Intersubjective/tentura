@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/custom_types.dart';

/// The SDL spelling of an introspected type reference, e.g. `[String!]!`.
String _sdl(Map<dynamic, dynamic> type) => switch (type['kind']) {
  'NON_NULL' => '${_sdl(type['ofType'] as Map)}!',
  'LIST' => '[${_sdl(type['ofType'] as Map)}]',
  _ => type['name'] as String,
};

void main() {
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

  for (final (name, type) in [
    ('pendingHelpOfferUserIds', '[String!]!'),
    ('viewerMuted', 'Boolean!'),
  ]) {
    group('Field Requests publish $name to GraphQL clients', () {
      test('the server schema declares it as $type', () async {
        final result =
            await graphQL.parseAndExecute('''
query {
  __type(name: "ConstellationRequest") {
    fields {
      name
      type { kind name ofType { kind name ofType { kind name ofType { kind name } } } }
    }
  }
}
''')
                as Map<String, dynamic>;
        final fields = ((result['__type'] as Map)['fields'] as List)
            .cast<Map<String, dynamic>>();
        final declared = {
          for (final field in fields) field['name']: _sdl(field['type'] as Map),
        };
        expect(declared, containsPair(name, type));
      });

      test('the client codegen schema declares it as $type', () {
        final schema = File(
          '../client/lib/data/gql/schema.graphql',
        ).readAsStringSync();
        final definition = RegExp(
          r'type v2_ConstellationRequest\s*\{([^}]+)\}',
        ).firstMatch(schema);
        expect(definition, isNotNull);
        expect(
          definition!.group(1),
          matches(
            RegExp(
              '^\\s*$name\\s*:\\s*${RegExp.escape(type)}\\s*\$',
              multiLine: true,
            ),
          ),
        );
      });
    });
  }
}
