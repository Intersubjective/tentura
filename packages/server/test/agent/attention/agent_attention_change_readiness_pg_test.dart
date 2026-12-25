@Tags(['pg', 'multi-connection'])
library;

import 'dart:async';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart' show requireResult;
import '../mcp/mcp_tool_error_fixture.dart';
import 'agent_attention_pg_fixture.dart';

/// Longer than the safety lag plus the fixture's writes, so a fixture that only
/// sleeps through the lag returns while the older session is still open.
const _olderSessionHold = Duration(seconds: 12);

Future<void> main() => McpPgFixture.register('attention_readiness', (fixture) {
  // An open transaction rightly holds the server's cutoff behind its start, so
  // a test that writes receipts cannot rely on elapsed safety lag alone.
  test(
    'written changes fill the next window even when an older session outlasts '
    'the safety lag, and that window cannot be acknowledged once stale',
    () async {
      final f = await AttentionFixture.create(fixture());
      final other = await _otherSession(fixture());
      final opened = Completer<void>();
      // Read-only, and ends on its own without any help from this test.
      final older = other.runTx((tx) async {
        await tx.execute('SELECT now()');
        opened.complete();
        await Future<void>.delayed(_olderSessionHold);
      });
      await opened.future;

      final expected = await f.threeChanges();
      final page = await f.page();
      await older;

      expect(
        ids(page),
        expected,
        reason:
            'The changes were handed to the test before a check-in could '
            'deliver them.',
      );
      expect(cursor(page), isNull);
      await f.api.oauth.query(
        '''
UPDATE public.agent_attention_window
SET last_fetched_at = last_fetched_at - interval '25 hours'
WHERE id = @window
''',
        {'window': page['window_id']},
      );
      final before = await f.checkpoint();

      final response = await f.callAck(page);
      final acked = requireResult(response);
      expect(acked['isError'], isTrue, reason: response.body);
      expect(
        toolErrorDetails(acked),
        containsPair('code', 'window_not_complete'),
      );
      expect(await f.checkpoint(), before);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  // The check-in's own reads and writes must not hold its cutoff back.
  test(
    'a check-in with no other open transaction delivers changes older than the '
    'safety lag',
    () async {
      final f = await AttentionFixture.create(fixture());
      final expected = await f.threeChanges();

      expect(ids(await f.page()), expected);
    },
  );
});

Future<Connection> _otherSession(McpPgFixture api) async {
  final target = api.oauth.target;
  final connection = await Connection.open(
    target.databaseEnv.pgEndpoint,
    settings: target.databaseEnv.pgEndpointSettings,
  );
  addTearDown(connection.close);
  return connection;
}
