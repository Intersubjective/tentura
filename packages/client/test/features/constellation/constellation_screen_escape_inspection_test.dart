@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_post_preview_sheet.dart';
import 'package:tentura/features/graph/ui/widget/graph_person_context_panel.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import 'fixtures/field_caption_screen.dart';

const _anna = 'am';
const _ivan = 'in';
const _postId = 'Ppost00000001';
const _desktop = Size(1280, 800);

Finder get _personPanel => find.byType(GraphPersonContextPanel);
Finder get _postPreview => find.byType(ConstellationPostPreviewSheet);

/// Field response: two contacts at saved places and one Post by the first.
Map<String, dynamic> _wireField() {
  final now = DateTime.now().toUtc();
  final response = constellationFieldWire(
    now: now,
    viewerId: captionViewer.id,
    contacts: const {_anna: 'Anna', _ivan: 'Ivan'},
    phantoms: const [],
    anchors: [
      for (final (id, x, y) in [
        (captionViewer.id, 0.0, 0.0),
        (_anna, 0.0, -1.1),
        (_ivan, 0.8, -1.1),
      ])
        {
          '__typename': 'v2_ConstellationAnchor',
          'targetKind': 'PERSON',
          'targetId': id,
          'xUnits': x,
          'yUnits': y,
          'coordinateSpaceVersion': 1,
          'revision': '1',
          'placedAt': now.toIso8601String(),
        },
    ],
  );
  (response['constellationField'] as Map<String, dynamic>)['posts'] = [
    {
      '__typename': 'v2_ConstellationPost',
      'id': _postId,
      'authorId': _anna,
      'lastActivityAt': now.toIso8601String(),
      'expiresAt': null,
      'status': 0,
      'rootExcerpt': 'Meeting in the yard',
      'isPinned': false,
      'hiddenReachCount': 0,
      'coverThumb': null,
      'has_unread': false,
    },
  ];
  return response;
}

/// The whole Field screen over the loaded wire response.
Future<void> _withFieldScreen(
  WidgetTester tester,
  Size size,
  Future<void> Function(ConstellationCubit) check,
) => withCaptionScreen(tester, size, _wireField(), (cubit) async {
  cubit.dismissFieldHoldHint();
  await tester.pumpAndSettle();
  final graph = cubit.graphController;
  graph.zoomBy((size == kPhoneSurface ? 0.68 : 1.0) / graph.cameraScale);
  await tester.pumpAndSettle();
  await check(cubit);
});

Future<void> _tapPerson(
  WidgetTester tester,
  ConstellationCubit cubit,
  String id,
) async {
  final marker = find.byKey(TestIds.key(TestIds.graphNode(id)));
  expect(marker.hitTestable(), findsOneWidget);
  await tester.tap(marker);
  await tester.pumpAndSettle();
  expect(cubit.state.selectedPersonId, id);
  expect(_personPanel, findsOneWidget);
}

/// Where web leaves focus once the focused control is gone: nothing inside
/// the screen has it, so the map's own Escape shortcut cannot see the key.
Future<void> _focusRootScope(WidgetTester tester) async {
  FocusManager.instance.rootScope.requestScopeFocus();
  await tester.pump();
  expect(
    FocusManager.instance.primaryFocus,
    FocusManager.instance.rootScope,
  );
}

Future<void> _pressEscape(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
}

({Offset translation, double scale}) _camera(ConstellationCubit cubit) => (
  translation: cubit.graphController.sceneToViewportLocal(Offset.zero),
  scale: cubit.graphController.cameraScale,
);

void main() {
  setUpAll(loadBundledBodyFont);

  group('Field inspection: Escape with focus on the root scope', () {
    for (final size in [kPhoneSurface, _desktop]) {
      final name = '${size.width.toInt()}×${size.height.toInt()}';

      testWidgets('closes the person panel at $name', (tester) async {
        await _withFieldScreen(tester, size, (cubit) async {
          await _tapPerson(tester, cubit, _anna);
          await _focusRootScope(tester);

          await _pressEscape(tester);

          expect(cubit.state.selectedPersonId, isNull);
          expect(_personPanel, findsNothing);
        });
      });

      testWidgets('closes the person panel without moving the camera at $name', (
        tester,
      ) async {
        await _withFieldScreen(tester, size, (cubit) async {
          await _tapPerson(tester, cubit, _anna);
          await _focusRootScope(tester);
          final before = _camera(cubit);
          var fits = 0;
          void countFit() => fits++;
          cubit.fieldFitChanges.addListener(countFit);
          addTearDown(
            () => cubit.fieldFitChanges.removeListener(countFit),
          );

          await _pressEscape(tester);

          expect(_personPanel, findsNothing);
          expect(_camera(cubit), before);
          await tester.pump(const Duration(milliseconds: 600));
          expect(_camera(cubit), before);
          expect(fits, 0);
        });
      });
    }

    testWidgets(
      'closes a second person opened after the first was closed with ×',
      (tester) async {
        await _withFieldScreen(tester, kPhoneSurface, (cubit) async {
          await _tapPerson(tester, cubit, _anna);
          await tester.tap(
            find.byKey(TestIds.key(TestIds.graphPersonContextClose)),
          );
          await tester.pumpAndSettle();
          expect(cubit.state.selectedPersonId, isNull);
          expect(_personPanel, findsNothing);
          await _tapPerson(tester, cubit, _ivan);
          await _focusRootScope(tester);

          await _pressEscape(tester);

          expect(cubit.state.selectedPersonId, isNull);
          expect(_personPanel, findsNothing);
        });
      },
    );

    testWidgets('closes a Post preview', (tester) async {
      await _withFieldScreen(tester, kPhoneSurface, (cubit) async {
        expect(cubit.postById(_postId), isNotNull);
        cubit.selectRequest(_postId);
        await tester.pumpAndSettle();
        expect(_postPreview, findsOneWidget);
        await _focusRootScope(tester);

        await _pressEscape(tester);

        expect(cubit.state.selectedRequestId, isNull);
        expect(_postPreview, findsNothing);
      });
    });
  });
}
