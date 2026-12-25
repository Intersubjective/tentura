@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_hierarchy_consts.dart';
import 'package:tentura_server/domain/closure/closure_entities.dart';
import 'package:tentura_server/domain/closure/closure_outcome.dart';
import 'package:tentura_server/domain/closure/finalize_reason.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/closure_finalize_sweep_case.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import 'mcp_request_closure_pg_fixture.dart';
import 'mcp_request_pg_fixture.dart';

Future<void> main() => RequestPgFixture.register('close_history', (fixture) {
  for (final (action, reason) in const [
    ('Final check expiry', FinalizeReason.expired),
    ('Close now', FinalizeReason.authorCloseNow),
  ]) {
    test(
      '$action shows an admitted helper one Final check to Closed line',
      () async {
        final data = fixture();
        final id = await data.seed(published: true);
        final helpers = await data.admitCommitters(id);
        final response = await data.confirmClose(id);
        expectReportedStatus(response, BeaconStatus.reviewOpen);
        expect(
          (await data.row(id))['status'],
          BeaconStatus.reviewOpen.smallintValue,
        );
        final live = (await data.epochs(id)).single;
        expect(live['status'], ClosureEpochStatus.evaluating.dbValue);
        final epoch = live['epoch']! as int;

        Future<Map<Object?, List<Object?>>> systemLines() async => {
          for (final row in await data.mcp.oauth.query(
            '''
SELECT id, system_message_kind, (system_payload->>'fromStatus')::int,
       (system_payload->>'toStatus')::int
FROM public.beacon_room_message
WHERE beacon_id = @id
  AND (system_message_kind IS NOT NULL OR semantic_marker IS NOT NULL)
''',
            {'id': id},
          ))
            row[0]: row.skip(1).toList(),
        };
        final beforeClose = await systemLines();

        if (reason == FinalizeReason.expired) {
          // Move only the window into the past. The production sweep locks the
          // Request and calls ClosureFinalizeCase.finalize with reason expired.
          await data.mcp.oauth.query(
            '''
UPDATE public.beacon_closure
SET opened_at = now() - interval '8 days', closes_at = now() - interval '1 day'
WHERE beacon_id = @id AND epoch = @epoch
''',
            {'id': id, 'epoch': epoch},
          );
          await getIt<ClosureFinalizeSweepCase>().runDue();
        } else {
          // Meet Close now's readiness rules through the app. It locks the live
          // epoch and invokes the production finalizer with authorCloseNow.
          final closure = getIt<ClosureCase>();
          for (final helper in helpers) {
            await closure.saveOutcome(
              authorId: data.owner,
              beaconId: id,
              expectedEpoch: epoch,
              helperId: helper,
              outcome: ClosureOutcome.done,
            );
            await closure.skip(
              voterId: helper,
              beaconId: id,
              expectedEpoch: epoch,
            );
          }
          await closure.closeNow(
            authorId: data.owner,
            beaconId: id,
            expectedEpoch: epoch,
          );
        }
        expect(
          (await data.row(id))['status'],
          BeaconStatus.closed.smallintValue,
        );
        final settled = (await data.epochs(id)).single;
        expect(settled['epoch'], epoch);
        expect(settled['status'], ClosureEpochStatus.finalized.dbValue);
        expect(settled['finalize_reason'], reason.dbValue);

        const kind = BeaconRoomSystemMessageKind.statusChanged;
        final from = BeaconStatus.reviewOpen.smallintValue;
        final to = BeaconStatus.closed.smallintValue;
        // The earlier line opening Final check is not a closing line. Count all
        // transitions to Closed, even if a duplicate has the wrong source status.
        final rows = await data.mcp.oauth.query(
          '''
SELECT id, (system_payload->>'fromStatus')::int, (system_payload->>'toStatus')::int
FROM public.beacon_room_message
WHERE beacon_id = @id AND system_message_kind = @kind
  AND (system_payload->>'toStatus')::int = @closed
''',
          {'id': id, 'kind': kind, 'closed': to},
        );
        expect(rows, hasLength(1));
        expect(rows.single[1], from);
        expect(rows.single[2], to);

        final addedByClose = await systemLines()
          ..removeWhere((lineId, _) => beforeClose.containsKey(lineId));
        expect(addedByClose.values, [
          [kind, from, to],
        ], reason: 'closing adds no second line of any kind');

        final messages = await getIt<BeaconRoomCase>().listMessages(
          beaconId: id,
          userId: helpers.first,
        );
        final visible = <List<Object?>>[];
        for (final message in messages) {
          if (message['systemMessageKind'] != kind) continue;
          final payload = requireJsonMap(
            jsonDecode(message['systemPayloadJson']! as String),
          );
          if (payload['toStatus'] == to) {
            visible.add([
              message['id'],
              payload['fromStatus'],
              payload['toStatus'],
            ]);
          }
        }
        expect(visible, [
          [rows.single[0], from, to],
        ]);
      },
    );
  }
});
