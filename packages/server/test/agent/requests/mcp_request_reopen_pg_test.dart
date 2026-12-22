@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/domain/closure/closure_entities.dart';

import 'mcp_request_closure_pg_fixture.dart';
import 'mcp_request_pg_fixture.dart';

const _tool = 'tentura_request_reopen';

Future<void> main() => RequestPgFixture.register('request_reopen', (fixture) {
  group('Reopening a Request', () {
    test(
      'negative-only confirmation lets the author end Final check on the first call',
      () async {
        final data = fixture();
        final id = await data.seed(published: true);
        await data.closeInApp(id, count: 3);
        expect(
          (await data.row(id))['status'],
          BeaconStatus.reviewOpen.smallintValue,
        );
        final live = (await data.epochs(id)).single;
        expect(live['status'], ClosureEpochStatus.evaluating.dbValue);

        final response = await data.call(_tool, 'reopen-desk', {
          'request_id': id,
        });
        expectReportedStatus(response, BeaconStatus.open);
        expect((await data.row(id))['status'], BeaconStatus.open.smallintValue);
        final ended = (await data.epochs(id)).single;
        expect(ended['epoch'], live['epoch']);
        expect(ended['status'], ClosureEpochStatus.cancelled.dbValue);
      },
    );

    for (final status in [BeaconStatus.open, BeaconStatus.closed]) {
      test(
        'refuses to reopen a Request in state ${status.name} without altering its history',
        () async {
          final data = fixture();
          final id = await data.seed(published: true);
          if (status == BeaconStatus.closed) {
            await data.closeInApp(id, count: 1);
          }
          final before = await data.row(id);
          expect(before['status'], status.smallintValue);
          final epochs = await data.epochs(id);
          if (status == BeaconStatus.closed) {
            expect(
              epochs.single['status'],
              ClosureEpochStatus.finalized.dbValue,
            );
          } else {
            expect(epochs, isEmpty);
          }

          final response = await data.call(_tool, 'no-review', {
            'request_id': id,
          });
          expectRequestRefused(response);
          expect(await data.row(id), before);
          expect(await data.epochs(id), epochs);
        },
      );
    }
  });
}, grouped: true);
