@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_request_lifecycle_fixture.dart';

Future<void> main() => lifecycleTests('close_now', (fixture) {
  for (final route in [
    'every voter committed',
    '48 hours elapsed',
    'two remaining members',
  ]) {
    test('all outcomes and $route allow immediate finalization', () async {
      final f = fixture();
      final id = await f.seed();
      await f.openReview(
        id,
        votes: route == 'every voter committed',
        elapsed: route == '48 hours elapsed',
      );
      final epoch = await f.epoch(id);
      if (route == 'two remaining members') {
        // New groups of two settle at opening. Exercise the early-close
        // rule on an already evaluating small roster, not a closed Request.
        await f.api.oauth.query(
          '''
DELETE FROM public.beacon_closure_member WHERE beacon_id=@id AND epoch=@epoch
AND user_id=(SELECT min(user_id) FROM public.beacon_closure_member WHERE beacon_id=@id AND epoch=@epoch)
''',
          {'id': id, 'epoch': epoch},
        );
      }
      await f.apply(closeNowTool, id, fields: {'expected_epoch': epoch});
      expect((await f.app(id)).status, BeaconStatus.closed);
      expect(
        (await f.data.epochs(id)).single['status'],
        ClosureEpochStatus.finalized.dbValue,
      );
    });
  }
  for (final outcomes in [false, true]) {
    test(
      'cannot finalize ${outcomes ? 'before voter readiness or grace' : 'without outcomes even after grace'}',
      () async {
        final f = fixture();
        final id = await f.seed();
        await f.openReview(id, outcomes: outcomes, elapsed: !outcomes);
        await f.denied(
          closeNowTool,
          id,
          fields: {'expected_epoch': await f.epoch(id)},
        );
        expect((await f.app(id)).status, BeaconStatus.reviewOpen);
      },
    );
  }
  test(
    'a reopened epoch cannot be reopened again after a later close',
    () async {
      final f = fixture();
      final id = await f.seed(status: BeaconStatus.reviewOpen);
      await f.apply(
        extendTool,
        id,
        fields: {'expected_epoch': await f.epoch(id)},
      );
      await f.apply(reopenTool, id);
      expect((await f.app(id)).status, BeaconStatus.open);
      expect(
        (await f.data.epochs(id)).single['status'],
        ClosureEpochStatus.cancelled.dbValue,
      );
      await getIt<ClosureCase>().close(authorId: f.author.id, beaconId: id);
      expect(await f.data.epochs(id), hasLength(2));
      await f.denied(reopenTool, id);
    },
  );
  test(
    'reopen refuses both a cancelled Request and an already finalized Final check',
    () async {
      final f = fixture();
      final id = await f.seed();
      await f.apply(cancelTool, id);
      await f.denied(reopenTool, id);
      final closed = await f.seed();
      await f.openReview(closed, elapsed: true);
      await f.apply(
        closeNowTool,
        closed,
        fields: {'expected_epoch': await f.epoch(closed)},
      );
      await f.denied(reopenTool, closed);
      await f.denied(reopenTool, await f.seed());
    },
  );
});
