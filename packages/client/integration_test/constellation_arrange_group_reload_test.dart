import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_state.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:web/web.dart' as web;

import '../test/features/constellation/fixtures/constellation_field_test_harness.dart';
import 'support/e2e_test_helpers.dart';
import 'support/field_viewer_reload.dart';

Future<void> main() async {
  if (isFieldInspection) return launchFieldInspection();
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final wide = web.window.outerWidth >= 1000;
  final size = wide
      ? const Size(1440, 900)
      : web.window.outerHeight < 620
      ? const Size(320, 568)
      : const Size(375, 667);
  final locale = wide ? kLocalePreferenceEn : kLocalePreferenceRu;
  testWidgets(
    'Arrange touch at $size $locale: the group survives reload and dragging an outsider starts a new group',
    (tester) async {
      e2eDrainExceptions = false;
      final viewport =
          '${size.width.toInt()}x${size.height.toInt()} ${locale.toUpperCase()}';
      final outcomes = <String, String>{};
      binding.reportData = {'Arrange sibling matrix': outcomes};
      Future<void> step(
        String input,
        String action,
        Future<void> Function() body,
      ) async {
        final row = '$viewport | $input | $action';
        try {
          await runE2eStep(row, body);
          outcomes[row] = 'PASS';
        } catch (error) {
          outcomes[row] = 'FAIL';
          fail('Arrange sibling matrix: $outcomes\n$error');
        }
      }

      tester.view.physicalSize = size * tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
      await launchApp(app.main);
      final f = await bootstrapWitnessFixture(
        runId: uniqueRunId('arrange-touch'),
      );
      await loginAs(tester, f.aliceEmail);
      final settings = GetIt.I<SettingsCubit>();
      final previous = settings.state.localePreference;
      addTearDown(() => settings.setLocalePreference(previous));
      await settings.setLocalePreference(locale);
      final a = f.bobUserId;
      final b = f.carolUserId;
      final c = f.eveUserId;
      for (final (id, x, y) in [
        (a, -1.0, -0.8),
        (b, 1.0, -0.8),
        (c, 0.0, 1.1),
      ]) {
        await userSubscribe(id);
        await upsertConstellationAnchor(
          targetKind: 'PERSON',
          targetId: id,
          xUnits: x,
          yUnits: y,
        );
      }
      await openConstellation(tester);
      await setConstellationViewMode(tester, ConstellationViewMode.map);
      final field = readConstellationCubit(tester);
      final graph = field.graphController;
      const person = ConstellationAnchorTarget.person;
      await pumpUntil(
        tester,
        () =>
            field.fieldInitialFrameCompletedForTest &&
            !graph.isLayoutSettling &&
            [a, b, c].every((id) => field.isAnchored(person(id))),
        label: 'three pinned people',
      );
      field.dismissFieldHoldHint();
      final selection = tester.constellationSelectionUnderTest();
      await pumpBounded(tester);
      await step('touch', 'Arrange control and two selected people', () async {
        Future<void> tap(Finder control) async {
          await pumpUntilVisible(tester, control.hitTestable());
          await tester.tap(control);
          await pumpBounded(tester);
        }

        expect(selection.state.arranging, isFalse);
        await tap(find.byKey(const Key('constellation.camera.arrange')));
        expect(selection.state.arranging, isTrue);
        await tap(find.byKey(const Key('constellation.arranging.select')));
        for (final id in [a, b]) {
          await tap(find.byKey(TestIds.key(TestIds.graphNode(id))));
        }
        expect(selection.state.targets, {person(a), person(b)});
      });
      final context = tester.element(find.byType(ConstellationBody));
      expect(MediaQuery.sizeOf(context), size);
      expect(Localizations.localeOf(context).languageCode, locale);
      Offset scene(String id) {
        final point = graph.renderSnapshot.resolvePosition('fp:$id')!;
        return Offset(point.x, point.y);
      }

      Future<void> drag(String id, Offset step) async {
        final marker = find.byKey(TestIds.key(TestIds.graphNode(id)));
        expect(marker.hitTestable(), findsOneWidget);
        final gesture = await tester.startGesture(tester.getCenter(marker));
        for (var i = 0; i < 8; i++) {
          await gesture.moveBy(step);
          await tester.pump(const Duration(milliseconds: 16));
        }
        await gesture.up();
        await pumpBounded(tester);
      }

      final start = {
        for (final id in [a, b, c]) id: scene(id),
      };
      late Map<String, Offset> dropped;
      await step('touch', 'group moves once; outsider stays put', () async {
        await drag(a, const Offset(7, 5));
        await pumpUntil(
          tester,
          () => field.canUndoArrangement,
          label: 'group move acknowledged',
        );
        dropped = {
          for (final id in [a, b, c]) id: scene(id),
        };
        final delta = dropped[a]! - start[a]!;
        expect(delta.distance, greaterThan(10));
        expect(dropped[b]! - start[b]!, within(distance: 0.5, from: delta));
        expect(dropped[c], within(distance: 0.5, from: start[c]!));
        expect(selection.state.targets, {person(a), person(b)});
        expect(selection.state.arranging, isTrue);
      });
      await step(
        'reload',
        'dropped positions and relative offsets persist',
        () async {
          final inspection = FieldViewerReload(
            size,
            locale,
            inspectPeople: true,
          );
          addTearDown(inspection.close);
          final data = await inspection.reload(f.aliceUserId);
          final positions = data['positions'] as Map<String, dynamic>;
          for (final id in [a, b, c]) {
            final xy = (positions[id] as List).cast<num>();
            expect(
              Offset(xy.first.toDouble(), xy.last.toDouble()),
              within(distance: 0.5, from: dropped[id]!),
            );
          }
        },
      );
      if (wide) {
        FocusNode markerFocus(String id) => tester
            .widget<FocusableActionDetector>(
              find
                  .ancestor(
                    of: find.byKey(TestIds.key(TestIds.graphNode(id))),
                    matching: find.byType(FocusableActionDetector),
                  )
                  .first,
            )
            .focusNode!;
        final first = markerFocus(a);
        await step('keyboard', 'Right changes focus only', () async {
          first.requestFocus();
          await pumpBounded(tester);
          expect(first.hasPrimaryFocus, isTrue);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await pumpBounded(tester);
          expect(markerFocus(b).hasPrimaryFocus, isTrue);
          for (final id in [a, b, c]) {
            expect(scene(id), within(distance: 0.5, from: dropped[id]!));
          }
        });
        await step('keyboard', 'Shift+Right moves the focused group', () async {
          first.requestFocus();
          await pumpBounded(tester);
          expect(first.hasPrimaryFocus, isTrue);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
          await pumpBounded(tester);
          final step = scene(a) - dropped[a]!;
          expect(
            step.dx,
            greaterThan(0),
            reason: 'Shift+Right moves the focused group',
          );
          expect(step.dy, closeTo(0, 0.5));
          expect(scene(b) - dropped[b]!, within(distance: 0.5, from: step));
          expect(scene(c), within(distance: 0.5, from: dropped[c]!));
        });
      }
      await step('touch', 'outsider replaces working group', () async {
        await drag(c, const Offset(-6, -4));
        expect((scene(c) - start[c]!).distance, greaterThan(10));
        expect(selection.state.targets, {
          person(c),
        }, reason: 'touch drag replaces the Arrange group');
        expect(selection.state.arranging, isTrue);
      });
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
