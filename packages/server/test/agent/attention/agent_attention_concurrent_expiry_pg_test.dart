@Tags(['pg', 'multi-connection'])
library;

import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../../support/pg_wait.dart';
import '../mcp/mcp_people_read_pg_fixture.dart'
    show PeopleReadPgFixture, callPeopleReadTool, readToolOutput;
import 'agent_attention_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('attention_concurrent_expiry', (
  fixture,
) {
  test(
    'two grants can acknowledge and check in across the idle expiry boundary',
    () async {
      final api = fixture();
      final f = await AttentionFixture.create(api);
      final otherToken = await PeopleReadPgFixture(api).token(f.owner);
      await f.offer();
      final receipt = await f.receipt(
        'requires_action AND settlement_kind IS NULL',
      );
      final page = await f.page();
      expect(cursor(page), isNull);
      expect(
        jsonRows(page['outstanding']),
        contains(containsPair('id', receipt)),
      );
      final window = page['window_id'];
      final grant = (await api.oauth.query(
        'SELECT grant_id::text FROM public.agent_attention_window WHERE id = @window',
        {'window': window},
      )).single.single;
      expect(
        (await api.oauth.query(
          'SELECT count(*) FROM public.agent_grant WHERE user_id = @owner',
          {'owner': f.owner},
        )).single.single,
        2,
      );

      // Simulate a stale obligation left behind by a missing offer. Its
      // receipt remains visible to the author and is still unseen.
      await api.oauth.query(
        'DELETE FROM public.beacon_help_offer WHERE beacon_id = @request AND user_id = @peer',
        {'request': f.request, 'peer': f.peer},
      );
      final receiptParams = {'receipt': receipt};
      const receiptState = '''
SELECT seen_at IS NOT NULL, settlement_kind
FROM public.notification_outbox WHERE id = @receipt
''';
      expect((await api.oauth.query(receiptState, receiptParams)).single, [
        false,
        null,
      ]);

      final target = api.oauth.target;
      final windowLocker = await Connection.open(
        target.databaseEnv.pgEndpoint,
        settings: target.databaseEnv.pgEndpointSettings,
      );
      addTearDown(windowLocker.close);
      final pending = <Future<http.Response>>[];
      void track(Future<http.Response> response, {void Function()? onDone}) {
        final bounded = response.timeout(kStableStateWait * 3);
        pending.add(
          (onDone == null ? bounded : bounded.whenComplete(onDone))..ignore(),
        );
      }

      late List<http.Response> responses;
      try {
        await f.writer.runTx((checkpointTx) async {
          // Hold a prior checkpoint so the acknowledgement cannot finish
          // until the concurrent check-in has had a chance to contend.
          await checkpointTx.execute(
            Sql.named('''
INSERT INTO public.agent_attention_checkpoint (grant_id, upper, boundary_ids)
VALUES (@grant, '-infinity', '{}')
'''),
            parameters: {'grant': grant},
          );
          await windowLocker.runTx((windowTx) async {
            await windowTx.execute(
              Sql.named(
                'SELECT id FROM public.agent_attention_window WHERE id = @window FOR UPDATE',
              ),
              parameters: {'window': window},
            );
            track(f.callAck(page, receipts: [receipt]));
            final ackPid = (await _waiters(windowTx, count: 1)).single;

            // Use the acknowledgement's PostgreSQL transaction clock, not a
            // sleep: this row is live for ack but expired for the later open.
            await windowTx.execute(
              Sql.named('''
UPDATE public.agent_attention_window
SET last_fetched_at = (
  SELECT xact_start + interval '1 microsecond' - interval '24 hours'
  FROM pg_stat_activity WHERE datname = current_database() AND pid = @ack
)
WHERE id = @window
'''),
              parameters: {'window': window, 'ack': ackPid},
            );
          });
          await _waiters(checkpointTx, count: 1);

          var openFinished = false;
          track(
            callPeopleReadTool(api, otherToken, 'tentura_attention'),
            onDone: () => openFinished = true,
          );
          // The opener can wait behind ack (or its checkpoint), or finish
          // independently if it doesn't need to wait on the expired row.
          await _waiters(checkpointTx, count: 2, finished: () => openFinished);
        });
      } finally {
        responses = await Future.wait(pending).timeout(kCompletionWait);
      }

      final [ackResponse, openResponse] = responses;
      expect(readToolOutput(ackResponse)['window_id'], window);
      final fresh = readToolOutput(openResponse);
      expect(
        fresh['window_id'],
        isA<String>().having((id) => id, 'id', isNotEmpty),
      );
      expect(fresh['window_id'], isNot(window));
      expect(
        jsonRows(fresh['outstanding']),
        isNot(contains(containsPair('id', receipt))),
      );
      final saved = (await api.oauth.query(
        'SELECT upper FROM public.agent_attention_checkpoint WHERE grant_id = @grant',
        {'grant': grant},
      )).single.single;
      expect(saved, upper(page));
      expect((await api.oauth.query(receiptState, receiptParams)).single, [
        true,
        'superseded',
      ]);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}, connections: 4);

Future<List<int>> _waiters(
  Session tx, {
  required int count,
  bool Function()? finished,
}) async {
  final wait = Stopwatch()..start();
  while (wait.elapsed < kStableStateWait) {
    if (finished?.call() ?? false) return [];
    await tx.execute('SELECT pg_stat_clear_snapshot()');
    final rows = await tx.execute('''
WITH RECURSIVE blocked(pid) AS (
  SELECT pg_backend_pid()
  UNION
  SELECT activity.pid
  FROM pg_stat_activity AS activity
  JOIN blocked ON blocked.pid = ANY(pg_blocking_pids(activity.pid))
  WHERE activity.datname = current_database()
    AND activity.wait_event_type = 'Lock'
)
SELECT pid FROM blocked WHERE pid <> pg_backend_pid()
''');
    if (rows.length >= count) {
      return [for (final row in rows) row.single! as int];
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('Expected $count attention calls to reach the held PostgreSQL lock');
}
