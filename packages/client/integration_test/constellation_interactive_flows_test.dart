import 'dart:ui' show PointerDeviceKind, Tristate;

import 'package:flutter/gestures.dart'
    show PointerScrollEvent, kLongPressTimeout;

import 'package:auto_route/auto_route.dart' show TabsRouter;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:gql/ast.dart' as gql;
import 'package:gql/language.dart' show printNode;
import 'package:integration_test/integration_test.dart';
import 'package:tentura/app/router/root_router.dart' show HomeRoute, RootRouter;
import 'package:tentura/consts.dart' show kPathBeaconNew;
import 'package:tentura/features/beacon_create/ui/screen/beacon_create_screen.dart';
import 'package:tentura/features/constellation/ui/dashboard/field_overview.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura/features/constellation/data/gql/_g/constellation_layout_snapshots.req.gql.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_state.dart';
import 'package:tentura/features/constellation/ui/util/constellation_graph_scene.dart';
import 'package:tentura/features/constellation/ui/util/constellation_presentation_frame.dart'
    show
        ConstellationDetailLevel,
        kConstellationDistrictDetailScale,
        settledConstellationDetailLevel;
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_layout_history_sheet.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_rearrange_preview_bar.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_selection_layers.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_composer_sheet.dart';
import 'package:tentura/features/constellation/ui/widget/field_collapsing_app_bar.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart'
    show ProfileCubit;
import 'package:tentura/features/phantoms/domain/entity/person_note.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/features/phantoms/domain/port/person_note_repository_port.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_lens_panel.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/home/ui/widget/my_work_navbar_item.dart';
import 'package:tentura/ui/navigation/home_tab.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart' show ScreenCubit;
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_geometry.dart';

import 'package:web/web.dart' as web;

import '../test/features/constellation/fixtures/field_arrangement_keys.dart';
import '../test/features/constellation/fixtures/field_choose_caller.dart';
import '../test/features/constellation/fixtures/selection_categories.dart';
import 'support/browser_graphql_transport_probe.dart';
import 'support/browser_history.dart' show browserBack, browserRoute;
import 'support/e2e_test_helpers.dart';
import 'support/field_history_probe.dart';
import 'support/field_viewer_reload.dart';

// Issue #235 U40 web e2e for the interactive Constellation flows that
// constellation_protocol_release_test.dart (drag, failure) does not cover:
// data arriving mid-drag, Re-arrange and the map composer's person drag
// (never recipient intent), and the composer's explicit recipients holding
// through zoom, window resize and draft drags after a reload at each size.

Finder _node(ConstellationAnchorTarget target) => find.byKey(
  TestIds.key(TestIds.graphNode(target.graphNodeId)),
);

Offset _position(WidgetTester tester, ConstellationAnchorTarget target) {
  final point = readConstellationCubit(tester).graphController.renderSnapshot
      .resolvePosition(constellationGraphNodeIdForTarget(target))!;
  return Offset(point.x, point.y);
}

Map<String, Offset> _allPositions(WidgetTester tester) {
  final snapshot = readConstellationCubit(
    tester,
  ).graphController.renderSnapshot;
  return {
    for (final id in snapshot.topology.nodesById.keys)
      if (snapshot.resolvePosition(id) case final point?)
        id: Offset(point.x, point.y),
  };
}

Offset _anchorPoint(double xUnits, double yUnits) {
  final point = constellationV1AnchorToPoint(
    ConstellationAnchorPosition(
      xUnits: xUnits,
      yUnits: yUnits,
      coordinateSpaceVersion: kConstellationCoordinateSpaceVersionV1,
    ),
  );
  return Offset(point.x, point.y);
}

/// Runs «Re-arrange» where the released Field offers it (arrange v2): the
/// Arrange camera control enters Arranging, and Re-arrange is in the
/// Automatic layout submenu of the Arranging toolbar.
Future<void> _rearrangeFreeNodes(WidgetTester tester) async {
  final toolbar = find.byKey(const Key('constellation.arranging.toolbar'));
  if (!finderHasMatch(toolbar)) {
    await tapConstellationControl(tester, _arrangeControl);
  }
  await tapConstellationControl(
    tester,
    find.byKey(const Key('constellation.arranging.more')),
  );
  final l10n = L10n.of(tester.element(find.byType(ConstellationBody)))!;
  await tapConstellationControl(
    tester,
    find.text(l10n.constellationAutomaticLayout),
  );
  await tapConstellationControl(tester, find.text(l10n.constellationRearrange));
}

final _arrangeControl = find.byKey(const Key('constellation.camera.arrange'));

void _expectPoint(Offset actual, Offset expected, {String? reason}) {
  expect(actual.dx, closeTo(expected.dx, 1), reason: reason);
  expect(actual.dy, closeTo(expected.dy, 1), reason: reason);
}

/// Placement writes the app itself sent; setup writes made through the test
/// helpers (client op ids `anchor-…`) share the browser transport.
List<Map<String, dynamic>> _appApplies(BrowserGraphqlTransportProbe network) =>
    [
      for (final entry in network.applies)
        if (((entry['variables'] as Map)['ops'] as List)
            .cast<Map<String, dynamic>>()
            .any(
              (op) => !(op['clientOpId'] as String).startsWith('anchor-'),
            ))
          entry,
    ];

ConstellationComposerCubit _composer(WidgetTester tester) =>
    tester.element(find.byType(ConstellationBody)).read();

// These controls update the mounted map. In a live browser the generic
// 24-frame tap delay costs at least 1.2 s per action across the matrix.
// Wait for the actual hit target and its rebuild instead.
const _frame = Duration(milliseconds: 16);

Future<void> _tapFieldControl(WidgetTester tester, Finder control) async {
  await pumpUntil(
    tester,
    () => finderHasMatch(control.hitTestable()),
    step: _frame,
    label: 'tappable ${control.describeMatch(Plurality.one)}',
  );
  await tester.tap(control.hitTestable().first);
  await pumpSettleBounded(tester, step: _frame);
}

Future<void> _openArranging(WidgetTester tester) async {
  readConstellationCubit(tester).setViewMode(ConstellationViewMode.map);
  await _tapFieldControl(tester, _arrangeControl);
  await pumpUntilVisible(
    tester,
    find.byKey(const Key('constellation.arranging.toolbar')),
  );
}

/// Replace Home, not just its selected tab (tabs retain their Cubit).
Future<void> _remountHistory(
  WidgetTester tester,
  Size window,
  String locale,
) async {
  e2eDrainExceptions = false;
  await launchApp(app.main);
  final fixture = await bootstrapFixture(runId: uniqueRunId('field-history'));
  await loginAs(tester, fixture.authorEmail);
  final settings = GetIt.I<SettingsCubit>();
  final previous = settings.state.localePreference;
  addTearDown(() => GetIt.I<SettingsCubit>().setLocalePreference(previous));
  await settings.setLocalePreference(locale);
  final person = ConstellationAnchorTarget.person(fixture.helperUserId);
  await upsertConstellationAnchor(
    targetKind: 'PERSON',
    targetId: person.id,
    xUnits: -2,
    yUnits: 0,
  );
  addTearDown(tester.view.resetPhysicalSize);
  Future<void> reloadAppAtWindow() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpBounded(tester, frames: 8);
    tester.view.physicalSize = window * tester.view.devicePixelRatio;
    await launchApp(app.main);
    await pumpBounded(tester, frames: 12);
    await openConstellation(tester);
    final context = tester.element(find.byType(ConstellationBody));
    expect(MediaQuery.sizeOf(context), window);
    expect(Localizations.localeOf(context).languageCode, locale);
    expect(readConstellationCubit(tester).viewerId, fixture.authorUserId);
  }

  await reloadAppAtWindow();
  final first = readConstellationCubit(tester);
  await _openArranging(tester);
  await pumpUntilVisible(tester, _node(person));
  final before = _position(tester, person);
  _expectPoint(before, _anchorPoint(-2, 0));
  await dragConstellationAnchorViaGraph(
    tester: tester,
    target: person,
    dragDelta: const Offset(45, 50),
  );
  await pumpUntil(
    tester,
    () => first.canUndoArrangement && !first.state.hasPendingPlacementWrite,
    label: 'person drag acknowledged',
  );
  final dropped = _position(tester, person);
  expect((dropped - before).distance, greaterThan(1));

  await GetIt.I<RootRouter>().replaceAll([
    const HomeRoute(),
  ], updateExistingRoutes: false);
  await pumpUntil(tester, () => first.isClosed, label: 'old Field disposed');
  await openConstellation(tester);
  final next = readConstellationCubit(tester);
  expect(next, isNot(same(first)));
  expect(next.viewerId, fixture.authorUserId);
  await _openArranging(tester);
  _expectPoint(_position(tester, person), dropped);
  final undo = find.byKey(const Key('constellation.arranging.undo'));
  final redo = find.byKey(const Key('constellation.arranging.redo'));
  expect(tester.widget<IconButton>(undo).onPressed, isNotNull);
  await tapConstellationControl(tester, undo);
  await pumpUntil(
    tester,
    () => next.canRedoArrangement && !next.state.hasPendingPlacementWrite,
    label: 'inverse placement acknowledged',
  );
  _expectPoint(_position(tester, person), before);
  // Observe the actual button before a refresh can rebuild the toolbar.
  await pumpBounded(tester, frames: 12);
  final redoAfterUndo = tester.widget<IconButton>(redo).onPressed != null;
  await reloadConstellation(tester);
  _expectPoint(_position(tester, person), before);
  final redoAfterRefresh = tester.widget<IconButton>(redo).onPressed != null;

  // A cold boot replaces the singleton. Only the persisted inverse, not
  // the in-memory redo stack, must survive that boundary.
  await reloadAppAtWindow();
  expect(next.isClosed, isTrue);
  expect(readConstellationCubit(tester), isNot(same(next)));
  await setConstellationViewMode(tester, ConstellationViewMode.map);
  await pumpUntilVisible(tester, _node(person));
  _expectPoint(_position(tester, person), before, reason: 'Undo after reload');
  expect(
    (afterUndo: redoAfterUndo, afterFieldReload: redoAfterRefresh),
    (afterUndo: true, afterFieldReload: true),
    reason: 'Redo must be enabled after Undo and stay enabled on Field reload',
  );
}

Future<BrowserGraphqlTransportProbe> _reloadFieldAt(
  WidgetTester tester,
  Size window,
  String locale,
) async {
  // Cold boot after emulation, not an in-place resize of the loaded map.
  await tester.pumpWidget(const SizedBox.shrink());
  await pumpSettleBounded(tester, step: _frame);
  addTearDown(tester.view.resetPhysicalSize);
  tester.view.physicalSize = window * tester.view.devicePixelRatio;
  final field = HomeTabSpec.forTab(HomeTab.constellation);
  web.window.history.replaceState(null, '', field.path);
  final dispatcher = tester.binding.platformDispatcher
    ..defaultRouteNameTestValue = field.path;
  addTearDown(dispatcher.clearDefaultRouteNameTestValue);
  final network = BrowserGraphqlTransportProbe()..install();
  addTearDown(network.dispose);
  await launchApp(app.main);
  final body = find.byType(ConstellationBody);
  await pumpUntil(
    tester,
    () => finderHasMatch(body),
    step: _frame,
    label: 'Field mounted after reload',
  );
  final context = tester.element(body);
  expect(MediaQuery.sizeOf(context), window);
  expect(Localizations.localeOf(context).languageCode, locale);
  return network;
}

Future<void> composerAudienceFlows() async {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerComposerAudienceCases(binding);
}

void registerComposerAudienceCases(
  IntegrationTestWidgetsFlutterBinding binding,
) {
  for (final (window, locale) in const [
    (Size(320, 568), 'ru'),
    (Size(375, 667), 'ru'),
    (Size(1280, 800), 'en'),
  ]) {
    testWidgets(
      'a draft beside three people stays unaddressed through camera and touch gestures at $window $locale',
      (tester) async {
        binding.framePolicy =
            LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;
        e2eDrainExceptions = false;
        await launchApp(app.main);
        final fixture = await bootstrapClosureFixture(
          runId: uniqueRunId('composer-intent'),
        );
        await loginAs(tester, fixture.authorEmail);
        final people = [
          for (final id in fixture.helperUserIds)
            ConstellationAnchorTarget.person(id),
        ];
        final settings = GetIt.I<SettingsCubit>();
        final previous = settings.state.localePreference;
        addTearDown(
          () => GetIt.I<SettingsCubit>().setLocalePreference(previous),
        );
        await settings.setLocalePreference(locale);
        const offsets = [Offset(-0.65, 0), Offset(0.65, 0), Offset(0, -0.65)];
        for (final (i, person) in people.indexed) {
          await upsertConstellationAnchor(
            targetKind: 'PERSON',
            targetId: person.id,
            xUnits: 2 + offsets[i].dx,
            yUnits: offsets[i].dy,
          );
        }
        final network = await _reloadFieldAt(tester, window, locale);
        final field = readConstellationCubit(tester)..dismissFieldHoldHint();
        await pumpUntil(
          tester,
          () =>
              people.every(field.isAnchored) &&
              people.every((p) => finderHasMatch(_node(p))),
          label: 'three positioned contacts after reload',
        );
        final centre = _anchorPoint(2, 0);
        field.panCameraTo(centre);
        await pumpBounded(tester, frames: 24);
        for (final p in people) {
          expect((_position(tester, p) - centre).distance, lessThan(120));
        }
        network.clear();
        await startMapComposerAt(tester, scene: centre);
        final composer = _composer(tester);
        final ids = fixture.helperUserIds;
        await pumpUntil(
          tester,
          () => composer.state.eligible.containsAll(ids),
          label: 'three eligible helpers',
        );
        await pumpBounded(tester, frames: 24);
        final sheet = find.byType(ConstellationComposerSheet);
        final l10n = lookupL10n(Locale(locale));
        void check(Set<String> expected, String step) {
          expect(
            find.descendant(
              of: sheet,
              matching: find.text(
                l10n.constellationComposerRecipients(expected.length),
              ),
            ),
            findsOneWidget,
            reason: step,
          );
          expect(composer.state.selected, expected, reason: step);
          expect(network.applies, isEmpty, reason: step);
        }

        check({}, 'start');
        final controller = field.graphController;
        final scale = controller.cameraScale;
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: globalForConstellationScene(tester, centre),
            scrollDelta: const Offset(0, -100),
          ),
        );
        await pumpBounded(tester, frames: 24);
        expect(controller.cameraScale, isNot(scale));
        check({}, 'zoom');
        for (final size in [
          window.width < 600 ? const Size(1280, 800) : const Size(375, 667),
          window,
        ]) {
          tester.view.physicalSize = size * tester.view.devicePixelRatio;
          await pumpBounded(tester, frames: 24);
          expect(MediaQuery.sizeOf(tester.element(sheet)), size);
          check({}, 'resize to $size');
        }
        field.panCameraTo(centre);
        await pumpBounded(tester, frames: 24);
        final from = _position(tester, people.first);
        expect(composer.state.manualSelectionEnabled, isFalse);
        await tester.tapAt(globalForConstellationScene(tester, from));
        await pumpBounded(tester);
        check({}, 'tap outside manual selection');
        Future<void> drag(Offset start, Offset end) async {
          final a = globalForConstellationScene(tester, start);
          final b = globalForConstellationScene(tester, end);
          final gesture = await tester.startGesture(
            a,
            kind: PointerDeviceKind.touch,
          );
          await tester.pump(kLongPressTimeout + _frame);
          for (var i = 1; i <= 12; i++) {
            await gesture.moveTo(Offset.lerp(a, b, i / 12)!);
            await tester.pump(_frame);
          }
          await gesture.up();
          await pumpBounded(tester, frames: 24);
        }

        final nextTo = centre + const Offset(-45, 0);
        await drag(from, nextTo);
        expect(
          (_position(tester, people.first) - nextTo).distance,
          lessThan(10),
        );
        check({}, 'person drag');
        final dest = _position(tester, people[1]);
        await drag(centre, dest);
        expect(
          (controller.getPositionOrNullForId('fd:draft')! - dest).distance,
          lessThan(10),
        );
        check({}, 'draft drag');
        final [a, b, c] = ids;
        composer.toggleTag('first', [a, b]);
        composer.toggleTag('second', [b, c]);
        await pumpBounded(tester);
        check({a, b, c}, 'overlap');
        composer.toggleTag('first', [a, b]);
        await pumpBounded(tester);
        check({b, c}, 'second tag remains');
        await removeMapComposerRecipient(tester, b);
        composer.toggleTag('first', [a, b]);
        await pumpBounded(tester);
        check({a, c}, 'excluded person stays out');
        await composer.toggle(b);
        await pumpBounded(tester);
        check({a, b, c}, 'deliberate re-add');
      },
      skip: window == const Size(320, 568), // tentura-oaapi
    );
  }
}

Future<void> main() async {
  // This suite's other register* groups run from their own *_test.dart entry
  // points: together they overrun the runner's 15-minute limit.
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'browser Back from a new Request returns to the usable Field Overview',
    (tester) async {
      await launchApp(app.main);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('overview-create'),
      );
      await loginAs(tester, fixture.authorEmail);
      await openConstellation(tester);
      final field = readConstellationCubit(tester);
      final overview = find.byType(FieldOverview);
      await _tapFieldControl(
        tester,
        find.byKey(const Key('constellation.app_bar.view_mode.overview')),
      );
      await pumpUntilVisible(tester, overview);
      final l10n = L10n.of(tester.element(overview))!;
      final plus = find.byKey(const Key('constellation.app_bar.create_here'));
      final request = find.descendant(
        of: find.bySubtype<PopupMenuItem<dynamic>>(),
        matching: find.text(l10n.newBeacon),
      );
      final overviewUrl = browserRoute();
      await pumpUntilVisible(tester, plus.hitTestable());
      await _tapFieldControl(tester, plus);
      await pumpUntilVisible(tester, request);
      await _tapFieldControl(tester, request);
      final composer = find.byType(BeaconCreateScreen);
      await pumpUntilVisible(tester, composer);
      expect(browserRoute().path, kPathBeaconNew);
      expect(field.state.isComposing, isFalse);

      await browserBack(tester);
      await pumpUntilVisible(tester, overview);
      expect(browserRoute(), overviewUrl);
      expect(composer, findsNothing);
      expect(readConstellationCubit(tester), same(field));
      expect(field.state.viewMode, ConstellationViewMode.overview);
      await _tapFieldControl(tester, plus.hitTestable());
      await pumpUntilVisible(tester, request);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await pumpUntil(
        tester,
        () => request.evaluate().isEmpty,
        label: 'creation menu closed',
      );
    },
  );

  testWidgets(
    'data arriving mid-drag moves nothing until release, Re-arrange keeps '
    'pins and writes nothing, and a composer drag stays session-only',
    (tester) async {
      e2eDrainExceptions = false;
      await launchApp(app.main);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('interactive-flows'),
      );
      await loginAs(tester, fixture.authorEmail);
      final requestId = await createPublishedBeacon(
        title: uniqueRequestTitle('Interactive flows'),
      );
      final delivery = await deliverFieldRequest(
        requestId: requestId,
        recipientId: fixture.helperUserId,
        senderEmail: fixture.authorEmail,
      );
      expect(
        delivery['data'],
        containsPair(
          'beaconForward',
          containsPair('deliveredRecipientIds', contains(fixture.helperUserId)),
        ),
      );
      final person = ConstellationAnchorTarget.person(fixture.helperUserId);
      final request = ConstellationAnchorTarget.beacon(requestId);
      await upsertConstellationAnchor(
        targetKind: 'PERSON',
        targetId: person.id,
        xUnits: -2,
        yUnits: 0,
      );
      await upsertConstellationAnchor(
        targetKind: 'BEACON',
        targetId: request.id,
        xUnits: 2,
        yUnits: 0,
      );
      await openConstellation(tester);
      await reloadConstellation(tester);
      await setConstellationViewMode(tester, ConstellationViewMode.map);
      await tapConstellationControl(
        tester,
        find.byKey(TestIds.key(TestIds.constellationFitAll)),
      );
      final network = BrowserGraphqlTransportProbe()..install();
      final traffic = <String, List<Map<String, dynamic>>>{};
      addTearDown(() {
        binding.reportData = {
          'completedSteps': traffic.keys.toList(),
          'network': traffic,
          'lastTraffic': network.entries,
        };
        network.dispose();
      });

      await runE2eStep(
        'refresh mid-drag: another writer and a full reload land while a '
        'node is held; nothing moves until release, then both apply',
        () async {
          network.clear();
          final cubit = readConstellationCubit(tester);
          final requestBefore = _position(tester, request);
          _expectPoint(requestBefore, _anchorPoint(2, 0));
          await tester.ensureVisible(_node(person));
          final gesture = await tester.startGesture(
            tester.getCenter(_node(person)),
            kind: PointerDeviceKind.mouse,
          );
          await gesture.moveBy(const Offset(40, 20));
          await tester.pump();
          await gesture.moveBy(const Offset(40, 20));
          await tester.pump();
          expect(
            cubit.state.placementPhase,
            ConstellationPlacementPhase.draggingExisting,
          );
          final held = _position(tester, person);

          // Another tab moves the Request: its realtime hint brings an
          // ANCHORS read while the pointer still holds the person.
          await upsertConstellationAnchor(
            targetKind: 'BEACON',
            targetId: request.id,
            xUnits: 2,
            yUnits: 1.5,
          );
          await pumpUntil(
            tester,
            () => network.fieldReads.any(
              (entry) =>
                  entry['operation'] == 'ConstellationAnchorsFetch' &&
                  entry['completed'] == true,
            ),
            label: 'ANCHORS read from the other writer while held',
            timeout: const Duration(seconds: 30),
          );
          // And a full reload (as a tab reselect does) completes mid-drag.
          bool isFull(Map<String, dynamic> entry) =>
              entry['operation'] == 'ConstellationFieldFetch';
          final fullReadsBefore = network.fieldReads.where(isFull).length;
          await cubit.load();
          await pumpUntil(
            tester,
            () =>
                network.fieldReads
                    .where((e) => isFull(e) && e['completed'] == true)
                    .length >
                fullReadsBefore,
            label: 'FULL read completed while held',
          );
          await pumpBounded(tester, frames: 24);
          expect(
            cubit.state.placementPhase,
            ConstellationPlacementPhase.draggingExisting,
            reason: 'the refresh must not take the node from the pointer',
          );
          _expectPoint(
            _position(tester, person),
            held,
            reason: 'the held node stays under the pointer',
          );
          _expectPoint(
            _position(tester, request),
            requestBefore,
            reason: 'data arriving mid-drag is not drawn before release',
          );
          expect(_appApplies(network), isEmpty);

          await gesture.up();
          await tester.pump();
          final dropped = _position(tester, person);
          await pumpUntil(
            tester,
            () =>
                _appApplies(network).isNotEmpty &&
                _appApplies(network).every((e) => e['completed'] == true) &&
                !cubit.state.hasPendingPlacementWrite,
            label: 'drop acknowledged',
          );
          await pumpBounded(tester, frames: 48);
          _expectPoint(
            _position(tester, person),
            dropped,
            reason: 'the dropped node stays where it was dropped',
          );
          _expectPoint(
            _position(tester, request),
            _anchorPoint(2, 1.5),
            reason: 'the other writer’s move is applied after release',
          );
          expect(_appApplies(network), hasLength(1));
          final op =
              ((_appApplies(network).single['variables'] as Map)['ops'] as List)
                      .single
                  as Map;
          expect(op['targetId'], person.id);
          final anchors = await fetchConstellationAnchors();
          final stored = constellationAnchorByTarget(
            anchors,
            targetKind: 'PERSON',
            targetId: person.id,
          )!;
          final position = op['position'] as Map;
          expect(
            stored['xUnits'],
            closeTo((position['xUnits'] as num).toDouble(), 1e-6),
          );
          expect(
            stored['yUnits'],
            closeTo((position['yUnits'] as num).toDouble(), 1e-6),
          );
          traffic['refreshMidDrag'] = network.entries;
        },
      );

      await runE2eStep(
        'Re-arrange re-lays out free nodes deterministically, keeps the pins '
        'and sends nothing',
        () async {
          await pumpUntilVisible(
            tester,
            _arrangeControl,
            label: 'Arrange after the user placed a node',
          );
          final personBefore = _position(tester, person);
          final requestBefore = _position(tester, request);
          network.clear();
          await _rearrangeFreeNodes(tester);
          await pumpBounded(tester, frames: 48);
          _expectPoint(_position(tester, person), personBefore);
          _expectPoint(_position(tester, request), requestBefore);
          final first = _allPositions(tester);
          await _rearrangeFreeNodes(tester);
          await pumpBounded(tester, frames: 48);
          final second = _allPositions(tester);
          expect(second.keys.toSet(), first.keys.toSet());
          for (final entry in first.entries) {
            _expectPoint(second[entry.key]!, entry.value, reason: entry.key);
          }
          expect(network.applies, isEmpty, reason: 'Re-arrange writes nothing');
          expect(network.fieldReads, isEmpty, reason: 'and reads nothing');
          final cubit = readConstellationCubit(tester);
          expect(cubit.isAnchored(person), isTrue);
          expect(cubit.isAnchored(request), isTrue);
          traffic['rearrange'] = network.entries;
          await tapConstellationControl(
            tester,
            find.byKey(const Key('constellation.arranging.done')),
          );
        },
      );

      await runE2eStep(
        'composer: a person dragged onto the draft is not addressed and '
        'nothing is written, and Cancel puts it back on its pin',
        () async {
          await tapConstellationControl(
            tester,
            find.byKey(TestIds.key(TestIds.constellationFitAll)),
          );
          final cubit = readConstellationCubit(tester);
          final pin = _position(tester, person);
          final ego = _position(
            tester,
            ConstellationAnchorTarget.person(fixture.authorUserId),
          );
          final away = pin + (pin - ego) / (pin - ego).distance * 160;
          cubit.panCameraTo((pin + away) / 2);
          await pumpBounded(tester, frames: 24);
          await startMapComposerAt(tester, scene: away);
          final composer = _composer(tester);
          await pumpBounded(tester, frames: 24);
          expect(cubit.state.isComposing, isTrue);
          _expectPoint(
            _position(tester, person),
            pin,
            reason: 'opening the composer does not move a pinned person',
          );
          expect(
            composer.state.selected,
            isEmpty,
            reason: 'starting next to a person addresses nobody',
          );
          final chip = find.byKey(
            Key('constellation.composer.chip.${person.id}'),
          );
          expect(chip, findsNothing);
          network.clear();

          final controller = cubit.graphController;
          final centre = controller.getPositionOrNullForId('fd:draft')!;
          final from = _position(tester, person);
          final viewportDelta =
              controller.sceneToViewportLocal(centre) -
              controller.sceneToViewportLocal(from);
          final gesture = await tester.startGesture(
            tester.getCenter(_node(person)),
            kind: PointerDeviceKind.mouse,
          );
          const steps = 12;
          for (var i = 0; i < steps; i++) {
            await gesture.moveBy(viewportDelta / steps.toDouble());
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(
            cubit.isComposerDragActive,
            isTrue,
            reason: 'the pointer holds the person for the session',
          );
          await gesture.up();
          await tester.pump();
          final dropped = _position(tester, person);
          expect(
            (dropped - centre).distance,
            lessThan(4),
            reason: 'the person lands on the draft',
          );
          await tester.pump(const Duration(seconds: 1));
          await pumpBounded(tester, frames: 24);
          _expectPoint(
            _position(tester, person),
            dropped,
            reason: 'the person does not snap back while composing',
          );
          expect(chip, findsNothing, reason: 'a drop is not recipient intent');
          expect(composer.state.selected, isEmpty);
          expect(_appApplies(network), isEmpty, reason: 'nothing is written');
          expect(
            network.fieldReads,
            isEmpty,
            reason: 'a composer drag neither recomposes nor refetches',
          );

          await tapAndSettle(
            tester,
            find.byKey(const Key('constellation.app_bar.cancel_composer')),
          );
          await pumpUntil(
            tester,
            () => !cubit.state.isComposing,
            label: 'composer closed',
          );
          await waitForConstellationLoaded(tester);
          await pumpBounded(tester, frames: 48);
          _expectPoint(
            _position(tester, person),
            pin,
            reason: 'a cancelled session puts the pinned person back',
          );
          expect(
            _appApplies(network),
            isEmpty,
            reason: 'Cancel writes nothing',
          );
          final stored = constellationAnchorByTarget(
            await fetchConstellationAnchors(),
            targetKind: 'PERSON',
            targetId: person.id,
          )!;
          _expectPoint(
            _anchorPoint(
              (stored['xUnits'] as num).toDouble(),
              (stored['yUnits'] as num).toDouble(),
            ),
            pin,
          );
          traffic['composer'] = network.entries;
        },
      );
    },
  );

  for (final (window, locale) in const [
    (Size(320, 568), kLocalePreferenceRu),
    (Size(375, 667), kLocalePreferenceRu),
    (Size(1280, 800), kLocalePreferenceEn),
  ]) {
    testWidgets(
      'verified composer candidates: retry then choose a person by touch and '
      'keyboard after reload at $window $locale',
      (tester) async {
        // Emulate the window and locale, then cold-boot the app (a reload
        // after emulation, not an in-place resize).
        final (person, _, network) = await _reloadAnchoredField(
          tester,
          window,
          locale,
        );
        final mounted = tester.element(find.byType(ConstellationBody));
        expect(MediaQuery.sizeOf(mounted), window, reason: 'reloaded at size');
        expect(Localizations.localeOf(mounted).languageCode, locale);
        final cubit = readConstellationCubit(tester);
        final pin = _position(tester, person);
        final away = pin + const Offset(0, 160);
        cubit.panCameraTo(away);
        await pumpSettleBounded(tester, step: _frame);
        network
          ..clear()
          ..rejectNextOperation(
            'ForwardCandidatesFetch',
            'Candidates unavailable',
          );
        await startMapComposerAt(tester, scene: away);
        final sheet = find.byType(ConstellationComposerSheet);
        final retry = find.descendant(
          of: sheet,
          matching: find.text(lookupL10n(Locale(locale)).myWorkRetry),
        );
        await pumpUntilVisible(tester, retry);
        final create = find.byKey(
          const Key('constellation.composer.create_button'),
        );
        expect(tester.widget<TextButton>(create).onPressed, isNull);
        await _tapFieldControl(tester, retry);
        final composer = _composer(tester);
        await pumpUntil(
          tester,
          () =>
              composer.state.eligible.contains(person.id) &&
              tester.widget<TextButton>(create).onPressed != null,
          label: 'candidate verified after retry',
        );
        final fetched = network.entries.lastWhere(
          (entry) =>
              entry['operation'] == 'ForwardCandidatesFetch' &&
              entry['completed'] == true &&
              entry['failed'] == false,
        );
        expect(
          fetched['response'],
          containsPair(
            'data',
            containsPair(
              'forwardCandidates',
              contains(containsPair('id', person.id)),
            ),
          ),
          reason: 'the pinned person is also in the real candidate response',
        );
        final chip = find.byKey(
          Key('constellation.composer.chip.${person.id}'),
        );
        final marker = _node(person);
        expect(
          chip,
          findsNothing,
          reason: 'starting next to an eligible person addresses nobody',
        );
        expect(composer.state.selected, isEmpty);
        await _tapFieldControl(
          tester,
          find.byKey(const Key('constellation.composer.add_person')),
        );
        cubit.panCameraTo(pin);
        await pumpSettleBounded(tester, step: _frame);
        expect(chip, findsNothing);
        // startGesture's default pointer kind is touch.
        final touch = await tester.startGesture(
          tester.getCenter(marker.hitTestable()),
        );
        await touch.up();
        await pumpUntilVisible(tester, chip);
        expect(composer.state.selected, contains(person.id));
        await removeMapComposerRecipient(tester, person.id);

        // The helper is the only non-viewer marker on this composing map.
        bool focused() =>
            Focus.maybeOf(
              tester.element(marker),
              createDependency: false,
            )?.hasPrimaryFocus ??
            false;
        // Upper bound on Tab presses to reach the marker: every focusable
        // control on the composing screen fits well inside it.
        const maxTabStops = 60;
        var tabs = 0;
        while (!focused() && tabs < maxTabStops) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          tabs++;
        }
        expect(
          focused(),
          isTrue,
          reason: 'helper marker not reached in $maxTabStops Tab presses',
        );
        expect(chip, findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await pumpUntilVisible(tester, chip);
        expect(composer.state.selected, {person.id});

        // Zoom, a window resize and a draft drag over the person keep the
        // explicit pick exactly as it is and write nothing.
        network.clear();
        final picked = {...composer.state.selected};
        final scale = cubit.graphController.cameraScale;
        for (final delta in const [-240.0, 480.0]) {
          await tester.sendEventToBinding(
            PointerScrollEvent(
              position: tester.getCenter(find.byType(ConstellationBody)),
              scrollDelta: Offset(0, delta),
            ),
          );
          await pumpSettleBounded(tester, step: _frame);
          expect(composer.state.selected, picked, reason: 'zoom $delta');
          expect(chip, findsOneWidget, reason: 'zoom $delta');
        }
        expect(cubit.graphController.cameraScale, isNot(scale));
        final other = window.width < 600
            ? const Size(1280, 800)
            : const Size(375, 667);
        for (final size in [other, window]) {
          tester.view.physicalSize = size * tester.view.devicePixelRatio;
          await pumpSettleBounded(tester, step: _frame);
          expect(cubit.state.isComposing, isTrue, reason: 'resize to $size');
          expect(composer.state.selected, picked, reason: 'resize to $size');
          expect(chip, findsOneWidget, reason: 'resize to $size');
        }
        final draftFrom = cubit.graphController.getPositionOrNullForId(
          'fd:draft',
        )!;
        final draftTo = _position(tester, person) + const Offset(24, 0);
        // startGesture's default pointer kind is touch.
        final drag = await tester.startGesture(
          globalForConstellationScene(tester, draftFrom),
        );
        const dragSteps = 12;
        final dragDelta =
            globalForConstellationScene(tester, draftTo) -
            globalForConstellationScene(tester, draftFrom);
        for (var i = 0; i < dragSteps; i++) {
          await drag.moveBy(dragDelta / dragSteps.toDouble());
          await tester.pump(_frame);
        }
        await drag.up();
        await pumpSettleBounded(tester, step: _frame);
        expect(
          (cubit.graphController.getPositionOrNullForId('fd:draft')! - draftTo)
              .distance,
          lessThan(8),
          reason: 'the draft follows a touch drag on its own hit target',
        );
        expect(composer.state.selected, picked, reason: 'draft drag');
        expect(_appApplies(network), isEmpty, reason: 'nothing is written');
        await _tapFieldControl(
          tester,
          find.byKey(const Key('constellation.app_bar.cancel_composer')),
        );
        await pumpUntil(
          tester,
          () => !cubit.state.isComposing,
          label: 'composer closed',
        );
      },
      skip: window != const Size(1280, 800), // tentura-oaapi
    );
  }

  registerFieldRapidFitAllWithDiagonalPins();

  testWidgets(
    'touch pan with inertia settle-back reveals a node in view (#1054 U5)',
    (tester) async {
      e2eDrainExceptions = false;
      await launchApp(app.main);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('settle-back-touch'),
      );
      await loginAs(tester, fixture.authorEmail);
      await createPublishedBeacon(title: uniqueRequestTitle('Settle-back'));
      await openConstellation(tester);
      await waitForConstellationLoaded(tester);
      await setConstellationViewMode(tester, ConstellationViewMode.map);
      await tapConstellationControl(
        tester,
        find.byKey(TestIds.key(TestIds.constellationFitAll)),
      );
      await tester.pumpAndSettle(
        _frame,
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 30),
      );

      final cubit = readConstellationCubit(tester);
      final context = tester.element(find.byType(ConstellationBody));
      final insets = cubit.fieldCameraViewportInsets(
        context,
        contextPanelVisible: false,
      );
      expect(
        cubit.fieldAnyNodeBodyInSafeRectForTest(insets: insets),
        isTrue,
      );

      await tester.drag(
        find.byType(InteractiveViewer),
        const Offset(0, -600),
      );
      await tester.pumpAndSettle(
        _frame,
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 30),
      );
      await tester.pump(const Duration(milliseconds: 500));

      expect(
        cubit.fieldAnyNodeBodyInSafeRectForTest(insets: insets),
        isTrue,
      );
    },
  );
}

/// Keeps the interactive suite's diagonal layout in the focused entry point.
void registerFieldRapidFitAllWithDiagonalPins() => _registerFieldRapidFitAll(
  framing: 'keep district detail with diagonal pins',
  keepsDistrictDetail: true,
  personPin: const Offset(1.2, 1.6),
  requestPin: const Offset(-1.2, -1.6),
);

/// Side-by-side pins need overview to fit beside the phone controls.
void registerFieldRapidFitAllWithHorizontalPins() => _registerFieldRapidFitAll(
  framing: 'frame horizontal pins at overview',
  keepsDistrictDetail: false,
  personPin: const Offset(2, 0),
  requestPin: const Offset(-2, 0),
);

void _registerFieldRapidFitAll({
  required String framing,
  required bool keepsDistrictDetail,
  required Offset personPin,
  required Offset requestPin,
}) {
  testWidgets(
    'three rapid Fit all taps on a 375×667 Field $framing '
    'and a fourth tap leaves framing unchanged',
    (tester) async {
      e2eDrainExceptions = false;
      // Chrome's outer window includes its toolbar. Use the actual phone
      // viewport for the district-scale assertion, just as on Field reload.
      const phone = Size(375, 667);
      addTearDown(tester.view.resetPhysicalSize);
      tester.view.physicalSize = phone * tester.view.devicePixelRatio;
      await launchApp(app.main);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('fit-all-triple'),
      );
      await loginAs(tester, fixture.authorEmail);
      final requestId = await createPublishedBeacon(
        title: uniqueRequestTitle('Fit-all triple'),
      );
      final helper = ConstellationAnchorTarget.person(fixture.helperUserId);
      final request = ConstellationAnchorTarget.beacon(requestId);
      await upsertConstellationAnchor(
        targetKind: 'PERSON',
        targetId: helper.id,
        xUnits: personPin.dx,
        yUnits: personPin.dy,
      );
      await upsertConstellationAnchor(
        targetKind: 'BEACON',
        targetId: request.id,
        xUnits: requestPin.dx,
        yUnits: requestPin.dy,
      );
      await openConstellation(tester);
      await reloadConstellation(tester);
      await setConstellationViewMode(tester, ConstellationViewMode.map);
      expect(
        MediaQuery.sizeOf(tester.element(find.byType(ConstellationBody))),
        phone,
      );
      final fit = find
          .byKey(TestIds.key(TestIds.constellationFitAll))
          .hitTestable();
      final cubit = readConstellationCubit(tester);
      final graph = cubit.graphController;
      if (!keepsDistrictDetail) {
        final centre = find.byKey(TestIds.key(TestIds.constellationCenterOnMe));
        await tapConstellationControl(tester, centre);
        expect(
          graph.cameraScale,
          greaterThanOrEqualTo(kConstellationDistrictDetailScale),
        );
      }
      await tester.tap(fit);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(fit);
      await tester.tap(fit);
      await tester.pumpAndSettle(
        _frame,
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 45),
      );
      _expectPoint(
        _position(tester, helper),
        _anchorPoint(personPin.dx, personPin.dy),
        reason: 'the person must retain its live pin',
      );
      _expectPoint(
        _position(tester, request),
        _anchorPoint(requestPin.dx, requestPin.dy),
        reason: 'the Request must retain its live pin',
      );
      final viewer = find.byType(InteractiveViewer);
      final camera = tester
          .widget<InteractiveViewer>(viewer)
          .transformationController!;
      final settledMatrix = camera.value.storage.toList(growable: false);
      final settledScale = graph.cameraScale;
      if (keepsDistrictDetail) {
        expect(
          settledScale,
          greaterThanOrEqualTo(kConstellationDistrictDetailScale),
          reason: 'the diagonal layout fits at district detail without a retry',
        );
      } else {
        final safe = cubit.fieldCameraViewportSnapshotForTest.deflateRect(
          Offset.zero & tester.getSize(viewer),
        );
        final snapshot = graph.renderSnapshot;
        final positions = _allPositions(tester);
        expect(
          positions.keys,
          unorderedEquals(snapshot.topology.nodesById.keys),
        );
        var sceneBodies = Rect.fromPoints(
          positions.values.first,
          positions.values.first,
        );
        var largestRadius = 0.0;
        for (final MapEntry(key: id, value: position) in positions.entries) {
          final size = snapshot.topology.nodesById[id]!.size;
          sceneBodies = sceneBodies.expandToInclude(
            Rect.fromCenter(
              center: position,
              width: size.width,
              height: size.height,
            ),
          );
          if (size.width / 2 > largestRadius) largestRadius = size.width / 2;
        }
        // Fit all leaves a body-radius of clearance around the Field, in
        // screen pixels. District detail cannot fit that span beside chrome.
        expect(
          sceneBodies.width * kConstellationDistrictDetailScale +
              2 * largestRadius,
          greaterThan(safe.width),
        );
        expect(settledScale, lessThan(kConstellationDistrictDetailScale));
        final framed = Rect.fromPoints(
          graph.sceneToViewportLocal(sceneBodies.topLeft),
          graph.sceneToViewportLocal(sceneBodies.bottomRight),
        ).inflate(largestRadius);
        expect(
          safe.inflate(0.01).contains(framed.topLeft),
          isTrue,
          reason: '$framed must fit inside $safe',
        );
        expect(
          safe.inflate(0.01).contains(framed.bottomRight),
          isTrue,
          reason: '$framed must fit inside $safe',
        );
      }
      await tester.tap(fit);
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        camera.value.storage,
        settledMatrix,
        reason: 'another Fit all tap must not move the settled camera',
      );
      expect(graph.cameraScale, settledScale);
    },
  );
}

void registerFieldTrustCounts() {
  for (final (window, locale) in const [
    (Size(320, 568), kLocalePreferenceRu),
    (Size(375, 667), kLocalePreferenceRu),
    (Size(1280, 800), kLocalePreferenceEn),
  ]) {
    testWidgets(
      'the trusted people summary, header and rows match visible wire members after reload at $window $locale',
      (tester) async {
        final (_, bob, _) = await _reloadAnchoredField(
          tester,
          window,
          locale,
          twoContacts: true,
        );
        final l10n = lookupL10n(Locale(locale));
        final chip = find.text(l10n.constellationAutoTagITrust);
        await tester.ensureVisible(chip);
        await _tapFieldControl(tester, chip);
        expect(find.byType(ConstellationTagLensPanel), findsOneWidget);
        final inspection = FieldViewerReload(
          window,
          locale,
          inspectTrust: true,
        );
        addTearDown(inspection.close);
        final data = await inspection.reload(
          readConstellationCubit(tester).viewerId,
        );
        expect(data['error'], isNull);
        final trusted = (data['trusted'] as List).cast<String>().toSet();
        final tag = l10n.constellationAutoTagITrust;
        // Match the localized summary with the wire count, without parsing
        // digits, assuming punctuation, or counting matching Text widgets.
        expect(
          data['summary'],
          contains(
            l10n.constellationTagLensSummary(
              tag,
              trusted.length,
              data['requests'] as int,
            ),
          ),
        );
        expect(
          data['header'],
          contains(l10n.constellationTagViewHeader(tag, trusted.length)),
        );
        expect(data['resultsOpen'], isTrue);
        expect(data['memberIds'], unorderedEquals(trusted));
        final names = data['names'] as Map;
        expect(data['rows'], unorderedEquals(trusted.map((id) => names[id])));
        expect(
          trusted,
          contains(bob.id),
          reason:
              'Alice vouches for Bob; an empty wire and zero on screen '
              'must not pass together. Reloaded lens: ${data['summary']}, '
              'header: ${data['header']}, rows: ${data['rows']}',
        );
      },
    );
  }
}

void registerFieldInputRouting() {
  for (final (window, locale) in const [
    (Size(320, 568), kLocalePreferenceRu),
    (Size(375, 667), kLocalePreferenceRu),
    (Size(1280, 800), kLocalePreferenceEn),
  ]) {
    testWidgets(
      'A blank drag pans and a Browse touch box adds another person after reload at $window $locale',
      (tester) async {
        final (first, second, network) = await _reloadAnchoredField(
          tester,
          window,
          locale,
          twoContacts: true,
        );
        final selection = tester
            .element(find.byType(ConstellationBody))
            .read<ConstellationSelectionCubit>();
        final box = find.byKey(const Key('constellation.selection.box_rect'));
        Offset center(ConstellationAnchorTarget target) =>
            tester.getCenter(_node(target));
        final before = {
          for (final node in [first, second]) node: center(node),
        };
        final blank =
            Offset.lerp(before[first], before[second], 0.5)! -
            const Offset(0, 70);
        expect(tester.getRect(box).contains(blank), isTrue);
        final pan = await tester.startGesture(blank);
        await pan.moveBy(const Offset(24, 0));
        await tester.pump();
        final afterSlop = {for (final node in before.keys) node: center(node)};
        const step = Offset(-18, 19);
        await pan.moveBy(step);
        await tester.pump();
        for (final node in before.keys) {
          _expectPoint(center(node) - afterSlop[node]!, step);
        }
        expect(tester.widget<CustomPaint>(box).painter, isNull);
        await pan.up();
        await pumpBounded(tester);
        expect(selection.state.isActive, isFalse);

        await _tapFieldControl(
          tester,
          find.byKey(TestIds.key(TestIds.constellationFitAll)),
        );
        // The narrow app bar has no Browse selection toggle. Set up that
        // mode directly there, then use real touch for both people.
        if (window.width >= 1000) {
          await _tapFieldControl(
            tester,
            find.byKey(const Key('constellation.app_bar.select')),
          );
        } else {
          selection.setSelecting(true);
          await pumpBounded(tester);
        }
        expect(selection.state.arranging, isFalse);
        expect(selection.state.selecting, isTrue);
        await _tapFieldControl(tester, _node(first));
        expect(selection.state.targets, {first});
        final start =
            Offset.lerp(center(first), center(second), 0.75)! -
            const Offset(0, 65);
        final end = center(second) + const Offset(8, 24);
        expect(Rect.fromPoints(start, end).contains(center(first)), isFalse);
        expect(Rect.fromPoints(start, end).contains(center(second)), isTrue);
        final finger = await tester.startGesture(start);
        for (var i = 1; i <= 10; i++) {
          await finger.moveTo(Offset.lerp(start, end, i / 10)!);
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(tester.widget<CustomPaint>(box).painter, isNotNull);
        await finger.up();
        await pumpBounded(tester);
        expect(tester.widget<CustomPaint>(box).painter, isNull);
        expect(selection.state.targets, {first, second});
        expect(selection.state.arranging, isFalse);
        expect(_appApplies(network), isEmpty);
      },
    );

    for (final kind in [
      PointerDeviceKind.touch,
      if (window.width >= 1000) PointerDeviceKind.mouse,
    ]) {
      for (final interruption in [
        'second pointer',
        'capture loss',
        'hidden tab',
      ]) {
        testWidgets(
          'A $interruption cancels a pinned ${kind.name} drag before release after reload at $window $locale',
          (tester) async {
            final (person, request, network) = await _reloadAnchoredField(
              tester,
              window,
              locale,
            );
            if (kind == PointerDeviceKind.touch) await _openArranging(tester);
            final cubit = readConstellationCubit(tester);
            final committed = _position(tester, person);
            final start = tester.getCenter(_node(person));
            const pointer = 41;
            final drag = await tester.startGesture(
              start,
              pointer: pointer,
              kind: kind,
            );
            const delta = Offset(60, -36);
            for (var i = 1; i <= 6; i++) {
              await drag.moveTo(start + delta * (i / 6));
              await tester.pump(const Duration(milliseconds: 16));
            }
            expect(
              cubit.state.placementPhase,
              ConstellationPlacementPhase.draggingExisting,
            );
            expect(
              (_position(tester, person) - committed).distance,
              greaterThan(1),
            );
            TestGesture? other;
            switch (interruption) {
              case 'second pointer':
                other = await tester.startGesture(
                  tester.getCenter(_node(request)),
                  pointer: 42,
                );
              case 'capture loss':
                // Keep the original gesture alive to send a stale pointer-up.
                await tester.sendEventToBinding(
                  PointerCancelEvent(
                    pointer: pointer,
                    kind: kind,
                    position: start + delta,
                  ),
                );
              case 'hidden tab':
                // Deliver Flutter web's lifecycle notifications, not a direct
                // call to the Field's cancellation callback.
                tester.binding.handleAppLifecycleStateChanged(
                  AppLifecycleState.hidden,
                );
                tester.binding.handleAppLifecycleStateChanged(
                  AppLifecycleState.resumed,
                );
            }
            await pumpBounded(tester, frames: 16);
            final phase = cubit.state.placementPhase;
            final beforeRelease = _position(tester, person);
            await other?.up();
            await drag.up();
            await pumpBounded(tester, frames: 32);
            expect(_appApplies(network), isEmpty);
            expect(phase, ConstellationPlacementPhase.idle);
            expect(
              cubit.state.placementPhase,
              ConstellationPlacementPhase.idle,
            );
            _expectPoint(beforeRelease, committed);
            _expectPoint(_position(tester, person), committed);
          },
        );
      }
    }
  }

  // Only the wide app bar exposes Select several outside Arrange.
  testWidgets(
    'Tab reaches Select several and Space toggles a focused contact after reload',
    (tester) async {
      final (person, request, _) = await _reloadAnchoredField(
        tester,
        const Size(1280, 800),
        kLocalePreferenceEn,
      );
      final selection = tester
          .element(find.byType(ConstellationBody))
          .read<ConstellationSelectionCubit>();
      final toggle = find.byKey(const Key('constellation.app_bar.select'));
      final ego = _node(
        ConstellationAnchorTarget.person(
          readConstellationCubit(tester).viewerId,
        ),
      );
      final markers = [ego, _node(person), _node(request)];
      bool focused(Finder target) {
        final primary = FocusManager.instance.primaryFocus?.context;
        if (primary == null) return false;
        final element = tester.element(target);
        bool contains(BuildContext child, BuildContext ancestor) {
          var found = child == ancestor;
          child.visitAncestorElements((e) {
            if (e == ancestor) found = true;
            return !found;
          });
          return found;
        }

        if (contains(primary, element)) return true;
        if (target == toggle) return false;
        // A map-wide focus node is not a focused marker.
        return contains(element, primary) &&
            markers.where((m) => contains(tester.element(m), primary)).length ==
                1;
      }

      Future<void> tabUntil(bool Function() reached) async {
        for (var i = 0; i < 60 && !reached(); i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }
        expect(reached(), isTrue);
      }

      Future<void> enable() async {
        await tabUntil(() => focused(toggle));
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await pumpBounded(tester);
        expect(
          tester
              .getSemantics(toggle)
              .getSemanticsData()
              .flagsCollection
              .isToggled,
          Tristate.isTrue,
        );
      }

      await enable();
      await tabUntil(() => markers.any(focused));
      // The pinned contact is left of both the viewer and the Request.
      for (var i = 0; i < 4 && !focused(_node(person)); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();
      }
      for (final added in [true, false]) {
        expect(focused(_node(person)), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await pumpBounded(tester);
        expect(selection.state.targets, added ? {person} : isEmpty);
        expect(readConstellationCubit(tester).state.hasContextPanel, isFalse);
      }
      if (!selection.state.selecting) await enable();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await pumpBounded(tester);
      expect(selection.state.isActive, isFalse);
    },
  );
}

/// Each exit starts from its own QA account, so a failed exit cannot supply
/// stale targets, a pending caller, or an already-selected tab to the next.
void registerFieldSelectionDismissal() {
  for (final (window, locale) in const [
    (Size(320, 568), kLocalePreferenceRu),
    (Size(375, 667), kLocalePreferenceRu),
    (Size(1280, 800), kLocalePreferenceEn),
  ]) {
    for (final exit in [
      'Escape',
      'browser Back',
      'Work tab',
      'Escape during Choose',
      'browser Back during Choose',
      'Work tab during Choose',
      'Back during Choose in Arrange',
      // Only the expanded bar offers Select outside Arrange.
      if (window.width >= 840) ...['blank after mouse box', 'last target'],
    ]) {
      testWidgets(
        'Field selection dismissal via $exit after reload at $window $locale',
        (tester) => _dismissFieldSelection(tester, window, locale, exit),
      );
    }
  }
}

void registerMixedFieldSelection() {
  for (final (window, locale) in const [
    (Size(320, 568), kLocalePreferenceRu),
    (Size(375, 667), kLocalePreferenceRu),
    (Size(1280, 800), kLocalePreferenceEn),
  ]) {
    testWidgets(
      'Removing categories from a mixed box after reload at $window $locale',
      (tester) async {
        final (person, request, network) = await _reloadAnchoredField(
          tester,
          window,
          locale,
          withPost: true,
        );
        final field = readConstellationCubit(tester);
        final post = ConstellationAnchorTarget.beacon(
          field.state.field!.posts.single.id,
        );
        final selection = tester
            .element(find.byType(ConstellationBody))
            .read<ConstellationSelectionCubit>();
        final desktop = window.width >= 840;
        if (desktop) {
          await _tapFieldControl(
            tester,
            find.byKey(const Key('constellation.app_bar.select')),
          );
        } else {
          // As in the input-routing matrix, the compact app bar omits Select.
          selection.setSelecting(true);
          await pumpBounded(tester);
        }
        expect(selection.state.arranging, isFalse);
        expect(selection.state.selecting, isTrue);
        field.frameField(
          insets: desktop
              ? const EdgeInsets.all(180)
              : const EdgeInsets.fromLTRB(48, 130, 70, 120),
        );
        await pumpBounded(tester, frames: 20);
        final bounds = Rect.fromPoints(
          tester.getCenter(_node(person)),
          tester.getCenter(_node(request)),
        ).expandToInclude(tester.getRect(_node(post)));
        // All three QA pins are on or below the horizontal through Ego.
        await drawSelectionBox(
          tester,
          Rect.fromPoints(
            bounds.topLeft - const Offset(8, 60),
            bounds.bottomRight + const Offset(8, 8),
          ),
          kind: desktop ? PointerDeviceKind.mouse : PointerDeviceKind.touch,
        );
        await pumpBounded(tester);
        expect(selection.state.targets, {person, request, post});
        expectSelectionCategories(tester, people: 1, requests: 1, posts: 1);
        final copy = L10n.of(tester.element(selectionBar))!;
        Future<void> remove(String noun) async {
          final action = removeCategory(noun);
          await tester.ensureVisible(action);
          await _tapFieldControl(tester, action);
        }

        await remove(copy.constellationFieldSearchRequests);
        expect(selection.state.targets, {person, post});
        expectSelectionCategories(tester, people: 1, posts: 1);
        await remove(copy.constellationFieldSearchPosts);
        expect(selection.state.targets, {person});
        expectSelectionCategories(tester, people: 1);
        await remove(copy.constellationFieldSearchPeople);
        expect(selection.state, ConstellationMultiSelection.empty);
        expect(selectionBar, findsNothing);
        expect(_appApplies(network), isEmpty);
      },
    );
  }
}

// The matrices need a cold Field with known, live server placements.
Future<
  (
    ConstellationAnchorTarget,
    ConstellationAnchorTarget,
    BrowserGraphqlTransportProbe,
  )
>
_reloadAnchoredField(
  WidgetTester tester,
  Size window,
  String locale, {
  bool twoContacts = false,
  bool withPost = false,
  Offset secondAnchor = const Offset(2, 0),
}) async {
  e2eDrainExceptions = false;
  await launchApp(app.main);
  final runId = uniqueRunId('field-selection');
  final String viewerId;
  final ConstellationAnchorTarget person;
  final ConstellationAnchorTarget other;
  if (twoContacts) {
    final fixture = await bootstrapWitnessFixture(runId: runId);
    await loginAs(tester, fixture.aliceEmail);
    viewerId = fixture.aliceUserId;
    person = ConstellationAnchorTarget.person(fixture.carolUserId);
    other = ConstellationAnchorTarget.person(fixture.bobUserId);
  } else {
    final fixture = await bootstrapFixture(runId: runId);
    await loginAs(tester, fixture.authorEmail);
    viewerId = fixture.authorUserId;
    person = ConstellationAnchorTarget.person(fixture.helperUserId);
    other = ConstellationAnchorTarget.beacon(
      await createPublishedBeacon(title: uniqueRequestTitle('Field selection')),
    );
  }
  final post = withPost
      ? ConstellationAnchorTarget.beacon(
          await createPublishedPost(
            body: 'Field update $runId',
            recipientIds: [person.id],
          ),
        )
      : null;
  final settings = GetIt.I<SettingsCubit>();
  final previous = settings.state.localePreference;
  addTearDown(() => GetIt.I<SettingsCubit>().setLocalePreference(previous));
  await settings.setLocalePreference(locale);
  for (final (kind, target, position) in [
    ('PERSON', person, const Offset(-2, 0)),
    (twoContacts ? 'PERSON' : 'BEACON', other, secondAnchor),
    if (post != null) ('BEACON', post, const Offset(0, 1.2)),
  ]) {
    await upsertConstellationAnchor(
      targetKind: kind,
      targetId: target.id,
      xUnits: position.dx,
      yUnits: position.dy,
    );
  }

  final network = await _reloadFieldAt(tester, window, locale);
  final cubit = readConstellationCubit(tester);
  // The probe was installed before cold boot. Wait for that real read,
  // not a second load of the same freshly seeded Field.
  await pumpUntil(
    tester,
    () =>
        cubit.state.field != null &&
        cubit.state.composition != null &&
        network.fieldReads.any(
          (r) => r['completed'] == true && r['failed'] == false,
        ) &&
        cubit.isAnchored(person) &&
        cubit.isAnchored(other) &&
        (post == null || cubit.isAnchored(post)),
    step: _frame,
    label: 'live Field response with both QA anchors',
  );
  expect(cubit.viewerId, viewerId);
  cubit.setViewMode(ConstellationViewMode.map);
  await _tapFieldControl(
    tester,
    find.byKey(TestIds.key(TestIds.constellationFitAll)),
  );
  await pumpUntil(
    tester,
    () =>
        finderHasMatch(_node(person)) &&
        finderHasMatch(_node(other)) &&
        (post == null || finderHasMatch(_node(post))),
    step: _frame,
    label: 'both QA markers after Fit all',
  );
  return (person, other, network);
}

Future<void> _dismissFieldSelection(
  WidgetTester tester,
  Size window,
  String locale,
  String exit,
) async {
  final (person, request, _) = await _reloadAnchoredField(
    tester,
    window,
    locale,
  );
  final field = HomeTabSpec.forTab(HomeTab.constellation);
  final work = HomeTabSpec.forTab(HomeTab.work);
  final body = find.byType(ConstellationBody);
  final cubit = readConstellationCubit(tester);
  final selection = tester.element(body).read<ConstellationSelectionCubit>();
  final router = GetIt.I<RootRouter>();
  final tabs = router.innerRouterOf<TabsRouter>(HomeRoute.name)!;
  final url = browserRoute();
  final route = router.currentUrl;
  void expectField() {
    expect(tabs.activeIndex, field.index);
    expect(router.currentUrl, route);
    expect(browserRoute(), url);
    expect(body, findsOneWidget);
    expect(
      tester.element(body).read<ConstellationSelectionCubit>(),
      same(selection),
    );
  }

  expectField();
  final history = FieldHistoryProbe();
  addTearDown(history.dispose);

  Future<void> switchToWork() async {
    expect(history.sentinelPushCount, 1, reason: 'Field owns a history entry');
    expect(history.replaceStateInvocationCount, 0);
    await tester.tap(find.byType(MyWorkNavbarItem).hitTestable().first);
    await pumpUntil(
      tester,
      () => tabs.activeIndex == work.index && browserRoute().path == work.path,
      label: 'Work selected in the shell and browser',
    );
    // Do not accept a transient Work frame before a delayed history.back().
    await pumpBounded(tester, frames: 20);
    expect(tabs.activeIndex, work.index);
    expect(browserRoute().path, work.path);
    expect(router.currentUrl, contains(work.path));
    expect(
      history.backInvocationCount,
      0,
      reason: 'tab leave must not traverse',
    );
    expect(
      history.replaceStateInvocationCount,
      1,
      reason: 'release the sentinel once',
    );
    expect(selection.state.arranging, isFalse);
  }

  Future<void> stepBack(String how) async {
    if (how == 'Escape') {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    } else {
      // Field consumes popstate before later JS listeners. Observe the actual
      // result rather than waiting on a listener that must not receive it.
      web.window.history.back();
    }
    await pumpBounded(tester, frames: 20);
    expectField();
  }

  if (exit.endsWith(' during Choose')) {
    final caller = {person};
    final how = exit.split(' during Choose').first;
    final result = beginFieldChoose(selection, caller);
    await pumpBounded(tester);
    await _tapFieldControl(tester, _node(request));
    expect(pendingFieldPicks(selection), {person, request});
    expect(selection.state.arranging, isFalse);
    expect(caller, {person});
    if (how == 'Work tab') {
      await switchToWork();
    } else {
      await stepBack(how);
    }
    expect(
      await result.timeout(const Duration(seconds: 3)),
      isNull,
      reason: how,
    );
    expect(caller, {person});
    expect(pendingFieldPicks(selection), isNull);
    expect(selection.state, ConstellationMultiSelection.empty);
    return;
  }

  Finder control(String id) => find.byKey(Key('constellation.$id'));
  if (exit == 'blank after mouse box' || exit == 'last target') {
    final toggle = control('app_bar.select');
    Tristate toggled() => tester
        .getSemantics(toggle)
        .getSemanticsData()
        .flagsCollection
        .isToggled;
    await _tapFieldControl(tester, toggle);
    expect(toggled(), Tristate.isTrue);
    expect(selection.state.arranging, isFalse);
    if (exit == 'last target') {
      await _tapFieldControl(tester, _node(person));
      expect(selection.state.targets, {person});
      await _tapFieldControl(tester, _node(person));
    } else {
      // Leave room between the rubber band, camera column and selection bar.
      cubit.frameField(insets: const EdgeInsets.all(180));
      await pumpBounded(tester, frames: 20);
      final box = Rect.fromPoints(
        tester.getCenter(_node(person)),
        tester.getCenter(_node(request)),
      ).inflate(90);
      final mouse = await tester.startGesture(
        box.topLeft,
        kind: PointerDeviceKind.mouse,
      );
      for (var i = 1; i <= 12; i++) {
        await mouse.moveTo(Offset.lerp(box.topLeft, box.bottomRight, i / 12)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await mouse.up();
      await pumpBounded(tester);
      expect(selection.state.targets, {person, request});
      expect(
        tester.widget<Text>(control('selection.count')).data,
        '2 selected',
      );
      await tester.tapAt(box.topLeft, kind: PointerDeviceKind.mouse);
      await pumpBounded(tester);
    }
    expectField();
    expect(selection.state, ConstellationMultiSelection.empty);
    expect(control('selection.bar'), findsNothing);
    expect(toggled(), Tristate.isFalse);
    expect(cubit.state.hasContextPanel, isFalse);
    return;
  }

  await _openArranging(tester);
  expect(history.sentinelPushCount, 1);
  await _tapFieldControl(tester, control('arranging.select'));
  await _tapFieldControl(tester, _node(person));
  await _tapFieldControl(tester, _node(request));
  final before = selection.state;
  expect(before.targets, {person, request});
  expect(before.arranging, isTrue);
  expect(before.selecting, isTrue);
  if (exit == 'Back during Choose in Arrange') {
    final caller = {person};
    final result = beginFieldChoose(selection, caller);
    await pumpBounded(tester);
    await _tapFieldControl(tester, _node(request));
    expect(pendingFieldPicks(selection), {person, request});
    expect(selection.state.targets, before.targets);
    await stepBack('browser Back');
    expect(await result.timeout(const Duration(seconds: 3)), isNull);
    expect(caller, {person});
    expect(pendingFieldPicks(selection), isNull);
    expect(selection.state, before);
    expect(history.sentinelPushCount, 2, reason: 'Back re-arms Arrange');
    expect(control('arranging.toolbar'), findsOneWidget);
    await stepBack('browser Back');
    expect(selection.state, ConstellationMultiSelection.empty);
    expect(control('selection.bar'), findsNothing);
    return;
  }
  if (window.width < 840) {
    // Set up the open draft independently of the compact toolbar's scroll
    // position. Use the same live scene and spacing as the sector button.
    final items = constellationSectorItems(cubit, before);
    selection.beginSector(
      constellationSectorInitialDraft(
        cubit: cubit,
        items: items,
        minSpacing: constellationSectorSpacing(
          tester.element(body),
          cubit,
          items.targets.values,
        ),
      ),
    );
    await pumpBounded(tester);
  } else {
    await _tapFieldControl(tester, control('selection.arrange'));
  }
  expect(control('selection.sector_editor'), findsOneWidget);
  expect(selection.state.sector, isNotNull);
  if (exit == 'Work tab') {
    await switchToWork();
    return;
  }

  await stepBack(exit);
  expect(selection.state, before);
  if (exit == 'browser Back') {
    expect(history.sentinelPushCount, 2, reason: 'sector Back re-arms Arrange');
    expect(history.backInvocationCount, 1, reason: 'only the user traversed');
  }
  expect(control('selection.sector_editor'), findsNothing);
  expect(control('arranging.toolbar'), findsOneWidget);
  expect(
    tester.widget<Text>(control('selection.count')).data,
    L10n.of(tester.element(body))!.constellationSelectionCount(2),
  );
  await stepBack(exit);
  expect(selection.state, ConstellationMultiSelection.empty);
  expect(control('selection.bar'), findsNothing);
  expect(control('arranging.done'), findsNothing);
  expect(control('app_bar.view_mode'), findsOneWidget);
}

/// Shared with the focused browser entry point; no other flows are registered
/// when running the remount matrix in isolation.
void registerFieldHistoryRemounts() {
  for (final (window, locale) in const [
    (Size(320, 568), kLocalePreferenceRu),
    (Size(375, 667), kLocalePreferenceRu),
    (Size(1280, 800), kLocalePreferenceEn),
  ]) {
    testWidgets(
      'Same-viewer Field remount keeps Undo, enables Redo and restores '
      'the person after reload at $window $locale',
      (tester) => _remountHistory(tester, window, locale),
    );
  }
}

/// Probe ownership without fetching either viewer's private layout contents.
class _SnapshotIdentity extends gql.TransformingVisitor {
  const _SnapshotIdentity();

  @override
  gql.SelectionSetNode visitSelectionSetNode(gql.SelectionSetNode node) {
    final fields = node.selections.whereType<gql.FieldNode>();
    if (!fields.any((field) => field.name.value == 'kind')) return node;
    return gql.SelectionSetNode(
      selections: [
        for (final field in fields)
          if (field.name.value == 'id' || field.name.value == 'kind') field,
      ],
    );
  }
}

void registerFieldViewerSwitch({bool slowPhoneInspectionOnly = false}) {
  for (final (window, locale) in const [
    (Size(320, 568), kLocalePreferenceRu),
    (Size(375, 667), kLocalePreferenceRu),
    (Size(1280, 800), kLocalePreferenceEn),
  ]) {
    if (slowPhoneInspectionOnly && window != const Size(375, 667)) continue;
    final description = slowPhoneInspectionOnly
        ? 'A slow browser reload after switching accounts still reports the '
              'new viewer’s Field at $window $locale'
        : 'Switching account opens a clean Field at $window $locale';
    testWidgets(description, (tester) async {
      e2eDrainExceptions = false;
      await launchApp(app.main);
      // Each bootstrap creates mutually befriended accounts. Use separate
      // pairs: friends legitimately see names of shared Field placeholders.
      final alice = await bootstrapFixture(runId: uniqueRunId('field-alice'));
      final bob = await bootstrapFixture(runId: uniqueRunId('field-bob'));
      await loginAs(tester, alice.authorEmail);
      final settings = GetIt.I<SettingsCubit>();
      final previous = settings.state.localePreference;
      addTearDown(() => GetIt.I<SettingsCubit>().setLocalePreference(previous));
      await settings.setLocalePreference(locale);
      final people = GetIt.I<PhantomRepositoryPort>();
      final ids = <String>[];
      for (var i = 0; i < 18; i++) {
        ids.add(
          await people.create(
            name: 'Private contact ${i.toString().padLeft(2, '0')}',
          ),
        );
      }
      const note = 'Private delivery instructions';
      await GetIt.I<PersonNoteRepositoryPort>().save(
        PhantomNoteSubject(ids.last),
        note,
      );
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpBounded(tester, frames: 8);
      tester.view.physicalSize = window * tester.view.devicePixelRatio;
      await launchApp(app.main);
      await pumpBounded(tester, frames: 12);
      await openConstellation(tester);
      final context = tester.element(find.byType(ConstellationBody));
      expect(MediaQuery.sizeOf(context), window);
      expect(Localizations.localeOf(context).languageCode, locale);
      final first = readConstellationCubit(tester);
      expect(first.viewerId, alice.authorUserId);
      expect(first.shownField!.phantoms.map((p) => p.id), containsAll(ids));
      // Check persisted ownership independently of the current cubit's cache.
      Future<Iterable<dynamic>> favourites(String email) async {
        final data = await runGraphQlAs(
          email: email,
          restoreEmail: email,
          query: printNode(
            gql.transform(
              GConstellationLayoutSnapshotsReq().operation.document,
              const [_SnapshotIdentity()],
            ),
          ),
        );
        return (data['constellationLayoutSnapshots'] as List).where(
          (s) => (s as Map)['kind'] == 0,
        );
      }

      first.selectPhantom(ids.last);
      await pumpUntilVisible(tester, find.byType(PhantomContextPanel));
      await pumpUntilVisible(tester, find.text(note));
      expect(first.state.selectedPhantomId, ids.last);
      bool expanded() => tester
          .widget<FieldCollapsingAppBar>(find.byType(FieldCollapsingAppBar))
          .collapsed;
      if (window.width < 600) {
        await tapConstellationControl(
          tester,
          find.byKey(const Key('field.context_sheet.handle')),
        );
        await pumpUntil(
          tester,
          expanded,
          label: 'private context sheet expanded',
        );
      }
      expect(expanded(), window.width < 600);

      final probe = BrowserGraphqlTransportProbe()
        ..install()
        ..holdFavourite();
      addTearDown(probe.dispose);
      List<Map<String, dynamic>> saves() => probe.entries
          .where((e) => e['operation'] == 'ConstellationLayoutSnapshotSave')
          .toList();
      var acknowledged = false;
      final save = first.saveFavouriteLayout().then((_) {
        acknowledged = true;
      });
      await pumpUntil(
        tester,
        () => saves().any((e) => e['response'] != null),
        label: 'server saved A’s favourite, acknowledgement held',
      );
      expect(saves().single['completed'], isFalse);
      expect(await favourites(alice.authorEmail), isNotEmpty);
      expect(acknowledged, isFalse);
      await loginAs(tester, bob.helperEmail);
      await pumpUntil(
        tester,
        () => GetIt.I<ProfileCubit>().state.profile.id == bob.helperUserId,
        label: 'second profile without logout',
      );
      // Switching credentials can detach the old Ferry listener. It is the
      // actual HTTP response that must still be in flight, not the listener.
      expect(saves().single['completed'], isFalse);
      probe.release();
      await pumpUntil(
        tester,
        () => saves().single['completed'] == true,
        label: 'late favourite response delivered to the browser',
      );
      await save.timeout(const Duration(seconds: 15));
      expect(saves().single['completed'], isTrue);
      await pumpBounded(tester, frames: 20);
      final second = readConstellationCubit(tester);
      // Even if the mounted route is stale, exercise a real reload on B's
      // cookie before reporting the live-route assertion failure.
      final inspection = FieldViewerReload(window, locale);
      try {
        final reload = inspection.reloadAndCheckViewer(
          bob.helperUserId,
          ids,
          note,
        );
        if (slowPhoneInspectionOnly) {
          await reload.timeout(const Duration(seconds: 90));
        } else {
          await reload;
        }
      } finally {
        inspection.close();
      }
      // Repeat the independent persisted-favourite check after reload, before
      // the separate live-route assertions (including Undo) below.
      expect(await favourites(bob.helperEmail), isEmpty);
      expect(expanded(), isFalse);
      expect(second.viewerId, bob.helperUserId);
      expect(second.state.selectedPhantomId, isNull);
      expect(find.byType(PhantomContextPanel), findsNothing);
      expect(find.text(note), findsNothing);
      expect(find.text('Private contact 17'), findsNothing);
      await pumpUntil(
        tester,
        () => second.shownField != null,
        label: 'second Field ready',
      );
      expect(
        second.shownField!.phantoms
            .map((p) => p.id)
            .toSet()
            .intersection(ids.toSet()),
        isEmpty,
      );
      expect(await favourites(bob.helperEmail), isEmpty);
    });

    if (slowPhoneInspectionOnly) continue;

    testWidgets(
      'Switching account closes the map composer and collapses the legend at $window $locale',
      (tester) async {
        e2eDrainExceptions = false;
        await launchApp(app.main);
        final alice = await bootstrapFixture(runId: uniqueRunId('shell-alice'));
        final bob = await bootstrapFixture(runId: uniqueRunId('shell-bob'));
        await loginAs(tester, alice.authorEmail);
        final settings = GetIt.I<SettingsCubit>();
        final previous = settings.state.localePreference;
        addTearDown(
          () => GetIt.I<SettingsCubit>().setLocalePreference(previous),
        );
        await settings.setLocalePreference(locale);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpBounded(tester, frames: 8);
        tester.view.physicalSize = window * tester.view.devicePixelRatio;
        await launchApp(app.main);
        await pumpBounded(tester, frames: 12);
        await openConstellation(tester);
        await setConstellationViewMode(tester, ConstellationViewMode.map);
        final body = find.byType(ConstellationBody);
        expect(MediaQuery.sizeOf(tester.element(body)), window);
        expect(
          Localizations.localeOf(tester.element(body)).languageCode,
          locale,
        );
        bool legend() => tester.widget<ConstellationBody>(body).legendExpanded;
        bool expanded() => tester
            .widget<FieldCollapsingAppBar>(find.byType(FieldCollapsingAppBar))
            .collapsed;
        final first = readConstellationCubit(tester);
        expect(first.viewerId, alice.authorUserId);
        final overflow = find.byKey(const Key('constellation.app_bar.more'));
        if (overflow.evaluate().isNotEmpty) {
          await tapConstellationControl(tester, overflow);
          await tapConstellationControl(
            tester,
            find.byKey(const Key('constellation.app_bar.more.legend')),
          );
        } else {
          await tapConstellationControl(
            tester,
            find.byKey(const Key('constellation.app_bar.legend')),
          );
        }
        expect(legend(), isTrue);
        _composer(tester).start(BeaconKind.post, Offset.zero);
        await pumpUntilVisible(tester, find.byType(ConstellationComposerSheet));
        expect(first.state.isComposing, isTrue);
        expect(legend(), isTrue);
        await loginAs(tester, bob.helperEmail);
        await pumpUntil(
          tester,
          () => GetIt.I<ProfileCubit>().state.profile.id == bob.helperUserId,
          label: 'map viewer switched without logout',
        );
        await pumpBounded(tester, frames: 20);
        final second = readConstellationCubit(tester);
        expect(
          {
            'legend': legend(),
            'expanded': expanded(),
            'composing': second.state.isComposing,
            'composer sheet': find
                .byType(ConstellationComposerSheet)
                .evaluate()
                .isNotEmpty,
            'inspect panel': find
                .byType(PhantomContextPanel)
                .evaluate()
                .isNotEmpty,
          },
          const {
            'legend': false,
            'expanded': false,
            'composing': false,
            'composer sheet': false,
            'inspect panel': false,
          },
        );
        expect(second.viewerId, bob.helperUserId);
        expect(second.state.selectedPhantomId, isNull);
      },
      skip: window == const Size(1280, 800), // tentura-oaapi
    );
  }
}

enum _BackFlow { preview, history, tabReturn, control, command }

void registerFieldNestedBack() {
  for (final (window, locale) in const [
    (Size(320, 568), kLocalePreferenceRu),
    (Size(375, 667), kLocalePreferenceRu),
    (Size(1280, 800), kLocalePreferenceEn),
  ]) {
    for (final flow in [
      _BackFlow.preview,
      _BackFlow.history,
      _BackFlow.tabReturn,
      if (window.width >= 840) ...[_BackFlow.control, _BackFlow.command],
    ]) {
      testWidgets(
        'Browser Back closes one Field layer at a time after ${flow.name} '
        'on a fresh launch at $window $locale',
        (tester) => _nestedBack(tester, window, locale, flow),
      );
    }
  }
}

Future<void> _nestedBack(
  WidgetTester tester,
  Size window,
  String locale,
  _BackFlow flow,
) async {
  e2eDrainExceptions = false;
  await launchApp(app.main);
  final fixture = await bootstrapFixture(runId: uniqueRunId('field-back'));
  await loginAs(tester, fixture.authorEmail);
  final settings = GetIt.I<SettingsCubit>();
  final previous = settings.state.localePreference;
  addTearDown(() => GetIt.I<SettingsCubit>().setLocalePreference(previous));
  await settings.setLocalePreference(locale);
  final person = ConstellationAnchorTarget.person(fixture.helperUserId);
  await upsertConstellationAnchor(
    targetKind: 'PERSON',
    targetId: person.id,
    xUnits: -2,
    yUnits: 0,
  );

  // Launch after emulation. Navigate from a real Work entry so that the
  // third Back has a known destination, not the driver's previous page.
  final work = HomeTabSpec.forTab(HomeTab.work);
  final field = HomeTabSpec.forTab(HomeTab.constellation);
  await tester.pumpWidget(const SizedBox.shrink());
  await pumpBounded(tester, frames: 8);
  addTearDown(tester.view.resetPhysicalSize);
  tester.view.physicalSize = window * tester.view.devicePixelRatio;
  web.window.history.replaceState(null, '', work.path);
  final dispatcher = tester.binding.platformDispatcher
    ..defaultRouteNameTestValue = work.path;
  addTearDown(dispatcher.clearDefaultRouteNameTestValue);
  final network = BrowserGraphqlTransportProbe()..install();
  addTearDown(network.dispose);
  await launchApp(app.main);
  await pumpUntilVisible(tester, find.byType(MyWorkNavbarItem));
  bool at(HomeTabSpec tab) {
    final router = GetIt.I<RootRouter>();
    final tabs = router.innerRouterOf<TabsRouter>(HomeRoute.name);
    return tabs?.activeIndex == tab.index &&
        browserRoute().path == tab.path &&
        router.currentUrl.contains(tab.path);
  }

  await pumpUntil(tester, () => at(work), label: 'Work before Field');
  await openConstellation(tester);
  await reloadConstellation(tester);
  final body = find.byType(ConstellationBody);
  final context = tester.element(body);
  expect(MediaQuery.sizeOf(context), window);
  expect(Localizations.localeOf(context).languageCode, locale);
  final l10n = L10n.of(context)!;
  final cubit = readConstellationCubit(tester);
  expect(cubit.viewerId, fixture.authorUserId);
  await pumpUntil(
    tester,
    () =>
        at(field) &&
        cubit.isAnchored(person) &&
        network.fieldReads.any(
          (r) => r['completed'] == true && r['failed'] == false,
        ),
    label: 'QA anchor loaded on the Field',
  );
  final selection = context.read<ConstellationSelectionCubit>();
  final done = find.byKey(const Key('constellation.arranging.done'));
  final bar = find.byType(ConstellationRearrangePreviewBar);
  final sheet = find.byType(ConstellationLayoutHistorySheet);
  final history = FieldHistoryProbe();
  addTearDown(history.dispose);
  final stack = web.window.history;
  var pushes = 0;
  void checkHistory() {
    expect(
      history.backInvocationCount,
      0,
      reason: 'Only the app can call history.back() during a user pop',
    );
    expect(
      history.sentinelPushCount,
      pushes,
      reason: 'one sentinel per arming',
    );
  }

  Future<void> arrange() async {
    final length = stack.length;
    await _openArranging(tester);
    pushes++;
    checkHistory();
    expect(stack.length, lessThanOrEqualTo(length + 1));
    expect(selection.state.arranging, isTrue);
  }

  Future<void> openLayer() async {
    final length = stack.length;
    final more = find.byKey(const Key('constellation.arranging.more'));
    await tester.ensureVisible(more);
    await tester.tap(
      more,
      kind: window.width >= 840
          ? PointerDeviceKind.mouse
          : PointerDeviceKind.touch,
    );
    await pumpBounded(tester, frames: 24);
    if (flow == _BackFlow.history) {
      await tapConstellationControl(
        tester,
        find.text(l10n.constellationLayoutHistory),
      );
      await pumpUntilVisible(tester, sheet);
      expect(ModalRoute.of(tester.element(sheet))?.isCurrent, isTrue);
      expect(cubit.state.rearrangePreview, isNull);
    } else {
      await tapConstellationControl(
        tester,
        find.text(l10n.constellationAutomaticLayout),
      );
      await tapConstellationControl(
        tester,
        find.text(l10n.constellationRearrangeEveryone),
      );
      await pumpUntilVisible(tester, bar);
      expect(cubit.state.rearrangePreview, isNotNull);
    }
    expect(stack.length, lessThanOrEqualTo(length));
    checkHistory();
  }

  network.clear();
  await arrange();
  if (flow == _BackFlow.tabReturn) {
    await openLayer();
    await tester.tap(find.byType(MyWorkNavbarItem).hitTestable().first);
    await pumpUntil(
      tester,
      () => currentAppUrl().contains(work.path) && body.evaluate().isEmpty,
      label: 'Work after preview',
    );
    await pumpBounded(tester, frames: 20);
    checkHistory();
    expect(history.replaceStateInvocationCount, 1);
    expect(selection.state, ConstellationMultiSelection.empty);
    expect(cubit.state.rearrangePreview, isNull);
    expect(at(work), isTrue);
    // A deep link via navigatePath can replace the branch. Switch back
    // through the shell so the same Field session handles the next Back.
    await tester.tap(
      find.byKey(TestIds.key(TestIds.constellationNavItem)).hitTestable().first,
    );
    await pumpUntil(tester, () => at(field), label: 'Field tab reselected');
    await waitForConstellationLoaded(tester);
    checkHistory();
    expect(
      tester.element(body).read<ConstellationSelectionCubit>(),
      same(selection),
    );
    await arrange();
  }

  if (flow == _BackFlow.control || flow == _BackFlow.command) {
    final modifier = flow == _BackFlow.control
        ? LogicalKeyboardKey.controlLeft
        : LogicalKeyboardKey.metaLeft;
    final initial = _position(tester, person);
    await dragConstellationAnchorViaGraph(
      tester: tester,
      target: person,
      dragDelta: const Offset(45, 50),
    );
    await pumpUntil(
      tester,
      () => cubit.canUndoArrangement && !cubit.state.hasPendingPlacementWrite,
      label: 'drag acknowledged before shortcut',
    );
    final moved = _position(tester, person);
    expect((initial - moved).distance, greaterThan(1));
    for (final redo in [false, true]) {
      await pressFieldHistoryShortcut(tester, modifier, redo: redo);
      await pumpUntil(
        tester,
        () =>
            !cubit.state.hasPendingPlacementWrite &&
            (redo ? cubit.canUndoArrangement : cubit.canRedoArrangement),
        label: redo ? 'shortcut redo' : 'shortcut undo',
      );
      await pumpBounded(tester);
      _expectPoint(_position(tester, person), redo ? moved : initial);
      checkHistory();
    }
    // The setup drag and its undo/redo are intentional writes.
    network.clear();
  }

  final original = _position(tester, person);
  await openLayer();
  final length = stack.length;
  // Register after Field. Its stopImmediatePropagation must hide only
  // Field-owned pops, never the active dialog's or the router's pop.
  var propagated = 0;
  final listener = web.window.onPopState.listen((_) => propagated++);
  addTearDown(listener.cancel);
  final modalPops = flow == _BackFlow.history ? 1 : 0;

  // Drive native traversals via go so every history.back() observed by the
  // probe belongs to the app (including the private Field sync adapter).
  Future<void> localBack() async {
    stack.go(-1);
    await pumpBounded(tester, frames: 20);
    expect(
      propagated,
      modalPops,
      reason: 'Only the current modal should receive a pop above Arrange',
    );
    expect(at(field), isTrue);
    expect(body, findsOneWidget);
    checkHistory();
  }

  pushes++;
  await localBack();
  expect(stack.length, lessThanOrEqualTo(length + 1));
  expect(sheet, findsNothing);
  expect(bar, findsNothing);
  expect(cubit.state.rearrangePreview, isNull);
  _expectPoint(_position(tester, person), original);
  expect(selection.state.arranging, isTrue);
  expect(done, findsOneWidget);
  final rearmedLength = stack.length;
  await localBack();
  expect(stack.length, lessThanOrEqualTo(rearmedLength));
  expect(selection.state, ConstellationMultiSelection.empty);
  expect(done, findsNothing);
  stack.go(-1);
  await pumpUntil(
    tester,
    () => at(work),
    label: 'delegated Back returns to Work',
  );
  await pumpBounded(tester, frames: 12);
  expect(at(work), isTrue);
  expect(propagated, modalPops + 1, reason: 'the router receives Back once');
  checkHistory();
  expect(
    history.replaceStateInvocationCount,
    flow == _BackFlow.tabReturn ? 1 : 0,
  );
  expect(
    network.entries.where((entry) {
      final query = entry['query'] as String;
      return query.contains('mutation') &&
          RegExp('constellation(Anchors|Layout|Placement)').hasMatch(query);
    }),
    isEmpty,
  );
}

/// Shared cold start for the Home group-action matrix. Both markers are
/// contacts with real server placements, not synthetic graph nodes.
Future<(ConstellationAnchorTarget, ConstellationAnchorTarget)>
reloadFieldWithTwoContacts(
  WidgetTester tester,
  Size window,
  String locale, {
  Offset secondAnchor = const Offset(2, 0),
}) async {
  final (first, second, _) = await _reloadAnchoredField(
    tester,
    window,
    locale,
    twoContacts: true,
    secondAnchor: secondAnchor,
  );
  return (first, second);
}

enum _PendingTreeAction { close, supersede }

void registerFieldForwardTreeReturn() {
  for (final (window, locale) in const [
    (Size(320, 568), kLocalePreferenceRu),
    (Size(375, 667), kLocalePreferenceRu),
    (Size(1280, 800), kLocalePreferenceEn),
  ]) {
    if (window.width < 600) {
      testWidgets(
        'A delivery response after closing the tree leaves the preview '
        'readable at $window $locale',
        (tester) => _forwardTreeReturn(
          tester,
          window,
          locale,
          external: false,
          pendingAction: _PendingTreeAction.close,
        ),
      );
      testWidgets(
        'A newer forwarding tree stays readable when the earlier response '
        'arrives last at $window $locale',
        (tester) => _forwardTreeReturn(
          tester,
          window,
          locale,
          external: false,
          pendingAction: _PendingTreeAction.supersede,
        ),
      );
    }
    for (final external in [false, true]) {
      final origin = external ? 'another tab' : 'the Request preview';
      testWidgets(
        'Browser Back restores the Field after opening one forwarding tree '
        'from $origin at $window $locale',
        (tester) =>
            _forwardTreeReturn(tester, window, locale, external: external),
        // Product bug: leaving the tab pans the phone map before the tree
        // saves the camera.
        skip: external && window.width < 600, // tentura-vwhkb
      );
    }
  }
}

Future<void> _forwardTreeReturn(
  WidgetTester tester,
  Size window,
  String locale, {
  required bool external,
  _PendingTreeAction? pendingAction,
}) async {
  e2eDrainExceptions = false;
  await launchApp(app.main);
  final fixture = await bootstrapFixture(runId: uniqueRunId('field-tree'));
  await logout(tester);
  await loginAs(tester, fixture.authorEmail);
  Future<String> publishAndDeliver() async {
    final id = await createPublishedBeacon(
      title: uniqueRequestTitle('Field tree'),
    );
    final delivery = await deliverFieldRequest(
      requestId: id,
      recipientId: fixture.helperUserId,
      senderEmail: fixture.authorEmail,
    );
    expect(
      delivery['data'],
      containsPair(
        'beaconForward',
        containsPair('deliveredRecipientIds', contains(fixture.helperUserId)),
      ),
    );
    return id;
  }

  final id = await publishAndDeliver();
  final newerId = pendingAction == _PendingTreeAction.supersede
      ? await publishAndDeliver()
      : null;
  await logout(tester);
  await loginAs(tester, fixture.helperEmail);
  final settings = GetIt.I<SettingsCubit>();
  final previous = settings.state.localePreference;
  addTearDown(() => GetIt.I<SettingsCubit>().setLocalePreference(previous));
  await settings.setLocalePreference(locale);

  // Reload after emulation. Start at Work so a real route precedes the Field.
  await tester.pumpWidget(const SizedBox.shrink());
  await pumpBounded(tester, frames: 8);
  addTearDown(tester.view.resetPhysicalSize);
  tester.view.physicalSize = window * tester.view.devicePixelRatio;
  final work = HomeTabSpec.forTab(HomeTab.work);
  final field = HomeTabSpec.forTab(HomeTab.constellation);
  web.window.history.replaceState(null, '', work.path);
  final dispatcher = tester.binding.platformDispatcher
    ..defaultRouteNameTestValue = work.path;
  addTearDown(dispatcher.clearDefaultRouteNameTestValue);
  final network = BrowserGraphqlTransportProbe()..install();
  addTearDown(network.dispose);
  await launchApp(app.main);
  await pumpUntilVisible(tester, find.byType(MyWorkNavbarItem));
  await openConstellation(tester);
  await setConstellationViewMode(tester, ConstellationViewMode.map);
  final body = find.byType(ConstellationBody);
  final mounted = tester.element(body);
  expect(MediaQuery.sizeOf(mounted), window);
  expect(Localizations.localeOf(mounted).languageCode, locale);
  final cubit = readConstellationCubit(tester);
  expect(cubit.viewerId, fixture.helperUserId);
  expect(cubit.requestById(id)?.viewerHasForwardEdge, isTrue);
  final preview = find.byKey(const Key('constellation.request_preview'));
  final graph = cubit.graphController;
  final fromPreview = !external && newerId == null;
  if (!fromPreview) {
    cubit.selectPerson(fixture.authorUserId);
  } else {
    await _tapFieldControl(
      tester,
      find.byKey(TestIds.key(TestIds.constellationFitAll)),
    );
    // Fit-all can put the node under the compact controls. Centre it first.
    cubit.frameFieldBeacon(id, insets: EdgeInsets.zero);
    await pumpBounded(tester, frames: 12);
    await _tapFieldControl(
      tester,
      find.byKey(TestIds.key(TestIds.graphNode(id))),
    );
    await pumpUntilVisible(tester, preview);
  }
  await pumpBounded(tester, frames: 12);
  graph.zoomBy(1.25 / graph.cameraScale);
  await pumpBounded(tester, frames: 12);
  final before = cubit.state;
  expect(before.selectedPersonId, fromPreview ? null : fixture.authorUserId);
  expect(before.selectedRequestId, fromPreview ? id : null);
  final scale = graph.cameraScale;
  expect(scale, greaterThanOrEqualTo(kConstellationDistrictDetailScale));
  Offset centre() =>
      graph.viewportLocalToScene(graph.viewportSize!.center(Offset.zero));
  final point = centre();
  final close = find.byKey(const Key('constellation.forward_tree.close'));
  network.clear();
  final holdFirst = pendingAction != null;
  if (holdFirst) network.holdForwardTree(id);
  Future<void>? first;
  if (newerId != null) {
    // Exercise the two competing fetches independently of tab navigation.
    first = cubit.enterForwardTreeMode(beaconId: id);
  } else if (external) {
    await _tapFieldControl(tester, find.byType(MyWorkNavbarItem).first);
    await pumpUntil(
      tester,
      () => browserRoute().path == work.path,
      label: 'Work before route intent',
    );
    GetIt.I<ScreenCubit>().showConstellationForwardTreeFor(beaconId: id);
  } else {
    final action = find.byKey(
      const Key('constellation.request_preview.forward_tree'),
    );
    await Scrollable.ensureVisible(tester.element(action), alignment: 0.5);
    await _tapFieldControl(tester, action);
  }
  Iterable<Map<String, dynamic>> reads() => network.entries.where(
    (entry) => entry['operation'] == 'BeaconForwardGraph',
  );
  void expectReads([String? second]) {
    expect(reads().map((entry) => entry['variables']), [
      {'id': id},
      if (second != null) {'id': second},
    ]);
  }

  await pumpUntil(
    tester,
    () => reads().any(
      (entry) => entry['response'] != null && entry['completed'] == !holdFirst,
    ),
    label: holdFirst ? 'first graph held' : 'forwarding graph delivered',
  );
  await pumpBounded(tester, frames: 12);
  expectReads();
  expect(browserRoute().path, field.path);
  if (newerId == null) expect(close, findsOneWidget);
  expect(cubit.state.forwardTreeOverlay?.beaconId, id);
  expect(
    settledConstellationDetailLevel(graph.cameraScale),
    isNot(ConstellationDetailLevel.overview),
  );
  if (newerId != null) {
    expect(cubit.state.forwardTreeOverlay?.loading, isTrue);
    expect(cubit.requestById(newerId)?.viewerHasForwardEdge, isTrue);
    await cubit.enterForwardTreeMode(beaconId: newerId);
    expect(cubit.state.forwardTreeOverlay?.graph?.beaconId, newerId);
    await pumpUntil(
      tester,
      () =>
          cubit.state.forwardTreeOverlay?.graph?.beaconId == newerId &&
          cubit.state.forwardTreeOverlay?.replaying == false &&
          cubit.forwardTreeVisibleEdgesForTest.isNotEmpty,
      label: 'newer tree replayed while the first response is held',
    );
    await pumpBounded(tester, frames: 12);
    expectReads(newerId);
    expect(reads().first['completed'], isFalse);
    expect(reads().last['completed'], isTrue);

    void expectNewerTree() {
      expect(
        settledConstellationDetailLevel(graph.cameraScale),
        isNot(ConstellationDetailLevel.overview),
      );
      expect(cubit.state.forwardTreeOverlay?.beaconId, newerId);
      expect(cubit.forwardTreeVisibleEdgesForTest.map((e) => e.beaconId), [
        newerId,
      ]);
    }

    expectNewerTree();
    network.release();
    await pumpUntil(
      tester,
      () => reads().first['completed'] == true,
      label: 'superseded response delivered last',
    );
    await first;
    await pumpBounded(tester, frames: 24);
    expectNewerTree();
    expect(close, findsOneWidget);
    await _tapFieldControl(tester, close);
  } else if (pendingAction == _PendingTreeAction.close) {
    expect(cubit.state.forwardTreeOverlay?.loading, isTrue);
    await _tapFieldControl(tester, close);
    expect(cubit.state.forwardTreeOverlay, isNull);
    network.release();
    await pumpUntil(
      tester,
      () => reads().single['completed'] == true,
      label: 'late graph delivered',
    );
    await pumpBounded(tester, frames: 24);
    expect(cubit.forwardTreeVisibleEdgesForTest, isEmpty);
  } else {
    await pumpUntil(
      tester,
      () =>
          cubit.state.forwardTreeOverlay?.graph != null &&
          cubit.state.forwardTreeOverlay?.replaying == false &&
          cubit.forwardTreeVisibleEdgesForTest.isNotEmpty,
      label: 'visible forwarding tree after replay',
    );
    await pumpBounded(tester, frames: 12);
    expectReads();
    expect(close, findsOneWidget);
    expect(
      settledConstellationDetailLevel(graph.cameraScale),
      isNot(ConstellationDetailLevel.overview),
    );
    web.window.history.back();
  }
  await pumpUntil(
    tester,
    () => cubit.state.forwardTreeOverlay == null && !finderHasMatch(close),
    label: 'only the tree closes',
  );
  await pumpBounded(tester, frames: 12);
  expect(browserRoute().path, field.path);
  expect(tester.element(body), same(mounted));
  expect(cubit.state.selectedPersonId, before.selectedPersonId);
  expect(cubit.state.selectedRequestId, before.selectedRequestId);
  expect(cubit.state.selectedPhantomId, before.selectedPhantomId);
  expect(cubit.state.viewMode, before.viewMode);
  if (fromPreview) expect(preview, findsOneWidget);
  expect(graph.cameraScale, closeTo(scale, 0.01));
  expect((centre() - point).distance, lessThanOrEqualTo(1));
  expect(
    settledConstellationDetailLevel(graph.cameraScale),
    isNot(ConstellationDetailLevel.overview),
  );
  await reloadConstellation(tester);
  expectReads(newerId);
  expect(close, findsNothing);
  expect(cubit.state.forwardTreeOverlay, isNull);
  web.window.history.back();
  await pumpUntil(
    tester,
    () => browserRoute().path == work.path && !finderHasMatch(body),
    label: 'second browser Back leaves Field for Work',
  );
}
