@Tags(['pg', 'multi-connection'])
library;

import 'dart:async';

import 'package:test/test.dart';

import 'agent_attention_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('attention_open_tx', (fixture) {
  // A late commit can predate the *nominal* cutoff by two seconds, not
  // the safe upper: the open writer must pull the latter below its start.
  for (final (hold, neighbour, description) in const [
    (
      7,
      false,
      'a late commit dated two seconds before the nominal cutoff reaches the next window',
    ),
    (
      8,
      false,
      'an eight-second uncommitted event survives a concurrent check-in exactly once',
    ),
    (
      7,
      true,
      'a neighbouring transaction outliving the writer delays the event but does not lose it',
    ),
  ]) {
    test(
      description,
      () async {
        final f = await AttentionFixture.create(fixture());
        final other = neighbour ? await openOtherSession(fixture()) : null;
        Future<void>? outliving;
        final event = await f.writer.runTx((tx) async {
          final start =
              (await tx.execute('SELECT now()')).single.single! as DateTime;
          if (other != null) {
            // Begins within a second of the writer and is still open when the
            // writer commits, so it holds the cutoff behind the event.
            final opened = Completer<void>();
            outliving = other.runTx((neighbourTx) async {
              await neighbourTx.execute('SELECT now()');
              opened.complete();
              await Future<void>.delayed(Duration(seconds: hold + 3));
            });
            await opened.future;
          }
          final id = await f.invite(tx);
          // Make now() - 5 s unsafe *before* capturing the concurrent window.
          await Future<void>.delayed(Duration(seconds: hold));
          final during = await f.page().timeout(const Duration(seconds: 5));
          expect(ids(during), isNot(contains(id)));
          expect(upper(during), start.subtract(const Duration(seconds: 1)));
          await f.ack(during).timeout(const Duration(seconds: 5));
          return id;
        });
        await f.waitUntilDeliverable();
        final next = await f.page();
        await outliving;
        expect(ids(next), [event]);
        // Poll again *without* a cursor before acking. Distinct overlapping
        // windows must each contain the event once; a repeated window must
        // not introduce a second copy into that same window.
        final overlap = await f.page();
        expect(overlap['window_id'], isNot(next['window_id']));
        expect(ids(overlap), [event]);
        await f.ack(next);
        final afterAck = await f.page();
        await f.ack(overlap);
        final afterBoth = await f.page();
        // Count deliveries along each checkpoint history, not the intentional
        // replay in the sibling window opened from the same checkpoint.
        for (final first in [next, overlap]) {
          expect([...ids(first), ...ids(afterAck), ...ids(afterBoth)], [event]);
        }
      },
    );
  }

  test(
    'an event written after a long read-only start of its transaction is not lost',
    () async {
      final f = await AttentionFixture.create(fixture());
      final event = await f.writer.runTx((tx) async {
        await tx.execute('SET LOCAL idle_in_transaction_session_timeout = 0');
        final start =
            (await tx.execute('SELECT now()')).single.single! as DateTime;
        // Idle, with no transaction ID assigned yet.
        await Future<void>.delayed(const Duration(seconds: 31));
        final during = await f.page();
        expect(upper(during), start.subtract(const Duration(seconds: 1)));
        await f.ack(during);
        return f.invite(tx);
      });
      await f.waitUntilDeliverable();
      expect(ids(await f.page()), [event]);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
});
