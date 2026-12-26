@Tags(['repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/query/_queries_all.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';

import '../../../support/client_schema.dart';
import '../../../support/offline_pg_notifications.dart';
import '../../../support/smoke_env.dart';
import '../../../support/test_di.dart';

// That no existing operation lost anything is checked against the recorded
// baselines in statement_client_schema_test.dart.
void main() {
  const operation = 'forwardSuggestions';
  final sdl = readClientSchema();
  late Map<String, GraphQLObjectField<dynamic, dynamic>> queries;

  setUpAll(() async {
    registerOfflinePgNotifications();
    await configureTestDependencies(smokeTestEnv());
    queries = {for (final field in queriesAll) field.name: field};
  });
  tearDownAll(() async {
    await getIt.reset();
    getIt.skipDoubleRegistration = false;
  });

  test('V2 suggests recipients for a Request with an optional typed query, '
      'and returns people described as in Field search', () {
    expect(queries.keys, contains(operation));
    final served = servedField(queries[operation]!);
    expect(served.args, {
      'beaconId': 'String!',
      'query': 'String',
      'context': 'String',
    });
    final types = reachableTypes([queries[operation]!]);
    final result = types[served.type.replaceAll('!', '')]!;
    expect(result['query']?.type, 'String!');
    expect(result['availability']?.type, 'String!');
    expect(result.keys, isNot(anyOf(contains('requests'), contains('posts'))));

    String bare(String type) => type.replaceAll(RegExp(r'[\[\]!]'), '');
    final search = reachableTypes([queries['fieldSearch']!]);
    final searchResult =
        search[bare(servedField(queries['fieldSearch']!).type)]!;
    expect(result.keys, contains('people'));
    expect(
      types[bare(result['people']!.type)]!.keys,
      unorderedEquals(search[bare(searchResult['people']!.type)]!.keys),
    );
  });

  test('the committed client schema declares recipient suggestions and every '
      'type they return exactly as V2 serves them', () {
    expect(queries.keys, contains(operation));
    final committed = committedFields(sdl, 'query_root');
    expect(committed.keys, contains(operation));
    expect(
      schemaText(committed[operation]!),
      schemaText(servedField(queries[operation]!)),
    );
    for (final MapEntry(key: type, value: fields) in reachableTypes([
      queries[operation]!,
    ]).entries) {
      expect(
        committedFields(sdl, type).map((k, v) => MapEntry(k, schemaText(v))),
        fields.map((k, v) => MapEntry(k, schemaText(v))),
        reason: type,
      );
    }
  });
}
