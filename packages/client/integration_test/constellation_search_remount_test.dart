import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/features/constellation/domain/constellation_people.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/util/constellation_graph_scene.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../test/support/field_toolbar_checks.dart';
import 'constellation_interactive_flows_test.dart'
    show reloadFieldWithTwoContacts;
import 'support/browser_graphql_transport_probe.dart';
import 'support/e2e_test_helpers.dart';

final _search = find.byKey(const Key('constellation.text.search'));
final _group = find.byKey(const Key('constellation.text.group_by_tags'));
final _list = find.byKey(
  const PageStorageKey<String>('constellation.text.list'),
);
final _editor = find.descendant(
  of: _search,
  matching: find.byType(EditableText),
);

Finder _person(String id) => find.byKey(Key('constellation.text.person.$id'));

Future<void> _replaceListQuery(WidgetTester tester, String query) async {
  await tapAndSettle(tester, _editor);
  await IntegrationTestWidgetsFlutterBinding.instance.takeScreenshot(
    'type-field-query',
    {'replacement': query},
  );
  await pumpUntil(
    tester,
    () => tester.widget<EditableText>(_editor).controller.text == query,
    label: 'Chrome committed "$query" to List search',
  );
}

Future<void> _switchView(
  WidgetTester tester,
  ConstellationViewMode mode,
) async {
  final toggle = fieldButton('view_mode');
  final control = tester.widget(toggle);
  await tapConstellationControl(
    tester,
    control is SegmentedButton<ConstellationViewMode>
        ? find.bySemanticsIdentifier(
            mode == ConstellationViewMode.map
                ? TestIds.constellationAppBarViewModeMap
                : TestIds.constellationAppBarViewModeText,
          )
        : toggle,
  );
  expect(readConstellationCubit(tester).state.viewMode, mode);
}

Future<void> _checkNativeUndoRedo(
  WidgetTester tester,
  ConstellationAnchorTarget target,
) async {
  final cubit = readConstellationCubit(tester);
  await tapAndSettle(tester, fieldArrange);
  await tapAndSettle(
    tester,
    find.byKey(TestIds.key(TestIds.constellationCenterOnMe)),
  );
  await dragFieldPerson(tester, target.graphNodeId);
  await pumpUntil(
    tester,
    () => cubit.canUndoArrangement && !cubit.state.hasPendingPlacementWrite,
    label: 'a saved drag is available for arrangement undo',
  );
  final graph = cubit.graphController;
  final sceneId = constellationGraphNodeIdForTarget(target);
  final moved = graph.getPositionOrNullForId(sceneId);
  expect(moved, isNotNull);
  var historyChanges = 0;
  final subscription = cubit.arrangementHistoryChanges.listen(
    (_) => historyChanges++,
  );
  addTearDown(subscription.cancel);
  await tapAndSettle(tester, fieldExit);
  await _switchView(tester, ConstellationViewMode.text);
  await tapAndSettle(tester, _editor);

  final browser = IntegrationTestWidgetsFlutterBinding.instance;
  for (final (step, value) in [
    ('type-field-query', 'a'),
    ('undo-field-edit', ''),
    ('redo-field-edit', 'a'),
  ]) {
    // The test driver issues trusted Chrome input; enterText/sendKeyEvent do
    // not exercise the browser's Ctrl+Z dispatch or native text-input bridge.
    await browser.takeScreenshot(step);
    await pumpUntil(
      tester,
      () => tester.widget<EditableText>(_editor).controller.text == value,
      label: 'List text becomes "$value" after browser step $step',
    );
    expect(historyChanges, 0);
    expect(cubit.canUndoArrangement, isTrue);
    expect(cubit.canRedoArrangement, isFalse);
    expect(graph.getPositionOrNullForId(sceneId), moved);
  }
  await tapAndSettle(
    tester,
    find.byKey(const Key('constellation.text.search.clear')),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final (size, locale) in const [
    (Size(320, 568), 'ru'),
    (Size(375, 667), 'ru'),
    (Size(1280, 800), 'en'),
  ]) {
    testWidgets(
      'List restores its query, grouping and scroll after visiting Map at $size $locale',
      (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        try {
          // Unique QA accounts, real server placements and a cold app launch
          // after viewport emulation (the same reload as the Field input suite).
          final (carol, bob) = await reloadFieldWithTwoContacts(
            tester,
            size,
            locale,
            secondAnchor: const Offset(0.9, 0.5),
          );
          final cubit = readConstellationCubit(tester)..dismissFieldHoldHint();
          await pumpSettleBounded(tester);
          final network = BrowserGraphqlTransportProbe()..clear();
          Iterable<Object?> mapQueries() => network.entries
              .where((entry) => entry['operation'] == 'FieldSearch')
              .map(
                (entry) =>
                    (entry['variables'] as Map<String, dynamic>)['query'],
              );
          final graph = cubit.graphController;
          final camera = (
            graph.viewportLocalToScene(Offset.zero),
            graph.cameraScale,
          );
          await openFieldSearch(tester);
          await tester.enterText(fieldSearchInput, 'c');
          await pumpBounded(tester, frames: 28);
          expect(
            find.byKey(const Key('constellation.field_search.short_query')),
            findsOneWidget,
          );
          expect(mapQueries(), isEmpty);
          await tester.enterText(fieldSearchInput, 'ca');
          final hit = find.byKey(
            Key('constellation.field_search.person.${carol.id}'),
          );
          await pumpUntilVisible(tester, hit);
          expect(mapQueries(), ['ca']);
          expect(cubit.state.selectedPersonId, isNull);
          expect(cubit.state.selectedRequestId, isNull);
          expect((
            graph.viewportLocalToScene(Offset.zero),
            graph.cameraScale,
          ), camera);
          await escapeFieldPopup(tester, fieldButton('search'));
          expect(hit, findsNothing);

          await _switchView(tester, ConstellationViewMode.text);
          final peers = cubit.fieldPeople
              .where((person) => !person.isViewer)
              .toList();
          final contact = peers.singleWhere((person) => person.id == carol.id);
          final oneLetter = RegExp('[a-z]')
              .allMatches(contact.name.toLowerCase())
              .map((match) => match[0]!)
              .firstWhere(
                (letter) =>
                    peers
                        .where(
                          (person) =>
                              constellationPersonMatches(person, letter),
                        )
                        .length ==
                    1,
              );
          expect(_person(bob.id), findsOneWidget);
          final listCamera = (
            graph.viewportLocalToScene(Offset.zero),
            graph.cameraScale,
          );
          await _replaceListQuery(tester, oneLetter);
          await pumpSettleBounded(tester);
          expect(_person(carol.id), findsOneWidget);
          expect(_person(bob.id), findsNothing);
          expect(
            find.byKey(const Key('constellation.field_search.short_query')),
            findsNothing,
          );
          expect(cubit.state.selectedPersonId, isNull);
          expect(cubit.state.selectedRequestId, isNull);
          expect((
            graph.viewportLocalToScene(Offset.zero),
            graph.cameraScale,
          ), listCamera);
          final input = tester.widget<EditableText>(_editor);
          expect(input.focusNode.hasFocus, isTrue);
          final blank =
              tester.getRect(_list).bottomCenter - const Offset(0, 12);
          expect(
            blank.dy,
            greaterThan(tester.getRect(_person(carol.id)).bottom),
          );
          await tester.tapAt(
            blank,
            kind: size.width > 1000
                ? PointerDeviceKind.mouse
                : PointerDeviceKind.touch,
          );
          await pumpSettleBounded(tester);
          expect(input.focusNode.hasFocus, isFalse);
          expect(input.controller.text, oneLetter);
          expect(_person(carol.id), findsOneWidget);

          // Commit a full name for the remount, separately from the one-letter
          // threshold and blank-tap check above.
          final committedQuery = contact.name;
          await _replaceListQuery(tester, committedQuery);
          await pumpSettleBounded(tester);
          expect(_person(carol.id), findsOneWidget);
          expect(_person(bob.id), findsNothing);

          // A filtered person can belong to multiple headings. Seed enough own
          // tags to make the *filtered* result scroll even in the wide viewport.
          final tags = GetIt.I<PeopleTagsCase>();
          final memberships = <PersonTagMemberOp>[];
          for (var i = 1; i <= 16; i++) {
            final tag = await tags.createTag(name: 'Search section $i');
            memberships.add(
              PersonTagMemberOp(tagId: tag.id, personId: carol.id, add: true),
            );
          }
          await tags.applyMembership(memberships);
          await tapConstellationControl(tester, _group);
          expect(tester.widget<FilterChip>(_group).selected, isTrue);
          final scroll = find.descendant(
            of: _list,
            matching: find.byType(Scrollable),
          );
          ScrollPosition scrollPosition() =>
              tester.state<ScrollableState>(scroll).position;
          await tester.drag(
            _list,
            const Offset(0, -170),
            kind: PointerDeviceKind.touch,
          );
          await pumpUntil(
            tester,
            () => !scrollPosition().isScrollingNotifier.value,
            label: 'filtered List scroll settles before switching views',
          );
          final before = scrollPosition().pixels;
          expect(before, greaterThan(0));

          expect(
            tester.widget<EditableText>(_editor).controller.text,
            committedQuery,
          );
          await _switchView(tester, ConstellationViewMode.map);
          expect(_search, findsNothing);
          await _switchView(tester, ConstellationViewMode.text);
          expect(
            {
              'query': tester.widget<EditableText>(_editor).controller.text,
              'grouped': tester.widget<FilterChip>(_group).selected,
              'offset': scrollPosition().pixels,
              'nonmatching row': _person(bob.id).evaluate().isNotEmpty,
            },
            {
              'query': committedQuery,
              'grouped': true,
              'offset': closeTo(before, 1),
              'nonmatching row': false,
            },
            reason: 'returning from Map must restore the filtered List',
          );
          expect(cubit.state.selectedPersonId, isNull);
          expect(cubit.state.selectedRequestId, isNull);
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      },
    );
  }
  testWidgets(
    'Chrome undo and redo in List search leave the saved arrangement alone',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final (_, bob) = await reloadFieldWithTwoContacts(
          tester,
          const Size(1280, 800),
          'en',
          secondAnchor: const Offset(0.9, 0.5),
        );
        readConstellationCubit(tester).dismissFieldHoldHint();
        await pumpSettleBounded(tester);
        await _checkNativeUndoRedo(tester, bob);
      } finally {
        semantics.dispose();
      }
    },
  );
}
