@Tags(['pg', 'multi-connection'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'agent_attention_pg_fixture.dart';

Future<void>
main() => McpPgFixture.register('attention_private_merge_delivery', (
  fixture,
) {
  test(
    'a private Field link merge is delivered once after an ineligible check-in window',
    () async {
      final f = await AttentionFixture.create(fixture());
      final target = f.api.oauth.target;
      final reader = await Connection.open(
        target.databaseEnv.pgEndpoint,
        settings: target.databaseEnv.pgEndpointSettings,
      );
      addTearDown(reader.close);

      // The safety cutoff considers database transaction starts, not just
      // conflicting locks. Hold a separate read-only transaction across the
      // first request to exercise the conservative cutoff without blocking it.
      await reader.execute('BEGIN READ ONLY');
      Future<DateTime> readerStart() async =>
          (await reader.execute(
                'SELECT transaction_timestamp()',
              )).single.single!
              as DateTime;
      final started = await readerStart();
      final receipt = await f.recordPrivateFieldMerge();
      expect(receipt.createdAt.isAfter(started), isTrue);

      Object? firstWindowId;
      final delivery = await expectPrivateFieldMerge(
        f,
        receipt,
        readPage: () async {
          final page = await f.page();
          if (firstWindowId == null) {
            // This is the actual response returned to the shared test path,
            // not a row discovered by polling for some window in the database.
            expect(await readerStart(), started);
            expect(upper(page).isBefore(receipt.createdAt), isTrue);
            expect(ids(page), isNot(contains(receipt.id)));
            firstWindowId = page['window_id'];
            await reader.execute('COMMIT');
          }
          return page;
        },
      );
      expect(delivery['window_id'], isNot(firstWindowId));
      await f.ack(delivery);
      expect(ids(await f.page()), isNot(contains(receipt.id)));
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
});
