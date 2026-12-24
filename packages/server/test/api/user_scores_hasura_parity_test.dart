@Tags(['pg', 'mr', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';
import '../support/hasura_pg_jwt_keys.dart';
import '../support/isolated_hasura_session.dart';
import '../support/user_scores_fixture.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_USER_SCORES_HASURA_TEST_DB',
    defaultNamePrefix: 'tentura_test_user_scores_hasura',
  );
  final skip =
      await pgSkipReason(target) ??
      await IsolatedHasuraSession.skipReasonWithoutDocker();
  if (skip != null) {
    test('Isolated Hasura unavailable', () {}, skip: skip);
    return;
  }

  late UserScoresFixture fixture;
  late IsolatedHasuraSession hasura;
  late String jwt;
  setUpAll(() async {
    fixture = await UserScoresFixture.setUp(target);
    final keys = loadJwtKeysForHasuraPgTests();
    hasura = await IsolatedHasuraSession.start(
      databaseEnv: target.databaseEnv,
      jwtPublicPem: keys.publicKey,
    );
    addTearDown(hasura.stop);
    await hasura.applyRepoMetadata();
    await hasura.assertMetadataConsistent();
    jwt = JWT(<String, dynamic>{}, subject: largeViewer).sign(
      EdDSAPrivateKey.fromPEM(keys.privateKey),
      algorithm: JWTAlgorithm.EdDSA,
      expiresIn: const Duration(minutes: 5),
    );
  });

  for (final (read, operation, field, document, budget) in [
    (ScoreRead.friends, 'FriendsFetch', 'vote_user', 'friends', 1),
    (ScoreRead.rating, 'RatingFetch', 'rating', 'rating', ratingCallBudget),
  ]) {
    test(
      '$operation returns per-user lists with numeric src_score and '
      'dst_score; replaying its SQL takes at most $budget MeritRank '
      '${budget == 1 ? 'call' : 'calls'}',
      () async {
        final request = {
          'operationName': operation,
          'query': _clientDocument(document),
          'variables': {if (read == ScoreRead.rating) 'context': ''},
        };
        final response = await http.post(
          Uri.parse('${hasura.baseUrl}/v1/graphql'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $jwt',
            'X-Hasura-Role': 'user',
          },
          body: jsonEncode(request),
        );
        expect(response.statusCode, 200, reason: response.body);
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        expect(body['errors'], isNull, reason: response.body);
        final data = body['data'] as Map<String, dynamic>;
        final expected = fixture.before(read, largeViewer);
        // Validate the actual JWT-authenticated response independently of
        // the SQL replay. Reject missing fields and numeric strings on the wire.
        final httpScores = readUserScores(data[field]);
        expect(httpScores, expected);

        // The counter is backend-local, so sampling our connection around
        // HTTP would always report zero. Replay Hasura's actual user-role SQL
        // between samples on a single read-only connection instead.
        final explain = await http.post(
          Uri.parse('${hasura.baseUrl}/v1/graphql/explain'),
          headers: {
            'Content-Type': 'application/json',
            'X-Hasura-Admin-Secret': hasura.adminSecret,
          },
          body: jsonEncode({
            'query': request,
            'user': {
              'x-hasura-role': 'user',
              'x-hasura-user-id': largeViewer,
            },
          }),
        );
        expect(explain.statusCode, 200, reason: explain.body);
        final plan =
            (jsonDecode(explain.body) as List).single as Map<String, dynamic>;
        expect(plan['field'], field);
        final replay = await fixture.measure(plan['sql'] as String);
        expect(replay.scores, expected);
        expect(replay.attempts, lessThanOrEqualTo(budget));
      },
    );
  }
}

String _clientDocument(String feature) => [
  for (final path in [
    'features/$feature/data/gql/${feature}_fetch.graphql',
    'data/gql/user_model.graphql',
    'data/gql/image_model.graphql',
  ])
    File('../client/lib/$path').readAsStringSync(),
].join('\n');
