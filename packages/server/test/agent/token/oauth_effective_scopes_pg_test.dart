@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import 'oauth_token_pg_fixture.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_EFFECTIVE_SCOPES_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_effective_scopes',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthAuthorizeFixture fixture;
  setUpAll(() async {
    fixture = await startTokenFixture(target);
  });

  test(
    'an existing access token follows grant narrowing within its issued scopes',
    () async {
      final code = await fixture.approveCode();
      final issued = await fixture.seedFamilyForCode(code);
      final active = await fixture.lookupAccess(issued.access);
      expect(active?.grant.consent.scopes, unorderedEquals(tokenScopes));
      expect(active?.family.scopes, unorderedEquals(tokenScopes));
      expectEffectiveScopes(active, tokenScopes);

      for (final scopes in [
        ['tentura.read'],
        ['tentura.read', 'profile.write'],
      ]) {
        final changed = await fixture.query(
          'UPDATE public.agent_grant AS g SET scopes = @scopes '
          'FROM public.agent_auth_code AS c '
          'WHERE c.grant_id = g.id AND c.code_hash = @hash',
          {
            'hash': tokenHash(code),
            'scopes': TypedValue(Type.textArray, scopes),
          },
        );
        expect(changed.affectedRows, 1);
        expectEffectiveScopes(await fixture.lookupAccess(issued.access), [
          'tentura.read',
        ]);
      }

      final stored = await fixture.query(
        'SELECT scopes FROM public.agent_token_family',
      );
      expect(stored.single.single, unorderedEquals(tokenScopes));
    },
  );
}

void expectEffectiveScopes(Object? lookup, List<String> expected) {
  expect(lookup, isNotNull, reason: 'The access token is still active');
  final Object? scopes;
  try {
    scopes = (lookup as dynamic).effectiveScopes as Object?;
    // Report the missing field on the current result as a test assertion.
    // ignore: avoid_catching_errors
  } on NoSuchMethodError {
    fail('The token lookup must expose effective scopes for an active token.');
  }
  expect(scopes, unorderedEquals(expected));
}
