import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart' show Key, Offset;
import 'package:flutter_bloc/flutter_bloc.dart' show ReadContext;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';

import 'support/e2e_test_helpers.dart';

final _dropPoint = Offset(
  constellationCanvasCentrePoint().x + 420,
  constellationCanvasCentrePoint().y - 120,
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'in the map composer manual selection mode a tap selects the tapped '
    'person, while a drag released on a person does not',
    (tester) async {
      e2eDrainExceptions = false;
      await launchApp(app.main);
      await pumpBounded(tester);
      final fixture = await bootstrapClosureFixture(
        runId: uniqueRunId('map-composer-tap'),
      );
      final bobId = fixture.helperUserIds[0];
      final carolId = fixture.helperUserIds[1];

      await loginAs(tester, fixture.authorEmail);
      await pumpBounded(tester, frames: 12);
      await openConstellation(tester);

      final field = readConstellationCubit(tester);
      await pumpUntil(
        tester,
        () =>
            field.graphController.renderSnapshot.resolvePosition(
              'fp:${fixture.authorUserId}',
            ) !=
            null,
        label: 'constellation laid out',
      );
      field
        ..dismissFieldHoldHint()
        ..panCameraTo(_dropPoint);
      await pumpBounded(tester, frames: 12);
      await startMapComposerAt(tester, scene: _dropPoint);
      final composer = tester
          .element(find.byType(ConstellationBody))
          .read<ConstellationComposerCubit>();
      await pumpUntil(
        tester,
        () => composer.state.eligible.containsAll({bobId, carolId}),
        label: 'helpers eligible',
      );
      await tapAndSettle(
        tester,
        find.byKey(const Key('constellation.composer.add_person')),
      );
      expect(composer.state.manualSelectionEnabled, isTrue);

      // Brings the helper into the map above the composer sheet, as a user
      // pans to somebody they cannot see.
      Future<Offset> showAboveSheet(String id) async {
        final map = tester.getRect(find.byType(ConstellationBody));
        final sheet = find.byKey(const Key('constellation.composer.sheet'));
        final mapBottom = finderHasMatch(sheet)
            ? tester.getRect(sheet).top
            : map.bottom;
        final at = field.graphController.getPositionOrNullForId('fp:$id')!;
        final above = (map.top + mapBottom) / 2 - map.center.dy;
        field.panCameraTo(
          at - Offset(0, above / field.graphController.cameraScale),
        );
        await pumpSettleBounded(tester);
        final node = tester.getCenter(
          find.byKey(TestIds.key(TestIds.graphNode(id))),
        );
        expect(node.dy, inExclusiveRange(map.top, mapBottom));
        return node;
      }

      await runE2eStep('a drag released on a person selects nobody', () async {
        final node = await showAboveSheet(bobId);
        final drag = await tester.startGesture(
          node,
          kind: PointerDeviceKind.mouse,
        );
        await drag.moveBy(const Offset(0, 30));
        await drag.moveBy(const Offset(0, 30));
        await drag.up();
        await pumpSettleBounded(tester);
        expect(composer.state.selected, isEmpty);
        expect(
          find.byKey(Key('constellation.composer.chip.$bobId')),
          findsNothing,
        );
      });

      await runE2eStep('a tap on a person shows their chip', () async {
        for (final id in [bobId, carolId]) {
          await tester.tapAt(await showAboveSheet(id));
          await pumpUntilVisible(
            tester,
            find.byKey(Key('constellation.composer.chip.$id')),
            label: 'recipient chip $id',
          );
        }
        expect(composer.state.selected, {bobId, carolId});
      });
    },
  );
}
