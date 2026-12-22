@TestOn('vm')
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_viewport_overlay.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/home_tab.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/person_sheet_test_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/typography_expectations.dart';
import 'fixtures/constellation_reference_fixture.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Алекс');
const _tolerance = 0.5;
final _hint = find.byKey(const Key('constellation.field_hold_hint'));

// The Field can keep animating chrome after the camera settles.
Future<void> _pumpFrames(WidgetTester tester) async {
  for (var i = 0; i < 32; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(tester.takeException(), isNull);
}

/// Measure the bodies the overlay actually drew, not the layout targets. The
/// hint is a sibling of the map; bring its screen rect into frame coordinates.
void _expectFramed(
  WidgetTester tester,
  ConstellationCubit cubit,
  Set<String> expected, {
  required String phase,
  required bool hintVisible,
}) {
  final overlay = find.byType(ConstellationViewportOverlay);
  final frame = tester
      .widget<ConstellationViewportOverlay>(overlay)
      .frameHolder
      .frame;
  expect(frame, isNotNull, reason: phase);
  expect(
    frame!.cameraRevision,
    cubit.graphController.cameraRevision.value,
    reason: '$phase: the frame must reflect the current camera',
  );
  final viewport = tester.getRect(overlay);
  final insets = cubit.fieldCameraViewportInsets(
    tester.element(overlay),
    contextPanelVisible: false,
  );
  final safe = insets.deflateRect(Offset.zero & viewport.size);
  expect(_hint, hintVisible ? findsOneWidget : findsNothing, reason: phase);
  final hint = hintVisible
      ? tester.getRect(_hint).shift(-viewport.topLeft)
      : null;
  if (hint != null) {
    expect(hint.isEmpty, isFalse);
    expect(hint.overlaps(Offset.zero & viewport.size), isTrue, reason: phase);
  }

  final people = frame.bodies.keys.where((id) => id.startsWith('fp:'));
  expect(
    people,
    unorderedEquals(expected),
    reason: '$phase: every person drawn',
  );
  final errors = <String>[];
  var maxOverlap = 0.0;
  for (final id in expected) {
    final body = frame.bodies[id]!;
    final overlap = hint?.intersect(body);
    if (overlap != null && !overlap.isEmpty) {
      maxOverlap = math.max(maxOverlap, overlap.height);
    }
    if (body.isEmpty ||
        !body.isFinite ||
        body.left < safe.left - _tolerance ||
        body.top < safe.top - _tolerance ||
        body.right > safe.right + _tolerance ||
        body.bottom > safe.bottom + _tolerance ||
        (overlap != null &&
            overlap.width > _tolerance &&
            overlap.height > _tolerance)) {
      errors.add('$phase: $id $body, safe=$safe, hint=$hint');
    }
  }
  // Keep the measurements available even on a tree with no obstruction.
  debugPrint(
    '$phase: outside=${errors.length}/${expected.length}, '
    'max vertical hint overlap=${maxOverlap.toStringAsFixed(2)} px',
  );
  expect(errors, isEmpty, reason: phase);
}

enum _Phase { firstEntry, fitAll, dismissHint }

Future<void> _checkFraming(
  WidgetTester tester,
  Size size,
  int count,
  _Phase phase,
) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);

  // One ring of direct contacts, no saved positions or other nodes.
  final contacts = {
    for (var i = 1; i < count; i++)
      'Upeer${i.toString().padLeft(8, '0')}': 'Друг $i',
  };
  final expected = {
    'fp:${_viewer.id}',
    for (final id in contacts.keys) 'fp:$id',
  };
  await withRemoteWire(
    {
      'ConstellationFieldFetch': constellationFieldWire(
        now: DateTime.utc(2026, 12, 1),
        viewerId: _viewer.id,
        contacts: contacts,
        phantoms: const [],
      ),
    },
    [],
    (remote) async {
      final store = ConstellationStoreFixture(
        ConstellationRepository(remote),
        accountId: _viewer.id,
      );
      final cubit = store.createCubit(viewer: _viewer);
      try {
        final loaded = cubit.stream.firstWhere(
          (state) => state.status is StateIsSuccess,
        );
        unawaited(cubit.load());
        await tester.runAsync(
          () => loaded.timeout(const Duration(seconds: 10)),
        );
        await pumpConstellationBody(
          tester,
          cubit,
          size: size,
          locale: const Locale('ru'),
          textScaler: const TextScaler.linear(1),
          stabilizeFieldChrome: false,
          wrapBody: (_) => personSheetHomeBranch(
            HomeTab.constellation,
            BlocProvider(
              create: (_) => HomeTabReselectCubit(),
              child: const ConstellationScreen(),
            ),
          ),
        );
        await _pumpFrames(tester);
        final input = cubit.graphController.userCameraInputRevision;
        expect(input.value, 0);
        expect(_hint, findsOneWidget);
        // These actions select the frame to measure, not a touch-target test.
        switch (phase) {
          case _Phase.firstEntry:
            break;
          case _Phase.fitAll:
            // The camera may already be at the exact fit, in which case
            // applying that same transform need not advance its revision.
            final fit = find.byKey(TestIds.key(TestIds.constellationFitAll));
            expect(tester.widget<IconButton>(fit).onPressed, isNotNull);
            await tester.tap(fit);
            await _pumpFrames(tester);
          case _Phase.dismissHint:
            final ok = L10n.of(tester.element(_hint))!.buttonOk;
            await tester.tap(
              find.descendant(
                of: _hint,
                matching: find.widgetWithText(TextButton, ok),
              ),
            );
            await _pumpFrames(tester);
            expect(input.value, 0);
        }
        _expectFramed(
          tester,
          cubit,
          expected,
          phase: '${_dimensions(size)} ${phase.name}',
          hintVisible: phase != _Phase.dismissHint,
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await cubit.close();
        await tester.pump();
      }
    },
  );
}

String _dimensions(Size size) => '${size.width.toInt()}x${size.height.toInt()}';

void main() {
  setUpAll(loadBundledBodyFont);
  for (final count in [5, 60]) {
    for (final size in [kPhoneSurface, const Size(320, 568)]) {
      final portrait = '$count people at ${_dimensions(size)} RU';
      // Each action starts from a fresh account. Fit-all must never repair
      // the camera before we measure first entry or dismissal alone.
      testWidgets(
        'First entry frames $portrait clear of the hold hint',
        (tester) => _checkFraming(tester, size, count, _Phase.firstEntry),
      );
      testWidgets(
        'Fit-all frames $portrait with the hold hint visible',
        (tester) => _checkFraming(tester, size, count, _Phase.fitAll),
      );
      testWidgets(
        'Dismissing the hold hint keeps $portrait framed',
        (tester) => _checkFraming(tester, size, count, _Phase.dismissHint),
      );
    }
  }
}
