@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import 'oauth_token_pg_fixture.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_REVOKE_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_revoke',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthAuthorizeFixture fixture;
  late IssuedTokens issued;
  setUpAll(() async {
    fixture = await startTokenFixture(target);
  });
  setUp(() async {
    await fixture.reset();
    final code = await fixture.approveCode();
    issued = await fixture.seedFamilyForCode(code);
  });

  group('OAuth token revocation', () {
    test('revoking an access token makes it unusable immediately', () async {
      expect(await fixture.lookupAccess(issued.access), isNotNull);

      final response = await fixture.revoke(issued.access);

      expect(response.statusCode, 200, reason: await response.readAsString());
      expect(await fixture.lookupAccess(issued.access), isNull);
    });

    test(
      'revoking a refresh token also invalidates its sibling access token',
      () async {
        expect(await fixture.lookupAccess(issued.access), isNotNull);

        final response = await fixture.revoke(issued.refresh);

        expect(response.statusCode, 200, reason: await response.readAsString());
        expect(await fixture.lookupAccess(issued.access), isNull);
      },
    );

    for (final malformed in [false, true]) {
      test(
        'answers 200 for a ${malformed ? 'malformed' : 'well-formed unknown'} token without changing credentials',
        () async {
          const snapshot = '''
SELECT
  (SELECT jsonb_agg(to_jsonb(g) ORDER BY g.id) FROM public.agent_grant g),
  (SELECT jsonb_agg(to_jsonb(f) ORDER BY f.id) FROM public.agent_token_family f),
  (SELECT jsonb_agg(to_jsonb(t) ORDER BY t.token_hash) FROM public.agent_token t)
''';
          final before = (await fixture.query(snapshot)).single;
          final token = malformed ? '!not-a-token!' : newTokenFixtureValue();
          expect(token, isNot(issued.access));
          expect(token, isNot(issued.refresh));

          final response = await fixture.revoke(token);

          expect(
            response.statusCode,
            200,
            reason: await response.readAsString(),
          );
          expect((await fixture.query(snapshot)).single, before);
          expect(await fixture.lookupAccess(issued.access), isNotNull);
        },
      );
    }
  });
}
