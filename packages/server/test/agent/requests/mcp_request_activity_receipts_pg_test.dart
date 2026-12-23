@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/attention/attention_clear_models.dart';
import 'package:tentura_server/domain/use_case/attention_clear_case.dart';

import 'mcp_activity_fixture.dart';

Future<void> main() => registerGrantTests('activity_receipts', (fixture) {
  test(
    'receipt history retains cleared and resolved rows without consuming updates',
    () async {
      final room = await PlanRoom.create(fixture());
      final viewer = await room.viewer(room.helper);
      final clear = getIt<AttentionClearCase>();
      final snapshot = await clear.captureSnapshot(
        accountId: viewer.id,
        kind: AttentionClearCaptureKind.requestOpen,
        beaconId: room.id,
      );
      await clear.clear(
        accountId: viewer.id,
        operationId: 'opened',
        snapshotToken: snapshot.token,
      );
      await room.tick();
      await room.offer.setStatus(BeaconStatus.enoughHelp);
      final history = await viewer.appHistoryFor(room.id);
      expect(history.any((r) => r['clearedAt'] != null), isTrue);
      expect(history.any((r) => r['settlementKind'] != null), isTrue);
      expect(
        history.map((r) => r['presentationKey']),
        containsAll([
          'plan_step_due',
          'plan_change_pending',
          'request_status_changed',
          'offer_accepted',
        ]),
      );
      expect(
        history.any((r) => r['seenAt'] == null && r['clearedAt'] == null),
        isTrue,
      );
      final before = await viewer.rows('notification_outbox');
      final page = await viewer.read(activityTool, {
        'request_id': room.id,
        'view': 'receipts',
      });
      expect(ids(page), history.map((row) => row['id']));
      expect(page, containsPair('nextCursor', null));
      for (final (index, row) in items(page).indexed) {
        final app = history[index];
        for (final key in ['seenAt', 'clearedAt', 'settlementKind']) {
          expect(row, containsPair(key, app[key]));
        }
        expect(
          row['obligation'],
          app['requiresAction'] == true && app['settledAt'] == null,
        );
        final expected = switch (app['presentationKey']) {
          'plan_step_due' => destination(room.id, 'planStep', room.a.id),
          'plan_change_pending' => destination(room.id, 'plan', room.id),
          'request_status_changed' => destination(room.id, 'request', room.id),
          // Admission can open the Request or the viewer's own participation.
          'offer_accepted' => anyOf(
            destination(room.id, 'request', room.id),
            destination(room.id, 'participant', room.helper),
          ),
          _ => fail('Unexpected receipt: $app'),
        };
        expect(
          row,
          containsPair('target', expected),
          reason: app['presentationKey']! as String,
        );
      }
      expect(
        items(await viewer.read(activityTool, {'request_id': room.id})),
        isNotEmpty,
      );
      expect(ids(await viewer.read(workTool)), contains(room.id));
      final state = await viewer.read(stateTool, {
        'request_id': room.id,
        'expand': ['activity', 'obligations'],
      });
      expect(state['id'], room.id);
      expect(await viewer.appHistoryFor(room.id), history);
      expect(await viewer.rows('notification_outbox'), before);
    },
  );
});
