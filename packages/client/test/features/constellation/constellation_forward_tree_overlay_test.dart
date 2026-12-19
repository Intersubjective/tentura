// #774 31ve.6: forward tree on Field (overlay, replay, arrange, preview).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/scene/constellation_forward_tree_scene_layout.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_forward_tree_overlay_bar.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_request_preview_sheet.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/forward_graph.dart';
import 'package:tentura/features/forward/domain/entity/forward_recipient_offer_status.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/constellation_store_fixture.dart';
import '../../support/field_colour_theme.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/test_forward_case.dart';
import '../../support/typography_expectations.dart';
import '../graph/scene_layout_test_support.dart';
import 'fixtures/constellation_reference_fixture.dart';
import 'fixtures/field_edge_paint.dart';
import 'fixtures/floating_field_test_harness.dart';
import 'fixtures/forward_tree_field.dart';

const _viewer = Profile(id: 'ego', displayName: 'Ego');

const _beaconId = 'req-am-1';
const _authorId = 'am';
const _b = 'in';
const _v = 'sm';
const _r = 'ego';
const _d = 'off-d';
const _k = 'off-k';
const _l = 'off-l';

final class _StubRepo implements ConstellationRepositoryPort {
  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async =>
      constellationReferenceField();
}

final class _GraphForwardRepo implements ForwardRepository {
  _GraphForwardRepo(this._graph);

  final ForwardGraph _graph;

  @override
  Future<ForwardGraph> fetchForwardGraph({required String beaconId}) async {
    expect(beaconId, _beaconId);
    return _graph;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Six-edge tree: A=am, B=in, V=sm (helper), R=ego, D/K/L off-field except R on field.
ForwardGraph _sixEdgeGraph() {
  final t = DateTime.utc(2026, 11, 6, 12);
  return ForwardGraph(
    beaconId: _beaconId,
    authorId: _authorId,
    helpOffererIds: {_v},
    edges: [
      ForwardGraphEdge(
        id: 'e-ab',
        beaconId: _beaconId,
        senderId: _authorId,
        recipientId: _b,
        createdAt: t,
        senderDisplayName: 'Anna',
        recipientDisplayName: 'Boris',
      ),
      ForwardGraphEdge(
        id: 'e-bv',
        beaconId: _beaconId,
        senderId: _b,
        recipientId: _v,
        parentEdgeId: 'e-ab',
        createdAt: t.add(const Duration(seconds: 1)),
        offerStatus: ForwardRecipientOfferStatus.accepted,
        senderDisplayName: 'Boris',
        recipientDisplayName: 'Vera',
      ),
      ForwardGraphEdge(
        id: 'e-ar',
        beaconId: _beaconId,
        senderId: _authorId,
        recipientId: _r,
        createdAt: t.add(const Duration(seconds: 2)),
        senderDisplayName: 'Anna',
        recipientDisplayName: 'Ego',
      ),
      ForwardGraphEdge(
        id: 'e-bd',
        beaconId: _beaconId,
        senderId: _b,
        recipientId: _d,
        parentEdgeId: 'e-ab',
        createdAt: t.add(const Duration(seconds: 3)),
        declinedInvite: true,
        senderDisplayName: 'Boris',
        recipientDisplayName: 'Dan',
      ),
      ForwardGraphEdge(
        id: 'e-bk',
        beaconId: _beaconId,
        senderId: _b,
        recipientId: _k,
        parentEdgeId: 'e-ab',
        createdAt: t.add(const Duration(seconds: 4)),
        forwardedOn: false,
        senderDisplayName: 'Boris',
        recipientDisplayName: 'Kim',
      ),
      ForwardGraphEdge(
        id: 'e-rl',
        beaconId: _beaconId,
        senderId: _r,
        recipientId: _l,
        parentEdgeId: 'e-ar',
        createdAt: t.add(const Duration(seconds: 5)),
        senderDisplayName: 'Ego',
        recipientDisplayName: 'Lee',
      ),
    ],
  );
}

Future<ConstellationCubit> _cubit({
  required ForwardRepository forwardRepo,
  bool? reduceMotionOverride,
}) async {
  final fixture = ConstellationStoreFixture(_StubRepo(), accountId: _viewer.id);
  await fixture.ready();
  final cubit = fixture.createCubit(
    viewer: _viewer,
    forwardCase: buildTestForwardCase(forwardRepo),
  );
  if (reduceMotionOverride != null) {
    cubit.reduceMotionMediaOverrideForTest = reduceMotionOverride;
  }
  await cubit.load();
  expect(cubit.state.status, isA<StateIsSuccess>());
  return cubit;
}

bool _hasTempOutline(ConstellationCubit cubit, String personId) =>
    cubit.forwardTreeTemporaryOutlinePersonIds.contains(personId);

ConstellationCubit _previewCubit() {
  final fixture = ConstellationStoreFixture(_StubRepo(), accountId: _viewer.id);
  return ConstellationCubit(
    case_: fixture.store,
    viewer: _viewer,
    loadOnCreate: false,
    forwardCase: buildTestForwardCase(_GraphForwardRepo(_sixEdgeGraph())),
  );
}

Future<void> _pumpPreview(
  WidgetTester tester, {
  required ConstellationRequest request,
  VoidCallback? onShowForwardTreeOnField,
  Locale locale = const Locale('en'),
}) async {
  final cubit = _previewCubit();
  addTearDown(() async {
    if (!cubit.isClosed) await cubit.close();
  });
  await tester.pumpPeopleTagsWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: BlocProvider<ConstellationCubit>.value(
          value: cubit,
          child: Scaffold(
            body: Center(
              child: ConstellationRequestPreviewSheet(
                request: request,
                authorDisplayName: 'Ann',
                onClose: () {},
                onShowForwardTreeOnField: onShowForwardTreeOnField,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  group('Field forwarding tree: return to caller', _returnToCaller);

  group(floatingFieldTestGroup, () {
    for (final brightness in Brightness.values) {
      for (final size in floatingFieldSurfaces) {
        testWidgets(
          'forward tree floats on a card and keeps Arrange, Replay and Close (${brightness.name}, ${size.width})',
          (tester) async {
            final cubit = (await tester.runAsync(() async {
              await loadBundledBodyFont();
              final cubit = await _cubit(
                forwardRepo: _GraphForwardRepo(_sixEdgeGraph()),
                reduceMotionOverride: false,
              );
              addTearDown(cubit.close);
              await cubit.enterForwardTreeMode(beaconId: _beaconId);
              return cubit;
            }))!;
            await pumpFloatingFieldControl(
              tester,
              ConstellationForwardTreeOverlayBar(cubit: cubit),
              size: size,
              brightness: brightness,
            );
            final bar = find.byType(ConstellationForwardTreeOverlayBar);
            final surfaces = floatingSurfaces(floatingControlSurfaces(bar));
            final card = tester.element(bar).tt.card;
            Future<void> tapAction(String name) async {
              await tester.tap(
                find.byKey(Key('constellation.forward_tree.$name')),
              );
              await tester.pump();
            }

            expect(cubit.state.forwardTreeOverlay?.arrangeAsTree, isFalse);
            await tapAction('arrange');
            expect(cubit.state.forwardTreeOverlay?.arrangeAsTree, isTrue);
            final generation = cubit.state.forwardTreeOverlay!.replayGeneration;
            await tapAction('replay');
            expect(
              cubit.state.forwardTreeOverlay!.replayGeneration,
              generation + 1,
            );
            expect(cubit.state.forwardTreeOverlay!.replaying, isTrue);
            await tapAction('close');
            expect(cubit.state.forwardTreeOverlay, isNull);
            expect(
              find.byKey(const Key('constellation.forward_tree.close')),
              findsNothing,
            );
            expectFloatingCard(surfaces, card, brightness);
          },
        );
      }
    }
  });

  for (final theme in [TenturaTheme.light(), TenturaTheme.dark()]) {
    testWidgets('semantic Field edge roles colour the help path '
        '(${theme.brightness.name})', (tester) async {
      const helpInk = Color(0xFFC52A2A);
      final cubit = (await tester.runAsync(
        () => _cubit(
          forwardRepo: _GraphForwardRepo(_sixEdgeGraph()),
          reduceMotionOverride: true,
        ),
      ))!;
      await pumpConstellationBody(
        tester,
        cubit,
        size: kPhoneSurface,
        theme: withFieldColourOverrides(theme, const {#edgeHelp: helpInk}),
        disableAnimations: true,
      );
      await cubit.enterForwardTreeMode(
        beaconId: _beaconId,
        helpOffererFocusId: _v,
      );
      await tester.pumpAndSettle();
      final helpEdges = [
        for (final edge in cubit.graphController.edges)
          if (cubit.edgeKindByPair[edge.semanticId] ==
              ConstellationEdgeKind.helpBranch)
            edge.semanticId,
      ];
      expect(helpEdges, hasLength(2));
      for (final id in helpEdges) {
        expect(
          fieldEdgeStrokeRgb(tester, cubit, id),
          helpInk.toARGB32() & 0x00FFFFFF,
          reason: id,
        );
      }
    });
  }

  group('Forward tree overlay (#774)', () {
    test('edge kinds and markers for six-edge graph', () async {
      final cubit = await _cubit(
        forwardRepo: _GraphForwardRepo(_sixEdgeGraph()),
        reduceMotionOverride: true,
      );
      await cubit.enterForwardTreeMode(beaconId: _beaconId, helpOffererFocusId: _v);
      expect(cubit.state.forwardTreeOverlay?.loading, isFalse);

      expect(
        cubit.edgeKindByPair.values.where((k) => k == ConstellationEdgeKind.helpBranch).length,
        2,
      );
      expect(
        cubit.edgeKindByPair.values.where((k) => k == ConstellationEdgeKind.forwardBranch).length,
        4,
      );

      expect(
        cubit.forwardTreeRecipientMarkerByPersonId[_v]?.name,
        'helped',
      );
      expect(
        cubit.forwardTreeRecipientMarkerByPersonId[_d]?.name,
        'cantHelp',
      );
      expect(
        cubit.forwardTreeRecipientMarkerByPersonId[_k]?.name,
        'notOpened',
      );
      expect(
        cubit.forwardTreeRecipientMarkerByPersonId[_authorId],
        isNull,
      );

      await cubit.close();
    });

    test('temporary outline for off-field L, cleared after exit', () async {
      final cubit = await _cubit(
        forwardRepo: _GraphForwardRepo(_sixEdgeGraph()),
        reduceMotionOverride: true,
      );
      await cubit.enterForwardTreeMode(beaconId: _beaconId);
      expect(cubit.state.forwardTreeOverlay?.loading, isFalse);

      expect(_hasTempOutline(cubit, _l), isTrue);

      cubit.exitForwardTreeMode();
      expect(cubit.state.forwardTreeOverlay, isNull);

      expect(
        cubit.graphController.renderSnapshot.topology.nodesById.keys.where((k) => k == 'fp:$_l'),
        isEmpty,
      );

      await cubit.close();
    });

    test('the Field layout seats an off-field tree person (#774)', () async {
      final cubit = await _cubit(
        forwardRepo: _GraphForwardRepo(_sixEdgeGraph()),
        reduceMotionOverride: true,
      );
      await cubit.enterForwardTreeMode(beaconId: _beaconId);
      expect(_hasTempOutline(cubit, _l), isTrue);

      final topology = cubit.graphController.renderSnapshot.topology;
      final positions = await layoutPositionsOnce(
        cubit.constellationSceneLayoutAlgorithm,
        nodes: {for (final node in topology.nodesById.values) node.payload},
        edges: {for (final edge in topology.edgesById.values) edge.payload},
      );
      expect(positions, contains('fp:$_l'));

      await cubit.close();
    });

    test('«Arrange as tree» toggles radial layout algorithm on scene', () async {
      final cubit = await _cubit(
        forwardRepo: _GraphForwardRepo(_sixEdgeGraph()),
        reduceMotionOverride: true,
      );
      await cubit.enterForwardTreeMode(beaconId: _beaconId);
      expect(cubit.state.forwardTreeOverlay?.loading, isFalse);
      expect(cubit.forwardTreeLayoutAlgorithmForTest, isNull);

      cubit.toggleForwardTreeArrange();
      expect(cubit.state.forwardTreeOverlay?.arrangeAsTree, isTrue);
      expect(
        cubit.forwardTreeLayoutAlgorithmForTest,
        isA<ConstellationForwardTreeRadialLayout>(),
      );

      cubit.toggleForwardTreeArrange();
      expect(cubit.state.forwardTreeOverlay?.arrangeAsTree, isFalse);
      expect(
        cubit.forwardTreeLayoutAlgorithmForTest,
        isNull,
      );

      await cubit.close();
    });

    test('disableAnimations shows full graph immediately', () async {
      final cubit = await _cubit(
        forwardRepo: _GraphForwardRepo(_sixEdgeGraph()),
        reduceMotionOverride: true,
      );
      await cubit.enterForwardTreeMode(beaconId: _beaconId);
      expect(cubit.state.forwardTreeOverlay?.loading, isFalse);

      expect(cubit.forwardTreeVisibleEdgesForTest.length, 6);
      expect(cubit.state.forwardTreeOverlay?.replaying, isFalse);

      await cubit.close();
    });

    test('replay completes with all edges visible (real time)', () async {
      final cubit = await _cubit(
        forwardRepo: _GraphForwardRepo(_sixEdgeGraph()),
        reduceMotionOverride: false,
      );
      await cubit.enterForwardTreeMode(beaconId: _beaconId);
      expect(cubit.state.forwardTreeOverlay?.loading, isFalse);
      expect(cubit.state.forwardTreeOverlay?.replayVisibleCount, 0);

      // Wait for the replay to finish, not for a margin past its length;
      // the 30 s cap is only a hang guard.
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while ((cubit.forwardTreeVisibleEdgesForTest.length < 6 ||
              (cubit.state.forwardTreeOverlay?.replaying ?? false)) &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(cubit.forwardTreeVisibleEdgesForTest.length, 6);
      expect(cubit.state.forwardTreeOverlay?.replaying, isFalse);

      await cubit.close();
    });
  });

  group('Request preview: Show on Field (#774)', () {
    testWidgets('shown for chain participant, hidden otherwise', (tester) async {
      await _pumpPreview(
        tester,
        request: const ConstellationRequest(
          id: 'b1',
          authorId: 'x',
          title: 'T',
          status: 0,
          viewerHasForwardEdge: true,
        ),
        onShowForwardTreeOnField: () {},
      );
      expect(find.byKey(const Key('constellation.request_preview.forward_tree')), findsOneWidget);

      await _pumpPreview(
        tester,
        request: const ConstellationRequest(
          id: 'b2',
          authorId: 'x',
          title: 'T',
          status: 0,
        ),
      );
      expect(find.byKey(const Key('constellation.request_preview.forward_tree')), findsNothing);
    });

    testWidgets('RU 375×667 preview forward-tree row does not overflow', (tester) async {
      await usePhoneSurface(tester);
      final l10n = lookupL10n(const Locale('ru'));
      await _pumpPreview(
        tester,
        locale: const Locale('ru'),
        request: const ConstellationRequest(
          id: 'b1',
          authorId: 'x',
          title: 'Нужна помощь с переездом',
          status: 0,
          viewerHasForwardEdge: true,
        ),
        onShowForwardTreeOnField: () {},
      );
      expect(find.text(l10n.constellationPreviewShowForwardTreeOnField), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

void _returnToCaller() {
  group('Request preview: Show on Field', () {
    for (final (label, key) in [
      ('Show on Field', 'constellation.request_preview.forward_tree'),
      ('Forwarded through', 'constellation.field_preview.forwarded'),
    ]) {
      testWidgets('$label opens one tree through reload and returns to the '
          'same preview and framing', (tester) async {
        await usePhoneSurface(tester);
        final reads = TreeReads((_) => _sixEdgeGraph());
        final cubit = treeField(reads);
        await cubit.load();
        await mountTreeField(tester, cubit);
        cubit.selectRequest(treeRequest);
        final before = await frameCaller(tester, cubit);
        final preview = find.byType(ConstellationRequestPreviewSheet);
        expect(
          tester.widget<ConstellationRequestPreviewSheet>(preview).request.id,
          treeRequest,
        );
        expect(before.state.selectedRequestId, treeRequest);
        final action = find.byKey(Key(key));
        await Scrollable.ensureVisible(tester.element(action), alignment: 0.5);
        await tester.pumpAndSettle();
        await tester.tap(action.hitTestable());
        await tester.pumpAndSettle();

        void expectSingleTree() {
          expect(reads.ids, [treeRequest]);
          expect(cubit.state.forwardTreeOverlay?.beaconId, treeRequest);
          expect(closeTree, findsOneWidget);
        }

        expectSingleTree();
        before.expectFitted(cubit);
        await tester.pump();
        expectSingleTree();
        await cubit.load();
        await tester.pumpAndSettle();
        expect(cubit.state.status, isA<StateIsSuccess>());
        expectSingleTree();
        await tester.tap(closeTree);
        await tester.pumpAndSettle();
        before.expectRestored(cubit);
        expect(
          tester.widget<ConstellationRequestPreviewSheet>(preview).request.id,
          treeRequest,
        );
        expect(reads.ids, [treeRequest]);
      });
    }
  });

  for (final size in [kPhoneSurface, const Size(320, 568)]) {
    group('Readable phone map at $size', () {
      testWidgets('close restores the selected person and original camera '
          'instead of keeping the tree fit', (tester) async {
        final cubit = treeField(TreeReads((_) => _sixEdgeGraph()));
        await cubit.load();
        await mountTreeField(tester, cubit, size: size);
        cubit.selectPerson('sm');
        final before = await frameCaller(tester, cubit);
        expect(before.state.selectedPersonId, 'sm');
        await cubit.enterForwardTreeMode(beaconId: treeRequest);
        await tester.pumpAndSettle();
        expect(closeTree, findsOneWidget);
        expect(treeEdgeIds(cubit), hasLength(6));
        before.expectFitted(cubit);
        await tester.tap(closeTree);
        await tester.pumpAndSettle();
        before.expectRestored(cubit);
      });

      testWidgets('a response after close cannot reopen the tree or move '
          'the caller', (tester) async {
        final response = Completer<ForwardGraph>();
        final reads = TreeReads((_) => response.future);
        final cubit = treeField(reads);
        await cubit.load();
        await mountTreeField(tester, cubit, size: size);
        cubit.selectPerson('in');
        final before = await frameCaller(tester, cubit);
        final pending = cubit.enterForwardTreeMode(beaconId: treeRequest);
        await tester.pump();
        expect(reads.ids, [treeRequest]);
        expect(cubit.state.forwardTreeOverlay?.loading, isTrue);
        cubit.exitForwardTreeMode();
        await tester.pumpAndSettle();
        expect(cubit.state.forwardTreeOverlay, isNull);
        final closed = FieldCaller(cubit);
        expectReadable(cubit);
        response.complete(_sixEdgeGraph());
        await pending;
        await tester.pumpAndSettle();
        before.expectRestored(cubit);
        closed.expectRestored(cubit);
        expect(treeEdgeIds(cubit), isEmpty);
      });

      testWidgets('the newer tree owns its edges and fit even when the '
          'older response finishes last', (tester) async {
        final a = Completer<ForwardGraph>();
        final b = Completer<ForwardGraph>();
        final reads = TreeReads(
          (id) => id == treeRequest ? a.future : b.future,
        );
        final cubit = treeField(reads);
        await cubit.load();
        await mountTreeField(tester, cubit, size: size);
        cubit.selectPerson('sm');
        final before = await frameCaller(tester, cubit);
        final first = cubit.enterForwardTreeMode(beaconId: treeRequest);
        await tester.pump();
        final second = cubit.enterForwardTreeMode(beaconId: otherRequest);
        await tester.pump();
        expect(reads.ids, [treeRequest, otherRequest]);
        final latest = singleDelivery(otherRequest);
        b.complete(latest);
        await second;
        await tester.pumpAndSettle();
        expect(cubit.state.forwardTreeOverlay?.beaconId, otherRequest);
        expectReadable(cubit);
        final newerFit = FieldCaller(cubit);
        a.complete(_sixEdgeGraph());
        await first;
        await tester.pumpAndSettle();
        expect(cubit.state.forwardTreeOverlay?.beaconId, otherRequest);
        expect(cubit.forwardTreeVisibleEdgesForTest, latest.edges);
        expect(
          treeEdgeIds(cubit).single,
          endsWith('#ft_${latest.edges.single.id}'),
        );
        newerFit.expectCamera(cubit);
        await tester.tap(closeTree);
        await tester.pumpAndSettle();
        before.expectRestored(cubit);
      });
    });
  }

  for (final locale in [const Locale('en'), const Locale('ru')]) {
    for (final (reason, code) in [
      ('access denied', '1102'),
      ('request missing', '1002'),
      ('no deliveries', null),
    ]) {
      testWidgets('$locale: $reason has a readable explanation, no edges and '
          'a working close button', (tester) async {
        await usePhoneSurface(tester);
        final reads = TreeReads((id) {
          if (code != null) throw RemoteApiException('internal', code: code);
          return ForwardGraph(beaconId: id, authorId: 'am');
        });
        final cubit = treeField(reads);
        await cubit.load();
        await mountTreeField(tester, cubit, locale: locale);
        await cubit.enterForwardTreeMode(beaconId: treeRequest);
        await tester.pumpAndSettle();
        expect(reads.ids, [treeRequest]);
        await expectExplainedTree(tester, cubit, locale, errorCode: code);
      });
    }
  }
}
