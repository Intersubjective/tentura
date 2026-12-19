import 'dart:math' as math;

import 'package:flutter/material.dart' show Locale, Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/constellation/constellation_sector_arrangement.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import 'fixtures/constellation_field_test_harness.dart';
import 'fixtures/constellation_layout_history_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';
import 'fixtures/selection_categories.dart';

// Field multi-selection (#642) and the sector being aimed (#644).

final _ann = ConstellationAnchorTarget.person('ann');
final _bob = ConstellationAnchorTarget.person('bob');
final _cat = ConstellationAnchorTarget.person('cat');
final _request = ConstellationAnchorTarget.beacon('request');

void main() {
  late ConstellationSelectionCubit cubit;

  setUp(() => cubit = ConstellationSelectionCubit());
  tearDown(() => cubit.close());

  testWidgets(
    'Field selection categories: tag additions and two individual toggles form one ordered, removable People group',
    (tester) async {
      final history = (await tester.runAsync(
        () => layoutHistoryHarness(LayoutHistoryServer()),
      ))!;
      await pumpConstellationBody(
        tester,
        history.cubit,
        size: const Size(1200, 900),
        locale: const Locale('en'),
      );
      await tester.pumpAndSettle();
      final selection = tester.constellationSelectionUnderTest();
      final people = [
        for (final id in ['p1', 'p2', 'p3', 'p4'])
          ConstellationAnchorTarget.person(id),
      ];
      selection
        ..setSelecting(true)
        ..addAll(people.take(2))
        ..toggle(people[2])
        ..toggle(people[3]);
      expect(selection.state.targets, orderedEquals(people));
      await tester.pumpAndSettle();
      expectSelectionCategories(tester, people: 4);
      await tapCategory(tester, 'People');
      expect(selection.state, ConstellationMultiSelection.empty);
    },
  );

  test('enter and exit arranging', () {
    cubit.enterArranging();
    expect(cubit.state.arranging, isTrue);
    expect(cubit.state.isActive, isTrue);

    cubit.exitArranging();
    expect(cubit.state.arranging, isFalse);
    expect(cubit.state.selecting, isFalse);
  });

  test('escape leaves arranging first', () {
    cubit.enterArranging();
    expect(cubit.escape(), isTrue);
    expect(cubit.state.arranging, isFalse);
  });

  test('starts empty, tool off, no bar', () {
    expect(cubit.state.isEmpty, isTrue);
    expect(cubit.state.selecting, isFalse);
    expect(cubit.state.isActive, isFalse);
  });

  test('a tap toggles a node in and out', () {
    cubit.toggle(_ann);
    expect(cubit.state.targets, {_ann});
    expect(cubit.state.isActive, isTrue);

    cubit.toggle(_ann);
    expect(cubit.state.isEmpty, isTrue);
  });

  test('people and Requests are both selectable and both arrange', () {
    cubit.toggle(_request);
    expect(cubit.state.canArrange, isFalse, reason: 'one is not enough');

    cubit.toggle(_ann);
    expect(cubit.state.count, 2);
    expect(cubit.state.canArrange, isTrue);
  });

  test('turning the tool on shows the bar even before anything is '
      'selected', () {
    cubit.setSelecting(true);
    expect(cubit.state.isActive, isTrue);
    expect(cubit.state.isEmpty, isTrue);
  });

  test('«Done» turns the tool off and keeps the selection', () {
    cubit
      ..setSelecting(true)
      ..toggle(_ann)
      ..setSelecting(false);

    expect(cubit.state.selecting, isFalse);
    expect(cubit.state.targets, {_ann});
  });

  test('«Clear selection» empties it and turns the tool off', () {
    cubit
      ..setSelecting(true)
      ..toggle(_ann)
      ..toggle(_bob)
      ..clear();

    expect(cubit.state, ConstellationMultiSelection.empty);
    expect(cubit.state.isActive, isFalse);
  });

  group('rubber-band box', () {
    setUp(() {
      cubit
        ..toggle(_ann)
        ..toggle(_bob);
    });

    test('a plain box replaces the selection', () {
      cubit.applyBox([_cat, _request], ConstellationBoxMerge.replace);
      expect(cubit.state.targets, {_cat, _request});
    });

    test('a Shift (or touch) box adds to it', () {
      cubit.applyBox([_bob, _cat], ConstellationBoxMerge.add);
      expect(cubit.state.targets, {_ann, _bob, _cat});
    });

    test('a Ctrl/Cmd box flips each node inside it', () {
      cubit.applyBox([_bob, _cat], ConstellationBoxMerge.toggle);
      expect(cubit.state.targets, {_ann, _cat});
    });

    test('a box keeps the tool as it was', () {
      cubit
        ..setSelecting(true)
        ..applyBox([_cat], ConstellationBoxMerge.replace);
      expect(cubit.state.selecting, isTrue);
    });
  });

  group('sector', () {
    const draft = ConstellationSectorDraft(
      centre: (x: 100, y: 200),
      radius: 300,
      direction: 1,
    );

    setUp(() {
      cubit
        ..toggle(_ann)
        ..toggle(_bob);
    });

    test('starts at the given draft with the default width', () {
      cubit.beginSector(draft);
      final sector = cubit.state.sector!;
      expect(sector.centre, (x: 100.0, y: 200.0));
      expect(sector.radius, 300);
      expect(sector.direction, closeTo(1, 1e-12));
      expect(sector.span, closeTo(math.pi / 2, 1e-12));
    });

    test('Requests and Posts arrange alone too', () {
      cubit
        ..clear()
        ..toggle(_request)
        ..toggle(ConstellationAnchorTarget.beacon('post'))
        ..beginSector(draft);
      expect(cubit.state.sector, isNotNull);
    });

    test('needs at least two nodes', () {
      cubit
        ..clear()
        ..toggle(_request)
        ..beginSector(draft);
      expect(cubit.state.sector, isNull);
    });

    test('refuses more nodes than one arrangement can carry', () {
      cubit
        ..clear()
        ..addAll([
          for (var i = 0; i <= kConstellationSectorMaxItems; i++)
            ConstellationAnchorTarget.person('p$i'),
        ])
        ..beginSector(draft);
      expect(cubit.state.canArrange, isFalse);
      expect(cubit.state.sector, isNull);
    });

    test('aiming turns it and clamps its width', () {
      cubit
        ..beginSector(draft)
        ..aimSector(direction: 3 * math.pi, span: 100);
      expect(cubit.state.sector!.direction.abs(), closeTo(math.pi, 1e-9));
      expect(cubit.state.sector!.span, kConstellationSectorMaxSpan);
      expect(cubit.state.sector!.isFullCircle, isTrue);

      cubit.aimSector(span: 0);
      expect(cubit.state.sector!.span, kConstellationSectorMinSpan);
    });

    // The shape draft's Size: one factor for both radii (the bar's Size
    // buttons step it up and down).
    test('Size scales the inner and outer radius by the same factor and '
        'keeps the centre, heading and span', () {
      cubit.beginSector(draft.copyWith(outerRadius: 420, span: 1.2));
      final start = cubit.state.sector!;
      // Called by name: the Size step is new on the selection cubit.
      (cubit as dynamic).scaleSector(1.25);
      final bigger = cubit.state.sector!;
      expect(bigger.radius, closeTo(start.radius * 1.25, 1e-9));
      expect(bigger.outerRadius, closeTo(start.outerRadius * 1.25, 1e-9));
      expect(bigger.centre, start.centre);
      expect(bigger.direction, start.direction);
      expect(bigger.span, start.span);

      (cubit as dynamic).scaleSector(1 / 1.25);
      final back = cubit.state.sector!;
      expect(back.radius, closeTo(start.radius, 1e-9));
      expect(back.outerRadius, closeTo(start.outerRadius, 1e-9));
      expect(back.outerRadius, greaterThanOrEqualTo(back.radius));
      expect(back.centre, start.centre);
      expect(back.direction, start.direction);
      expect(back.span, start.span);
    });

    test('rotating keeps the span and changing the span keeps the heading', () {
      cubit.beginSector(draft.copyWith(outerRadius: 420, span: 1.2));
      final start = cubit.state.sector!;
      cubit.aimSector(direction: start.direction + math.pi / 12);
      final turned = cubit.state.sector!;
      expect(turned.direction, closeTo(start.direction + math.pi / 12, 1e-9));
      expect(turned.span, start.span);
      expect(turned.radius, start.radius);
      expect(turned.outerRadius, start.outerRadius);
      expect(turned.centre, start.centre);

      cubit.aimSector(span: 2);
      final wider = cubit.state.sector!;
      expect(wider.span, closeTo(2, 1e-12));
      expect(wider.direction, turned.direction);
      expect(wider.radius, turned.radius);
      expect(wider.outerRadius, turned.outerRadius);
      expect(wider.centre, turned.centre);
    });

    test('editing replaces the draft, and does nothing without one', () {
      cubit.editSector(draft);
      expect(cubit.state.sector, isNull);

      cubit
        ..beginSector(draft)
        ..editSector(draft.copyWith(centre: (x: 5, y: 6), radius: -4));
      expect(cubit.state.sector!.centre, (x: 5.0, y: 6.0));
      expect(cubit.state.sector!.radius, 0, reason: 'never negative');
    });

    test('a changed selection drops the sector', () {
      cubit
        ..beginSector(draft)
        ..toggle(_cat);
      expect(cubit.state.sector, isNull);
    });

    group('Field selection dismissal', () {
      test('Escape cancels just the sector when Arrange owns the targets', () {
        cubit
          ..enterArranging()
          ..setSelecting(true);
        final before = cubit.state;
        expect(before.targets, {_ann, _bob});
        cubit.beginSector(draft);
        expect(cubit.state.sector, isNotNull);

        expect(cubit.escape(), isTrue);
        expect(cubit.state, before);
      });

      test(
        'Escape after sector cancellation clears tools and targets in one step',
        () async {
          cubit
            ..enterArranging()
            ..setSelecting(true)
            ..beginSector(draft);
          expect(cubit.state.sector, isNotNull);
          final changes = <ConstellationMultiSelection>[];
          final subscription = cubit.stream.listen(changes.add);
          addTearDown(subscription.cancel);

          expect(cubit.escape(), isTrue);
          expect(cubit.escape(), isTrue);
          await pumpEventQueue();
          expect(changes, [
            ConstellationMultiSelection(
              arranging: true,
              selecting: true,
              targets: {_ann, _bob},
            ),
            ConstellationMultiSelection.empty,
          ]);
          expect(cubit.state, ConstellationMultiSelection.empty);
          expect(cubit.escape(), isFalse);
        },
      );
    });

    // The arrangement editor offers Sector, Row, Grid and Circle and always
    // opens on Sector. The formation is read by name so that this cubit
    // suite does not pin where the formation type is declared; choosing
    // another formation and Cancel through the bar are covered by
    // constellation_multi_select_test.dart.
    String formationOf(ConstellationSectorDraft sector) =>
        ((sector as dynamic).formation as Enum).name;

    test('a fresh draft opens on the Sector formation', () {
      cubit.beginSector(draft);
      expect(formationOf(cubit.state.sector!), 'sector');
    });

    test('after turning, moving and resizing, Escape leaves the selection '
        'and reopening from the same draft gives the first draft back, on '
        'Sector, every time', () {
      cubit.beginSector(draft);
      final first = cubit.state.sector!;
      expect(formationOf(first), 'sector');

      for (var round = 0; round < 2; round++) {
        cubit
          ..aimSector(direction: first.direction + math.pi / 12)
          ..editSector(
            cubit.state.sector!.copyWith(
              centre: (x: first.centre.x + 48, y: first.centre.y),
            ),
          );
        cubit.scaleSector(1.25);
        expect(cubit.state.sector, isNot(first), reason: 'adjusted');

        expect(cubit.escape(), isTrue);
        expect(cubit.state.sector, isNull, reason: 'the editor closes');
        expect(cubit.state.targets, {_ann, _bob}, reason: 'selection kept');

        cubit.beginSector(draft);
        final again = cubit.state.sector!;
        expect(again, first, reason: 'round $round reopens the first draft');
        expect(formationOf(again), 'sector');
      }
    });

    test('Escape backs out of the sector first, then the selection', () {
      cubit.beginSector(draft);

      expect(cubit.escape(), isTrue);
      expect(cubit.state.sector, isNull);
      expect(cubit.state.count, 2);

      expect(cubit.escape(), isTrue);
      expect(cubit.state.isActive, isFalse);

      expect(cubit.escape(), isFalse);
    });
  });

  group('ConstellationSectorDraft.withEdgeMoved', () {
    const draft = ConstellationSectorDraft(
      centre: (x: 0, y: 0),
      radius: 100,
      direction: 0,
    );

    test('the end edge widens the sector, the start edge stays put', () {
      final moved = draft.withEdgeMoved(ConstellationSectorEdge.end, 0.5);
      expect(moved.start, closeTo(draft.start, 1e-12));
      expect(moved.end, closeTo(draft.end + 0.5, 1e-12));
      expect(moved.span, closeTo(draft.span + 0.5, 1e-12));
    });

    test('the start edge narrows it, the end edge stays put', () {
      final moved = draft.withEdgeMoved(ConstellationSectorEdge.start, 0.5);
      expect(moved.end, closeTo(draft.end, 1e-12));
      expect(moved.start, closeTo(draft.start + 0.5, 1e-12));
      expect(moved.span, closeTo(draft.span - 0.5, 1e-12));
    });

    test('the width stops at the whole circle and at the narrowest, with '
        'the other edge still in place', () {
      final full = draft.withEdgeMoved(ConstellationSectorEdge.end, 100);
      expect(full.span, kConstellationSectorMaxSpan);
      expect(full.start, closeTo(draft.start, 1e-9));
      final narrow = draft.withEdgeMoved(ConstellationSectorEdge.start, 100);
      expect(narrow.span, kConstellationSectorMinSpan);
      expect(narrow.end, closeTo(draft.end, 1e-9));
    });
  });

  group('ConstellationSectorDraft.outerRadius', () {
    const draft = ConstellationSectorDraft(
      centre: (x: 0, y: 0),
      radius: 100,
      direction: 0,
      outerRadius: 400,
    );

    test('is never less than the inner radius: one ring when unset', () {
      const unset = ConstellationSectorDraft(
        centre: (x: 0, y: 0),
        radius: 100,
        direction: 0,
      );
      expect(unset.outerRadius, 100);
      expect(draft.copyWith(outerRadius: 50).outerRadius, 100);
      expect(draft.copyWith(outerRadius: 700).outerRadius, 700);
    });

    test('an inner radius dragged past it pushes it along, and leaves it '
        'there when it comes back', () {
      final pushed = draft.copyWith(radius: 550);
      expect(pushed.radius, 550);
      expect(pushed.outerRadius, 550);
      final back = pushed.copyWith(radius: 200);
      expect(back.outerRadius, 550);
      expect(draft.copyWith(radius: 250).outerRadius, 400);
    });

    test('the other edits keep it, and it counts for equality', () {
      final turned = draft
          .copyWith(direction: 1, span: 1)
          .withEdgeMoved(ConstellationSectorEdge.end, 0.2);
      expect(turned.outerRadius, 400);
      expect(draft.copyWith(outerRadius: 401), isNot(draft));
      expect(draft.copyWith(), draft);
    });
  });

  group('dragGroupFor (group drag)', () {
    test('a selected node takes the rest of the selection along', () {
      cubit
        ..toggle(_ann)
        ..toggle(_bob)
        ..toggle(_request);
      expect(cubit.state.dragGroupFor(_bob), {_ann, _request});
    });

    test('a node outside the selection moves alone', () {
      cubit
        ..toggle(_ann)
        ..toggle(_bob);
      expect(cubit.state.dragGroupFor(_cat), isEmpty);
    });

    test('a lone selected node and a sector being aimed take nothing', () {
      cubit.toggle(_ann);
      expect(cubit.state.dragGroupFor(_ann), isEmpty);
      cubit
        ..toggle(_bob)
        ..beginSector(
          const ConstellationSectorDraft(
            centre: (x: 0, y: 0),
            radius: 100,
            direction: 0,
          ),
        );
      expect(cubit.state.dragGroupFor(_ann), isEmpty);
    });
  });
}
