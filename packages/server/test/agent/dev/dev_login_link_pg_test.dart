@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../mcp/mcp_transport_fixture.dart';
import 'dev_login_test_support.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';

Future<void> main() => DevPuppetPgFixture.register('login_link', (fixture) {
  late DevMcpRouterFixture router;
  setUpAll(() async {
    router = await DevMcpRouterFixture.start();
  });

  test(
    'the login link tool refuses ordinary accounts without storing a link',
    () async {
      final db = fixture();
      final user = await db.createUser();
      const countLinks = 'SELECT count(*) FROM public.dev_login_link';
      final before = (await db.query(countLinks)).single[0];
      // An unregistered tool can also return Invalid params, which is not an
      // account-specific refusal.
      expect(
        listedMcpToolNames(await router.post('tools/list')),
        contains(devLoginTool),
      );
      final response = await requestDevLogin(router, user);
      expect(response.statusCode, 200);
      final envelope = jsonDecode(response.body) as Map<String, Object?>;
      switch (envelope) {
        case {'error': final Map<String, Object?> _}:
          expectMcpError(response, -32602);
        case {'result': final Map<String, Object?> result}:
          expect(result['isError'], isTrue);
        default:
          fail('Expected the login link tool to refuse the ordinary account');
      }
      expect((await db.query(countLinks)).single[0], before);
    },
  );

  test('the tool response prevents caching of the issued login URL', () async {
    final puppet = await addMcpPuppet(fixture(), 'uncached');
    final response = await requestDevLogin(router, puppet.user);
    loginUrl(response);
    expect(response.headers['cache-control'], 'no-store');
  });

  test(
    'issue stores one unused SHA-256 hash of a 256-bit token for ten minutes',
    () async {
      final db = fixture();
      final puppet = await addMcpPuppet(db, 'hash');
      final before =
          (await db.query('SELECT clock_timestamp()')).single[0]! as DateTime;
      final link = await issueDevLogin(router, puppet.user);
      final after =
          (await db.query('SELECT clock_timestamp()')).single[0]! as DateTime;
      final token = link.pathSegments.last;
      final byteLength = RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(token)
          ? token.length ~/ 2
          : base64Url.decode(base64Url.normalize(token)).length;
      expect(byteLength, 32);
      final rows = await devLoginRows(db, puppet.user);
      expect(rows, hasLength(1));
      final row = rows.single;
      expect(row[0], devLoginHash(token));
      expect(row[1], isNull);
      final expires = row[2]! as DateTime;
      expect(
        expires.microsecondsSinceEpoch,
        inInclusiveRange(
          before
              .add(const Duration(minutes: 9, seconds: 55))
              .microsecondsSinceEpoch,
          after
              .add(const Duration(minutes: 10, seconds: 5))
              .microsecondsSinceEpoch,
        ),
        reason: 'Expiry must be ten minutes from issue, within five seconds',
      );
    },
  );

  test(
    'each call issues a distinct link without recording an agent operation',
    () async {
      final db = fixture();
      final puppet = await addMcpPuppet(db, 'fresh');
      const countOperations = 'SELECT count(*) FROM public.agent_operation';
      final before = (await db.query(countOperations)).single[0];
      final first = await issueDevLogin(router, puppet.user);
      final second = await issueDevLogin(router, puppet.user);
      expect(second, isNot(first));
      expect(
        await devLoginRows(db, puppet.user),
        unorderedEquals([
          [devLoginHash(first.pathSegments.last), null, isA<DateTime>()],
          [devLoginHash(second.pathSegments.last), null, isA<DateTime>()],
        ]),
      );
      expect((await db.query(countOperations)).single[0], before);
    },
  );
});
