import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/features/constellation/domain/constellation_field_patches.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_target_kind.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_arrangement_history.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../support/add_to_tag_sheet_probe.dart';
import '../../support/fake_people_tags_repository.dart';
import 'fixtures/constellation_arrange_harness.dart';
import 'fixtures/constellation_field_test_harness.dart';
import 'fixtures/constellation_layout_history_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';
import 'fixtures/mixed_field.dart';
import 'fixtures/selection_categories.dart';

final _hidden = ConstellationAnchorTarget.person('hidden');
final _arrange = find.byKey(const Key('constellation.selection.arrange'));

// Change just the Field nouns without switching language: matching hardcoded
// English or Russian labels must not pass as localized category entries.
class _UpdatedFieldCopy extends L10nEn {
  @override
  String get constellationFieldSearchPeople => 'Contacts';
  @override
  String get constellationFieldSearchRequests => 'Notices';
  @override
  String get constellationFieldSearchPosts => 'Updates';
}

class _FieldCopyDelegate extends LocalizationsDelegate<L10n> {
  const _FieldCopyDelegate();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'en';

  @override
  Future<L10n> load(Locale locale) => SynchronousFuture(_UpdatedFieldCopy());

  @override
  bool shouldReload(_FieldCopyDelegate old) => false;
}

/// The two items belong to the viewer so that hiding a peer is independent
/// of the refresh dropping the Request. All pins live on the write server.
final class _Fields implements ConstellationRepositoryPort {
  _Fields(this.server, this.people);

  final LayoutHistoryServer server;
  final List<String> people;
  bool includeRequest = true;
  final now = DateTime.now().toUtc();

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async {
    final ids = people;
    final peers = [
      for (final id in ids)
        ConstellationPerson(id: id, displayName: 'Peer $id'),
    ];
    return ConstellationField(
      loadedAt: now,
      context: '',
      peers: peers,
      directContactIds: ids,
      edges: [
        for (final id in ids)
          ConstellationTrustEdgeEntity(src: 'ego', dst: id, tier: 1),
      ],
      phantoms: [
        Phantom(
          id: 'k1',
          displayName: 'Pat',
          hasPrivateAvatar: false,
          ownTagIds: const [],
          inviteState: PhantomInviteState.none,
          createdAt: now,
        ),
      ],
      requests: [
        if (includeRequest)
          const ConstellationRequest(
            id: 'k1',
            authorId: 'ego',
            title: 'Help',
            status: 0,
            isMine: true,
          ),
      ],
      posts: [
        ConstellationPost(
          id: 'k2',
          authorId: 'ego',
          rootExcerpt: 'News',
          lastActivityAt: now,
        ),
      ],
      anchorProjection: ConstellationAnchorProjection(
        revision: arrangeRevision(server.revision),
        anchors: [
          for (final entry in server.anchors.entries)
            ConstellationAnchor(
              target: entry.key,
              position: entry.value,
              revision: arrangeRevision(server.revision),
              placedAt: now,
            ),
        ],
        pinnedPeers: [
          for (final peer in peers)
            if (server.anchors.containsKey(
              ConstellationAnchorTarget.person(peer.id),
            ))
              peer,
        ],
        pinnedRequests: const [],
        supportPeers: const [],
        supportEdges: const [],
        serverFilteredBeaconIds: const [],
        serverFilteredBeaconCount: 0,
      ),
    );
  }
}

typedef _Session = ({
  LayoutHistoryHarness history,
  LayoutHistoryServer server,
  _Fields fields,
  ConstellationSelectionCubit selection,
});

Future<_Session> _mount(
  WidgetTester tester, {
  bool withHidden = false,
  bool withOverlap = false,
  bool distinctAccount = false,
  Locale locale = const Locale('en'),
  bool updatedCopy = false,
}) async {
  final server = LayoutHistoryServer();
  server.anchors.clear();
  if (withHidden && !distinctAccount) {
    server.anchors[_hidden] = arrangePosition(-2.5, 0);
    server.anchors[account] = arrangePosition(2.5, 0);
  }
  final fields = _Fields(server, [
    if (distinctAccount) _live.id else account.id,
    if (withHidden) _hidden.id,
    if (withOverlap && !distinctAccount) 'k2',
  ]);
  final history = (await tester.runAsync(
    () => layoutHistoryHarness(server, fields: fields),
  ))!;
  // Isolate toolbar behavior from the layout's handling of duplicate raw
  // IDs. The wire test uses the real layout with the same collisions.
  history.cubit.testSceneLayoutAlgorithmOverride = _FieldLayout(withOverlap);
  await pumpConstellationBody(
    tester,
    history.cubit,
    size: const Size(1200, 900),
    locale: locale,
    wrapBody: updatedCopy
        ? (body) => Builder(
            builder: (context) => Localizations.override(
              context: context,
              delegates: const [_FieldCopyDelegate()],
              child: body,
            ),
          )
        : null,
  );
  await tester.pumpAndSettle();
  return (
    history: history,
    server: server,
    fields: fields,
    selection: tester.constellationSelectionUnderTest(),
  );
}

Future<void> _refreshWithoutRequest(WidgetTester tester, _Session h) async {
  final controller = h.history.cubit.graphController;
  expect(controller.renderSnapshot.topology.nodesById, contains('fr:k1'));
  h.fields.includeRequest = false;
  await tester.runAsync(
    () =>
        h.history.fixture.store.requestRefresh(ConstellationRefreshReason.load),
  );
  await tester.pumpAndSettle();
  expect(
    controller.renderSnapshot.topology.nodesById,
    isNot(contains('fr:k1')),
  );
}

Future<ConstellationFieldHideSnapshot> _hide(
  WidgetTester tester,
  _Session h,
) async {
  final cubit = h.history.cubit;
  expect(
    cubit.graphController.renderSnapshot.topology.nodesById,
    contains('fp:hidden'),
  );
  final snapshot = cubit.beginHideFromField(
    targetKind: ConstellationFieldTargetKind.person,
    beaconId: _hidden.id,
  );
  expect(snapshot, isNotNull);
  await tester.pumpAndSettle();
  expect(
    cubit.graphController.renderSnapshot.topology.nodesById,
    isNot(contains('fp:hidden')),
  );
  return snapshot!;
}

Finder _action(String label) =>
    find.descendant(of: selectionBar, matching: find.text(label));

Future<void> _tap(WidgetTester tester, Finder action) async {
  expect(action, findsOneWidget);
  await tester.ensureVisible(action);
  await tester.pumpAndSettle();
  await tester.tap(action);
  await tester.pumpAndSettle();
}

/// Keep positions stable across refresh, Hide and Undo. Only overlap the
/// accounts for Tidy up, so each would move if included in the command.
class _FieldLayout implements SceneLayoutAlgorithm {
  _FieldLayout(this.overlap);
  final bool overlap;

  @override
  Stream<GraphLayoutFrame> layout(GraphLayoutRequest request) async* {
    final ego = Offset(
      request.canvasSize.width / 2,
      request.canvasSize.height / 2,
    );
    yield GraphLayoutFrame(
      ticket: request.ticket,
      sequence: 0,
      isTerminal: true,
      positions: {
        for (final id in request.nodeIds)
          id: switch (id) {
            'fp:k1' => ScenePoint(x: ego.dx - 10, y: ego.dy - 340),
            'fp:k2' || 'fp:live' => ScenePoint(x: ego.dx + 10, y: ego.dy - 340),
            'fp:hidden' => ScenePoint(
              x: ego.dx - (overlap ? 20 : 320),
              y: ego.dy - 340,
            ),
            'fp:ego' => ScenePoint(x: ego.dx, y: ego.dy),
            'fr:k1' => ScenePoint(x: ego.dx - 240, y: ego.dy),
            'fr:k2' => ScenePoint(x: ego.dx + 240, y: ego.dy),
            _ => ScenePoint(x: ego.dx, y: ego.dy + 240),
          },
      },
    );
  }
}

Future<PeopleTagsTestRig> _tagsFor(String id) async {
  final rig = await PeopleTagsTestRig.create(addToTagProbeRepository(id));
  GetIt.I.registerSingleton<PeopleTagsCase>(rig.peopleTags);
  addTearDown(() async {
    await GetIt.I.unregister<PeopleTagsCase>();
    await rig.dispose();
  });
  return rig;
}

final _live = ConstellationAnchorTarget.person('live');

Future<(_Session, ConstellationFieldHideSnapshot)> _selectThenInvalidate(
  WidgetTester tester,
) async {
  final h = await _mount(
    tester,
    withHidden: true,
    distinctAccount: true,
    withOverlap: true,
  );
  h.selection.addAll([_live, request, _hidden]);
  await tester.pumpAndSettle();
  expect(h.selection.state.targets, orderedEquals([_live, request, _hidden]));
  // The next Field replaces Request k1 with an unselected account k1. A
  // command that treats the expired beacon key as a person would affect it.
  h.fields.people.add(account.id);
  await _refreshWithoutRequest(tester, h);
  expect(
    h.history.cubit.graphController.renderSnapshot.topology.nodesById,
    contains('fp:k1'),
  );
  final snapshot = await _hide(tester, h);
  return (h, snapshot);
}

void main() {
  group('Field selection categories', _categoryTests);
}

void _categoryTests() {
  for (final (language, people, requests, posts) in const [
    ('en', 'People', 'Requests', 'Posts'),
    ('ru', 'Люди', 'Запросы', 'Посты'),
  ]) {
    testWidgets('category names use the Field translations in $language', (
      tester,
    ) async {
      final arb =
          jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
              as Map<String, dynamic>;
      expect(arb['constellationFieldSearchPeople'], people);
      expect(arb['constellationFieldSearchRequests'], requests);
      expect(arb['constellationFieldSearchPosts'], posts);
      final h = await _mount(
        tester,
        locale: Locale(language),
        distinctAccount: true,
      );
      h.selection.addAll([_live, phantom, request, post]);
      await tester.pumpAndSettle();
      final copy = L10n.of(tester.element(selectionBar))!;
      expect(copy.constellationFieldSearchPeople, people);
      expect(copy.constellationFieldSearchRequests, requests);
      expect(copy.constellationFieldSearchPosts, posts);
      expectSelectionCategories(tester, people: 2, requests: 1, posts: 1);
    });
  }

  testWidgets(
    'category entries follow updated translations in the active locale',
    (tester) async {
      final h = await _mount(tester, updatedCopy: true, distinctAccount: true);
      h.selection.addAll([_live, phantom, request, post]);
      await tester.pumpAndSettle();
      expect(L10n.of(tester.element(selectionBar)), isA<_UpdatedFieldCopy>());
      expectSelectionCategories(tester, people: 2, requests: 1, posts: 1);
    },
  );

  testWidgets(
    'a box counts four typed targets in order and removing Requests keeps both people and the Post',
    (tester) async {
      final h = await _mount(tester);
      await boxMixedField(tester, h.history.cubit);
      expectSelectionCategories(tester, people: 2, requests: 1, posts: 1);
      await tapCategory(tester, 'Requests');
      expect(
        h.selection.state.targets,
        orderedEquals([account, phantom, post]),
      );
      expectSelectionCategories(tester, people: 2, posts: 1);
    },
  );

  for (final arranging in [false, true]) {
    testWidgets(
      'removing the last category ${arranging ? 'returns to the arranging toolbar' : 'ends Select mode'}',
      (tester) async {
        final h = await _mount(tester);
        if (arranging) h.selection.enterArranging();
        h.selection
          ..setSelecting(true)
          ..addAll(mixedTargets);
        await tester.pumpAndSettle();
        await tapCategory(tester, 'Requests', arranging: arranging);
        expect(
          h.selection.state.targets,
          orderedEquals([account, phantom, post]),
        );
        expectSelectionCategories(
          tester,
          people: 2,
          posts: 1,
          arranging: arranging,
        );
        await tapCategory(tester, 'Posts', arranging: arranging);
        expect(h.selection.state.targets, orderedEquals([account, phantom]));
        expectSelectionCategories(tester, people: 2, arranging: arranging);
        await tapCategory(tester, 'People', arranging: arranging);
        expect(selectionBar, findsNothing);
        expect(selectionCount, findsNothing);
        expect(_arrange, findsNothing);
        if (arranging) {
          expect(h.selection.state.arranging, isTrue);
          expect(h.selection.state.targets, isEmpty);
          expect(arrangingToolbar, findsOneWidget);
        } else {
          expect(h.selection.state, ConstellationMultiSelection.empty);
          expect(h.selection.state.mode, ConstellationSelectionMode.inspect);
        }
      },
    );
  }

  testWidgets(
    'Arrange requires two live targets even when an expired Request shares a person id',
    (tester) async {
      final h = await _mount(tester);
      h.selection.addAll([account, request]);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(_arrange).onPressed, isNotNull);
      await _refreshWithoutRequest(tester, h);
      expect(tester.widget<FilledButton>(_arrange).onPressed, isNull);
      final l10n = L10n.of(tester.element(selectionBar))!;
      expect(find.byTooltip(l10n.constellationArrangeNeedsTwo), findsOneWidget);
      expectSelectionCategories(tester, people: 1);
      h.selection.toggle(post);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(_arrange).onPressed, isNotNull);
      expectSelectionCategories(tester, people: 1, posts: 1);
    },
  );

  testWidgets(
    'a hidden peer stops counting and a box over its last marker cannot pick it again',
    (tester) async {
      final h = await _mount(tester, withHidden: true);
      h.selection
        ..setSelecting(true)
        ..addAll([_hidden, account]);
      await tester.pumpAndSettle();
      final old = markerPosition(tester, h.history.cubit, _hidden);
      await _hide(tester, h);
      expectSelectionCategories(tester, people: 1);
      await drawSelectionBox(
        tester,
        Rect.fromCenter(center: old, width: 90, height: 90),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(h.selection.state.targets, isNot(contains(_hidden)));
    },
  );

  testWidgets(
    'phantoms count as People but only account people can be tagged or tidied',
    (tester) async {
      final rig = await _tagsFor('k1');
      final h = await _mount(tester, withHidden: true);
      h.selection.addAll([phantom, request]);
      await tester.pumpAndSettle();
      final l10n = L10n.of(tester.element(selectionBar))!;
      expect(_action(l10n.peopleTagsAddToTag), findsNothing);
      expect(_action(l10n.constellationTidyUp), findsNothing);
      h.selection
        ..clear()
        ..addAll(mixedTargets);
      await tester.pumpAndSettle();
      expect(_action(l10n.constellationTidyUp), findsOneWidget);
      await _tap(tester, _action(l10n.peopleTagsAddToTag));
      await expectAddToTagSheetIsForPerson(tester, rig.repository, 'k1');
      h.selection
        ..clear()
        ..addAll([_hidden, phantom, request]);
      await tester.pumpAndSettle();
      await _hide(tester, h);
      expect(_action(l10n.peopleTagsAddToTag), findsNothing);
      expect(_action(l10n.constellationTidyUp), findsNothing);
      expect(_action(l10n.constellationUnpinTarget), findsNothing);
      expectSelectionCategories(tester, people: 1, requests: 1);
    },
  );

  testWidgets(
    'Tidy up moves the selected account but not an account sharing the selected Post id',
    (tester) async {
      final h = await _mount(tester, withOverlap: true);
      final cubit = h.history.cubit;
      final graph = cubit.graphController;
      h.selection.addAll(mixedTargets);
      await tester.pumpAndSettle();
      final selected = graph.getPositionOrNullForId('fp:k1')!;
      final other = graph.getPositionOrNullForId('fp:k2')!;
      expect((selected - other).distance, closeTo(20, 0.1));
      await _tap(tester, _action('Tidy up'));
      expect(
        graph.getPositionOrNullForId('fp:k1'),
        allOf(isNotNull, isNot(selected)),
      );
      expect(graph.getPositionOrNullForId('fp:k2'), other);
      expectSelectionCategories(tester, people: 2, requests: 1, posts: 1);
    },
  );

  testWidgets(
    'Add to tag excludes a hidden peer and the account sharing an expired Request id',
    (tester) async {
      final rig = await _tagsFor(_live.id);
      await _selectThenInvalidate(tester);
      final copy = L10n.of(tester.element(selectionBar))!;
      await _tap(tester, _action(copy.peopleTagsAddToTag));
      await expectAddToTagSheetIsForPerson(tester, rig.repository, _live.id);
      expectSelectionCategories(tester, people: 1);
    },
  );

  testWidgets(
    'Tidy up excludes an expired Request id and a peer hidden at the time of the tap',
    (tester) async {
      final (h, snapshot) = await _selectThenInvalidate(tester);
      final cubit = h.history.cubit;
      final graph = cubit.graphController;
      final copy = L10n.of(tester.element(selectionBar))!;
      // Hold the real pre-tidy save. Undo Hide during that round trip so an
      // incorrectly forwarded hidden id becomes observable as a moved peer.
      final gate = h.server.snapshotGate = Completer<void>();
      await _tap(tester, _action(copy.constellationTidyUp));
      expect(h.server.snapshots, hasLength(1));
      cubit.restoreHideFromField(snapshot, beaconId: _hidden.id);
      await tester.pumpAndSettle();
      Offset position(String id) => graph.getPositionOrNullForId('fp:$id')!;
      final selected = position(_live.id);
      final other = position(account.id);
      final restored = position(_hidden.id);
      expect((selected - other).distance, closeTo(20, 0.1));
      expect((selected - restored).distance, closeTo(30, 0.1));
      gate.complete();
      await tester.pumpAndSettle();
      expect(position(_live.id), isNot(selected));
      expect(position(account.id), other);
      expect(
        position(_hidden.id),
        restored,
        reason: 'Hidden at the time of the tap',
      );
      final undo = h.history.placement.history.nextUndo;
      expect(undo, isA<TidyOffsetEntry>());
      expect(
        (undo! as TidyOffsetEntry).after.keys,
        orderedEquals([_live.id]),
        reason:
            'Neither hidden nor the newly arrived k1 account was eligible at the tap',
      );
      expect(find.text(copy.constellationTidied(1)), findsOneWidget);
    },
  );

  for (final command in ['Gather', 'Arrange', 'Unpin']) {
    testWidgets(
      '$command only writes live targets after a refresh and Hide from Field',
      (tester) async {
        final h = await _mount(tester, withHidden: true);
        h.selection.addAll([account, _hidden, request, post]);
        await tester.pumpAndSettle();
        await _refreshWithoutRequest(tester, h);
        await _hide(tester, h);
        if (command == 'Arrange') {
          await _tap(tester, _arrange);
          await _tap(
            tester,
            find.byKey(const Key('constellation.selection.sector_apply')),
          );
        } else {
          await _tap(tester, _action(command));
        }
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        expect(
          h.server.batches.single.map(
            (op) => (op['kind'], op['targetKind'], op['targetId']),
          ),
          unorderedEquals([
            if (command == 'Unpin')
              ('DELETE', 'PERSON', 'k1')
            else ...[
              ('UPSERT', 'PERSON', 'k1'),
              ('UPSERT', 'BEACON', 'k2'),
            ],
          ]),
        );
        expect(h.server.anchors.containsKey(_hidden), isTrue);
        expectSelectionCategories(tester, people: 1, posts: 1);
      },
    );
  }
}
