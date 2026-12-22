@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_request_lifecycle_fixture.dart';

Future<void> main() => lifecycleTests('extend', (fixture) {
  test(
    'author sees the live epoch and can extend it by a week twice, each time with a history entry',
    () async {
      final f = fixture();
      final id = await f.seed(status: BeaconStatus.reviewOpen);
      final live = (await f.data.epochs(id)).single;
      final initial = DateTime.parse(live['closes_at']! as String);
      for (var count = 0; count <= 2; count++) {
        final timing =
            (await f.state(id, expand: 'timing'))['timing']! as JsonObject;
        expect(timing['epoch'], live['epoch']);
        final end = initial.add(Duration(days: count * 7));
        expect(
          DateTime.parse(
            (timing['closesAt'] ?? timing['closes_at'])! as String,
          ),
          end,
        );
        expect(timing['extensionsUsed'] ?? timing['extensions_used'], count);
        final row = (await f.data.epochs(id)).single;
        expect(DateTime.parse(row['closes_at']! as String), end);
        expect(row['extensions_used'], count);
        final log = await f.api.oauth.query(
          "SELECT diff->>'closesAt' FROM public.beacon_activity_event WHERE beacon_id=@id AND diff->>'reason'='closureExtended' ORDER BY created_at",
          {'id': id},
        );
        expect(log, hasLength(count));
        if (count > 0) expect(DateTime.parse(log.last.single! as String), end);
        final args = {'expected_epoch': timing['epoch']};
        if (count < 2) {
          await f.apply(extendTool, id, fields: args);
        } else {
          await f.denied(extendTool, id, fields: args);
        }
      }
    },
  );
  test(
    'a reader cannot extend and the author cannot extend without a live Final check',
    () async {
      final f = fixture();
      final id = await f.seed();
      final other = await f.reader(id);
      await f.denied(extendTool, id, fields: {'expected_epoch': 1});
      await f.openReview(id);
      await f.denied(
        extendTool,
        id,
        caller: other,
        fields: {'expected_epoch': await f.epoch(id)},
      );
    },
  );
});
