import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:gql/ast.dart' as gql;
import 'package:gql/language.dart' show printNode;
import 'package:integration_test/integration_test.dart';
import 'package:tentura/app/router/root_router.dart' show HomeRoute, RootRouter;
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura/features/constellation/data/gql/_g/constellation_layout_snapshots.req.gql.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_state.dart';
import 'package:tentura/features/constellation/ui/util/constellation_graph_scene.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_composer_sheet.dart';
import 'package:tentura/features/constellation/ui/widget/field_collapsing_app_bar.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart'
    show ProfileCubit;
import 'package:tentura/features/phantoms/domain/entity/person_note.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/features/phantoms/domain/port/person_note_repository_port.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_text_view.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/features/constellation/ui/util/layout_geometry_adapters.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_geometry.dart';

import 'support/browser_graphql_transport_probe.dart';
import 'support/e2e_test_helpers.dart';
import 'support/field_viewer_reload.dart';

// Issue #235 U40 web e2e for the interactive Constellation flows that
// constellation_protocol_release_test.dart (drag, failure) does not cover:
// data arriving mid-drag, Re-arrange and the map composer's person drag.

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
/// Arranging toolbar's ⋯ menu.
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

Future<void> _openArranging(WidgetTester tester) async {
  await setConstellationViewMode(tester, ConstellationViewMode.map);
  await tapConstellationControl(tester, _arrangeControl);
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

Future<void> main() async {
  if (isFieldInspection) return launchFieldInspection();
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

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
      await forwardBeaconTo(
        beaconId: requestId,
        recipientId: fixture.helperUserId,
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
        'composer: a person dragged into the circle joins the recipients '
        'without a write, and Cancel puts it back on its pin',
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
          final composer = _composer(tester)..setRadius(30);
          await pumpBounded(tester, frames: 24);
          expect(cubit.state.isComposing, isTrue);
          _expectPoint(
            _position(tester, person),
            pin,
            reason: 'opening the composer does not move a pinned person',
          );
          expect(composer.selection.selected, isNot(contains(person.id)));
          final chip = find.byKey(
            Key('constellation.composer.chip.${person.id}'),
          );
          expect(chip, findsNothing);
          network.clear();

          final centre = composer.selection.center.offset;
          final controller = cubit.graphController;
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
            reason: 'the person lands on the circle',
          );
          await pumpUntilVisible(
            tester,
            chip,
            label: 'dropped person becomes a recipient',
          );
          await tester.pump(const Duration(seconds: 1));
          await pumpBounded(tester, frames: 24);
          _expectPoint(
            _position(tester, person),
            dropped,
            reason: 'the person does not snap back while composing',
          );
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

  testWidgets(
    'triple fit-all during spawn transition settles to stable framing (#1055 U3)',
    (tester) async {
      e2eDrainExceptions = false;
      await launchApp(app.main);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('fit-all-triple'),
      );
      await loginAs(tester, fixture.authorEmail);
      final requestId = await createPublishedBeacon(
        title: uniqueRequestTitle('Fit-all triple'),
      );
      final helper = ConstellationAnchorTarget.person(fixture.helperUserId);
      await upsertConstellationAnchor(
        targetKind: 'PERSON',
        targetId: helper.id,
        xUnits: 2,
        yUnits: 0,
      );
      await upsertConstellationAnchor(
        targetKind: 'BEACON',
        targetId: requestId,
        xUnits: -2,
        yUnits: 0,
      );
      await openConstellation(tester);
      await reloadConstellation(tester);
      await setConstellationViewMode(tester, ConstellationViewMode.map);
      final fit = find.byKey(TestIds.key(TestIds.constellationFitAll));
      await tester.tap(fit);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(fit);
      await tester.tap(fit);
      await tester.pumpAndSettle(const Duration(seconds: 45));
      final cubit = readConstellationCubit(tester);
      final viewer = tester.widget<InteractiveViewer>(
        find.byType(InteractiveViewer),
      );
      final matrix = viewer.transformationController!.value.storage;
      await tester.tap(fit);
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        viewer.transformationController!.value.storage,
        matrix,
      );
      expect(cubit.graphController.cameraScale, greaterThanOrEqualTo(0.45));
    },
  );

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
      await tester.pumpAndSettle(const Duration(seconds: 30));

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
      await tester.pumpAndSettle(const Duration(seconds: 30));
      await tester.pump(const Duration(milliseconds: 500));

      expect(
        cubit.fieldAnyNodeBodyInSafeRectForTest(insets: insets),
        isTrue,
      );
    },
  );

  registerFieldHistoryRemounts();
  registerFieldViewerSwitch();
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

      await setConstellationViewMode(tester, ConstellationViewMode.text);
      final query = find.byKey(const Key('constellation.text.search'));
      final list = find.descendant(
        of: find.byType(ConstellationTextView),
        matching: find.byType(ListView),
      );
      double offset() => tester
          .state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)).first,
          )
          .position
          .pixels;
      await tester.enterText(query, 'Private');
      await pumpBounded(tester, frames: 24);
      await tester.drag(list, const Offset(0, -240));
      await pumpBounded(tester, frames: 12);
      expect(offset(), greaterThan(0));
      final row = find.byKey(Key('constellation.text.phantom.${ids.last}'));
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
      expect(second.canUndoArrangement, isFalse);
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
      await setConstellationViewMode(tester, ConstellationViewMode.text);
      expect(tester.widget<SearchBar>(query).controller!.text, isEmpty);
      expect(offset(), 0);
      expect(row, findsNothing);
    });

    if (slowPhoneInspectionOnly) continue;

    // The composer lives on the map, whereas search and scroll belong to
    // the List. Exercise the live map separately so neither mode is reset
    // by a view-mode change before we inspect the new viewer's shell.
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
    );
  }
}
