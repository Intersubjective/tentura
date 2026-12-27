@TestOn('vm')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_responsive_scope.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_field_search_layout.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_person_search.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_viewport_overlay.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/field_framing_checks.dart';
import '../../support/field_toolbar_checks.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';

const _viewer = Profile(id: 'bob', displayName: 'Боб');
const _contacts = {
  'west': 'Александра Ильинична',
  'east': 'Константин Васильевич',
};
const _wide = Size(1280, 800);
final _viewport = find.byType(ConstellationViewportOverlay);

Map<String, dynamic> _response({required bool grouped}) {
  final now = DateTime.now().toUtc();
  final response = constellationFieldWire(
    now: now,
    viewerId: _viewer.id,
    phantoms: const [],
    contacts: _contacts,
    anchors: [
      for (final (id, x) in [(_viewer.id, 0.0), ('west', -1.0), ('east', 1.0)])
        {
          '__typename': 'v2_ConstellationAnchor',
          'targetKind': 'PERSON',
          'targetId': id,
          'xUnits': grouped ? x * 0.53 : x * 1.1,
          'yUnits': grouped ? x * 0.86 : 0.0,
          'coordinateSpaceVersion': 1,
          'revision': '1',
          'placedAt': now.toIso8601String(),
        },
    ],
  );
  if (!grouped) return response;
  final field = response['constellationField'] as Map<String, dynamic>;
  // The compact budget draws one satellite per person. Two more are grouped.
  field['requests'] = [
    for (final author in _contacts.keys)
      for (var i = 0; i < 3; i++)
        {
          '__typename': 'v2_ConstellationRequest',
          'id': '$author-$i',
          'pinState': null,
          'authorId': author,
          'title': 'Нужна лестница',
          'status': 0,
          'needs': <String>[],
          'primaryNeedSlug': null,
          'startAt': null,
          'endAt': null,
          'lastActivityAt': now.toIso8601String(),
          'addressLabel': null,
          'hasCoordinates': false,
          'isMine': false,
          'viewerHasActiveHelpOffer': false,
          'viewerIsRoomParticipant': true,
          'viewerHasForwardEdge': false,
          'forwardedById': null,
          'forwardedByName': null,
          'parentBeaconId': null,
          'helpOfferCount': 0,
          'coverSource': 0,
          'coverThumb': null,
          'has_unread': false,
        },
  ];
  return response;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 32; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> _field(
  WidgetTester tester,
  Future<void> Function(ConstellationCubit) check, {
  Size size = kPhoneSurface,
  bool grouped = true,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await withRemoteWire(
    {'ConstellationFieldFetch': _response(grouped: grouped)},
    [],
    (remote) async {
      final store = ConstellationStoreFixture(
        ConstellationRepository(remote),
        accountId: _viewer.id,
      );
      final cubit = store.createCubit(viewer: _viewer);
      try {
        final loaded = cubit.stream.firstWhere(
          (s) => s.status is StateIsSuccess,
        );
        unawaited(cubit.load());
        await tester.runAsync(
          () => loaded.timeout(const Duration(seconds: 10)),
        );
        await pumpConstellationBody(
          tester,
          cubit,
          size: size,
          arrangeV2Enabled: true,
          wrapBody: (body) => MediaQuery.fromView(
            view: tester.view,
            child: TenturaResponsiveScope(
              child: ConstellationFieldSearchLayout(
                child: Scaffold(
                  appBar: AppBar(
                    actions: const [ConstellationPersonSearchButton()],
                  ),
                  body: body,
                ),
              ),
            ),
          ),
        );
        // Let the actual view drive subsequent layouts, not a fixed test surface.
        await tester.binding.setSurfaceSize(null);
        await _settle(tester);
        expect(
          Localizations.localeOf(tester.element(_viewport)).languageCode,
          'ru',
        );
        final fit = find.byKey(TestIds.key(TestIds.constellationFitAll));
        await tester.tap(
          find.byKey(TestIds.key(TestIds.constellationCenterOnMe)),
        );
        await _settle(tester);
        final before = cubit.graphController.cameraScale;
        await tester.tap(fit);
        await _settle(tester);
        expect(cubit.graphController.cameraScale, lessThan(before));
        await check(cubit);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await cubit.close();
        await tester.pump();
      }
    },
  );
}

typedef _Camera = ({double scale, Offset translation});

_Camera _camera(ConstellationCubit cubit) {
  final graph = cubit.graphController;
  return (
    scale: graph.cameraScale,
    translation: graph.sceneToViewportLocal(Offset.zero),
  );
}

/// Keep the same initial phone canvas and viewport history as the test Field:
/// a desktop cold start lays out the scene around a different world origin.
/// Only this separate reference Field receives Fit All after each resize.
Future<Map<Size, _Camera>> _freshFits(
  WidgetTester tester,
  List<Size> sizes,
) async {
  final fits = <Size, _Camera>{};
  await _field(tester, (reference) async {
    for (final size in sizes) {
      tester.view.physicalSize = size;
      await _settle(tester);
      expect(reference.graphController.viewportSize!.width, size.width);
      final fit = find.byKey(TestIds.key(TestIds.constellationFitAll));
      expect(fit.hitTestable(), findsOneWidget);
      await tester.tap(fit);
      await _settle(tester);
      fits[size] = _camera(reference);
    }
  });
  return fits;
}

Future<void> _move(WidgetTester tester, ConstellationCubit cubit) async {
  final graph = cubit.graphController;
  final revision = graph.userCameraInputRevision.value;
  final scale = graph.cameraScale;
  await tester.dragFrom(
    tester.getCenter(_viewport) - const Offset(0, 100),
    const Offset(60, 40),
  );
  await _settle(tester);
  graph.zoomBy(1.6);
  await _settle(tester);
  expect(graph.userCameraInputRevision.value, greaterThan(revision));
  expect(graph.cameraScale, greaterThan(scale));
}

void main() {
  testWidgets(
    'Fit All includes the measured plate beyond each outer person body',
    (tester) async {
      await _field(tester, (cubit) async {
        expect(
          fieldFitViolations(
            tester,
            cubit,
            _contacts.keys.toList(),
            longNames: true,
            grouped: false,
          ),
          isEmpty,
        );
      }, grouped: false);
    },
  );
  for (final size in [kPhoneSurface, const Size(320, 568)]) {
    testWidgets(
      'Fit All keeps both wide edge names and grouped Requests inside the safe Field at $size RU',
      (tester) async {
        await _field(tester, (cubit) async {
          expect(cubit.overflowHiddenCountByAuthor, {'west': 2, 'east': 2});
          expect(
            fieldFitViolations(
              tester,
              cubit,
              _contacts.keys.toList(),
              longNames: true,
            ),
            isEmpty,
          );
        }, size: size);
      },
    );
  }
  testWidgets(
    'untouched Field tracks a fresh Fit All through wide and phone resizes',
    (tester) async {
      final fits = await _freshFits(tester, [_wide, kPhoneSurface]);
      await _field(tester, (cubit) async {
        final graph = cubit.graphController;
        final differences = <String>[];
        for (final entry in fits.entries) {
          final size = entry.key;
          final expected = entry.value;
          final before = _camera(cubit);
          tester.view.physicalSize = size;
          await _settle(tester);
          expect(graph.viewportSize!.width, size.width);
          final actual = _camera(cubit);
          if (actual == before) {
            differences.add('$size: resize left the camera unchanged');
          }
          final frame = tester
              .widget<ConstellationViewportOverlay>(_viewport)
              .frameHolder
              .frame!;
          final view = Offset.zero & graph.viewportSize!;
          final outside = [
            for (final id in fieldWorldPositions(cubit).keys)
              if (!view.contains(frame.bodies[id]!.topLeft) ||
                  !view.contains(frame.bodies[id]!.bottomRight))
                id,
          ];
          final translation =
              (actual.translation - expected.translation).distance;
          if ((actual.scale - expected.scale).abs() > expected.scale * 0.01) {
            differences.add(
              '$size: zoom ${actual.scale} instead of ${expected.scale}',
            );
          }
          if (translation > 8) {
            differences.add('$size: translation off by $translation px');
          }
          if (outside.isNotEmpty) {
            differences.add('$size: outside viewport $outside');
          }
        }
        expect(differences, isEmpty);
      });
    },
  );
  testWidgets(
    'resizing a panned and zoomed Field preserves zoom and the world centre instead of fitting',
    (tester) async {
      final wideFit = (await _freshFits(tester, [_wide]))[_wide]!;
      await _field(tester, (cubit) async {
        await _move(tester, cubit);
        final graph = cubit.graphController;
        Offset center() =>
            graph.viewportLocalToScene(graph.viewportSize!.center(Offset.zero));
        final before = center();
        final scale = graph.cameraScale;
        tester.view.physicalSize = _wide;
        await _settle(tester);
        expect(graph.viewportSize!.width, _wide.width);
        final moved = center();
        final resized = _camera(cubit);
        expect(resized.scale, scale);
        expect(resized.scale, isNot(closeTo(wideFit.scale, 0.001)));
        expect((moved - before).distance, lessThanOrEqualTo(8));
      });
    },
  );
  for (final search in [false, true]) {
    final overlay = search ? 'person search with its keyboard' : 'the keyboard';
    testWidgets(
      'opening and closing $overlay preserves fitted and user-owned Field cameras and positions',
      (tester) async {
        await _field(tester, (cubit) async {
          addTearDown(tester.view.resetViewInsets);
          var fits = 0;
          cubit.fieldFitChanges.addListener(() => fits++);
          final changes = <String>[];
          for (final moved in [false, true]) {
            if (moved) await _move(tester, cubit);
            final before = fieldWorldPositions(cubit);
            final scale = cubit.graphController.cameraScale;
            final fitCount = fits;
            void check(String phase) {
              final step = "${moved ? 'manual' : 'fitted'}: $phase";
              if (cubit.graphController.cameraScale != scale) {
                changes.add(
                  '$step scale $scale → ${cubit.graphController.cameraScale}',
                );
              }
              final world = fieldWorldPositions(cubit);
              if (!mapEquals(world, before)) {
                changes.add('$step positions $before → $world');
              }
              if (fits != fitCount) {
                changes.add('$step: ${fits - fitCount} new fits');
              }
            }

            if (search) {
              await tester.tap(fieldButton('search'));
              await _settle(tester);
              expect(fieldSearchInput, findsOneWidget);
              check('search open');
            }
            for (final bottom in [300.0, 0.0]) {
              tester.view.viewInsets = FakeViewPadding(bottom: bottom);
              await _settle(tester);
              check('bottom inset $bottom');
            }
            if (search) {
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
              await _settle(tester);
              expect(fieldSearchInput, findsNothing);
              check('search closed');
            }
          }
          expect(changes, isEmpty);
        });
      },
    );
  }
  testWidgets(
    'opening and dismissing a person sheet preserves Field scale and world positions',
    (tester) async {
      await _field(tester, (cubit) async {
        final before = fieldWorldPositions(cubit);
        final scale = cubit.graphController.cameraScale;
        await tester.tap(find.byKey(TestIds.key(TestIds.graphNode('west'))));
        await _settle(tester);
        final sheet = find.byKey(const Key('field.context_sheet.handle'));
        expect(sheet, findsOneWidget);
        final openScale = cubit.graphController.cameraScale;
        final openPositions = fieldWorldPositions(cubit);
        await tester.tap(
          find.byKey(TestIds.key(TestIds.graphPersonContextClose)),
        );
        await _settle(tester);
        expect(sheet, findsNothing);
        expect(openScale, scale);
        expect(openPositions, before);
        expect(cubit.graphController.cameraScale, scale);
        expect(fieldWorldPositions(cubit), before);
      });
    },
  );
}
