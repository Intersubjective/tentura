@Tags(['pg', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';

import 'dev_login_test_support.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_mcp_router_process.dart' show devMcpTelemetryPath;
import 'dev_puppet_pg_fixture.dart';

Future<void> main() => DevPuppetPgFixture.register('login_redeem', (fixture) {
  late DevMcpRouterFixture router;
  setUpAll(() async {
    router = await DevMcpRouterFixture.start(publicOrigin: devLoginAppOrigin);
  });

  test('concurrent GETs can open only one session for a single link', () async {
    final db = fixture();
    final puppet = await addMcpPuppet(db, 'race');
    final link = await seedDevLogin(db, puppet.user);
    // Use independent DB connections, not two requests serialized by the
    // single-connection test router's pool.
    final peer = await DevMcpRouterFixture.start(
      publicOrigin: devLoginAppOrigin,
    );
    final before = await sessionAccounts(db);
    final responses = await Future.wait([
      redeemDevLogin(router, link),
      redeemDevLogin(peer, link),
    ]);
    final accepted = responses.where(
      (response) => [302, 303].contains(response.statusCode),
    );
    expect(
      accepted,
      hasLength(1),
      reason: 'One GET must win redemption, not both or neither',
    );
    expect(_sessionCookie(accepted.single), isNotNull);
    _expectRefusal(
      responses.singleWhere((response) => response != accepted.single),
    );
    await _expectOneSession(db, before, puppet.user);
  });

  test(
    'expired and used links return the same page without creating another session',
    () async {
      final db = fixture();
      final puppet = await addMcpPuppet(db, 'expiry');
      final expired = await seedDevLogin(db, puppet.user, expired: true);
      final once = await seedDevLogin(db, puppet.user);
      final before = await sessionAccounts(db);

      final stale = await redeemDevLogin(router, expired);
      _expectRefusal(stale);
      expect(await sessionAccounts(db), before);

      expectLoginRedirect(await redeemDevLogin(router, once));
      await _expectOneSession(db, before, puppet.user);
      final afterFirstUse = await sessionAccounts(db);
      final used = await redeemDevLogin(router, once);
      _expectSameRefusal(used, stale);
      expect(await sessionAccounts(db), afterFirstUse);
    },
  );

  for (final (label, key, table, column) in [
    ('puppet membership', 'membership', 'dev_puppet', 'user_id'),
    ('user account', 'account', '"user"', 'id'),
  ]) {
    test('a fresh link is refused after its $label is deleted', () async {
      final db = fixture();
      final control = await addMcpPuppet(db, 'control-$key');
      final puppet = await addMcpPuppet(db, 'erased-$key');
      final link = await seedDevLogin(db, puppet.user);
      final expired = await seedDevLogin(db, control.user, expired: true);
      final before = await sessionAccounts(db);
      final removed = await db.query(
        'DELETE FROM public.$table WHERE $column = @user RETURNING $column',
        {'user': puppet.user},
      );
      expect(removed, [
        [puppet.user],
      ]);
      final reply = await redeemDevLogin(router, link);
      _expectSameRefusal(reply, await redeemDevLogin(router, expired));
      expect(await sessionAccounts(db), before);
      // Distinguish an intentional refusal from a route that is simply absent.
      expectLoginRedirect(
        await redeemDevLogin(router, await seedDevLogin(db, control.user)),
      );
    });
  }

  test(
    'unknown and malformed tokens look like expired links and create no sessions',
    () async {
      final db = fixture();
      final puppet = await addMcpPuppet(db, 'invalid');
      final expired = await seedDevLogin(db, puppet.user, expired: true);
      final before = await sessionAccounts(db);
      final stale = await redeemDevLogin(router, expired);
      _expectRefusal(stale);
      expect(await sessionAccounts(db), before);
      for (final token in [newLoginToken(), 'not-a-token!']) {
        final link = expired.replace(path: '$devLoginPath$token');
        _expectSameRefusal(await redeemDevLogin(router, link), stale);
        expect(await sessionAccounts(db), before);
      }
      expectLoginRedirect(
        await redeemDevLogin(router, await seedDevLogin(db, puppet.user)),
      );
    },
  );

  test(
    'both the redirect and the refusal tell browsers not to cache',
    () async {
      final db = fixture();
      final puppet = await addMcpPuppet(db, 'cache');
      final link = await seedDevLogin(db, puppet.user);
      final first = await redeemDevLogin(router, link);
      expectLoginRedirect(first);
      expect(first.headers['cache-control'], 'no-store');
      final refused = await redeemDevLogin(router, link);
      _expectRefusal(refused);
      expect(refused.headers['cache-control'], 'no-store');
    },
  );

  test(
    'a fresh link redirects into the app with its usual cookie and signs in as the linked user',
    () async {
      final db = fixture();
      final otherUser = await db.createUser();
      final puppet = await addMcpPuppet(db, 'browser');
      // Use the ordinary app endpoint that turns a seed login into a cookie.
      final bearer = getIt<AuthCase>().issueAccessToken(otherUser).rawToken;
      final appLogin = await router.client
          .post(
            router.url.resolve('/api/v2/session/from-bearer'),
            headers: {'authorization': 'Bearer $bearer'},
          )
          .timeout(const Duration(seconds: 20));
      expect(appLogin.statusCode, 200, reason: appLogin.body);
      final normalCookie = _requireSessionCookie(appLogin);
      final before = await sessionAccounts(db);

      final link = await seedDevLogin(db, puppet.user);
      final response = await redeemDevLogin(router, link);
      expectLoginRedirect(response);
      final target = link.resolve(response.headers['location']!);
      expect(target.origin, devLoginAppOrigin);
      expect(
        target.path,
        isNot(anyOf(startsWith('/_qa/'), startsWith('/api/'))),
      );
      final cookie = _requireSessionCookie(response);
      expect(cookie.name, normalCookie.name);
      expect(cookie.attributes, unorderedEquals(normalCookie.attributes));
      await _expectOneSession(db, before, puppet.user);
      expect((await devLoginRows(db, puppet.user)).single[1], isA<DateTime>());

      final exchange = await router.client
          .post(
            router.url.resolve('/api/v2/session/access-token'),
            headers: {'cookie': '${cookie.name}=${cookie.value}'},
          )
          .timeout(const Duration(seconds: 20));
      expect(exchange.statusCode, 200, reason: exchange.body);
      final body = jsonDecode(exchange.body) as Map<String, Object?>;
      expect(body['subject'], puppet.user);
      expect(JWT.decode(body['access_token']! as String).subject, puppet.user);
    },
  );

  test(
    'issuing and opening a link keeps the URL and token out of database rows and telemetry',
    () async {
      final db = fixture();
      final puppet = await addMcpPuppet(db, 'private');
      await _verifyDatabaseScan(db);
      final observed = await DevMcpRouterFixture.start(
        registry: 'capture-telemetry',
      );
      expectDevMcpInitialized(await observed.initialize());
      final control = await _readTelemetry(observed);
      expect(
        control['logs'],
        contains(contains(devMcpPath)),
        reason: 'Request logging must be active',
      );
      expect(
        control['sentry'],
        contains(contains('_qa/mcp')),
        reason: 'The fake Sentry transport must receive real request traces',
      );

      final link = await issueDevLogin(observed, puppet.user);
      await _expectNoStoredSecret(db, link);
      final before = await sessionAccounts(db);
      expectLoginRedirect(await redeemDevLogin(observed, link));
      await _expectOneSession(db, before, puppet.user);
      _expectRefusal(await redeemDevLogin(observed, link));
      await _expectNoStoredSecret(db, link);

      final captured = await _readTelemetry(observed, flush: true);
      for (final channel in ['logs', 'sentry']) {
        final entries = (captured[channel]! as List<Object?>).cast<String>();
        expect(
          entries.any((entry) => _containsSecret(entry, link)),
          isFalse,
          reason: 'The issued token and URL must not reach $channel',
        );
      }
    },
  );
});

Future<void> _expectOneSession(
  DevPuppetPgFixture db,
  Map<String, String> before,
  String user,
) async {
  final after = await sessionAccounts(db);
  for (final row in before.entries) {
    expect(after, containsPair(row.key, row.value));
  }
  expect(
    after.entries
        .where((row) => !before.containsKey(row.key))
        .map((row) => row.value),
    [user],
  );
}

String? _sessionCookie(http.Response response) {
  final header = response.headers['set-cookie'];
  if (header == null) return null;
  final cookies = header
      .split(RegExp(r',\s*(?=[^\s=;,]+=)'))
      .where((cookie) => cookie.startsWith('$kCookieSessionName='));
  expect(cookies.length, lessThanOrEqualTo(1));
  return cookies.singleOrNull;
}

({String name, String value, List<String> attributes}) _requireSessionCookie(
  http.Response response,
) {
  final raw = _sessionCookie(response);
  if (raw == null) fail('Expected the app session cookie');
  final parts = raw.split(';').map((part) => part.trim()).toList();
  final eq = parts.first.indexOf('=');
  final value = parts.first.substring(eq + 1);
  expect(value, isNotEmpty);
  return (
    name: parts.first.substring(0, eq),
    value: value,
    attributes: parts.skip(1).toList(),
  );
}

void _expectRefusal(http.Response response) {
  expect(response.statusCode, anyOf(200, inInclusiveRange(400, 499)));
  expect(response.body.trim(), isNotEmpty);
  expect(response.headers['location'], isNull);
  expect(_sessionCookie(response), isNull);
}

void _expectSameRefusal(http.Response actual, http.Response expired) {
  _expectRefusal(expired);
  _expectRefusal(actual);
  expect(actual.statusCode, expired.statusCode);
  expect(actual.body, expired.body);
}

Future<Map<String, Object?>> _readTelemetry(
  DevMcpRouterFixture router, {
  bool flush = false,
}) async {
  final uri = router.url.resolve(devMcpTelemetryPath);
  final response = await router.client
      .get(flush ? uri.replace(query: 'flush=1') : uri)
      .timeout(const Duration(seconds: 20));
  expect(response.statusCode, 200);
  return jsonDecode(response.body) as Map<String, Object?>;
}

bool _containsSecret(String text, Uri link) =>
    text.contains(link.pathSegments.last) || text.contains(link.toString());

Future<void> _verifyDatabaseScan(DevPuppetPgFixture db) async {
  // Deliberately store an unrelated canary outside public. A public-only scan
  // would miss it even though the issued URL is never sent back to Postgres.
  final canary = Uri.parse('$devLoginAppOrigin$devLoginPath${newLoginToken()}');
  await db.query('CREATE SCHEMA privacy_scan');
  try {
    await db.query('CREATE TABLE privacy_scan.canary (value text)');
    await db.query(
      'INSERT INTO privacy_scan.canary (value) VALUES (@url)',
      {'url': canary.toString()},
    );
    expect(await _storedSecretLocations(db, canary), ['privacy_scan.canary']);
  } finally {
    await db.query('DROP SCHEMA privacy_scan CASCADE');
  }
}

Future<void> _expectNoStoredSecret(DevPuppetPgFixture db, Uri link) async {
  expect(
    await _storedSecretLocations(db, link),
    isEmpty,
    reason: 'The issued token and URL must not be stored in PostgreSQL',
  );
}

Future<List<String>> _storedSecretLocations(
  DevPuppetPgFixture db,
  Uri link,
) async {
  // Scan whole rows (including JSON columns) of local tables and materialized
  // views in every non-system schema. PostgreSQL quotes both identifiers;
  // ONLY keeps inherited/partitioned rows attributed to their actual table.
  final tables = await db.query('''
SELECT pg_catalog.format('%I.%I', n.nspname, c.relname)
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
WHERE left(n.nspname, 3) <> 'pg_' AND n.nspname <> 'information_schema'
  AND (c.relkind IN ('r', 'p') OR (c.relkind = 'm' AND c.relispopulated))
''');
  final matches = <String>[];
  for (final row in tables) {
    final table = row[0]! as String;
    final records = await db.query(
      'SELECT to_jsonb(t)::text FROM ONLY $table AS t',
    );
    if (records.any((row) => _containsSecret(row[0]! as String, link))) {
      matches.add(table);
    }
  }
  return matches;
}
