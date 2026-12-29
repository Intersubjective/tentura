// Opening and panning a draft on the canvas is independent of addressing it.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_app_bar.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/domain/entity/lazy_write_notice.dart';
import 'package:tentura/features/graph/domain/use_case/graph_trust_write_case.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/field_toolbar_checks.dart';
import '../../support/popup_menu_geometry.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'package:tentura/features/constellation/ui/util/layout_geometry_adapters.dart';

import '../../support/constellation_store_fixture.dart';
import 'fixtures/constellation_field_test_harness.dart';

const _ego = Profile(id: 'ego', displayName: 'Ego');

const _kindMenuRequest = Key('constellation.canvas.create_menu.request');
const _kindMenuPost = Key('constellation.canvas.create_menu.post');
const _createHereButton = Key('constellation.app_bar.create_here');
const _addPersonButton = Key('constellation.composer.add_person');

final class _StubRepository implements ConstellationRepositoryPort {
  _StubRepository(this.field);

  final ConstellationField field;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async => field;
}

final class _StubContextCubit extends Cubit<GraphPersonContextState>
    implements GraphPersonContextCubit {
  @override
  Stream<LazyWriteNotice> get lazyWriteNotices => const Stream.empty();

  @override
  Future<void> retryTrust([GraphTrustRevert? revert]) async {}

  _StubContextCubit() : super(const GraphPersonContextState());

  @override
  final void Function(Profile profile)? onProfilePatched = null;

  @override
  void selectProfile(Profile profile, {required bool intentional}) {}

  @override
  void dismiss() {}

  @override
  Future<void> trustSelected() async {}

  @override
  Future<void> untrustSelected() async {}

  @override
  void clearSelection() {}
}

const _peerIds = ['a', 'b', 'c', 'd', 'e', 'f'];

ConstellationField _field() => ConstellationField(
  loadedAt: DateTime.utc(2026, 10, 3),
  context: '',
  peers: [for (final id in _peerIds) ConstellationPerson(id: id)],
  edges: [
    for (final id in _peerIds)
      ConstellationTrustEdgeEntity(src: 'ego', dst: id, tier: 1),
  ],
  requests: const [],
);

void main() {
  late ConstellationCubit cubit;
  late ConstellationComposerCubit composer;
  late FakeUiEffectPort effects;
  late List<ForwardCubit> forwards;
  late List<BeaconKind> starts;

  ConstellationComposerCubit makeComposer(Map<String, Offset> positions) =>
      ConstellationComposerCubit(
        positions: positions,
        eligible: _peerIds.toSet(),
        createCubitFactory: (kind) {
          starts.add(kind);
          return BeaconCreateCubit(
            kind: kind,
            beaconCreateCase: buildBeaconCreateCase(),
            effects: effects,
          );
        },
        forwardCubitFactory: (id) {
          final f = ForwardCubit(
            beaconId: id,
            embedded: true,
            effects: effects,
            debugSkipInitialLoad: true,
          );
          forwards.add(f);
          return f;
        },
      );

  Future<void> pumpTree(
    WidgetTester tester, {
    Size size = const Size(1200, 900),
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: MediaQuery(
          data: MediaQueryData(size: size),
          child: TenturaResponsiveScope(
            child: MultiBlocProvider(
              providers: [
                BlocProvider<ConstellationCubit>.value(value: cubit),
                BlocProvider(
                  create: (_) => constellationSelectionForFieldBodyTests(),
                ),
                BlocProvider<GraphPersonContextCubit>(
                  create: (_) => _StubContextCubit(),
                ),
                BlocProvider<ScreenCubit>(create: (_) => ScreenCubit(effects)),
                BlocProvider<ConstellationComposerCubit>.value(
                  value: composer,
                ),
              ],
              child:
                  BlocListener<
                    ConstellationComposerCubit,
                    ConstellationComposerState
                  >(
                    bloc: composer,
                    // The screen's own wiring: the Field recomposes for the session.
                    listenWhen: (prev, curr) =>
                        cubit.state.isComposing !=
                            (composer.createCubit != null) ||
                        !setEquals(prev.eligible, curr.eligible),
                    listener: (context, selection) {
                      if (composer.createCubit == null) {
                        cubit.exitComposing();
                      } else {
                        cubit.enterComposing(
                          draftCentre: selection.center.offset,
                          candidateIds: selection.eligible,
                          selectedIds: selection.selected,
                          onToggle: composer.toggleMapRecipient,
                        );
                      }
                    },
                    child: const Column(
                      children: [
                        ConstellationAppBarRow(
                          legendExpanded: false,
                          onToggleLegend: _noop,
                        ),
                        Expanded(
                          child: ConstellationBody(
                            legendExpanded: false,
                            onToggleLegend: _noop,
                          ),
                        ),
                      ],
                    ),
                  ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// Settles the layout first, then swaps in a composer whose people sit at
  /// fixed scene distances from the empty-canvas entry point, so selection
  /// counts do not depend on the layout algorithm.
  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1200, 900),
  }) async {
    if (size == const Size(1200, 900)) {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
    } else {
      // A phone: the real view must be this big, or taps below the default
      // 800x600 test surface miss the widgets.
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      addTearDown(tester.view.reset);
    }
    await tester.runAsync(() async {
      cubit = ConstellationCubit(
        case_: ConstellationStoreFixture(
          _StubRepository(_field()),
          accountId: 'ego',
        ).store,
        viewer: _ego,
      );
      await cubit.stream.firstWhere((s) => s.status is StateIsSuccess);
    });
    // The first-visit hint would sit over the composer sheet on a phone.
    cubit.dismissFieldHoldHint();
    effects = FakeUiEffectPort();
    forwards = [];
    starts = [];
    composer = makeComposer(const {});
    await pumpTree(tester, size: size);
    await tester.pumpAndSettle();
    final entry = cubit.graphController.viewportLocalToScene(
      tester
              .getSize(find.byType(GraphView<NodeDetails, EdgeDetails>))
              .bottomRight(Offset.zero) -
          const Offset(40, 40),
    );
    const distances = <double>[40, 80, 120, 300, 600, 1000];
    composer = makeComposer({
      for (var i = 0; i < _peerIds.length; i++)
        _peerIds[i]: entry + Offset(distances[i], 0),
    });
    await pumpTree(tester, size: size);
    await tester.pump(const Duration(milliseconds: 400));
  }

  tearDown(() async {
    for (final f in forwards) {
      await f.close();
    }
  });

  Rect canvas(WidgetTester tester) =>
      tester.getRect(find.byType(GraphView<NodeDetails, EdgeDetails>));

  /// Empty canvas spot near the bottom-right corner, in viewport-local space.
  Offset emptyLocal(WidgetTester tester) =>
      canvas(tester).size.bottomRight(Offset.zero) - const Offset(40, 40);

  Future<void> secondaryTapAt(WidgetTester tester, Offset global) async {
    final g = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await g.down(global);
    await g.up();
    await tester.pump();
  }

  Future<void> startViaSecondaryTap(WidgetTester tester) async {
    await secondaryTapAt(tester, canvas(tester).topLeft + emptyLocal(tester));
    await tester.tap(find.byKey(_kindMenuRequest));
    await tester.pump();
  }

  for (final longPress in [false, true]) {
    final gesture = longPress ? 'long-press' : 'right-click';
    testWidgets('a canvas $gesture opens the create menu at the pointer', (
      tester,
    ) async {
      await pump(tester);
      final bounds = canvas(tester);
      final global = Offset(bounds.center.dx + 100, bounds.top + 180);
      final scene = cubit.graphController.viewportLocalToScene(
        global - bounds.topLeft,
      );
      if (longPress) {
        await tester.longPressAt(global);
        await tester.pump();
      } else {
        await secondaryTapAt(tester, global);
      }

      final request = find.byKey(_kindMenuRequest);
      final menu = popupMenuRect(tester, request);
      expect(find.byKey(_kindMenuPost), findsOneWidget);
      expect(composer.createCubit, isNull);
      await tester.tap(request);
      await tester.pump();
      expect(composer.createCubit, isNotNull);
      expect(composer.kind.name, 'request');
      expect((composer.selection.center.offset - scene).distance, lessThan(1));
      expectPopupAtPointer(menu, global);
    });
  }

  group('Offering creation on blank map space during selection', () {
    for (final touch in [false, true]) {
      testWidgets('${touch ? 'Touch hold' : 'Secondary click'} offers creation '
          'without drawing a selection box', (tester) async {
        await pump(tester);
        tester.constellationSelectionUnderTest().setSelecting(true);
        await tester.pumpAndSettle();
        final box = find.byKey(const Key('constellation.selection.box_rect'));
        final bounds = canvas(tester);
        final gesture = await tester.startGesture(
          Offset(bounds.center.dx + 100, bounds.top + 180),
          kind: touch ? PointerDeviceKind.touch : PointerDeviceKind.mouse,
          buttons: touch ? kPrimaryButton : kSecondaryMouseButton,
        );
        await tester.pump(
          touch
              ? kLongPressTimeout + const Duration(milliseconds: 1)
              : Duration.zero,
        );
        expect(tester.widget<CustomPaint>(box).painter, isNull);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.byKey(_kindMenuRequest), findsOneWidget);
        expect(find.byKey(_kindMenuPost), findsOneWidget);
        expect(tester.widget<CustomPaint>(box).painter, isNull);
        expect(composer.createCubit, isNull);
      });
    }
  });

  group('Field creation on a panned and zoomed Graph', () {
    for (final (kind, label) in [
      (BeaconKind.request, 'New request'),
      (BeaconKind.post, 'New chat'),
    ]) {
      testWidgets(
        '$label uses the viewport centre from the bar and the pressed point from either canvas gesture',
        (tester) async {
          final nav = registerFakeAppNavigator();
          await pump(tester);
          final graph = cubit.graphController;
          Offset centre() => graph.viewportLocalToScene(
            graph.viewportSize!.center(Offset.zero),
          );
          final originalScale = graph.cameraScale;
          final originalCentre = centre();
          graph.zoomOut(0.8);
          if (graph.cameraScale == originalScale) graph.zoomIn(1.25);
          graph.jumpToPosition(originalCentre + const Offset(45, 70));
          await tester.pumpAndSettle();
          final scale = graph.cameraScale;
          final translation = graph.sceneToViewportLocal(Offset.zero);
          final before = centre();
          expect(scale, isNot(originalScale));
          expect(before, isNot(originalCentre));
          final cancel = find.byKey(
            const Key('constellation.app_bar.cancel_composer'),
          );
          Future<void> checkDraft(Offset expected, int total) async {
            expect(starts, List.filled(total, kind));
            expect(composer.createCubit, isNotNull);
            expect(composer.kind, kind);
            expect(
              (composer.selection.center.offset - expected).distance,
              lessThan(1),
            );
            expect(nav.intents, isEmpty);
            expect(cubit.state.isComposing, isTrue);
            expect(cancel.hitTestable(), findsOneWidget);
            await tester.tap(cancel);
            await tester.pumpAndSettle();
            expect(composer.createCubit, isNull);
            final field = tester
                .element(find.byType(ConstellationBody))
                .read<ConstellationCubit>();
            expect(field, same(cubit));
            expect(field.state.viewMode, ConstellationViewMode.map);
            expect(field.state.isComposing, isFalse);
            expect(graph.cameraScale, scale);
            expect(graph.sceneToViewportLocal(Offset.zero), translation);
            expect(centre(), before);
          }

          for (final (i, touch) in [true, false].indexed) {
            final bounds = canvas(tester);
            final pointer = Offset(bounds.center.dx + 100, bounds.top + 180);
            final scene = graph.viewportLocalToScene(pointer - bounds.topLeft);
            expect((scene - before).distance, greaterThan(10));
            if (touch) {
              await tester.longPressAt(pointer);
              await tester.pump();
            } else {
              await secondaryTapAt(tester, pointer);
            }
            final request = find.byKey(_kindMenuRequest).hitTestable();
            final post = find.byKey(_kindMenuPost).hitTestable();
            expect(request, findsOneWidget);
            expect(post, findsOneWidget);
            expect(
              find.text('Add someone not on Tentura yet').hitTestable(),
              findsOneWidget,
            );
            expect(fieldCreationMenuLabels(tester), hasLength(3));
            expectPopupAtPointer(popupMenuRect(tester, request), pointer);
            expect(starts, List.filled(i, kind));
            await tester.tap(kind == BeaconKind.request ? request : post);
            await tester.pumpAndSettle();
            await checkDraft(scene, i + 1);
          }

          final plus = find.byKey(_createHereButton).hitTestable();
          expect(plus, findsOneWidget);
          await tester.tap(plus);
          await tester.pumpAndSettle();
          expect(starts, [kind, kind]);
          expect(fieldCreationMenuLabels(tester), [
            'New request',
            'New chat',
            'Add person',
          ]);
          await tester.tap(find.text(label).hitTestable());
          await tester.pumpAndSettle();
          await checkDraft(before, 3);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Graph toolbar creation', () {
    Future<L10n> openMenu(WidgetTester tester) async {
      final plus = find.byKey(_createHereButton).hitTestable();
      expect(plus, findsOneWidget);
      final l10n = L10n.of(tester.element(plus))!;
      await tester.tap(plus);
      await tester.pumpAndSettle();
      return l10n;
    }

    testWidgets(
      'the Graph plus starts a Request draft at the viewport centre',
      (
        tester,
      ) async {
        await pump(tester);
        final centre = cubit.graphController.viewportLocalToScene(
          canvas(tester).size.center(Offset.zero),
        );

        final l10n = await openMenu(tester);
        final request = find
            .descendant(
              of: find.bySubtype<PopupMenuItem<dynamic>>(),
              matching: find.text(l10n.newBeacon),
            )
            .hitTestable();
        expect(request, findsOneWidget);
        expect(composer.createCubit, isNull);

        await tester.tap(request);
        await tester.pump();

        expect(composer.createCubit, isNotNull);
        expect(composer.kind, BeaconKind.request);
        expect(
          (composer.selection.center.offset - centre).distance,
          lessThan(2),
        );
      },
    );

    testWidgets('the Graph plus shows the three universal creation actions', (
      tester,
    ) async {
      await pump(tester);

      final l10n = await openMenu(tester);
      expect(fieldCreationMenuLabels(tester), [
        l10n.newBeacon,
        l10n.postsTabNewPost,
        l10n.personCreateEntry,
      ]);
    });
  });

  group('canvas entry gestures', () {
    testWidgets('secondary tap on empty canvas opens the kind menu and starts '
        'the composer at that point', (tester) async {
      await pump(tester);
      final local = emptyLocal(tester);
      final scene = cubit.graphController.viewportLocalToScene(local);

      await secondaryTapAt(tester, canvas(tester).topLeft + local);
      expect(find.byKey(_kindMenuRequest), findsOneWidget);
      expect(
        composer.createCubit,
        isNull,
        reason: 'nothing starts before a choice',
      );

      await tester.tap(find.byKey(_kindMenuRequest));
      await tester.pump();

      expect(composer.createCubit, isNotNull);
      expect(composer.kind.name, 'request');
      expect((composer.selection.center.offset - scene).distance, lessThan(1));
    });

    testWidgets('long press on empty canvas opens the kind menu and starts the '
        'composer at that point', (tester) async {
      await pump(tester);
      final local = emptyLocal(tester);
      final scene = cubit.graphController.viewportLocalToScene(local);

      final g = await tester.createGesture();
      await g.down(canvas(tester).topLeft + local);
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 1));
      await g.up();
      await tester.pump();
      expect(find.byKey(_kindMenuRequest), findsOneWidget);
      expect(
        composer.createCubit,
        isNull,
        reason: 'nothing starts before a choice',
      );

      await tester.tap(find.byKey(_kindMenuRequest));
      await tester.pump();

      expect(composer.createCubit, isNotNull);
      expect((composer.selection.center.offset - scene).distance, lessThan(1));
    });

    group('the kind menu offers both choices now posts are enabled', () {
      testWidgets('opened by secondary tap', (tester) async {
        expect(kPostsEnabled, isTrue, reason: 'this guards the enabled state');
        await pump(tester);

        await secondaryTapAt(
          tester,
          canvas(tester).topLeft + emptyLocal(tester),
        );

        expect(find.byKey(_kindMenuRequest), findsOneWidget);
        expect(find.byKey(_kindMenuPost), findsOneWidget);
      });

      testWidgets('opened by long press', (tester) async {
        await pump(tester);

        final g = await tester.createGesture();
        await g.down(canvas(tester).topLeft + emptyLocal(tester));
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 1));
        await g.up();
        await tester.pump();

        expect(find.byKey(_kindMenuRequest), findsOneWidget);
        expect(find.byKey(_kindMenuPost), findsOneWidget);
      });
    });
  });

  group('draft on the canvas', () {
    testWidgets('a draft offers no audience resize handle or slider', (
      tester,
    ) async {
      await pump(tester);
      await startViaSecondaryTap(tester);
      await tester.pumpAndSettle();
      expect(composer.createCubit, isNotNull);
      expect(find.byType(Slider), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is MouseRegion &&
              w.cursor == SystemMouseCursors.resizeLeftRight,
        ),
        findsNothing,
      );
    });

    testWidgets('a draft paints no audience circle around its scene point', (
      tester,
    ) async {
      await pump(tester);
      await startViaSecondaryTap(tester);
      await tester.pumpAndSettle();
      expect(composer.createCubit, isNotNull);
      final point = composer.selection.center.offset;
      // A filled disk with an outline centred on the scene point is the
      // audience overlay, not the draft marker in local coordinates.
      final overlay = paints
        ..circle(x: point.dx, y: point.dy, style: PaintingStyle.fill)
        ..circle(x: point.dx, y: point.dy, style: PaintingStyle.stroke);
      for (final element in find.byType(CustomPaint).evaluate()) {
        if ((element.widget as CustomPaint).painter case final painter?) {
          expect(
            (Canvas canvas) => painter.paint(canvas, element.size!),
            isNot(overlay),
          );
        }
      }
    });

    Future<void> enterManualSelection(WidgetTester tester) async {
      await startViaSecondaryTap(tester);
      await tester.tap(find.byKey(_addPersonButton));
      await tester.pump();
      expect(composer.state.manualSelectionEnabled, isTrue);
      expect(composer.state.selected, isEmpty);
    }

    Offset personGlobal(WidgetTester tester, String id) {
      final scene = cubit.graphController.getPositionOrNullForId('fp:$id')!;
      return canvas(tester).topLeft +
          cubit.graphController.sceneToViewportLocal(scene);
    }

    Future<void> tapPerson(
      WidgetTester tester,
      String id,
      PointerDeviceKind kind,
    ) async {
      await tester.tapAt(personGlobal(tester, id), kind: kind);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    /// The part of the map the composer does not cover.
    Rect uncoveredMap(WidgetTester tester) {
      final map = canvas(tester);
      final sheet = find.byKey(const Key('constellation.composer.sheet'));
      return sheet.evaluate().isEmpty
          ? map
          : Rect.fromLTRB(
              map.left,
              map.top,
              map.right,
              tester.getRect(sheet).top,
            );
    }

    /// A point in [area] with no person within a node's reach.
    Offset blankPoint(WidgetTester tester, Rect area) {
      final centres = [
        for (final id in _peerIds) personGlobal(tester, id),
      ];
      for (final y in [0.2, 0.35, 0.5, 0.65, 0.8]) {
        for (final x in [0.15, 0.3, 0.5, 0.7, 0.85]) {
          final p = area.topLeft + Offset(area.width * x, area.height * y);
          if (centres.every((c) => (c - p).distance > 80)) return p;
        }
      }
      fail('no blank point in $area; people at $centres');
    }

    final chipA = find.byKey(const Key('constellation.composer.chip.a'));
    final chipB = find.byKey(const Key('constellation.composer.chip.b'));
    const kinds = [PointerDeviceKind.touch, PointerDeviceKind.mouse];

    group('manual selection of people the composer placed on the map', () {
      for (final kind in kinds) {
        testWidgets(
          'a ${kind.name} tap on a placed person selects them and shows '
          'their recipient chip',
          (tester) async {
            await pump(tester);
            await enterManualSelection(tester);
            expect(chipA, findsNothing);

            await tapPerson(tester, 'a', kind);

            expect(composer.state.selected, contains('a'));
            expect(chipA, findsOneWidget);
          },
        );

        testWidgets(
          'a ${kind.name} tap on a placed person on a phone-sized screen, '
          'after panning them into the map above the composer sheet, shows '
          'their recipient chip',
          (tester) async {
            await pump(tester, size: const Size(375, 667));
            await enterManualSelection(tester);

            final map = canvas(tester);
            final visible = uncoveredMap(tester);
            expect(
              visible.height,
              lessThan(map.height),
              reason: 'the composer sheet must cover part of the phone map',
            );
            // Pan from a blank spot, so the press cannot grab a person.
            final from = blankPoint(tester, visible);
            final toVisibleCentre = visible.center - personGlobal(tester, 'a');
            final pan = await tester.startGesture(from, kind: kind);
            await pan.moveBy(toVisibleCentre / 2);
            await pan.moveBy(toVisibleCentre / 2);
            await pan.up();
            await tester.pumpAndSettle();
            expect(composer.state.selected, isEmpty);

            final at = personGlobal(tester, 'a');
            expect(
              visible.deflate(20).contains(at),
              isTrue,
              reason: 'the person must be panned into the uncovered map',
            );
            await tester.tapAt(at, kind: kind);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));

            expect(composer.state.selected, contains('a'));
            expect(chipA, findsOneWidget);
          },
        );

        testWidgets(
          'a second ${kind.name} tap on a selected placed person removes '
          'their recipient chip',
          (tester) async {
            await pump(tester);
            await enterManualSelection(tester);

            await tapPerson(tester, 'a', kind);
            expect(chipA, findsOneWidget);
            await tapPerson(tester, 'a', kind);

            expect(composer.state.selected, isEmpty);
            expect(chipA, findsNothing);
          },
        );

        testWidgets(
          'a ${kind.name} tap selects only the tapped placed person',
          (tester) async {
            await pump(tester);
            await enterManualSelection(tester);

            await tapPerson(tester, 'b', kind);

            expect(composer.state.selected, {'b'});
            expect(chipB, findsOneWidget);
            expect(chipA, findsNothing);
          },
        );

        testWidgets(
          'a ${kind.name} drag that moves a placed person and is released '
          'on them does not select them, and a later tap still does',
          (tester) async {
            await pump(tester);
            await enterManualSelection(tester);
            final before = personGlobal(tester, 'a');

            final drag = await tester.startGesture(before, kind: kind);
            if (kind == PointerDeviceKind.touch) {
              // Touch lifts a person with a hold first.
              await tester.pump(
                kLongPressTimeout + const Duration(milliseconds: 50),
              );
            }
            await drag.moveBy(const Offset(0, 40));
            await drag.moveBy(const Offset(0, 40));
            await tester.pump(const Duration(milliseconds: 50));
            await drag.up();
            await tester.pump(const Duration(milliseconds: 400));

            expect(
              (personGlobal(tester, 'a') - before).distance,
              greaterThan(30),
              reason: 'the drag must really have moved the person',
            );
            expect(composer.state.selected, isEmpty);
            expect(chipA, findsNothing);

            await tapPerson(tester, 'a', kind);
            expect(composer.state.selected, {'a'});
            expect(chipA, findsOneWidget);
          },
        );
      }

      testWidgets(
        'a tap on blank canvas selects nobody, while a tap on a person does',
        (tester) async {
          await pump(tester);
          await enterManualSelection(tester);

          final blank = blankPoint(tester, uncoveredMap(tester));
          await tester.tapAt(blank);
          await tester.pump(const Duration(milliseconds: 400));
          expect(composer.state.selected, isEmpty);
          expect(chipA, findsNothing);

          // Positive control: taps are not simply dropped.
          await tapPerson(tester, 'a', PointerDeviceKind.touch);
          expect(composer.state.selected, {'a'});
        },
      );
    });

    testWidgets(
      'panning the canvas preserves an empty audience and draft position',
      (
        tester,
      ) async {
        await pump(tester);
        await startViaSecondaryTap(tester);
        final before = composer.selection;
        final from = canvas(tester).center + const Offset(200, 200);
        final probe = cubit.graphController.sceneToViewportLocal(
          before.center.offset,
        );

        final g = await tester.startGesture(from);
        await g.moveBy(const Offset(-80, -60));
        await g.moveBy(const Offset(-80, -60));
        await g.up();
        await tester.pump();

        expect(
          cubit.graphController.sceneToViewportLocal(before.center.offset),
          isNot(probe),
          reason: 'the gesture must really have panned the camera',
        );
        expect(composer.selection.selected, isEmpty);
        expect(composer.selection.center, before.center);
      },
    );
  });
}

void _noop() {}
