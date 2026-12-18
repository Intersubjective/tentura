import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_tag_magnet_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_state.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_magnet_layer.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:web/web.dart' as web;

import '../test/support/field_magnet_gestures.dart';
import 'support/browser_graphql_transport_probe.dart';
import 'support/e2e_test_helpers.dart';
import 'support/field_viewer_reload.dart';

// Chrome may reserve some of the requested window for its own UI. Emulate
// the same logical viewport in the driver and the hard-reloaded document.
Size _window() {
  if (web.window.outerWidth >= 1000) return const Size(1440, 900);
  return web.window.outerHeight < 620
      ? const Size(320, 568)
      : const Size(375, 667);
}

Future<void> _waitForSaved(
  WidgetTester tester,
  Map<String, Offset> expected,
) async {
  final api = GetIt.I<ConstellationTagMagnetCase>();
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  while (true) {
    await tester.pump(const Duration(milliseconds: 250));
    final saved = await api.list().timeout(const Duration(seconds: 5));
    if (saved.length == expected.length &&
        saved.every((m) {
          final point = expected[m.tagId];
          if (point == null) return false;
          final units = constellationPointToV1Anchor((
            x: point.dx,
            y: point.dy,
          ));
          return (units.xUnits - m.xUnits).abs() < 1e-6 &&
              (units.yUnits - m.yUnits).abs() < 1e-6;
        })) {
      return;
    }
    if (DateTime.now().isAfter(deadline)) {
      fail('Expected saved positions $expected, got $saved');
    }
  }
}

const first = 'Sky';
const second = 'Sea';
const _upsert = 'ConstellationTagMagnetUpsert';

Future<({String viewer, String a, String b})> _open(
  WidgetTester tester,
  Size size,
  String locale,
) async {
  e2eDrainExceptions = false;
  tester.view.physicalSize = size * tester.view.devicePixelRatio;
  addTearDown(tester.view.resetPhysicalSize);
  await launchApp(app.main);
  final fixture = await bootstrapWitnessFixture(
    runId: uniqueRunId('magnet-drag'),
  );
  await loginAs(tester, fixture.aliceEmail);
  final settings = GetIt.I<SettingsCubit>();
  final previous = settings.state.localePreference;
  addTearDown(() => settings.setLocalePreference(previous));
  await settings.setLocalePreference(locale);
  final a = await createPersonTagWithMembers(
    name: first,
    personIds: [fixture.bobUserId],
  );
  final b = await createPersonTagWithMembers(
    name: second,
    personIds: [fixture.carolUserId],
  );
  await GetIt.I<PeopleTagsCase>().load();
  await openConstellation(tester);
  await setConstellationViewMode(tester, ConstellationViewMode.map);
  final cubit = readConstellationCubit(tester);
  final graph = cubit.graphController;
  await pumpUntil(
    tester,
    () =>
        cubit.fieldInitialFrameCompletedForTest &&
        !graph.isLayoutSettling &&
        finderHasMatch(fieldRowChip(first)) &&
        finderHasMatch(fieldRowChip(second)),
    label: 'two own tags on a framed Field',
  );
  cubit.dismissFieldHoldHint();
  await pumpBounded(tester);
  final context = tester.element(find.byType(ConstellationBody));
  expect(MediaQuery.sizeOf(context), size);
  expect(Localizations.localeOf(context).languageCode, locale);
  expect(cubit.tagMagnets, isEmpty);
  return (viewer: fixture.aliceUserId, a: a, b: b);
}

Future<void> main() async {
  if (isFieldInspection) return launchFieldInspection();
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Exercise every logical size in a fresh session even when the runner is
  // launched with just one Chrome window dimension.
  for (final (size, locale) in const [
    (Size(320, 568), kLocalePreferenceRu),
    (Size(375, 667), kLocalePreferenceRu),
    (Size(1440, 900), kLocalePreferenceEn),
  ]) {
    testWidgets(
      'two direct outward row drags survive hard reload at $size $locale',
      (tester) async {
        final (:viewer, :a, :b) = await _open(tester, size, locale);
        final cubit = readConstellationCubit(tester);
        final graph = cubit.graphController;
        final map = tester.getRect(find.byType(ConstellationTagMagnetLayer));
        final kind = size.width < 600
            ? PointerDeviceKind.touch
            : PointerDeviceKind.mouse;
        final expected = <String, Offset>{};
        final network = BrowserGraphqlTransportProbe()..install();
        addTearDown(network.dispose);
        for (final (name, id, point) in [
          (first, a, map.topLeft + const Offset(105, 105)),
          (second, b, map.bottomRight - const Offset(105, 85)),
        ]) {
          final row = fieldRowChip(name);
          await tester.ensureVisible(row);
          await pumpBounded(tester);
          expected[id] = graph.globalToScene(point)!;
          final drag = await dragFieldTag(tester, row, point, kind: kind);
          await drag.up();
          await pumpBounded(tester);
        }
        // Inspect a real reload even when a gesture produced no write. Check
        // both the original and the reloaded Field against the pointer points.
        final dropped = cubit.tagMagnets;
        await _waitForSaved(tester, dropped);
        final inspection = FieldViewerReload(
          size,
          locale,
          inspectMagnets: true,
        );
        addTearDown(inspection.close);
        final snapshot = await inspection.reload(viewer);
        expect(
          snapshot['saved'],
          2,
          reason:
              'two direct row drops must persist before reload at $size $locale',
        );
        expect(
          network.entries.where((e) => e['operation'] == _upsert),
          hasLength(2),
        );
        expect(dropped, hasLength(2));
        expect(snapshot['chips'], unorderedEquals([first, second]));
        final positions = snapshot['positions'] as Map<String, dynamic>;
        expect(positions, hasLength(2));
        for (final entry in expected.entries) {
          expect((dropped[entry.key]! - entry.value).distance, lessThan(1));
          final xy = (positions[entry.key] as List<dynamic>).cast<num>();
          final actual = Offset(xy.first.toDouble(), xy.last.toDouble());
          expect(
            (actual - entry.value).distance,
            lessThan(1),
            reason: 'restored scene point of ${entry.key}',
          );
        }
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
  final size = _window();
  final phone = size.width < 600;
  final locale = phone ? kLocalePreferenceRu : kLocalePreferenceEn;
  testWidgets(
    'a rejected first placement disappears and a rejected drag restores the saved label at $size $locale',
    (tester) async {
      final (:a, :b, viewer: _) = await _open(tester, size, locale);
      final cubit = readConstellationCubit(tester);
      final graph = cubit.graphController;
      final map = tester.getRect(find.byType(ConstellationTagMagnetLayer));
      final network = BrowserGraphqlTransportProbe()..install();
      addTearDown(network.dispose);
      final kind = phone ? PointerDeviceKind.touch : PointerDeviceKind.mouse;
      final origin = map.topLeft + const Offset(105, 105);
      final destination = map.bottomRight - const Offset(105, 85);
      final row = fieldRowChip(first);
      await tester.ensureVisible(row);
      await pumpBounded(tester);
      final initial = await dragFieldTag(
        tester,
        row,
        origin,
        kind: kind,
        hold: true,
      );
      await initial.up();
      await pumpBounded(tester);
      final saved = cubit.tagMagnets;
      expect(saved.keys, [a]);
      await _waitForSaved(tester, saved);
      for (final moving in [false, true]) {
        final id = moving ? a : b;
        final label = fieldMagnet(moving ? first : second);
        final source = moving ? label : fieldRowChip(second);
        if (!moving) await tester.ensureVisible(source);
        await pumpBounded(tester);
        final original = tester.getCenter(fieldMagnet(first));
        final target = graph.globalToScene(destination)!;
        network
          ..clear()
          ..invalidateNextMagnetWrite();
        Iterable<Map<String, dynamic>> writes() =>
            network.entries.where((e) => e['operation'] == _upsert);
        try {
          final drag = await dragFieldTag(
            tester,
            source,
            destination,
            kind: kind,
            hold: !moving,
          );
          await drag.up();
          await pumpBounded(tester);
          expect(
            writes(),
            hasLength(1),
            reason:
                'single ${moving ? "move" : "placement"} upsert for rejection',
          );
          expect(writes().single['variables'], containsPair('tagId', id));
          await pumpUntil(
            tester,
            () => writes().single['response'] != null,
            label: 'QA server responds to magnet write',
          );
          expect(
            writes().single['response'],
            containsPair('errors', isNotEmpty),
          );
          expect(writes().single['completed'], isFalse);
          expect(cubit.tagMagnets[id], target);
          expect(label.hitTestable(), findsOneWidget);
          if (moving) expect(tester.getCenter(label), isNot(original));
        } finally {
          network.release();
        }
        await pumpUntil(
          tester,
          () =>
              writes().any(
                (e) => e['failed'] == true && e['completed'] == true,
              ) &&
              cubit.tagMagnets.length == 1 &&
              cubit.tagMagnets[a] == saved[a],
          label: 'rollback after GraphQL rejection',
        );
        await pumpBounded(tester, frames: 12);
        expect(cubit.tagMagnets, saved);
        expect(fieldMagnet(second), findsNothing);
        expect(fieldMagnet(first).hitTestable(), findsOneWidget);
        if (moving) {
          expect((tester.getCenter(label) - original).distance, lessThan(1));
        }
        await _waitForSaved(tester, saved);
        expect(writes(), hasLength(1));
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
  if (phone) {
    testWidgets(
      'panning hides a magnet and returning restores its label, Remove and drag at $size $locale',
      (tester) async {
        final (:a, b: _, viewer: _) = await _open(tester, size, locale);
        final cubit = readConstellationCubit(tester);
        final graph = cubit.graphController;
        final map = tester.getRect(find.byType(ConstellationTagMagnetLayer));
        final row = fieldRowChip(first);
        await tester.ensureVisible(row);
        await pumpBounded(tester);
        final start = map.topLeft + const Offset(110, 110);
        final initial = graph.globalToScene(start)!;
        final place = await dragFieldTag(tester, row, start, hold: true);
        await place.up();
        await pumpBounded(tester);
        await _waitForSaved(tester, {a: initial});
        final label = fieldMagnet(first);
        final remove = L10n.of(tester.element(label))!.buttonRemove;
        await panMagnetAwayAndBack(
          tester,
          label,
          remove,
          () => graph.sceneToViewportLocal(initial),
        );
        expect(cubit.tagMagnets, {a: initial});
        final target = map.bottomRight - const Offset(110, 110);
        final moved = graph.globalToScene(target)!;
        final drag = await dragFieldTag(tester, label, target);
        await drag.up();
        await pumpBounded(tester);
        expect(cubit.tagMagnets, {a: moved});
        await _waitForSaved(tester, {a: moved});
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
  testWidgets(
    'menu actions, interrupted gestures and repositioned magnets through route return at $size $locale',
    (tester) async {
      final (:a, :b, viewer: _) = await _open(tester, size, locale);
      final cubit = readConstellationCubit(tester);
      final graph = cubit.graphController;
      final context = tester.element(find.byType(ConstellationBody));
      final l10n = L10n.of(context)!;
      final map = tester.getRect(find.byType(ConstellationTagMagnetLayer));
      final kind = phone ? PointerDeviceKind.touch : PointerDeviceKind.mouse;
      final row = fieldRowChip(first);
      await tester.ensureVisible(row);
      await pumpBounded(tester);
      if (phone) {
        final before = tester.getCenter(row);
        final offset = tagRowScrollOffset(tester, row);
        await tester.drag(row, const Offset(-110, 0));
        await pumpBounded(tester);
        expect(tester.getCenter(row).dx, lessThan(before.dx));
        expect(tagRowScrollOffset(tester, row), greaterThan(offset));
        expect(cubit.tagMagnets, isEmpty);
        await tester.ensureVisible(row);
        await pumpBounded(tester);
        await holdTagWithinSlop(tester, row);
        await pumpBounded(tester, frames: 10);
        expect(cubit.tagMagnets, isEmpty);
        expect(
          find.text(l10n.constellationPlaceAsMagnet).hitTestable(),
          findsOneWidget,
        );
        await tester.tapAt(const Offset(5, 5));
        await pumpBounded(tester, frames: 10);
      }
      await chooseMagnetAction(tester, row, l10n.constellationPlaceAsMagnet);
      await pumpBounded(tester);
      expect(cubit.tagMagnets.keys, [a]);
      await _waitForSaved(tester, cubit.tagMagnets);
      await chooseMagnetAction(tester, fieldMagnet(first), l10n.buttonRemove);
      await pumpBounded(tester);
      expect(cubit.tagMagnets, isEmpty);
      await _waitForSaved(tester, {});

      Future<void> interrupt(Finder from) async {
        final before = cubit.tagMagnets;
        for (final pinch in [false, true]) {
          final drag = await dragFieldTag(
            tester,
            from,
            map.topLeft + const Offset(115, 95),
            hold: !pinch,
          );
          if (pinch) {
            final other = await tester.startGesture(
              map.centerLeft + const Offset(45, 0),
            );
            await other.moveBy(const Offset(20, 0));
            await drag.moveBy(const Offset(20, 15));
            await other.up();
            await drag.up();
          } else {
            await drag.cancel();
          }
          await pumpBounded(tester);
          expect(cubit.tagMagnets, before);
          expect(find.bySubtype<PopupMenuItem<dynamic>>(), findsNothing);
          await _waitForSaved(tester, before);
        }
      }

      final expected = <String, Offset>{};
      Future<void> drop(
        Finder from,
        String id,
        Offset point, {
        bool hold = false,
      }) async {
        expected[id] = graph.globalToScene(point)!;
        final drag = await dragFieldTag(
          tester,
          from,
          point,
          kind: kind,
          hold: hold,
        );
        await drag.up();
        await pumpBounded(tester);
        expect(cubit.tagMagnets.keys, unorderedEquals(expected.keys));
        for (final entry in expected.entries) {
          expect(
            (cubit.tagMagnets[entry.key]! - entry.value).distance,
            lessThan(1),
          );
        }
        await _waitForSaved(tester, expected);
      }

      await tester.ensureVisible(row);
      await pumpBounded(tester);
      await drop(row, a, map.topLeft + const Offset(105, 85), hold: true);
      final otherRow = fieldRowChip(second);
      await tester.ensureVisible(otherRow);
      await pumpBounded(tester);
      await drop(
        otherRow,
        b,
        map.bottomRight - const Offset(105, 85),
        hold: true,
      );
      for (final (name, id) in [(first, a), (second, b)]) {
        await chooseMagnetAction(
          tester,
          fieldMagnet(name),
          l10n.buttonRemove,
          secondary: true,
        );
        expected.remove(id);
        await pumpBounded(tester);
        expect(cubit.tagMagnets, expected);
        await _waitForSaved(tester, expected);
      }
      await tester.ensureVisible(row);
      await pumpBounded(tester);
      if (phone) await interrupt(row);
      await drop(row, a, map.center);
      final placed = fieldMagnet(first);
      expect(placed.hitTestable(), findsOneWidget);
      if (phone) {
        await interrupt(placed);
        final edge = map.deflate(8);
        for (final point in [
          edge.centerRight,
          edge.centerLeft,
          edge.topCenter,
          edge.bottomCenter,
        ]) {
          await drop(placed, a, point);
          expect(placed.hitTestable(), findsOneWidget);
          final control = tester.getRect(magnetControl(placed));
          expect(map.intersect(control), control);
          expect(
            find.byTooltip(l10n.buttonRemove).hitTestable(),
            findsOneWidget,
          );
        }
      }
      await drop(placed, a, map.topLeft + const Offset(105, 85));
      await tester.ensureVisible(otherRow);
      await pumpBounded(tester);
      await drop(
        otherRow,
        b,
        map.bottomRight - const Offset(105, 85),
        hold: phone,
      );
      expect(fieldMagnet(second).hitTestable(), findsOneWidget);
      await goToPath(tester, kPathMyWork);
      await pumpBounded(tester);
      expect(find.byType(ConstellationBody), findsNothing);
      await openConstellation(tester);
      await pumpUntil(
        tester,
        () => readConstellationCubit(tester).tagMagnets.length == 2,
        label: 'return restores both magnets',
      );
      for (final entry in expected.entries) {
        expect(
          (readConstellationCubit(tester).tagMagnets[entry.key]! - entry.value)
              .distance,
          lessThan(1),
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
