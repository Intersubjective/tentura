import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

typedef Json = Map<String, Object?>;

const contractDir = 'docs/plans/statement-search';
final repo = Directory.current.parent.parent;

File artifact(String path) {
  expect(path, isNot(startsWith('/')), reason: path);
  expect(path.split('/'), isNot(contains('..')), reason: path);
  expect(path, isNot(contains('searchexp')), reason: path);
  final file = File('${repo.path}/$path');
  expect(
    file.existsSync(),
    isTrue,
    reason: 'Missing repository artifact: $path',
  );
  expect(
    file.resolveSymbolicLinksSync(),
    startsWith('${repo.path}/'),
  );
  return file;
}

Json contract(String name) =>
    jsonDecode(
          artifact('$contractDir/$name.json').readAsStringSync(),
        )
        as Json;

List<Json> rows(Json document, String key) =>
    (document[key]! as List<Object?>).cast<Json>();

// The manifest cites the actual test descriptions. The PG suite registers
// these names and accounts for successful replays at suite teardown.
const replaySuite =
    'packages/server/test/statement_search/a01_contract_pg_test.dart';
const discoveryReplay =
    'tools/list matches the recorded schemas and accounts for every advertised tool';
const fieldReplay =
    'the frozen FieldSearch selection returns only visible people and Requests with the recorded shape';
const signInReplay =
    'the original seed sign-in document still issues credentials for its registered device';
const profileReplay =
    'the frozen startup profile and contexts resolve through Hasura as the signed-in user';
const socketReplay =
    'the frozen WebSocket sign-in admits clients at and above the floor and announces it before closing an old client';
const statementReplay =
    'the recorded statement submission runs as the signed-in author and returns only its receipt';
const liveReplays = {
  'tools/list': discoveryReplay,
  'FieldSearch': fieldReplay,
  'SignIn': signInReplay,
  'UserFetchById': profileReplay,
  'ContextFetch': profileReplay,
  'WebSocketSignIn': socketReplay,
  'statementSubmit': statementReplay,
};

// Validate the exact archived bytes before using them on any transport, even
// when the PG suite runs alone. Planned entries have an absence check only.
Json operationFixture(Json entry) {
  final path = '$contractDir/${entry['file']}';
  final bytes = artifact(path).readAsBytesSync();
  expect(entry['sha256'], sha256.convert(bytes).toString(), reason: path);
  final document = jsonDecode(utf8.decode(bytes)) as Json;
  expect(document['version'], allOf(isA<int>(), greaterThan(0)), reason: path);
  expect(entry['version'], document['version'], reason: path);
  expect(entry['name'], document['name'], reason: path);
  expect(entry['replayTest'], replaySuite, reason: path);
  final replay = document['status'] == 'planned'
      ? discoveryReplay
      : liveReplays[document['name']];
  expect(replay, isNotNull, reason: path);
  expect(entry['replayName'], replay, reason: path);
  return document;
}

// Empty once every recorded operation is live.
Set<String> plannedOperationNames() => rows(contract('operations'), 'fixtures')
    .map(operationFixture)
    .where((operation) => operation['status'] == 'planned')
    .map((operation) => operation['name']! as String)
    .toSet();

Json liveOperation(String name) {
  final entry = rows(contract('operations'), 'fixtures').singleWhere(
    (row) => row['name'] == name,
    orElse: () => fail('No recorded replay for $name'),
  );
  final document = operationFixture(entry);
  expect(document['name'], name);
  expect(document['status'], 'current');
  return document;
}

const clientDocuments = {
  'SignIn': 'auth/data/gql/sign_in.graphql',
  'FieldSearch': 'constellation/data/gql/field_search.graphql',
  'UserFetchById': 'profile/data/gql/user_fetch_by_id.graphql',
  'ContextFetch': 'context/data/gql/context_fetch.graphql',
};

String clientDocument(String name) {
  const client = 'packages/client/lib';
  String expand(String path) =>
      artifact(path).readAsStringSync().replaceAllMapped(
        RegExp("^# import '([^']+)'", multiLine: true),
        (match) {
          final fragment = match[1]!;
          return expand(
            fragment.startsWith('/')
                ? '$client$fragment'
                : '${path.substring(0, path.lastIndexOf('/'))}/$fragment',
          );
        },
      );
  return expand('$client/features/${clientDocuments[name]}');
}
