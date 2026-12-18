@TestOn('vm')
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_tag_lens_cubit.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../../integration_test/support/field_tag_menu.dart';
import '../../support/constellation_tag_hull_drag_harness.dart';
import 'fixtures/field_choose_caller.dart';
import 'fixtures/field_tag_hull.dart';

const _other = 'Мастерская';

Future<void> _action(WidgetTester tester, String label) async {
  final item = find.text(label);
  expect(item, findsOneWidget);
  await tester.ensureVisible(item);
  await tester.pumpAndSettle();
  await tester.tap(item);
  await tester.pumpAndSettle();
}

Offset _camera(WidgetTester tester) => MatrixUtils.transformPoint(
  tester
      .widget<InteractiveViewer>(find.byType(InteractiveViewer))
      .transformationController!
      .value,
  Offset.zero,
);

Future<Offset> _pan(
  WidgetTester tester,
  Offset point,
  PointerDeviceKind kind,
) async {
  final pan = await tester.startGesture(point, kind: kind);
  for (var i = 0; i < 6; i++) {
    await pan.moveBy(const Offset(8, 4));
    await tester.pump(const Duration(milliseconds: 16));
  }
  final before = _camera(tester);
  await pan.moveBy(const Offset(20, 10));
  await tester.pump(const Duration(milliseconds: 16));
  final delta = _camera(tester) - before;
  expect(hullLayer(tester).liftedTagId, isNull);
  expect(tagMenuFaces, findsNothing);
  await tester.pump(const Duration(milliseconds: 150));
  await pan.up();
  await flushHullDragWrites(tester);
  expect(hullLayer(tester).liftedTagId, isNull);
  expect(tagMenuFaces, findsNothing);
  return delta;
}

void main() {
  for (final selected in [false, true]) {
    testWidgets(
      'overlap opens the ${selected ? 'selected earlier' : 'later unselected'} tag, but a member opens the person',
      (tester) async {
        await withTagMenuField(tester, (h) async {
          if (selected) {
            await tester.tap(fieldTagChip(hullTagName));
            await tester.pumpAndSettle();
            expect(h.lens.state.selectedOwn, {'tag-a'});
          }
          await openHullMenu(
            tester,
            hullInterior(tester, h, overlap: true),
            selected ? hullTagName : _other,
          );
          expect(tagMenuTitle(selected ? _other : hullTagName), findsNothing);
          expect(h.cubit.state.tagView, isNull);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          await tester.tap(hullNode('ann'));
          await pumpHullDragFrames(tester);
          expect(h.cubit.state.selectedPersonId, 'ann');
          expect(tagMenuFaces, findsNothing);
        }, overlapping: true);
      },
    );
  }

  for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
    testWidgets(
      'Browse ${kind.name}: dragging pans only; tapping the translated interior opens the menu',
      (tester) async {
        await withTagMenuField(tester, (h) async {
          final graph = h.cubit.graphController;
          Map<String, Offset?> positions() => {
            for (final id in graph.renderSnapshot.topology.nodesById.keys)
              id: graph.getPositionOrNullForId(id),
          };
          final before = positions();
          final delta = await _pan(tester, hullInterior(tester, h), kind);
          expect((delta - const Offset(20, 10)).distance, lessThan(0.5));
          expect(positions(), before);
          expect(h.server.applies, isEmpty);
          expect(h.membershipBatches, isEmpty);
          expect(h.selection.state.arranging, isFalse);
          await openHullMenu(tester, hullInterior(tester, h), hullTagName);
        });
      },
    );
  }

  testWidgets(
    '375×667 RU: a five-member label opens three faces, overflow and the on-Field count',
    (tester) async {
      await withHullDragField(
        tester,
        (h) async {
          const name = 'Тег tag-a';
          final label = fieldHullLabel(name);
          expect(label.hitTestable(), findsOneWidget);
          await openHullMenu(tester, tester.getCenter(label), name);
          expect(
            find.descendant(
              of: tagMenuFaces,
              matching: find.byType(TenturaAvatar),
            ),
            findsNWidgets(3),
          );
          expect(
            find.descendant(of: tagMenuFaces, matching: find.text('+2')),
            findsOneWidget,
          );
          final menuRoute = ModalRoute.of(tester.element(tagMenuFaces));
          expect(
            find.byElementPredicate(
              (e) =>
                  e.widget is Text &&
                  RegExp(
                    r'(^|\D)5(\D|$)',
                  ).hasMatch((e.widget as Text).data ?? '') &&
                  ModalRoute.of(e) == menuRoute,
            ),
            findsWidgets,
          );
          expect(tester.takeException(), isNull);
        },
        arranging: false,
        tagMembers: const {
          'tag-a': [...hullDragPeople, 'hidden'],
        },
        unreachablePeerIds: const ['hidden'],
      );
    },
  );

  for (final key in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.space,
    null,
  ]) {
    testWidgets(
      'each hull has a separate label; ${key?.keyLabel ?? 'mouse click'} opens that label’s tag',
      (tester) async {
        await withTagMenuField(tester, (h) async {
          final label = fieldHullLabel(hullTagName);
          expect(label, findsOneWidget);
          expect(fieldHullLabel(_other), findsOneWidget);
          if (key == null) {
            await tester.tap(label, kind: PointerDeviceKind.mouse);
          } else {
            final focus = Focus.of(tester.element(label))..requestFocus();
            await tester.pump();
            expect(focus.hasPrimaryFocus, isTrue);
            await tester.sendKeyEvent(key);
          }
          await tester.pumpAndSettle();
          expect(tagMenuTitle(hullTagName), findsOneWidget);
          expect(tagMenuFaces, findsOneWidget);
        }, overlapping: true);
      },
    );
  }

  testWidgets(
    'Select visible members replaces unrelated targets and skips contacts absent from the map',
    (tester) async {
      await withTagMenuField(
        tester,
        (h) async {
          h.selection.addAll([ConstellationAnchorTarget.person('eve')]);
          await tester.pumpAndSettle();
          expect(hullNode('hidden'), findsNothing);
          final label = fieldHullLabel('Тег tag-a');
          expect(label, findsOneWidget);
          await openHullMenu(tester, tester.getCenter(label), 'Тег tag-a');
          await _action(tester, 'Select visible members');
          expect(
            h.selection.state.targets,
            unorderedEquals([
              for (final id in hullDragMembers)
                ConstellationAnchorTarget.person(id),
            ]),
          );
        },
        members: const {
          'tag-a': [...hullDragMembers, 'hidden'],
        },
        unreachable: const ['hidden'],
      );
    },
  );

  testWidgets('Filter toggles the same lens and chip on and off', (
    tester,
  ) async {
    await withTagMenuField(tester, (h) async {
      for (final selected in [true, false]) {
        await openHullMenu(tester, hullInterior(tester, h), hullTagName);
        await _action(tester, 'Filter');
        expect(h.lens.state.selectedOwn, {if (selected) 'tag-a'});
        expect(
          tester.widget<PersonTagChip>(fieldTagChip(hullTagName)).selected,
          selected,
        );
      }
    });
  });

  testWidgets('Membership edits the top tag in the people sheet', (
    tester,
  ) async {
    await withTagMenuField(tester, (h) async {
      await openHullMenu(
        tester,
        hullInterior(tester, h, overlap: true),
        _other,
      );
      await _action(tester, 'Membership');
      expect(find.byKey(const Key('add-people-search')), findsOneWidget);
      final dan = find.widgetWithText(CheckboxListTile, 'Денис');
      expect(tester.widget<CheckboxListTile>(dan).value, isTrue);
      await tester.tap(dan);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await flushHullDragWrites(tester);
      expect(h.membershipBatches, [
        [
          {'tagId': 'tag-b', 'personId': 'dan', 'op': 'remove', 'source': 0},
        ],
      ]);
      expect(h.server.applies, isEmpty);
    }, overlapping: true);
  });

  for (final mode in ['Browse', 'composing', 'tag view']) {
    testWidgets('$mode label offers Magnet only when placement is supported', (
      tester,
    ) async {
      await withTagMenuField(tester, (h) async {
        if (mode == 'composing') {
          h.cubit.enterComposing(
            draftCentre: hullDragInitialScene('eve'),
            candidateIds: hullDragPeople.toSet(),
            selectedIds: const {},
            onToggle: (_) {},
          );
          expect(h.cubit.state.isComposing, isTrue);
        } else if (mode == 'tag view') {
          h.cubit.enterTagView(
            filter: const ConstellationTagFilter(selectedOwn: {'tag-a'}),
            ownTagIdsOf: GetIt.I<PeopleTagsCase>().tagsOfPerson,
          );
          expect(h.cubit.state.tagView, isNotNull);
        }
        await tester.pumpAndSettle();
        final label = fieldHullLabel(hullTagName);
        expect(label, findsOneWidget);
        await openHullMenu(tester, tester.getCenter(label), hullTagName);
        if (mode == 'Browse') {
          await _action(tester, 'Magnet');
          expect(h.cubit.tagMagnets.keys, ['tag-a']);
        } else {
          expect(find.text('Magnet'), findsNothing);
        }
      });
    });
  }

  testWidgets(
    'Move area lifts the chosen hull and drops one batch of anchors without membership edits',
    (tester) async {
      await withTagMenuField(tester, (h) async {
        await openHullMenu(tester, hullInterior(tester, h), hullTagName);
        await _action(tester, 'Move area');
        expect(h.selection.state.arranging, isTrue);
        expect(hullLayer(tester).liftedTagId, 'tag-a');
        await tester.tapAt(tester.getCenter(hullNode('eve')));
        await flushHullDragWrites(tester);
        expect(hullLayer(tester).liftedTagId, isNull);
        expect(h.server.applies, hasLength(1));
        expect(
          h.server.applies.single.map((op) => op.target),
          unorderedEquals([
            for (final id in hullDragMembers)
              ConstellationAnchorTarget.person(id),
          ]),
        );
        expect(h.membershipBatches, isEmpty);
      });
    },
  );

  testWidgets(
    'Arrange treats the same Browse menu point as blank canvas for taps and drags',
    (tester) async {
      await withTagMenuField(tester, (h) async {
        h.selection.enterArranging();
        await tester.pumpAndSettle();
        final inside = hullInterior(tester, h);
        final blank = inside + const Offset(320, 0);
        expect(
          h.cubit.mapNodeAtSceneCentre(
            h.cubit.graphController.globalToScene(blank)!,
          ),
          isNull,
        );
        final camera = tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .transformationController!;
        final initial = camera.value.clone();
        final eve = ConstellationAnchorTarget.person('eve');
        final origin = _camera(tester);
        Future<void> resetGesture() async {
          h.selection.clear();
          h.selection.setSelecting(false);
          h.selection.addAll([eve]);
          camera.value = initial.clone();
          await tester.pumpAndSettle();
          expect(h.selection.state.targets, {eve});
          expect(h.selection.state.arranging, isTrue);
          expect(camera.value, initial);
        }

        final pans = <Offset>[];
        for (final point in [blank, inside]) {
          await resetGesture();
          final beforeTap = h.selection.state;
          await tester.tapAt(point);
          await tester.pumpAndSettle();
          expect(h.selection.state, beforeTap, reason: 'tap at $point');
          expect(camera.value, initial, reason: 'tap at $point must not pan');
          expect(tagMenuFaces, findsNothing);
          expect(hullLayer(tester).liftedTagId, isNull);

          await resetGesture();
          final beforeDrag = h.selection.state;
          final step = await _pan(tester, point, PointerDeviceKind.touch);
          expect((step - const Offset(20, 10)).distance, lessThan(0.5));
          expect(h.selection.state, beforeDrag, reason: 'pan from $point');
          pans.add(_camera(tester) - origin);
          expect(_camera(tester).dx, greaterThan(origin.dx));
          expect(_camera(tester).dy, greaterThan(origin.dy));
          expect(camera.value.getMaxScaleOnAxis(), initial.getMaxScaleOnAxis());
          expect(tagMenuFaces, findsNothing);
          expect(hullLayer(tester).liftedTagId, isNull);
        }
        expect((pans.first - pans.last).distance, lessThan(0.5));
        expect(h.server.applies, isEmpty);
        expect(h.membershipBatches, isEmpty);
        h.selection.exitArranging();
        await tester.pumpAndSettle();
        await openHullMenu(tester, hullInterior(tester, h), hullTagName);
      });
    },
  );

  testWidgets(
    'Choose ignores the hull tap and confirms only caller picks; Browse then opens the same hull',
    (tester) async {
      await withTagMenuField(tester, (h) async {
        final caller = {ConstellationAnchorTarget.person('eve')};
        final result = beginFieldChoose(h.selection, {...caller});
        await tester.pumpAndSettle();
        expect(pendingFieldPicks(h.selection), caller);
        await tester.tapAt(hullInterior(tester, h));
        await tester.pumpAndSettle();
        expect(pendingFieldPicks(h.selection), caller);
        expect(tagMenuFaces, findsNothing);
        expect(tagMenuTitle(hullTagName), findsNothing);
        confirmFieldChoose(h.selection);
        expect(await result, caller);
        await tester.pumpAndSettle();
        await openHullMenu(tester, hullInterior(tester, h), hullTagName);
      });
    },
  );
}
