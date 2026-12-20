import 'package:flutter/widgets.dart' show Key;
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:flutter_bloc/flutter_bloc.dart' show ReadContext;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura/main.dart' as app;

import 'support/e2e_test_helpers.dart';

/// `beacon_participant.room_access` of an admitted Post recipient.
const _roomAccessAdmitted = 3;

/// Scene point where the composer is started; arbitrary, off the canvas
/// centre.
final _dropPoint = Offset(
  constellationCanvasCentrePoint().x + 420,
  constellationCanvasCentrePoint().y - 120,
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'map composer starts with nobody next to three people, hands off only '
    'the people picked by hand, and publishing pins nobody',
    (tester) async {
      e2eDrainExceptions = false;
      await launchApp(app.main);
      await pumpBounded(tester);

      // Closure fixture: the author is mutually connected to every helper, so
      // all of them are addressable from the composer (the witness fixture's
      // Bob is only a one-way vouch and never a candidate).
      final fixture = await bootstrapClosureFixture(
        runId: uniqueRunId('map-composer'),
      );
      final aliceEmail = fixture.authorEmail;
      final aliceUserId = fixture.authorUserId;
      final bobEmail = fixture.helperEmails[0];
      final bobUserId = fixture.helperUserIds[0];
      final carolEmail = fixture.helperEmails[1];
      final carolUserId = fixture.helperUserIds[1];
      final daveEmail = fixture.helperEmails[2];
      final daveUserId = fixture.helperUserIds[2];
      final body = uniqueRequestTitle('IT map composer');

      await loginAs(tester, aliceEmail);
      await pumpBounded(tester, frames: 12);
      await openConstellation(tester);

      await runE2eStep('start the composer on the canvas', () async {
        // The field's first layout must have placed and centred the scene,
        // and the drop point must be on screen, before the secondary tap.
        final cubit = readConstellationCubit(tester);
        await pumpUntil(
          tester,
          () =>
              cubit.graphController.renderSnapshot.resolvePosition(
                'fp:$aliceUserId',
              ) !=
              null,
          label: 'constellation laid out',
        );
        cubit
          ..dismissFieldHoldHint()
          ..panCameraTo(_dropPoint);
        await pumpBounded(tester, frames: 12);

        await startMapComposerAt(tester, scene: _dropPoint);
        final composer = tester
            .element(find.byType(ConstellationBody))
            .read<ConstellationComposerCubit>();
        await pumpUntil(
          tester,
          () => composer.state.eligible.containsAll({
            bobUserId,
            carolUserId,
            daveUserId,
          }),
          label: 'three helpers eligible',
        );
        for (final id in [bobUserId, carolUserId, daveUserId]) {
          await pumpUntilVisible(
            tester,
            find.byKey(TestIds.key(TestIds.graphNode(id))),
            label: 'helper $id on the composing map',
          );
        }
        await pumpBounded(tester, frames: 24);
        expect(
          composer.state.selected,
          isEmpty,
          reason: 'starting beside three people addresses none of them',
        );
        for (final id in [bobUserId, carolUserId, daveUserId]) {
          expect(
            find.byKey(Key('constellation.composer.chip.$id')),
            findsNothing,
            reason: 'no chip for $id before a deliberate pick',
          );
        }
      });

      await runE2eStep('pick all three by hand on the map', () async {
        await tapAndSettle(
          tester,
          find.byKey(const Key('constellation.composer.add_person')),
        );
        // The helpers sit in the viewer's ring, outside the phone viewport,
        // and the composer sheet covers the lower part of the map; bring
        // each into the uncovered map above the sheet before tapping it.
        final field = readConstellationCubit(tester);
        final map = tester.getRect(find.byType(ConstellationBody));
        final sheet = find.byKey(const Key('constellation.composer.sheet'));
        for (final id in [bobUserId, carolUserId, daveUserId]) {
          // Each chip added grows the sheet.
          final mapBottom = finderHasMatch(sheet)
              ? tester.getRect(sheet).top
              : map.bottom;
          final at = field.graphController.getPositionOrNullForId('fp:$id')!;
          final above = (map.top + mapBottom) / 2 - map.center.dy;
          field.panCameraTo(
            at - Offset(0, above / field.graphController.cameraScale),
          );
          await pumpSettleBounded(tester);
          // Map markers take taps through the canvas, not their own boxes.
          final node = tester.getCenter(
            find.byKey(TestIds.key(TestIds.graphNode(id))),
          );
          expect(node.dy, inExclusiveRange(map.top, mapBottom));
          await tester.tapAt(node);
          await pumpBounded(tester);
          await pumpUntilVisible(
            tester,
            find.byKey(Key('constellation.composer.chip.$id')),
            label: 'recipient chip $id',
          );
        }
      });

      await runE2eStep('remove one recipient by tap on its chip', () async {
        await removeMapComposerRecipient(tester, bobUserId);
      });

      await runE2eStep(
        '«Создать» opens the full Post screen with the remaining recipients',
        () async {
          await openFullFormFromMapComposer(tester);
        },
      );

      late String beaconId;
      await runE2eStep('send the Post from the full screen', () async {
        beaconId = await sendPostFromFullForm(
          tester,
          body: body,
          recipientIds: {carolUserId, daveUserId},
        );
      });

      await runE2eStep(
        'publishing pins none of the people and leaves the new Post unplaced',
        () async {
          final anchors = await fetchConstellationAnchors();
          for (final id in [bobUserId, carolUserId, daveUserId]) {
            expect(
              constellationAnchorByTarget(
                anchors,
                targetKind: 'PERSON',
                targetId: id,
              ),
              isNull,
              reason: 'no pin is written for $id on publish',
            );
          }
          expect(
            constellationAnchorByTarget(
              anchors,
              targetKind: 'BEACON',
              targetId: beaconId,
            ),
            isNull,
            reason: 'the new Post is placed by hand afterwards',
          );
        },
      );

      await runE2eStep(
        'forward edges go only from Alice to the remaining people',
        () async {
          expect(
            await fetchForwardEdgePairs(
              beaconId: beaconId,
              asEmail: aliceEmail,
              restoreEmail: aliceEmail,
            ),
            {'$aliceUserId->$carolUserId', '$aliceUserId->$daveUserId'},
          );
        },
      );

      await runE2eStep('only the remaining recipients are admitted', () async {
        Future<int?> accessOf(String userId, String email) =>
            fetchParticipantRoomAccess(
              beaconId: beaconId,
              userId: userId,
              asEmail: email,
              restoreEmail: aliceEmail,
            );
        expect(
          await accessOf(carolUserId, carolEmail),
          _roomAccessAdmitted,
        );
        expect(await accessOf(daveUserId, daveEmail), _roomAccessAdmitted);
        expect(await accessOf(bobUserId, bobEmail), isNull);
      });
    },
  );
}
