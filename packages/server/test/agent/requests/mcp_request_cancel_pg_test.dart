@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_request_lifecycle_fixture.dart';

Future<void> main() => lifecycleTests('cancel', (fixture) {
  for (final status in openFamily.values) {
    test(
      'cancel from ${status.name} without commitments creates no Final check',
      () async {
        final f = fixture();
        final id = await f.seed(status: status);
        await f.apply(cancelTool, id);
        expect((await f.app(id)).status, BeaconStatus.cancelled);
        expect((await f.state(id))['status'], 'cancelled');
        expect(await f.data.epochs(id), isEmpty);
      },
    );
  }
  for (final removed in [false, true]) {
    test(
      'cancel never falls back to close for a ${removed ? 'former' : 'current'} commitment',
      () async {
        final f = fixture();
        final id = await f.seed();
        if (removed) {
          await f.removedCommitter(id);
        } else {
          await f.data.admitCommitters(id, count: 1);
        }
        await f.denied(cancelTool, id);
        expect((await f.app(id)).status, BeaconStatus.open);
        expect(await f.data.epochs(id), isEmpty);
      },
    );
  }
  test(
    'draft, Final check, terminal states and another author cannot be cancelled',
    () async {
      final f = fixture();
      final id = await f.seed();
      await f.denied(cancelTool, id, caller: await f.reader(id));
      for (final status in [
        BeaconStatus.draft,
        BeaconStatus.reviewOpen,
        BeaconStatus.closed,
        BeaconStatus.cancelled,
      ]) {
        await f.denied(cancelTool, await f.seed(status: status));
      }
    },
  );
});
