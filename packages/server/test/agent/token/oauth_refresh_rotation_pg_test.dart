@Tags(['pg', 'multi-connection'])
library;

import 'dart:convert';

import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../client/agent_client_pg_fixture.dart';
import 'oauth_token_pg_fixture.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_REFRESH_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_refresh',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthAuthorizeFixture fixture;
  late String code;
  late IssuedTokens parent;
  setUpAll(() async {
    fixture = await startTokenFixture(target, maxConnectionCount: 4);
  });
  setUp(() async {
    await fixture.reset();
    code = await fixture.approveCode();
    parent = await expectIssuedTokens(await fixture.redeem(code));
  });

  group('OAuth refresh token rotation', () {
    test(
      'issues a fresh pair and links the spent token to its successor',
      () async {
        final successor = await _rotate(fixture, parent);

        expect(successor.access, isNot(anyOf(parent.access, parent.refresh)));
        expect(successor.refresh, isNot(anyOf(parent.access, parent.refresh)));
        expect(successor.access, isNot(successor.refresh));
        final row = await _rotationRow(fixture, parent);
        expect(row['spent_at'], isA<DateTime>());
        expect(row['rotated_to'], tokenHash(successor.refresh));
        await _expectUsable(fixture, successor);
      },
    );

    test(
      'concurrent requests return the same pair and create one successor',
      () async {
        final responses = await Future.wait([
          _refresh(fixture, parent.refresh),
          _refresh(fixture, parent.refresh),
        ]);

        final first = await expectOAuthJson(responses.first, 200);
        expect(await expectOAuthJson(responses.last, 200), first);
        final successor = _tokensIn(first);
        expect(successor.refresh, isNot(parent.refresh));
        final hashes = await fixture.query(
          '''
SELECT token_hash FROM public.agent_token
WHERE kind = 'refresh' AND family_id = (
  SELECT family_id FROM public.agent_token WHERE token_hash = @parent
)
''',
          {'parent': tokenHash(parent.refresh)},
        );
        expect(
          hashes.map((row) => row.single),
          unorderedEquals([
            tokenHash(parent.refresh),
            tokenHash(successor.refresh),
          ]),
        );
        await fixture.expectTokenCounts(families: 1, tokens: 4);
      },
    );

    test(
      'returns a lost response after the server is restarted',
      () async {
        final first = await expectOAuthJson(
          await _refresh(fixture, parent.refresh),
          200,
        );
        _tokensIn(first);
        expect(first['scope'], tokenScopes.join(' '));

        fixture = await fixture.restartApi();
        final retry = await _refresh(
          fixture,
          parent.refresh,
          overrides: {'scope': tokenScopes.reversed.join(' ')},
        );

        expect(await expectOAuthJson(retry, 200), first);
      },
      timeout: const Timeout(Duration(seconds: 35)),
    );

    test('reuse after 31 seconds revokes the whole token family', () async {
      final unrelated = await fixture.seedFamilyForCode(code);
      final successor = await _rotate(fixture, parent);
      final row = await _rotationRow(fixture, parent);
      expect(
        (row['grace_until']! as DateTime).difference(
          row['spent_at']! as DateTime,
        ),
        const Duration(seconds: 30),
      );
      await _ageRotation(fixture, parent, const Duration(seconds: 31));

      await _expectReuseRevokes(fixture, parent, [successor], unrelated);
    });

    test(
      'reuse after spending the successor revokes the whole token family',
      () async {
        final unrelated = await fixture.seedFamilyForCode(code);
        final successor = await _rotate(fixture, parent);
        final latest = await _rotate(fixture, successor);
        final parentRow = await _rotationRow(fixture, parent);
        expect(
          (parentRow['spent_at']! as DateTime)
              .add(const Duration(seconds: 30))
              .isAfter(DateTime.timestamp()),
          isTrue,
          reason: 'Reuse must be tested before the original grace window ends',
        );

        await _expectReuseRevokes(fixture, parent, [
          successor,
          latest,
        ], unrelated);
      },
    );

    test(
      'refuses a retry for another registered resource and keeps the family active',
      () async {
        final successor = await _rotate(fixture, parent);

        await _expectRetryRefused(
          fixture,
          parent,
          successor,
          overrides: {'resource': fixture.limitedResource},
        );
      },
    );

    test(
      'refuses a retry from another registered client and keeps the family active',
      () async {
        final otherClient = await fixture.registerOtherClient();
        expect(otherClient, isNot(fixture.clientId));
        final successor = await _rotate(fixture, parent);

        await _expectRetryRefused(
          fixture,
          parent,
          successor,
          overrides: {'client_id': otherClient},
        );
      },
    );

    test(
      'refuses a retry with a different scope set and keeps the family active',
      () async {
        final successor = await _rotate(fixture, parent);

        await _expectRetryRefused(
          fixture,
          parent,
          successor,
          overrides: {'scope': 'tentura.read'},
        );
      },
    );

    test(
      'removes the parent grace response when the successor is spent',
      () async {
        final successor = await _rotate(fixture, parent);
        expect(
          (await _rotationRow(fixture, parent))['encrypted_grace_response'],
          isNotNull,
        );

        await _rotate(fixture, successor);

        expect(
          (await _rotationRow(fixture, parent))['encrypted_grace_response'],
          isNull,
        );
      },
    );

    test(
      'refuses the expired grace response and removes it from storage',
      () async {
        await _rotate(fixture, parent);
        expect(
          (await _rotationRow(fixture, parent))['encrypted_grace_response'],
          isNotNull,
        );
        final expired = await fixture.query(
          '''
UPDATE public.agent_token SET grace_until = clock_timestamp() - interval '1 second'
WHERE token_hash = @hash
''',
          {'hash': tokenHash(parent.refresh)},
        );
        expect(expired.affectedRows, 1);

        await expectOAuthError(
          await _refresh(fixture, parent.refresh),
          'invalid_grant',
        );

        expect(
          (await _rotationRow(fixture, parent))['encrypted_grace_response'],
          isNull,
        );
      },
    );

    test('keeps a 29-day-old spent hash for family reuse detection', () async {
      final unrelated = await fixture.seedFamilyForCode(code);
      final successor = await _rotate(fixture, parent);
      await _ageRotation(fixture, parent, const Duration(days: 29));
      expect(
        (await _rotationRow(fixture, parent))['rotated_to'],
        tokenHash(successor.refresh),
      );

      await _expectReuseRevokes(fixture, parent, [successor], unrelated);
    });

    test(
      'extends the refresh lifetime by 30 days and refuses an expired token',
      () async {
        // Give the parent little time left so copying its expiry cannot pass.
        final shortened = await fixture.query(
          '''
UPDATE public.agent_token SET expires_at = clock_timestamp() + interval '10 minutes'
WHERE token_hash = @hash
''',
          {'hash': tokenHash(parent.refresh)},
        );
        expect(shortened.affectedRows, 1);
        final before = DateTime.timestamp();

        final successor = await _rotate(fixture, parent);

        final after = DateTime.timestamp();
        final row = await _rotationRow(fixture, successor);
        final expiry = row['expires_at']! as DateTime;
        const lifetime = Duration(days: 30);
        const tolerance = Duration(minutes: 1);
        expect(
          expiry.microsecondsSinceEpoch,
          inInclusiveRange(
            before.add(lifetime - tolerance).microsecondsSinceEpoch,
            after.add(lifetime + tolerance).microsecondsSinceEpoch,
          ),
        );
        final expired = await fixture.query(
          '''
UPDATE public.agent_token SET expires_at = clock_timestamp() - interval '1 second'
WHERE token_hash = @hash
''',
          {'hash': tokenHash(successor.refresh)},
        );
        expect(expired.affectedRows, 1);
        await expectOAuthError(
          await _refresh(fixture, successor.refresh),
          'invalid_grant',
        );
      },
    );

    test('stores no plaintext credentials or grace response', () async {
      final first = await expectOAuthJson(
        await _refresh(fixture, parent.refresh),
        200,
      );
      final retry = await expectOAuthJson(
        await _refresh(fixture, parent.refresh),
        200,
      );
      expect(retry, first);
      final successor = _tokensIn(first);
      final cache = (await _rotationRow(
        fixture,
        parent,
      ))['encrypted_grace_response'];
      expect(
        cache,
        isA<List<int>>().having((bytes) => bytes, 'ciphertext', isNotEmpty),
      );
      final secrets = [
        code,
        parent.access,
        parent.refresh,
        successor.access,
        successor.refresh,
        jsonEncode(first),
      ];

      for (final table in const [
        'agent_token',
        'agent_token_family',
        'agent_auth_code',
        'agent_grant',
      ]) {
        final rows = await fixture.query('SELECT * FROM public.$table');
        expect(rows, isNotEmpty);
        for (final row in rows) {
          for (final entry in row.toColumnMap().entries) {
            final stored = switch (entry.value) {
              final String text => text,
              final List<int> bytes => latin1.decode(bytes),
              final List<Object?> list => jsonEncode(list),
              final Map<String, Object?> object => jsonEncode(object),
              _ => '',
            };
            expect(
              secrets.any(stored.contains),
              isFalse,
              reason:
                  '$table.${entry.key} must not contain a plaintext credential or response',
            );
          }
        }
      }
    });
  });
}

Future<Response> _refresh(
  OAuthAuthorizeFixture fixture,
  String token, {
  Map<String, String> overrides = const {},
}) async => fixture.api(
  Request(
    'POST',
    agentClientTestOrigin.resolve('/oauth/token'),
    headers: const {'content-type': 'application/x-www-form-urlencoded'},
    body: Uri(
      queryParameters: {
        'grant_type': 'refresh_token',
        'refresh_token': token,
        'client_id': fixture.clientId,
        'resource': fixture.resource,
        ...overrides,
      },
    ).query,
  ),
);

Future<IssuedTokens> _rotate(
  OAuthAuthorizeFixture fixture,
  IssuedTokens parent,
) async => expectIssuedTokens(await _refresh(fixture, parent.refresh));

IssuedTokens _tokensIn(Map<String, Object?> body) {
  expect(
    body['access_token'],
    isA<String>().having((token) => token, 'token', isNotEmpty),
  );
  expect(
    body['refresh_token'],
    isA<String>().having((token) => token, 'token', isNotEmpty),
  );
  return (
    access: body['access_token']! as String,
    refresh: body['refresh_token']! as String,
  );
}

Future<Map<String, Object?>> _rotationRow(
  OAuthAuthorizeFixture fixture,
  IssuedTokens pair,
) async {
  final rows = await fixture.query(
    '''
SELECT spent_at, rotated_to, grace_until, encrypted_grace_response, expires_at
FROM public.agent_token WHERE token_hash = @hash AND kind = 'refresh'
''',
    {'hash': tokenHash(pair.refresh)},
  );
  return rows.single.toColumnMap();
}

Future<Object?> _revokedAt(
  OAuthAuthorizeFixture fixture,
  IssuedTokens pair,
) async {
  final rows = await fixture.query(
    '''
SELECT family.revoked_at FROM public.agent_token_family AS family
JOIN public.agent_token AS token ON token.family_id = family.id
WHERE token.token_hash = @hash
''',
    {'hash': tokenHash(pair.refresh)},
  );
  return rows.single.single;
}

Future<void> _ageRotation(
  OAuthAuthorizeFixture fixture,
  IssuedTokens pair,
  Duration age,
) async {
  final aged = await fixture.query(
    '''
WITH aging AS (SELECT clock_timestamp() - make_interval(secs => @seconds) AS spent)
UPDATE public.agent_token
SET spent_at = aging.spent, grace_until = aging.spent + (grace_until - spent_at)
FROM aging WHERE token_hash = @hash
''',
    {'hash': tokenHash(pair.refresh), 'seconds': age.inSeconds.toDouble()},
  );
  expect(aged.affectedRows, 1);
}

Future<void> _expectUsable(
  OAuthAuthorizeFixture fixture,
  IssuedTokens pair,
) async {
  expect(await fixture.lookupAccess(pair.access), isNotNull);
  await _rotate(fixture, pair);
}

Future<void> _expectReuseRevokes(
  OAuthAuthorizeFixture fixture,
  IssuedTokens parent,
  List<IssuedTokens> successors,
  IssuedTokens unrelated,
) async {
  expect(await _revokedAt(fixture, parent), isNull);
  for (final pair in [parent, ...successors, unrelated]) {
    expect(await fixture.lookupAccess(pair.access), isNotNull);
  }

  await expectOAuthError(
    await _refresh(fixture, parent.refresh),
    'invalid_grant',
  );

  expect(await _revokedAt(fixture, parent), isNotNull);
  for (final pair in [parent, ...successors]) {
    expect(await fixture.lookupAccess(pair.access), isNull);
    await expectOAuthError(
      await _refresh(fixture, pair.refresh),
      'invalid_grant',
    );
  }
  await _expectUsable(fixture, unrelated);
}

Future<void> _expectRetryRefused(
  OAuthAuthorizeFixture fixture,
  IssuedTokens parent,
  IssuedTokens successor, {
  required Map<String, String> overrides,
}) async {
  await expectOAuthError(
    await _refresh(fixture, parent.refresh, overrides: overrides),
    'invalid_grant',
  );
  expect(await _revokedAt(fixture, parent), isNull);
  await _expectUsable(fixture, successor);
}
