import 'dart:async';
import 'dart:convert' show jsonDecode;
import 'dart:io' show File;
import 'dart:math' as math;
import 'dart:ui' show Tristate;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderCustomPaint;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/lazy_write_notice.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/domain/constellation_multi_selection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_target_kind.dart';
import 'package:tentura/features/constellation/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_placement_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura_root/domain/constellation/constellation_sector_arrangement.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura/features/constellation/ui/util/layout_geometry_adapters.dart';
import 'package:tentura/features/constellation/ui/util/constellation_graph_scene.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/constellation/ui/util/field_arranging_browser_back_sync.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_selection_layers.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_magnet_layer.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/domain/use_case/graph_trust_write_case.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_drag_cluster.dart';
import 'package:tentura_root/domain/constellation/constellation_geometry.dart';

import '../../support/constellation_store_fixture.dart';
import '../../support/constellation_tag_lens_body_harness.dart';
import '../../support/fake_clock_port.dart';
import '../../support/fake_wake_up_port.dart';
import '../../support/phone_surface.dart';
import '../../support/test_realtime_sync.dart';
import 'fixtures/constellation_layout_history_harness.dart';
import 'fixtures/shape_apply_wire.dart';
import 'fixtures/shape_preview.dart';

import '../../ui/effect/fake_ui_effect_port.dart';
import '../../support/people_tags_widget_harness.dart';
import 'fixtures/constellation_field_test_harness.dart';
import 'fixtures/field_choose_caller.dart';
import 'fixtures/selection_categories.dart';

// Field multi-select (#642): the rubber-band box is the main tool — with the
// select tool on a one-finger or mouse drag on empty map draws it and two
// fingers move the map; Shift-drag draws it any time. Taps toggle nodes with
// the tool on or with Shift/Ctrl/Cmd held; dragging a node still moves it.
// «Arrange in a sector» (#644): the centre, radius, edges and direction are
// dragged on the map over a preview, and Apply writes the selected people,
// Requests and Posts as user placements based on the anchor revision the
// user sees.

class _StubContextCubit extends Cubit<GraphPersonContextState>
    implements GraphPersonContextCubit {
  _StubContextCubit() : super(const GraphPersonContextState());

  @override
  Stream<LazyWriteNotice> get lazyWriteNotices => const Stream.empty();

  @override
  Future<void> retryTrust([GraphTrustRevert? revert]) async {}

  @override
  final void Function(Profile profile)? onProfilePatched = null;

  final openedProfiles = <String>[];

  @override
  void selectProfile(Profile profile, {required bool intentional}) {
    if (intentional) openedProfiles.add(profile.id);
    emit(state.copyWith(selectedProfile: profile, dismissedFocusId: null));
  }

  @override
  void dismiss() {}

  @override
  Future<void> trustSelected() async {}

  @override
  Future<void> untrustSelected() async {}

  @override
  void clearSelection() => emit(const GraphPersonContextState());
}

ConstellationAnchorRevision _revision(int value) =>
    ConstellationAnchorRevision(BigInt.from(value));

/// One stored-position unit in scene pixels.
const _unitPixels = kConstellationRingUnitPixels;

const _people = [
  ConstellationPerson(id: 'a', displayName: 'Ann'),
  ConstellationPerson(id: 'b', displayName: 'Bob'),
];

/// The anchor store of the server: applies batches, rejects a write based
/// on a revision older than the last reset or with a position out of range,
/// and resets.
final class _Server implements ConstellationAnchorRepositoryPort {
  int revision = 7;
  final people = [..._people];

  /// Requests on the field (none unless a test adds them).
  final requests = <ConstellationRequest>[];
  int resetWatermark = 0;
  final anchors = <ConstellationAnchorTarget, ConstellationAnchor>{};
  final applies = <List<ConstellationAnchorApplyOp>>[];

  /// Targets whose written position the server refused as out of range.
  final outOfRange = <ConstellationAnchorTarget>[];

  /// A target whose next write the server refuses with [refuseReason]
  /// ('conflict' for a stale revision, or 'reset'); [beforeRefusing] runs
  /// first, mid-batch, as another device's write landing at that moment.
  ConstellationAnchorTarget? refuseTarget;
  String refuseReason = 'conflict';
  void Function()? beforeRefusing;

  @override
  Future<ConstellationAnchorApplyResult> apply({
    required List<ConstellationAnchorApplyOp> ops,
    required ConstellationFieldMembershipFilters params,
  }) async {
    historyAndWrites.add('apply');
    applies.add(List.of(ops));
    final before = revision;
    final results = <ConstellationAnchorOpResult>[];
    for (final op in ops) {
      final base = op.baseRevision;
      if (op.target == refuseTarget) {
        refuseTarget = null;
        beforeRefusing?.call();
        results.add(
          ConstellationAnchorOpResult(
            clientOpId: op.clientOpId,
            status: ConstellationAnchorOpStatus.rejected,
            reason: refuseReason,
            target: op.target,
          ),
        );
        continue;
      }
      if (op.kind == ConstellationAnchorOpKind.delete) {
        revision++;
        anchors.remove(op.target);
        results.add(
          ConstellationAnchorOpResult(
            clientOpId: op.clientOpId,
            status: ConstellationAnchorOpStatus.ok,
            resultingTargetRevision: _revision(revision),
            target: op.target,
          ),
        );
        continue;
      }
      final position = op.position!;
      if (ConstellationAnchorPosition.validate(
            xUnits: position.xUnits,
            yUnits: position.yUnits,
            coordinateSpaceVersion: position.coordinateSpaceVersion,
          )
          is! ConstellationAnchorPositionValid) {
        outOfRange.add(op.target);
        results.add(
          ConstellationAnchorOpResult(
            clientOpId: op.clientOpId,
            status: ConstellationAnchorOpStatus.rejected,
            reason: 'out of range',
            target: op.target,
          ),
        );
        continue;
      }
      if (base != null && base.compareTo(_revision(resetWatermark)) < 0) {
        results.add(
          ConstellationAnchorOpResult(
            clientOpId: op.clientOpId,
            status: ConstellationAnchorOpStatus.rejected,
            reason: 'reset',
            target: op.target,
          ),
        );
        continue;
      }
      revision++;
      final anchor = ConstellationAnchor(
        target: op.target,
        position: op.position!,
        revision: _revision(revision),
        placedAt: DateTime.utc(2026, 10, 22),
      );
      anchors[op.target] = anchor;
      results.add(
        ConstellationAnchorOpResult(
          clientOpId: op.clientOpId,
          status: ConstellationAnchorOpStatus.ok,
          resultingTargetRevision: _revision(revision),
          target: op.target,
          anchor: anchor,
        ),
      );
    }
    return ConstellationAnchorApplyResult(
      beforeRevision: _revision(before),
      afterRevision: _revision(revision),
      results: results,
    );
  }

  final savedHistory = <String>[];
  final historyAndWrites = <String>[];

  @override
  Future<String> saveLayoutSnapshot({
    required String reason,
    required String clientOpId,
  }) async {
    historyAndWrites.add('history');
    savedHistory.add(reason);
    return 'history-${savedHistory.length}';
  }

  @override
  Future<String> restoreLayoutSnapshot({
    required String snapshotId,
    required String clientOpId,
  }) => throw UnimplementedError('restore is not used by this test');

  @override
  Future<ConstellationAnchorResetResult> reset({
    required String clientOpId,
    bool saveHistory = false,
  }) async {
    final before = revision;
    final cleared = anchors.length;
    anchors.clear();
    revision++;
    resetWatermark = revision;
    return ConstellationAnchorResetResult(
      beforeRevision: _revision(before),
      afterRevision: _revision(revision),
      clearedCount: cleared,
    );
  }
}

/// A FULL read of the field, with whatever the server has stored.
final class _Fields implements ConstellationRepositoryPort {
  _Fields(this.server, {required this.includePosts});

  final bool includePosts;

  final _Server server;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async => ConstellationField(
    loadedAt: DateTime.utc(2026, 10, 22),
    context: '',
    peers: server.people,
    edges: [
      for (final person in server.people)
        ConstellationTrustEdgeEntity(src: 'ego', dst: person.id, tier: 1),
    ],
    requests: List.of(server.requests),
    posts: [
      if (includePosts)
        for (final person in server.people)
          ConstellationPost(
            id: 'post-${person.id}',
            authorId: person.id,
            rootExcerpt: 'Hello',
            lastActivityAt: DateTime.utc(2026, 10, 22),
          ),
    ],
    anchorProjection: ConstellationAnchorProjection(
      revision: _revision(server.revision),
      anchors: server.anchors.values.toList(),
      pinnedPeers: [
        for (final person in server.people)
          if (server.anchors.containsKey(
            ConstellationAnchorTarget.person(person.id),
          ))
            person,
      ],
      pinnedRequests: [
        for (final request in server.requests)
          if (server.anchors.containsKey(
            ConstellationAnchorTarget.beacon(request.id),
          ))
            request,
      ],
      supportPeers: const [],
      supportEdges: const [],
      serverFilteredBeaconIds: const [],
      serverFilteredBeaconCount: 0,
    ),
  );
}

const _ego = Profile(id: 'ego', displayName: 'Ego');
const _size = Size(1200, 900);

final class _Harness {
  _Harness({
    required this.server,
    required this.store,
    required this.cubit,
    required this.selection,
  });

  final _Server server;
  final ConstellationFieldStoreCase store;
  final ConstellationCubit cubit;
  final ConstellationSelectionCubit selection;

  Set<ConstellationAnchorTarget> get selected => selection.state.targets;
}

Future<_Harness> _mount(
  WidgetTester tester, {
  void Function(_Server server)? seed,
  bool withScreen = false,
  bool includePosts = true,
  bool phoneRu = false,
}) async {
  final server = _Server();
  seed?.call(server);
  final sync = buildTestRealtimeSync();
  final store = ConstellationStoreFixture(
    _Fields(server, includePosts: includePosts),
    accountId: 'ego',
    realtime: sync.case_,
  ).store;
  final placement = ConstellationPlacementCase(
    server,
    store,
    FakeClockPort(),
    FakeWakeUpPort(),
    realtime: sync.case_,
    env: const Env.fromEnvironment(),
    logger: Logger('ConstellationMultiSelectTest'),
  );
  final cubit = ConstellationCubit(
    case_: store,
    placementCase: placement,
    viewer: _ego,
  );
  final selection = constellationSelectionForFieldBodyTests();
  addTearDown(() async {
    await selection.close();
    await cubit.close();
    await placement.dispose();
    await sync.port.dispose();
  });
  await tester.runAsync(
    () => cubit.stream.firstWhere((state) => state.status is StateIsSuccess),
  );
  if (phoneRu) {
    await usePhoneSurface(tester);
  } else {
    await tester.binding.setSurfaceSize(_size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }
  await tester.pumpPeopleTagsWidget(
    MaterialApp(
      locale: phoneRu ? const Locale('ru') : const Locale('en'),
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(size: phoneRu ? kPhoneSurface : _size),
        child: TenturaResponsiveScope(
          child: MultiBlocProvider(
            providers: [
              BlocProvider<ConstellationCubit>.value(value: cubit),
              BlocProvider<ConstellationSelectionCubit>.value(
                value: selection,
              ),
              BlocProvider<GraphPersonContextCubit>(
                create: (_) => _StubContextCubit(),
              ),
              BlocProvider<ScreenCubit>(
                create: (_) => ScreenCubit(FakeUiEffectPort()),
              ),
              if (withScreen)
                BlocProvider(create: (_) => HomeTabReselectCubit()),
            ],
            child: withScreen
                ? const ConstellationScreen()
                : Scaffold(
                    body: ConstellationBody(
                      legendExpanded: false,
                      onToggleLegend: () {},
                    ),
                  ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  return _Harness(
    server: server,
    store: store,
    cubit: cubit,
    selection: selection,
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// Two frames: a cubit emission reaches its BlocBuilder in the first.
Future<void> _frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

Finder _node(String id) => find.byKey(TestIds.key(TestIds.graphNode(id)));

final _ann = ConstellationAnchorTarget.person('a');
final _bob = ConstellationAnchorTarget.person('b');

Offset _sceneCentre(ConstellationCubit cubit, String personId) {
  final point = cubit.graphController.renderSnapshot.resolvePosition(
    'fp:$personId',
  );
  expect(point, isNotNull);
  return Offset(point!.x, point.y);
}

Matrix4 _cameraMatrix(WidgetTester tester) {
  final viewer = tester.widget<InteractiveViewer>(
    find.byType(InteractiveViewer),
  );
  return viewer.transformationController!.value.clone();
}

/// A point on empty map well clear of every node, up-left of all of them.
Offset _emptyCorner(WidgetTester tester) {
  final centres = [
    for (final id in ['a', 'b', 'ego', 'post-a', 'post-b'])
      if (_node(id).evaluate().isNotEmpty) tester.getCenter(_node(id)),
  ];
  final left = centres.map((c) => c.dx).reduce((a, b) => a < b ? a : b);
  final top = centres.map((c) => c.dy).reduce((a, b) => a < b ? a : b);
  return Offset(left - 120, top - 120);
}

/// Bottom-right of every node, on empty map.
Offset _farCorner(WidgetTester tester) {
  final centres = [
    for (final id in ['a', 'b', 'ego', 'post-a', 'post-b'])
      if (_node(id).evaluate().isNotEmpty) tester.getCenter(_node(id)),
  ];
  final right = centres.map((c) => c.dx).reduce((a, b) => a > b ? a : b);
  final bottom = centres.map((c) => c.dy).reduce((a, b) => a > b ? a : b);
  return Offset(right + 120, bottom + 120);
}

Future<void> _drag(
  WidgetTester tester,
  Offset from,
  Offset to, {
  PointerDeviceKind kind = PointerDeviceKind.mouse,
  ConstellationSelectionCubit? selection,
  bool unlockTouchNodeDrags = true,
}) async {
  final gesture = await startConstellationFieldGesture(
    tester,
    from,
    kind: kind,
    selection: selection,
    unlockTouchNodeDrags: unlockTouchNodeDrags,
  );
  await _frames(tester);
  for (var i = 1; i <= 8; i++) {
    await gesture.moveTo(Offset.lerp(from, to, i / 8)!);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await _frames(tester);
}

final _cid = ConstellationAnchorTarget.person('c');

// A vertical pair to the right of the viewer, with Ann well outside the box.
void _seedThreePeople(_Server server) {
  server.people.add(const ConstellationPerson(id: 'c', displayName: 'Cid'));
  for (final (target, x, y) in [
    (_ann, -1.3, 0.0),
    (_bob, 1.3, -0.8),
    (_cid, 1.3, 0.8),
  ]) {
    server.anchors[target] = ConstellationAnchor(
      target: target,
      position: ConstellationAnchorPosition(
        xUnits: x,
        yUnits: y,
        coordinateSpaceVersion: kConstellationCoordinateSpaceVersionV1,
      ),
      revision: _revision(server.revision),
      placedAt: DateTime.utc(2026, 10, 22),
    );
  }
}

CustomPainter? _boxPainter(WidgetTester tester) => tester
    .widget<CustomPaint>(
      find.byKey(const Key('constellation.selection.box_rect')),
    )
    .painter;

Future<void> _boxPeople(
  WidgetTester tester,
  _Harness h, {
  bool includeCid = false,
  PointerDeviceKind kind = PointerDeviceKind.mouse,
  LogicalKeyboardKey? modifier,
}) async {
  final bob = tester.getRect(_node('b'));
  final bounds =
      (includeCid ? bob.expandToInclude(tester.getRect(_node('c'))) : bob)
          .inflate(36);
  expect(bounds.contains(tester.getCenter(_node('a'))), isFalse);
  final camera = _cameraMatrix(tester);
  if (modifier != null) await tester.sendKeyDownEvent(modifier);
  try {
    // Do not use the node-drag helper: it enters Arrange on touch.
    final gesture = await tester.startGesture(bounds.topLeft, kind: kind);
    for (var i = 1; i <= 8; i++) {
      await gesture.moveTo(
        Offset.lerp(bounds.topLeft, bounds.bottomRight, i / 8)!,
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_boxPainter(tester), isNotNull);
    await gesture.up();
    await _frames(tester);
  } finally {
    if (modifier != null) await tester.sendKeyUpEvent(modifier);
  }
  expect(_boxPainter(tester), isNull);
  expect(_cameraMatrix(tester).storage, camera.storage);
  expect(h.cubit.state.hasContextPanel, isFalse);
}

void main() {
  group('Shape Apply', _shapeApply);

  group('Field selection categories', () {
    for (final input in ['taps', 'a touch box', 'a Shift box']) {
      testWidgets(
        'adding two outsiders with $input keeps the tag members first in People',
        (tester) async {
          final dan = ConstellationAnchorTarget.person('d');
          final h = await _mount(
            tester,
            includePosts: false,
            seed: (server) {
              server.people.addAll(const [
                ConstellationPerson(id: 'c', displayName: 'Cid'),
                ConstellationPerson(id: 'd', displayName: 'Dan'),
              ]);
              for (final (target, x, y) in [
                (_ann, -1.3, -0.8),
                (_bob, -1.3, 0.8),
                (_cid, 1.3, -0.8),
                (dan, 1.3, 0.8),
              ]) {
                server.anchors[target] = ConstellationAnchor(
                  target: target,
                  position: ConstellationAnchorPosition(
                    xUnits: x,
                    yUnits: y,
                    coordinateSpaceVersion:
                        kConstellationCoordinateSpaceVersionV1,
                  ),
                  revision: _revision(server.revision),
                  placedAt: DateTime.utc(2026, 10, 22),
                );
              }
            },
          );
          h.selection
            ..setSelecting(true)
            ..addAll([_ann, _bob]);
          await _settle(tester);
          if (input == 'taps') {
            await tester.tap(_node('c'));
            await _frames(tester);
            expect(h.selected, orderedEquals([_ann, _bob, _cid]));
            await tester.tap(_node('d'));
          } else {
            final bounds = tester
                .getRect(_node('c'))
                .expandToInclude(tester.getRect(_node('d')))
                .inflate(36);
            for (final member in ['a', 'b']) {
              expect(bounds.overlaps(tester.getRect(_node(member))), isFalse);
            }
            final shift = input == 'a Shift box';
            if (shift) {
              await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
            }
            try {
              await drawSelectionBox(
                tester,
                bounds,
                kind: shift ? PointerDeviceKind.mouse : PointerDeviceKind.touch,
              );
            } finally {
              if (shift) {
                await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
              }
            }
          }
          await _settle(tester);
          expect(h.selected, orderedEquals([_ann, _bob, _cid, dan]));
          expectSelectionCategories(tester, people: 4);
        },
      );
    }
  });

  group('Panning and selecting with mouse or touch', () {
    for (final arranging in [false, true]) {
      for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
        testWidgets('${arranging ? 'Arrange' : 'Browse'}: a blank ${kind.name} '
            'drag pans every marker without selecting', (tester) async {
          final h = await _mount(tester, includePosts: false);
          if (arranging) h.selection.enterArranging();
          await _settle(tester);
          expect(h.selection.state.selecting, isFalse);
          expect(h.selected, isEmpty);
          final from = _emptyCorner(tester);
          final pan = await tester.startGesture(from, kind: kind);
          // Take up slop first, then measure before up to exclude inertia.
          await pan.moveBy(const Offset(24, 0));
          await tester.pump();
          final before = {
            for (final id in ['ego', 'a', 'b']) id: tester.getCenter(_node(id)),
          };
          const step = Offset(64, 32);
          await pan.moveBy(step);
          await _frames(tester);
          expect(_boxPainter(tester), isNull);
          for (final entry in before.entries) {
            final delta = tester.getCenter(_node(entry.key)) - entry.value;
            expect((delta - step).distance, lessThan(1), reason: entry.key);
          }
          await pan.up();
          await _frames(tester);
          expect(_boxPainter(tester), isNull);
          expect(h.selected, isEmpty);
          expect(h.selection.state.arranging, arranging);
          expect(h.selection.state.selecting, isFalse);
        });
      }
    }

    for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
      testWidgets(
        'a ${kind.name} press opens the map magnet menu without drawing a box',
        (tester) async {
          final selection = constellationSelectionForFieldBodyTests();
          addTearDown(selection.close);
          final body = await mountTagLensBody(
            tester,
            bodyBuilder: () => BlocProvider.value(
              value: selection,
              child: ConstellationBody(
                legendExpanded: false,
                onToggleLegend: () {},
              ),
            ),
          );
          body.field.placeTagMagnet(
            tagId: tagLensEmpty.id,
            position: body.field.graphController.viewportLocalToScene(
              const Offset(250, 250),
            ),
            tagsOfPerson: body.rig.peopleTags.tagsOfPerson,
          );
          selection.setSelecting(true);
          await _settle(tester);
          final magnetMenu = find.descendant(
            of: find.byType(ConstellationTagMagnetLayer),
            matching: find.byIcon(Icons.more_vert),
          );
          expect(magnetMenu.hitTestable(), findsOneWidget);
          final remove = find.text(
            L10n.of(tester.element(magnetMenu))!.buttonRemove,
          );
          expect(remove, findsNothing);
          final press = await tester.startGesture(
            tester.getCenter(magnetMenu),
            kind: kind,
          );
          await _frames(tester);
          final duringPress = _boxPainter(tester);
          await press.up();
          await _settle(tester);
          expect(remove, findsOneWidget);
          expect(duringPress, isNull);
          expect(_boxPainter(tester), isNull);
          expect(selection.state.targets, isEmpty);
          expect(selection.state.selecting, isTrue);
        },
      );
    }

    testWidgets('Shift boxes Bob into an existing Browse selection', (
      tester,
    ) async {
      final h = await _mount(
        tester,
        seed: _seedThreePeople,
        includePosts: false,
      );
      h.selection.toggle(_ann);
      await _settle(tester);
      expect(h.selected, {_ann});
      expect(h.selection.state.selecting, isFalse);
      await _boxPeople(tester, h, modifier: LogicalKeyboardKey.shiftLeft);
      expect(h.selected, {_ann, _bob});
      expect(h.selection.state.selecting, isFalse);
    });

    testWidgets(
      'one finger adds Bob without entering Arrange or replacing Ann',
      (tester) async {
        final h = await _mount(
          tester,
          seed: _seedThreePeople,
          includePosts: false,
        );
        h.selection
          ..setSelecting(true)
          ..toggle(_ann);
        await _settle(tester);
        expect(h.selected, {_ann});
        // Hybrid device: the finger at down, not the presence of a mouse,
        // determines whether this unmodified box adds or replaces.
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(-1, -1));
        addTearDown(mouse.removePointer);
        await _boxPeople(tester, h, kind: PointerDeviceKind.touch);
        expect(h.selected, {_ann, _bob});
        expect(h.selection.state.arranging, isFalse);
      },
    );

    group('box merge by pointer', () {
      for (final platform in [
        TargetPlatform.windows,
        TargetPlatform.linux,
        TargetPlatform.macOS,
      ]) {
        final mac = platform == TargetPlatform.macOS;
        for (final (label, key, expected) in [
          ('no modifier replaces', null, {_bob, _cid}),
          ('Shift adds', LogicalKeyboardKey.shiftLeft, {_ann, _bob, _cid}),
          if (mac) ...[
            ('Command toggles', LogicalKeyboardKey.metaLeft, {_ann, _cid}),
            ('Control replaces', LogicalKeyboardKey.controlLeft, {_bob, _cid}),
          ] else
            ('Control toggles', LogicalKeyboardKey.controlLeft, {_ann, _cid}),
        ]) {
          testWidgets('${platform.name}: $label when boxing Bob and Cid', (
            tester,
          ) async {
            final h = await _mount(
              tester,
              seed: _seedThreePeople,
              includePosts: false,
            );
            enableConstellationBoxSelectionForTests(h.selection);
            h.selection.addAll([_ann, _bob]);
            await _settle(tester);
            expect(h.selected, {_ann, _bob});
            await _boxPeople(tester, h, includeCid: true, modifier: key);
            expect(h.selected, expected);
          }, variant: TargetPlatformVariant.only(platform));
        }
      }
    });

    testWidgets('macOS Control-click on Bob never selects or inspects him', (
      tester,
    ) async {
      final h = await _mount(tester);
      h.selection.setSelecting(true);
      await _frames(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      try {
        await tester.tapAt(
          tester.getCenter(_node('b')),
          kind: PointerDeviceKind.mouse,
        );
      } finally {
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      }
      await _frames(tester);
      expect(h.selected, isEmpty);
      expect(h.cubit.state.hasContextPanel, isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets(
      'a mouse click on the name outside the marker toggles its owner',
      (tester) async {
        final h = await _mount(tester);
        h.selection.setSelecting(true);
        await _frames(tester);
        final label = tester.getCenter(find.text('Ann').first);
        expect(tester.getRect(_node('a')).contains(label), isFalse);
        final click = await tester.startGesture(
          label,
          kind: PointerDeviceKind.mouse,
        );
        await _frames(tester);
        expect(_boxPainter(tester), isNull);
        await click.up();
        await _frames(tester);
        expect(h.selected, {_ann});
        expect(h.cubit.state.hasContextPanel, isFalse);
      },
    );

    for (final action in ['toggle Bob', 'clear on blank', 'inspect Bob']) {
      testWidgets('a sub-slop mouse release routes once: $action', (
        tester,
      ) async {
        final h = await _mount(tester, includePosts: false);
        final inspect = action == 'inspect Bob';
        final blank = action == 'clear on blank';
        if (!inspect) h.selection.setSelecting(true);
        if (blank) h.selection.addAll([_ann, _bob]);
        await _settle(tester);
        final context = tester.element(find.byType(ConstellationBody));
        final panels =
            context.read<GraphPersonContextCubit>() as _StubContextCubit;
        final changes = <Set<ConstellationAnchorTarget>>[];
        final sub = h.selection.stream
            .map((s) => s.targets)
            .listen(changes.add);
        addTearDown(sub.cancel);
        final press = await tester.startGesture(
          blank ? _emptyCorner(tester) : tester.getCenter(_node('b')),
          kind: PointerDeviceKind.mouse,
        );
        await press.moveBy(const Offset(kTouchSlop - 1, 0));
        await _frames(tester);
        expect(changes, isEmpty);
        expect(panels.openedProfiles, isEmpty);
        await press.up();
        await _settle(tester);
        expect(panels.openedProfiles, inspect ? ['b'] : isEmpty);
        expect(h.cubit.state.selectedPersonId, inspect ? 'b' : null);
        expect(h.server.applies, isEmpty);
        if (inspect) {
          expect(changes, isEmpty);
        } else {
          expect(h.cubit.state.hasContextPanel, isFalse);
          final expected = <ConstellationAnchorTarget>{if (!blank) _bob};
          expect(changes, [expected]);
          expect(h.selected, expected);
        }
      });
    }
  });

  group('Field selection dismissal', () {
    final toggle = find.byKey(const Key('constellation.app_bar.select'));
    final bar = find.byKey(const Key('constellation.selection.bar'));
    final count = find.byKey(const Key('constellation.selection.count'));
    final done = find.byKey(const Key('constellation.arranging.done'));
    final toolbar = find.byKey(const Key('constellation.arranging.toolbar'));

    void expectDefaultField(_Harness h) {
      expect(h.selection.state, ConstellationMultiSelection.empty);
      expect(bar, findsNothing);
      expect(toolbar, findsNothing);
      expect(done, findsNothing);
      expect(
        find.byKey(const Key('constellation.app_bar.view_mode')),
        findsOneWidget,
      );
      expect(h.cubit.state.hasContextPanel, isFalse);
    }

    testWidgets('one blank tap ends a two-person mouse box selection', (
      tester,
    ) async {
      final h = await _mount(tester, withScreen: true, includePosts: false);
      await tester.tap(toggle);
      await _frames(tester);
      expect(h.selection.state.selecting, isTrue);
      expect(h.selection.state.arranging, isFalse);
      final blank = _emptyCorner(tester);
      await _drag(tester, blank, _farCorner(tester));
      expect(h.selected, {_ann, _bob});
      expect(bar, findsOneWidget);
      expect(tester.widget<Text>(count).data, '2 selected');

      await tester.tapAt(blank, kind: PointerDeviceKind.mouse);
      await _settle(tester);
      expectDefaultField(h);
    });

    testWidgets(
      'toggling the last person off releases Select without inspecting them',
      (tester) async {
        final h = await _mount(tester, withScreen: true);
        Tristate toggled() => tester
            .getSemantics(toggle)
            .getSemanticsData()
            .flagsCollection
            .isToggled;
        await tester.tap(toggle);
        await _frames(tester);
        await tester.tap(_node('a'));
        await _frames(tester);
        expect(h.selected, {_ann});
        expect(h.selection.state.arranging, isFalse);
        expect(bar, findsOneWidget);
        expect(toggled(), Tristate.isTrue);

        await tester.tap(_node('a'));
        await _settle(tester);
        expectDefaultField(h);
        expect(toggled(), Tristate.isFalse);
      },
    );

    FieldArrangingBrowserBackSync bindScreenBack(
      WidgetTester tester,
      _Harness h,
    ) {
      final history = FieldArrangingBrowserBackSync(
        pushState: () {},
        back: () => fail('a user Back must not trigger a second traversal'),
        replaceState: () {},
      );
      // Use the mounted screen's PopScope for the VM pop, not a direct
      // call to the cubit. Chrome covers the actual JS listener.
      final navigator = Navigator.of(
        tester.element(find.byType(ConstellationBody)),
      );
      bindFieldHistory(h.selection, history, onPop: navigator.maybePop);
      return history;
    }

    for (final arranging in [false, true]) {
      testWidgets(
        'Back cancels Choose ${arranging ? 'before leaving Arrange on the next Back' : 'without entering Arrange'}',
        (tester) async {
          final h = await _mount(tester, withScreen: true);
          final selection = h.selection;
          final history = bindScreenBack(tester, h);
          if (arranging) {
            selection
              ..enterArranging()
              ..setSelecting(true)
              ..addAll([_ann, _bob]);
            await _settle(tester);
            expect(toolbar, findsOneWidget);
          }
          final before = selection.state;
          expect(history.sentinelPushed, arranging);
          final caller = {_ann};
          var completed = false;
          final result = beginFieldChoose(selection, caller).whenComplete(() {
            completed = true;
          });
          await _frames(tester);
          await tester.tap(_node('b'));
          await _frames(tester);
          expect(pendingFieldPicks(selection), {_ann, _bob});
          expect(selection.state.arranging, arranging);
          expect(selection.state.targets, before.targets);
          expect(history.sentinelPushed, isTrue);
          expect(history.onPopState(), isTrue);
          await _settle(tester);
          expect(pendingFieldPicks(selection), isNull);
          expect(completed, isTrue);
          expect(await result, isNull);
          expect(caller, {_ann});
          expect(selection.state, before);
          expect(history.sentinelPushed, arranging);
          if (arranging) {
            expect(toolbar, findsOneWidget);
            expect(tester.widget<Text>(count).data, '2 selected');
            expect(history.onPopState(), isTrue);
            await _settle(tester);
          }
          expect(history.sentinelPushed, isFalse);
          expectDefaultField(h);
        },
      );
    }

    for (final action in ['done', 'close']) {
      testWidgets(
        'Arrange $action clears both targets and the select tool at 375×667 RU',
        (tester) async {
          final h = await _mount(tester, withScreen: true, phoneRu: true);
          h.selection
            ..enterArranging()
            ..setSelecting(true)
            ..addAll([_ann, _bob]);
          await _settle(tester);
          expect(
            tester.widget<Text>(count).data,
            lookupL10n(const Locale('ru')).constellationSelectionCount(2),
          );
          expect(toolbar, findsOneWidget);
          expect(done, findsOneWidget);
          await tester.tap(find.byKey(Key('constellation.arranging.$action')));
          await _settle(tester);
          expectDefaultField(h);
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final exit in ['Escape', 'Back']) {
      testWidgets(
        '$exit restores the Arrange count before the next $exit restores the default app bar',
        (tester) async {
          final h = await _mount(tester, withScreen: true);
          final history = exit == 'Back' ? bindScreenBack(tester, h) : null;
          Future<void> dismiss() async {
            if (history == null) {
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            } else {
              expect(history.sentinelPushed, isTrue);
              expect(history.onPopState(), isTrue);
            }
            await _settle(tester);
          }

          h.selection
            ..enterArranging()
            ..setSelecting(true)
            ..addAll([_ann, _bob]);
          await _settle(tester);
          final before = h.selection.state;
          final items = constellationSectorItems(h.cubit, before);
          h.selection.beginSector(
            constellationSectorInitialDraft(
              cubit: h.cubit,
              items: items,
              minSpacing: constellationSectorSpacing(
                tester.element(find.byType(ConstellationBody)),
                h.cubit,
                items.targets.values,
              ),
            ),
          );
          await _settle(tester);
          final editor = find.byKey(
            const Key('constellation.selection.sector_editor'),
          );
          expect(editor, findsOneWidget);
          expect(h.selection.state.sector, isNotNull);
          expect(count, findsNothing);

          await dismiss();
          expect(editor, findsNothing);
          expect(h.selection.state, before);
          expect(toolbar, findsOneWidget);
          expect(done, findsOneWidget);
          expect(tester.widget<Text>(count).data, '2 selected');

          await dismiss();
          expectDefaultField(h);
        },
      );
    }
  });

  testWidgets('with the select tool on, a mouse drag on empty map draws a '
      'box that selects what it covers, and the map does not pan', (
    tester,
  ) async {
    final h = await _mount(tester);
    enableConstellationSelectToolForTests(h.selection);
    await _frames(tester);
    final cameraBefore = _cameraMatrix(tester);
    final annSceneBefore = _sceneCentre(h.cubit, 'a');
    final from = _emptyCorner(tester);
    final to = _farCorner(tester);

    final gesture = await tester.startGesture(
      from,
      kind: PointerDeviceKind.mouse,
    );
    await _frames(tester);
    for (var i = 1; i <= 8; i++) {
      await gesture.moveTo(Offset.lerp(from, to, i / 8)!);
      await tester.pump(const Duration(milliseconds: 16));
    }
    // The rectangle is drawn while dragging.
    final box = find.byKey(const Key('constellation.selection.box_rect'));
    expect(tester.widget<CustomPaint>(box).painter, isNotNull);
    await gesture.up();
    await _frames(tester);

    expect(h.selected, containsAll([_ann, _bob]));
    expect(
      h.selected,
      isNot(contains(ConstellationAnchorTarget.person('ego'))),
    );
    expect(
      _cameraMatrix(tester).storage,
      cameraBefore.storage,
      reason: 'no pan',
    );
    expect(_sceneCentre(h.cubit, 'a'), annSceneBefore);
    expect(tester.widget<CustomPaint>(box).painter, isNull);
    expect(find.text('${h.selected.length} selected'), findsOneWidget);
    expect(
      find.byKey(const Key('constellation.selection.rings')),
      findsOneWidget,
    );
  });

  testWidgets(
    'selecting two people after open fit-all does not refit the camera (#1225)',
    (tester) async {
      final h = await _mount(tester);
      await _settle(tester);
      final cameraAfterFit = _cameraMatrix(tester);
      final scaleAfterFit = h.cubit.graphController.cameraScale;
      final annSceneBefore = _sceneCentre(h.cubit, 'a');

      enableConstellationSelectToolForTests(h.selection);
      await _frames(tester);
      final from = _emptyCorner(tester);
      final to = _farCorner(tester);
      await _drag(tester, from, to, selection: h.selection);
      await _settle(tester);

      expect(h.selected, containsAll([_ann, _bob]));
      expect(
        _cameraMatrix(tester).storage,
        cameraAfterFit.storage,
        reason: 'selection bar chrome must not refit',
      );
      expect(h.cubit.graphController.cameraScale, closeTo(scaleAfterFit, 1e-9));
      expect(_sceneCentre(h.cubit, 'a'), annSceneBefore);
    },
  );

  testWidgets('a plain drag on empty map still pans with the tool off', (
    tester,
  ) async {
    final h = await _mount(tester);
    final annBefore = tester.getCenter(_node('a'));
    final from = _emptyCorner(tester);

    await _drag(tester, from, from + const Offset(150, 90));
    await _settle(tester);

    expect(h.selected, isEmpty);
    expect(tester.getCenter(_node('a')), isNot(annBefore));
  });

  testWidgets('Shift-drag draws a box any time; Ctrl-drag toggles', (
    tester,
  ) async {
    final h = await _mount(tester);
    final from = _emptyCorner(tester);
    final to = _farCorner(tester);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await _drag(tester, from, to);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(h.selected, containsAll([_ann, _bob]));
    expect(h.selection.state.selecting, isFalse);

    // Ctrl-drag over Ann alone flips her out. The box must start on empty
    // map, so Shift (which lets it start with the tool off) is held too.
    final ann = tester.getCenter(_node('a'));
    final annBox = tester.getRect(_node('a')).inflate(4);
    final start = Offset(annBox.left - 40, ann.dy);
    enableConstellationSelectToolForTests(h.selection);
    await _frames(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await _drag(tester, start, Offset(annBox.right, annBox.bottom));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

    expect(h.selected, isNot(contains(_ann)));
    expect(h.selected, contains(_bob));
  });

  testWidgets('touch: one finger draws a box, two fingers move the map', (
    tester,
  ) async {
    final h = await _mount(tester);
    enableConstellationSelectToolForTests(h.selection);
    await _frames(tester);
    final from = _emptyCorner(tester);
    final annBefore = tester.getCenter(_node('a'));

    final first = await tester.startGesture(from);
    final second = await tester.startGesture(from + const Offset(0, 60));
    await _frames(tester);
    for (var i = 1; i <= 8; i++) {
      await first.moveTo(from + Offset(20.0 * i, 10.0 * i));
      await second.moveTo(from + Offset(20.0 * i, 60 + 10.0 * i));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await first.up();
    await second.up();
    await _settle(tester);

    expect(h.selected, isEmpty, reason: 'two fingers never draw a box');
    final moved = tester.getCenter(_node('a')) - annBefore;
    // The touch slop is not part of the pan.
    expect(moved.dx, greaterThan(120));
    expect(moved.dy, greaterThan(50));

    await _drag(
      tester,
      _emptyCorner(tester),
      _farCorner(tester),
      kind: PointerDeviceKind.touch,
      selection: h.selection,
      unlockTouchNodeDrags: false,
    );
    expect(h.selected, containsAll([_ann, _bob]));
  });

  testWidgets('with the tool on a tap toggles a node and opens nothing', (
    tester,
  ) async {
    final h = await _mount(tester);
    enableConstellationSelectToolForTests(h.selection);
    await _frames(tester);

    await tester.tap(_node('a'));
    await _frames(tester);
    expect(h.selected, {_ann});
    expect(h.cubit.state.selectedPersonId, isNull);
    expect(find.text('1 selected'), findsOneWidget);

    await tester.tap(_node('a'));
    await _frames(tester);
    expect(h.selected, isEmpty);
    expect(
      find.text(
        'Draw a box or tap people, Requests and Posts. '
        'Move the map with two fingers.',
      ),
      findsNothing,
    );
    expect(h.selection.state, ConstellationMultiSelection.empty);
    expect(h.cubit.state.hasContextPanel, isFalse);
  });

  testWidgets('with the tool off a plain tap opens the person; Shift-, '
      'Ctrl- and Cmd-click toggle instead', (tester) async {
    final h = await _mount(tester);

    await tester.tap(_node('a'));
    await _frames(tester);
    expect(h.cubit.state.selectedPersonId, 'a');
    expect(h.selected, isEmpty);
    h.cubit.selectPerson(null);
    await _frames(tester);

    for (final key in [
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.metaLeft,
    ]) {
      await tester.sendKeyDownEvent(key);
      await tester.tap(_node('b'));
      await tester.sendKeyUpEvent(key);
      await _frames(tester);
      expect(h.selected, {_bob}, reason: '$key adds');
      await tester.sendKeyDownEvent(key);
      await tester.tap(_node('b'));
      await tester.sendKeyUpEvent(key);
      await _frames(tester);
      expect(h.selected, isEmpty, reason: '$key removes');
    }
    expect(h.cubit.state.selectedPersonId, isNull);
  });

  testWidgets('«Done» keeps the selection, «Clear selection» empties it and '
      'Escape steps back', (tester) async {
    final h = await _mount(tester);
    enableConstellationSelectToolForTests(h.selection);
    await _frames(tester);
    await tester.tap(_node('a'));
    await _frames(tester);

    await tester.tap(find.byKey(const Key('constellation.selection.done')));
    await _frames(tester);
    expect(h.selection.state.selecting, isFalse);
    expect(h.selected, {_ann});
    expect(find.byKey(const Key('constellation.selection.bar')), findsOne);

    await tester.tap(find.byKey(const Key('constellation.selection.clear')));
    await _frames(tester);
    expect(h.selection.state.isActive, isFalse);
    expect(find.byKey(const Key('constellation.selection.bar')), findsNothing);

    h.selection
      ..toggle(_ann)
      ..toggle(_bob);
    await _frames(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _frames(tester);
    expect(h.selection.state.isActive, isFalse);
  });

  group('empty selection hint by pointer (#681)', () {
    final l10n = lookupL10n(const Locale('en'));

    String hint(WidgetTester tester) => tester
        .widget<Text>(find.byKey(const Key('constellation.selection.count')))
        .data!;

    Future<void> connectMouse(WidgetTester tester) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      // Off the surface, so it hovers nothing (no tooltip timers).
      await mouse.addPointer(location: const Offset(-1, -1));
      addTearDown(mouse.removePointer);
    }

    testWidgets('with a mouse it says how to select with a mouse', (
      tester,
    ) async {
      await connectMouse(tester);
      final h = await _mount(tester);
      enableConstellationSelectToolForTests(h.selection);
      await _frames(tester);

      expect(hint(tester), l10n.constellationSelectionHintMouse);
      expect(hint(tester), isNot(contains('two fingers')));
    });

    testWidgets('on touch it keeps the two-finger hint', (tester) async {
      final h = await _mount(tester);
      enableConstellationSelectToolForTests(h.selection);
      await _frames(tester);

      expect(tester.binding.mouseTracker.mouseIsConnected, isFalse);
      expect(hint(tester), l10n.constellationSelectionHint);
    });

    testWidgets('follows a mouse plugged in or out while the bar is shown', (
      tester,
    ) async {
      final h = await _mount(tester);
      enableConstellationSelectToolForTests(h.selection);
      await _frames(tester);
      expect(hint(tester), l10n.constellationSelectionHint);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      // Off the surface, so it hovers nothing (no tooltip timers).
      await mouse.addPointer(location: const Offset(-1, -1));
      await _frames(tester);
      expect(hint(tester), l10n.constellationSelectionHintMouse);

      await mouse.removePointer();
      await _frames(tester);
      expect(hint(tester), l10n.constellationSelectionHint);
    });
  });

  testWidgets('dragging a node with the tool on still moves it', (
    tester,
  ) async {
    final h = await _mount(tester);
    enableConstellationSelectToolForTests(h.selection);
    await _frames(tester);
    final ann = tester.getCenter(_node('a'));

    await _drag(tester, ann, ann + const Offset(60, 40));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await _settle(tester);

    expect(h.selected, isEmpty, reason: 'a node drag is not a box');
    expect(h.server.applies, hasLength(1));
    expect(h.server.applies.single.first.target, _ann);
  });

  group('box merge by pointer', () {
    /// A box around Bob alone, starting on empty map up-left of him.
    Future<void> boxBob(
      WidgetTester tester,
      PointerDeviceKind kind,
      ConstellationSelectionCubit selection,
    ) async {
      final bob = tester.getRect(_node('b'));
      await _drag(
        tester,
        bob.topLeft - const Offset(30, 30),
        bob.bottomRight + const Offset(4, 4),
        kind: kind,
        selection: selection,
      );
    }

    testWidgets('a touch box adds to what is selected', (tester) async {
      final h = await _mount(tester);
      enableConstellationSelectToolForTests(h.selection);
      h.selection.toggle(_ann);
      await _frames(tester);

      await boxBob(tester, PointerDeviceKind.touch, h.selection);

      expect(h.selected, containsAll([_ann, _bob]));
    });

    testWidgets('a plain mouse box replaces it', (tester) async {
      final h = await _mount(tester);
      enableConstellationSelectToolForTests(h.selection);
      h.selection.toggle(_ann);
      await _frames(tester);

      await boxBob(tester, PointerDeviceKind.mouse, h.selection);

      expect(h.selected, contains(_bob));
      expect(h.selected, isNot(contains(_ann)));
    });
  });

  testWidgets('a second finger joining a box turns it into a pan; the box '
      'is not applied, now or when a finger lifts', (tester) async {
    final h = await _mount(tester);
    enableConstellationSelectToolForTests(h.selection);
    await _frames(tester);
    final from = _emptyCorner(tester);
    final to = _farCorner(tester);

    final first = await tester.startGesture(from);
    for (var i = 1; i <= 8; i++) {
      await first.moveTo(Offset.lerp(from, to, i / 8)!);
      await tester.pump(const Duration(milliseconds: 16));
    }
    final second = await tester.startGesture(to + const Offset(0, -40));
    await tester.pump();
    final box = find.byKey(const Key('constellation.selection.box_rect'));
    expect(tester.widget<CustomPaint>(box).painter, isNull);
    expect(h.selected, isEmpty);
    await second.moveTo(to + const Offset(30, -10));
    await first.moveTo(to + const Offset(30, 30));
    await tester.pump(const Duration(milliseconds: 16));
    await second.up();
    await tester.pump();
    // The finger left behind keeps moving: still no box.
    await first.moveTo(to + const Offset(-80, -60));
    await tester.pump(const Duration(milliseconds: 16));
    await first.up();
    await _frames(tester);

    expect(h.selected, isEmpty);
  });

  testWidgets('lifting one finger of a two-finger pan keeps moving the map '
      'with the other, without a jump', (tester) async {
    final h = await _mount(tester);
    enableConstellationSelectToolForTests(h.selection);
    await _frames(tester);
    final from = _emptyCorner(tester);

    final first = await tester.startGesture(from);
    final second = await tester.startGesture(from + const Offset(0, 80));
    await tester.pump();
    for (var i = 1; i <= 6; i++) {
      await first.moveTo(from + Offset(10.0 * i, 0));
      await second.moveTo(from + Offset(10.0 * i, 80));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await second.up();
    await tester.pump();
    final annBefore = tester.getCenter(_node('a'));
    for (var i = 1; i <= 5; i++) {
      await first.moveTo(from + Offset(60 + 20.0 * i, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await first.up();
    await _frames(tester);

    expect(h.selected, isEmpty);
    final moved = tester.getCenter(_node('a')) - annBefore;
    expect(moved.dx, closeTo(100, 1));
    expect(moved.dy, closeTo(0, 1));
  });

  testWidgets('a pinch that starts on a node stays with the map', (
    tester,
  ) async {
    final h = await _mount(tester);
    enableConstellationSelectToolForTests(h.selection);
    await _frames(tester);
    final ann = tester.getCenter(_node('a'));
    final empty = _emptyCorner(tester);

    final first = await tester.startGesture(ann);
    final second = await tester.startGesture(empty);
    await tester.pump();
    for (var i = 1; i <= 6; i++) {
      await second.moveTo(empty + Offset(-10.0 * i, -10.0 * i));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final box = find.byKey(const Key('constellation.selection.box_rect'));
    expect(tester.widget<CustomPaint>(box).painter, isNull);
    await second.up();
    await first.up();
    await _frames(tester);

    expect(h.selected, isEmpty);
  });

  testWidgets('with the tool on a tap on a name label toggles its person', (
    tester,
  ) async {
    final h = await _mount(tester);
    enableConstellationSelectToolForTests(h.selection);
    await _frames(tester);
    final label = find.text('Ann');
    expect(label, findsWidgets);
    final node = tester.getRect(_node('a'));
    final at = tester.getCenter(label.first);
    expect(node.contains(at), isFalse, reason: 'the label is off the node');

    await tester.tapAt(at);
    await _frames(tester);

    expect(h.selected, {_ann});
  });

  testWidgets('a change of account clears the selection', (tester) async {
    final h = await _mount(tester);
    enableConstellationSelectToolForTests(h.selection);
    h.selection.toggle(_ann);
    await _frames(tester);

    await tester.runAsync(h.cubit.onAccountChanged);
    await _frames(tester);

    expect(h.selection.state.isActive, isFalse);
  });

  group('«Arrange in a sector»', () {
    final postA = ConstellationAnchorTarget.beacon('post-a');
    final postB = ConstellationAnchorTarget.beacon('post-b');

    /// Where the sector's centre is drawn, in global coordinates.
    Offset sectorCentre(WidgetTester tester, _Harness h) =>
        tester.getTopLeft(find.byType(GraphView<NodeDetails, EdgeDetails>)) +
        h.cubit.graphController.sceneToViewportLocal(
          h.selection.state.sector!.centre.offset,
        );

    /// Activates a control in the top arranging chrome (embedded selection UI).
    Future<void> tapChromeButton(WidgetTester tester, Key key) async {
      final finder = find.byKey(key);
      expect(finder, findsOneWidget);
      await tester.ensureVisible(finder);
      final element = finder.evaluate().single;
      final widget = element.widget;
      final onPressed = switch (widget) {
        FilledButton(:final onPressed) => onPressed,
        TextButton(:final onPressed) => onPressed,
        IconButton(:final onPressed) => onPressed,
        _ => null,
      };
      if (onPressed != null) {
        expect(onPressed, isNotNull);
        onPressed();
        await tester.pumpAndSettle();
        return;
      }
      final center = tester.getCenter(finder);
      await tester.tapAt(center);
      await tester.pumpAndSettle();
    }

    /// Bottom of the top arranging toolbar in global coords.
    double arrangingChromeBottom(WidgetTester tester) {
      final toolbar = find.byKey(const Key('constellation.arranging.toolbar'));
      if (toolbar.evaluate().isEmpty) {
        return 0;
      }
      return tester.getBottomLeft(toolbar).dy;
    }

    /// Selects [targets], opens the sector editor and points it up, clear of
    /// the arranging chrome at the top.
    Future<void> open(
      WidgetTester tester,
      _Harness h,
      Iterable<ConstellationAnchorTarget> targets,
    ) async {
      enterConstellationArrangingForTests(h.selection);
      h.selection.addAll(targets);
      await _frames(tester);
      final items = constellationSectorItems(h.cubit, h.selection.state);
      h.selection.beginSector(
        constellationSectorInitialDraft(
          cubit: h.cubit,
          items: items,
          minSpacing: constellationSectorSpacing(
            tester.element(find.byType(ConstellationBody)),
            h.cubit,
            items.targets.values,
          ),
        ),
      );
      await _frames(tester);
      expect(h.selection.state.sector, isNotNull);
      expect(
        find.byKey(const Key('constellation.selection.sector_editor')),
        findsOneWidget,
      );
      h.selection.aimSector(direction: -math.pi / 2);
      await _frames(tester);
    }

    /// What the editor previews now, by anchor target.
    Map<ConstellationAnchorTarget, Offset> preview(
      WidgetTester tester,
      _Harness h,
    ) {
      final context = tester.element(
        find.byKey(const Key('constellation.selection.sector_editor')),
      );
      final items = constellationSectorItems(h.cubit, h.selection.state);
      final layout = constellationSectorPreview(
        selection: h.selection.state,
        items: items,
        minSpacing: constellationSectorSpacing(
          context,
          h.cubit,
          items.targets.values,
        ),
      )!;
      return {
        for (final MapEntry(key: graphId, value: point)
            in layout.targets.entries)
          items.targets[graphId]!: Offset(point.x, point.y),
      };
    }

    Future<void> apply(WidgetTester tester) async {
      await tapChromeButton(
        tester,
        const Key('constellation.selection.sector_apply'),
      );
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await _settle(tester);
    }

    /// [from] turned by [radians] around [centre].
    Offset turned(Offset from, Offset centre, double radians) {
      final offset = from - centre;
      return centre +
          Offset(
            offset.dx * math.cos(radians) - offset.dy * math.sin(radians),
            offset.dx * math.sin(radians) + offset.dy * math.cos(radians),
          );
    }

    testWidgets('is offered for two or more nodes, people or not', (
      tester,
    ) async {
      final h = await _mount(tester);
      h.selection.toggle(_ann);
      await _frames(tester);
      final button = find.byKey(const Key('constellation.selection.arrange'));
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      expect(
        find.descendant(
          of: button,
          matching: find.byIcon(Icons.pie_chart_outline),
        ),
        findsOneWidget,
        reason: 'the button shows a sector icon',
      );

      h.selection.toggle(postA);
      await _frames(tester);
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    });

    testWidgets('the button keeps its icon at phone width', (tester) async {
      final h = await _mount(tester);
      await tester.binding.setSurfaceSize(const Size(320, 640));
      h.selection.addAll([_ann, _bob]);
      await _frames(tester);
      final button = find.byKey(const Key('constellation.selection.arrange'));
      expect(tester.takeException(), isNull, reason: 'no overflow');
      final icon = find.descendant(
        of: button,
        matching: find.byIcon(Icons.pie_chart_outline),
      );
      expect(icon, findsOneWidget);
      expect(tester.getRect(icon).right, lessThanOrEqualTo(320));
      expect(tester.getSize(button).height, greaterThanOrEqualTo(40));
    });

    testWidgets('starts around the viewer, with a preview', (tester) async {
      final h = await _mount(tester);
      await open(tester, h, [_ann, _bob]);

      final ego = tester.getCenter(_node('ego'));
      expect(
        sectorCentre(tester, h),
        offsetMoreOrLessEquals(ego, epsilon: 1),
      );
      expect(find.byKey(const Key('constellation.sector.shape')), findsOne);
      expect(preview(tester, h).keys, unorderedEquals([_ann, _bob]));
      expect(h.server.applies, isEmpty, reason: 'nothing written yet');
      // The band starts as compact as holds them without overlaps.
      final sector = h.selection.state.sector!;
      final context = tester.element(
        find.byKey(const Key('constellation.selection.sector_editor')),
      );
      final items = constellationSectorItems(h.cubit, h.selection.state);
      expect(
        sector.outerRadius,
        closeTo(
          constellationSectorCompactOuterRadius(
            innerRadius: sector.radius,
            span: sector.span,
            count: 2,
            minSpacing: constellationSectorSpacing(
              context,
              h.cubit,
              items.targets.values,
            ),
          ),
          1e-9,
        ),
      );
    });

    testWidgets('dragging the sector by its centre moves it anywhere', (
      tester,
    ) async {
      final h = await _mount(tester);
      await open(tester, h, [_ann, _bob]);
      final before = h.selection.state.sector!;
      final scale = h.cubit.graphController.cameraScale;

      final from = sectorCentre(tester, h);
      await _drag(tester, from, from + const Offset(120, 40));

      final after = h.selection.state.sector!;
      expect(after.centre.x - before.centre.x, closeTo(120 / scale, 2));
      expect(after.centre.y - before.centre.y, closeTo(40 / scale, 2));
      expect(after.radius, before.radius);
      expect(after.span, before.span);
      for (final point in preview(tester, h).values) {
        expect(
          (point - after.centre.offset).distance,
          greaterThanOrEqualTo(after.radius - 1e-6),
        );
      }
    });

    testWidgets('dragging inside the sector moves it as well', (tester) async {
      final h = await _mount(tester);
      await open(tester, h, [_ann, _bob]);
      final before = h.selection.state.sector!;
      final centre = sectorCentre(tester, h);
      // On the first ring, a quarter of the way from the middle line to the
      // end edge.
      final inside = turned(
        centre +
            Offset(math.cos(before.direction), math.sin(before.direction)) *
                before.radius *
                h.cubit.graphController.cameraScale,
        centre,
        before.span / 4,
      );

      await _drag(tester, inside, inside + const Offset(-50, 30));

      final after = h.selection.state.sector!;
      expect(after.centre, isNot(before.centre));
      expect(after.direction, closeTo(before.direction, 1e-9));
    });

    testWidgets('Size up spreads the nodes over the larger band', (
      tester,
    ) async {
      final h = await _mount(tester);
      await open(tester, h, [_ann, _bob]);
      final before = h.selection.state.sector!;

      await tapChromeButton(
        tester,
        const Key('constellation.selection.size_up'),
      );

      final after = h.selection.state.sector!;
      expect(after.outerRadius, greaterThan(before.outerRadius));
      expect(after.centre, before.centre);
      for (final point in preview(tester, h).values) {
        final distance = (point - after.centre.offset).distance;
        expect(distance, greaterThanOrEqualTo(after.radius - 1e-6));
        expect(distance, lessThanOrEqualTo(after.outerRadius + 1e-6));
      }
    });

    testWidgets('a widened sector goes all the way round and stops there', (
      tester,
    ) async {
      final h = await _mount(tester);
      await open(tester, h, [_ann, _bob]);
      final width = find.byKey(const Key('constellation.selection.width'));
      await tester.ensureVisible(width);
      await tester.pumpAndSettle();

      // Well past the whole circle, then on from where the thumb stopped.
      await tester.drag(width, const Offset(400, 0));
      await tester.pumpAndSettle();
      expect(h.selection.state.sector!.isFullCircle, isTrue);
      await tester.dragFrom(
        tester.getRect(width).centerRight - const Offset(4, 0),
        const Offset(400, 0),
      );
      await tester.pumpAndSettle();

      final sector = h.selection.state.sector!;
      expect(sector.isFullCircle, isTrue);
      expect(sector.span, kConstellationSectorMaxSpan);
    });

    testWidgets('writes the people as one batch, where the preview showed, '
        'based on the revision the user sees; they stay after a reload', (
      tester,
    ) async {
      final h = await _mount(tester);
      await open(tester, h, [_ann, _bob]);
      final from = sectorCentre(tester, h);
      await _drag(tester, from, from + const Offset(60, 80));
      final expected = preview(tester, h);

      await apply(tester);

      expect(h.server.savedHistory, ['rebuild']);
      expect(h.server.historyAndWrites, ['history', 'apply']);
      expect(h.server.applies, hasLength(1), reason: 'one batch');
      final ops = h.server.applies.single;
      expect(ops.map((op) => op.target), unorderedEquals([_ann, _bob]));
      for (final op in ops) {
        expect(op.kind, ConstellationAnchorOpKind.upsert);
        expect(op.baseRevision, _revision(7));
        final want = constellationPointToV1Anchor(
          expected[op.target]!.lPoint,
        );
        expect(op.position!.xUnits, closeTo(want.xUnits, 1e-9));
        expect(op.position!.yUnits, closeTo(want.yUnits, 1e-9));
      }
      expect(h.selection.state.sector, isNull);
      expect(h.selected, {_ann, _bob}, reason: 'the selection stays');

      await tester.runAsync(
        () => h.store.requestRefresh(ConstellationRefreshReason.load),
      );
      await _settle(tester);
      final projection = h.store.current.field!.resolvedAnchorProjection;
      expect(
        projection.anchors.map((anchor) => anchor.target),
        unorderedEquals([_ann, _bob]),
      );
      expect(h.cubit.isAnchored(_ann), isTrue);
      expect(h.cubit.isAnchored(_bob), isTrue);
    });

    testWidgets('Posts arrange alone, and mixed with people', (tester) async {
      final h = await _mount(tester);
      await open(tester, h, [postA, postB]);
      expect(preview(tester, h).keys, unorderedEquals([postA, postB]));

      await apply(tester);

      expect(
        h.server.applies.single.map((op) => op.target),
        unorderedEquals([postA, postB]),
      );

      h.selection.clear();
      await open(tester, h, [_ann, postA, postB]);
      expect(preview(tester, h).keys, unorderedEquals([_ann, postA, postB]));
      await apply(tester);
      expect(
        h.server.applies.last.map((op) => op.target),
        unorderedEquals([_ann, postA, postB]),
      );
    });

    group('a pinned Request of an arranged person', () {
      final request = ConstellationAnchorTarget.beacon('req-a');

      void seed(_Server server) {
        server.requests.add(
          const ConstellationRequest(
            id: 'req-a',
            authorId: 'a',
            title: 'Help',
            status: 0,
          ),
        );
        server.anchors[request] = ConstellationAnchor(
          target: request,
          position: const ConstellationAnchorPosition(
            xUnits: 1.5,
            yUnits: 0.5,
            coordinateSpaceVersion: kConstellationCoordinateSpaceVersionV1,
          ),
          revision: _revision(7),
          placedAt: DateTime.utc(2026, 10, 22),
        );
      }

      Offset drawnAt(_Harness h, ConstellationAnchorTarget target) {
        final point = h.cubit.graphController.renderSnapshot.resolvePosition(
          constellationGraphNodeIdForTarget(target),
        )!;
        return Offset(point.x, point.y);
      }

      Offset personAt(_Harness h, String id) {
        final point = h.cubit.graphController.renderSnapshot.resolvePosition(
          constellationGraphNodeIdForTarget(
            ConstellationAnchorTarget.person(id),
          ),
        )!;
        return Offset(point.x, point.y);
      }

      testWidgets(
        'Field selection categories: a pinned drag companion counts only after a direct tap',
        (tester) async {
          final h = await _mount(tester, seed: seed, includePosts: false);
          h.selection.setSelecting(true);
          await _settle(tester);
          await tester.tap(_node('a'));
          await _frames(tester);
          expect(h.selected, {_ann});
          final before = drawnAt(h, request);
          final ann = tester.getCenter(_node('a'));
          await _drag(tester, ann, ann + const Offset(60, 40));
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await _settle(tester);
          expect(drawnAt(h, request), isNot(before));
          expect(
            h.server.applies.single.map((op) => op.target),
            unorderedEquals([_ann, request]),
          );
          expect(h.selected, {_ann});
          expectSelectionCategories(tester, people: 1);
          await tester.tap(_node('req-a'));
          await _settle(tester);
          expect(h.selected, orderedEquals([_ann, request]));
          expectSelectionCategories(tester, people: 1, requests: 1);
        },
      );

      testWidgets('follows its author by the same move when it is not '
          'arranged itself', (tester) async {
        final h = await _mount(tester, seed: seed);
        expect(_node('req-a'), findsOneWidget);
        await open(tester, h, [_ann, _bob]);
        final expected = preview(tester, h);
        final delta = expected[_ann]! - personAt(h, 'a');
        final requestStart = drawnAt(h, request);

        await apply(tester);

        final ops = h.server.applies.single;
        expect(
          ops.map((op) => op.target),
          unorderedEquals([_ann, _bob, request]),
        );
        final op = ops.firstWhere((op) => op.target == request);
        final want = constellationPointToV1Anchor(
          (requestStart + delta).lPoint,
        );
        expect(op.position!.xUnits, closeTo(want.xUnits, 1e-6));
        expect(op.position!.yUnits, closeTo(want.yUnits, 1e-6));
      });

      testWidgets('goes to its own place when it is arranged with its '
          'author', (tester) async {
        final h = await _mount(tester, seed: seed);
        await open(tester, h, [_ann, request]);
        final expected = preview(tester, h);
        expect(expected.keys, unorderedEquals([_ann, request]));

        await apply(tester);

        final op = h.server.applies.single.firstWhere(
          (op) => op.target == request,
        );
        final want = constellationPointToV1Anchor(expected[request]!.lPoint);
        expect(op.position!.xUnits, closeTo(want.xUnits, 1e-9));
        expect(op.position!.yUnits, closeTo(want.yUnits, 1e-9));
      });
    });

    testWidgets('a selected node that is not on the map is left out, and '
        'the bar says so', (tester) async {
      final h = await _mount(tester);
      await open(tester, h, [
        _ann,
        _bob,
        ConstellationAnchorTarget.person('x'),
      ]);

      expect(preview(tester, h).keys, unorderedEquals([_ann, _bob]));
      expect(
        find.textContaining("1 selected item can't be placed"),
        findsOneWidget,
      );
      await apply(tester);
      expect(
        h.server.applies.single.map((op) => op.target),
        unorderedEquals([_ann, _bob]),
      );
    });

    testWidgets('places off the field can still be applied: the bar warns, '
        'and those nodes are written at the edge of the field', (
      tester,
    ) async {
      final h = await _mount(tester);
      await open(tester, h, [_ann, _bob]);
      final sector = h.selection.state.sector!;
      const envelopeLeft =
          kConstellationCanvasCentre +
          kConstellationCoordinateMinUnits * kConstellationRingUnitPixels;
      // Against the left edge of the stored-position envelope, pointing out.
      h.selection.editSector(
        sector.copyWith(
          centre: (x: envelopeLeft + 20, y: kConstellationCanvasCentre),
          direction: math.pi,
        ),
      );
      await _frames(tester);
      final expected = preview(tester, h);
      expect(
        expected.values.every((point) => point.dx < envelopeLeft),
        isTrue,
        reason: 'the test needs every place off the field',
      );

      final warning = find.byKey(
        const Key('constellation.selection.sector_off_field'),
      );
      expect(warning, findsOneWidget);
      expect(
        find.text(
          'Some places fall outside the field: those items will be placed '
          'at the edge of the field.',
        ),
        findsOneWidget,
      );
      final applyButton = find.byKey(
        const Key('constellation.selection.sector_apply'),
      );
      await tester.ensureVisible(applyButton);
      expect(tester.widget<FilledButton>(applyButton).onPressed, isNotNull);

      await apply(tester);

      expect(h.server.savedHistory, ['rebuild']);
      expect(h.server.historyAndWrites, ['history', 'apply']);
      expect(h.server.applies, hasLength(1), reason: 'one batch');
      expect(h.server.outOfRange, isEmpty, reason: 'nothing refused');
      final ops = h.server.applies.single;
      expect(ops.map((op) => op.target), unorderedEquals([_ann, _bob]));
      for (final op in ops) {
        final position = op.position!;
        expect(position.xUnits, greaterThan(kConstellationCoordinateMinUnits));
        expect(
          position.xUnits,
          closeTo(kConstellationCoordinateMinUnits, 2 / _unitPixels),
          reason: '${op.target} rests at the left edge',
        );
        // Only the axis that was off the field is moved.
        final want = constellationPointToV1Anchor(expected[op.target]!.lPoint);
        expect(position.yUnits, closeTo(want.yUnits, 1e-9));
      }
      expect(h.server.anchors.keys, unorderedEquals([_ann, _bob]));
      expect(h.selection.state.sector, isNull, reason: 'the editor closes');
    });

    testWidgets('is rejected when a reset happened after the revision it '
        'is based on', (tester) async {
      final h = await _mount(tester);
      // Another device reset the positions; this one has not heard yet.
      h.server.resetWatermark = 9;

      await open(tester, h, [_ann, _bob]);
      await apply(tester);

      expect(h.server.applies, hasLength(1));
      expect(h.server.anchors, isEmpty);
      final projection = h.store.current.field!.resolvedAnchorProjection;
      expect(projection.anchors, isEmpty);
    });

    testWidgets('«Сбросить позиции» undoes it', (tester) async {
      final h = await _mount(tester);
      await open(tester, h, [_ann, _bob]);
      await apply(tester);
      expect(h.server.anchors, hasLength(2));

      await tester.runAsync(h.cubit.resetAllPositions);
      await _settle(tester);

      expect(h.server.anchors, isEmpty);
      expect(h.cubit.isAnchored(_ann), isFalse);
      expect(h.cubit.isAnchored(_bob), isFalse);
    });

    for (final how in ['Cancel', 'Escape']) {
      testWidgets('$how after editing leaves everyone where they are', (
        tester,
      ) async {
        final h = await _mount(tester);
        await open(tester, h, [_ann, _bob]);
        final annBefore = tester.getCenter(_node('a'));
        final from = sectorCentre(tester, h);
        await _drag(tester, from, from + const Offset(80, 30));
        await tapChromeButton(
          tester,
          const Key('constellation.selection.size_up'),
        );

        if (how == 'Cancel') {
          await tapChromeButton(
            tester,
            const Key('constellation.selection.sector_cancel'),
          );
        } else {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        }
        await _settle(tester);

        expect(h.selection.state.sector, isNull);
        expect(h.selected, {_ann, _bob}, reason: 'the selection stays');
        expect(h.server.applies, isEmpty);
        expect(
          find.byKey(const Key('constellation.selection.sector_editor')),
          findsNothing,
        );
        expect(tester.getCenter(_node('a')), annBefore);
      });
    }

    testWidgets('two fingers still move the map while editing', (
      tester,
    ) async {
      final h = await _mount(tester);
      await open(tester, h, [_ann, _bob]);
      final before = h.selection.state.sector!;
      final annBefore = tester.getCenter(_node('a'));
      final from = _farCorner(tester);

      final first = await tester.startGesture(from);
      final second = await tester.startGesture(from + const Offset(0, 60));
      await _frames(tester);
      for (var i = 1; i <= 8; i++) {
        await first.moveTo(from + Offset(-15.0 * i, -5.0 * i));
        await second.moveTo(from + Offset(-15.0 * i, 60 - 5.0 * i));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await first.up();
      await second.up();
      await _settle(tester);

      expect(h.selection.state.sector, before, reason: 'the sector stays');
      expect(tester.getCenter(_node('a')), isNot(annBefore));
    });

    // The shape preview is adjusted with Size, rotation, arc span and a
    // centre drag (or bar nudges); there are no on-map grips. Nothing is
    // written until Apply.
    group('shape preview adjustments', () {
      const sizeUp = Key('constellation.selection.size_up');
      const sizeDown = Key('constellation.selection.size_down');
      const rotateLeft = Key('constellation.selection.rotate_left');
      const rotateRight = Key('constellation.selection.rotate_right');
      const width = Key('constellation.selection.width');
      // Moving the centre without a pointer: one bar control per direction,
      // with the scene-axis direction it moves the centre in.
      const moves = <(Key, double, double)>[
        (Key('constellation.selection.move_left'), -1.0, 0.0),
        (Key('constellation.selection.move_right'), 1.0, 0.0),
        (Key('constellation.selection.move_up'), 0.0, -1.0),
        (Key('constellation.selection.move_down'), 0.0, 1.0),
      ];

      ConstellationSectorDraft draft(_Harness h) => h.selection.state.sector!;

      /// Signed smallest turn from [from] to [to].
      double turn(double from, double to) {
        var delta = (to - from) % (2 * math.pi);
        if (delta > math.pi) delta -= 2 * math.pi;
        return delta;
      }

      Offset mapOrigin(WidgetTester tester) => tester.getTopLeft(
        find.byType(GraphView<NodeDetails, EdgeDetails>),
      );

      /// A global point inside the sector band, a quarter span off its
      /// middle line, halfway between the inner and outer ring.
      Offset insideShape(WidgetTester tester, _Harness h) {
        final d = draft(h);
        final ring = (d.radius + d.outerRadius) / 2;
        final angle = d.direction + d.span / 4;
        final scene =
            d.centre.offset + Offset(math.cos(angle), math.sin(angle)) * ring;
        final point =
            mapOrigin(tester) +
            h.cubit.graphController.sceneToViewportLocal(scene);
        expect(
          point.dy,
          greaterThan(arrangingChromeBottom(tester)),
          reason: 'the test needs a point of the shape clear of the bar',
        );
        return point;
      }

      /// Centres of every circle the preview paints (its destination
      /// ghosts among them), in the preview's own coordinates.
      List<Offset> paintedCircles(WidgetTester tester) {
        final shape = tester.renderObject<RenderCustomPaint>(
          find.byKey(const Key('constellation.sector.shape')),
        );
        final canvas = TestRecordingCanvas();
        shape.paint(TestRecordingPaintingContext(canvas), Offset.zero);
        return [
          for (final call in canvas.invocations)
            if (call.invocation.memberName == #drawCircle)
              call.invocation.positionalArguments.first as Offset,
        ];
      }

      /// Every line the preview paints, as (from, to) in its own
      /// coordinates: each ghost is joined to the node it stands for.
      List<(Offset, Offset)> paintedLines(WidgetTester tester) {
        final shape = tester.renderObject<RenderCustomPaint>(
          find.byKey(const Key('constellation.sector.shape')),
        );
        final canvas = TestRecordingCanvas();
        shape.paint(TestRecordingPaintingContext(canvas), Offset.zero);
        return [
          for (final call in canvas.invocations)
            if (call.invocation.memberName == #drawLine)
              (
                call.invocation.positionalArguments[0] as Offset,
                call.invocation.positionalArguments[1] as Offset,
              ),
        ];
      }

      /// Each target's ghost stands at its destination from [destinations]
      /// and is joined to that same target: its line starts where the target
      /// was when the preview opened or where it is drawn now.
      void expectGhostsFor(
        WidgetTester tester,
        _Harness h,
        Map<ConstellationAnchorTarget, Offset> destinations,
        Map<ConstellationAnchorTarget, List<Offset>> nodeAt,
      ) {
        final lines = paintedLines(tester);
        Offset local(Offset scene) =>
            h.cubit.graphController.sceneToViewportLocal(scene);
        for (final MapEntry(key: target, value: scene)
            in destinations.entries) {
          final to = local(scene);
          final from = [for (final at in nodeAt[target]!) local(at)];
          expect(
            lines.any(
              (line) =>
                  (line.$2 - to).distance < 1 &&
                  from.any((f) => (line.$1 - f).distance < 1),
            ),
            isTrue,
            reason:
                '$target keeps its ghost at $to, joined to $from; '
                'painted $lines',
          );
        }
      }

      void expectGhostsAt(
        WidgetTester tester,
        _Harness h,
        Map<ConstellationAnchorTarget, Offset> sceneTargets,
      ) {
        final circles = paintedCircles(tester);
        for (final MapEntry(key: target, value: scene)
            in sceneTargets.entries) {
          final local = h.cubit.graphController.sceneToViewportLocal(scene);
          expect(
            circles.any((c) => (c - local).distance < 1),
            isTrue,
            reason: 'the preview shows $target at $local; painted $circles',
          );
        }
      }

      /// A real tap, as a finger would make it.
      Future<void> tapControl(WidgetTester tester, Key key) async {
        final finder = find.byKey(key);
        expect(finder, findsOneWidget, reason: '$key is on the bar');
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      /// Presses Tab until keyboard focus is inside [key]'s control.
      Future<void> tabTo(WidgetTester tester, Key key) async {
        final finder = find.byKey(key);
        expect(finder, findsOneWidget, reason: '$key is on the bar');
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        bool focused() {
          final context = FocusManager.instance.primaryFocus?.context;
          if (context == null) return false;
          final control = finder.evaluate().single;
          if (context == control) return true;
          var inside = false;
          context.visitAncestorElements((element) {
            if (element == control) {
              inside = true;
              return false;
            }
            return true;
          });
          return inside;
        }

        for (var i = 0; i < 80 && !focused(); i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }
        expect(focused(), isTrue, reason: '$key is reachable with Tab');
      }

      void expectSameExcept(
        ConstellationSectorDraft before,
        ConstellationSectorDraft after, {
        bool centre = false,
        bool radii = false,
        bool direction = false,
        bool span = false,
      }) {
        if (!centre) expect(after.centre, before.centre, reason: 'centre');
        if (!radii) {
          expect(after.radius, before.radius, reason: 'inner radius');
          expect(after.outerRadius, before.outerRadius, reason: 'outer');
        }
        if (!direction) {
          expect(after.direction, before.direction, reason: 'heading');
        }
        if (!span) expect(after.span, before.span, reason: 'span');
      }

      /// The centre moved by at least a scene pixel along (dx, dy) and not
      /// at all across it.
      void expectMovedAlong(
        ConstellationSectorDraft before,
        ConstellationSectorDraft after,
        double dx,
        double dy,
        String reason,
      ) {
        final moved = after.centre.offset - before.centre.offset;
        expect(moved.dx * dx + moved.dy * dy, greaterThan(1), reason: reason);
        expect(moved.dx * dy - moved.dy * dx, closeTo(0, 1e-9), reason: reason);
      }

      /// Opens the preview, with the sector band clear of zero radius.
      Future<ConstellationSectorDraft> openPreview(
        WidgetTester tester,
        _Harness h,
      ) async {
        await open(tester, h, [_ann, _bob]);
        final d = draft(h);
        expect(d.radius, greaterThan(0), reason: 'a band to scale');
        return d;
      }

      testWidgets('the preview places everyone exactly where the sector '
          'arrangement puts them, with the default footprint spacing', (
        tester,
      ) async {
        final h = await _mount(tester);
        await openPreview(tester, h);
        final d = draft(h);
        final items = constellationSectorItems(h.cubit, h.selection.state);
        final layout = arrangeConstellationSector(
          centre: d.centre,
          members: items.members,
          direction: d.direction,
          span: d.span,
          innerRadius: d.radius,
          outerRadius: d.outerRadius,
          minSpacing: constellationSectorSpacing(
            tester.element(find.byType(ConstellationBody)),
            h.cubit,
            items.targets.values,
          ),
        );
        expect(layout.targets, hasLength(2));
        expectGhostsAt(tester, h, {
          for (final MapEntry(key: graphId, value: point)
              in layout.targets.entries)
            items.targets[graphId]!: point.offset,
        });
        expect(h.server.applies, isEmpty);
      });

      testWidgets('«Arrange in a sector» opens at the same centre, radii, '
          'heading and span as before the shape preview', (tester) async {
        final h = await _mount(tester);
        enterConstellationArrangingForTests(h.selection);
        h.selection.addAll([_ann, _bob]);
        await _frames(tester);
        await tapChromeButton(
          tester,
          const Key('constellation.selection.arrange'),
        );
        final d = draft(h);
        // Recorded from the sector editor with grips, for Ann and Bob with
        // no stored anchors in this harness.
        expect(d.centre.x, closeTo(8192, 1e-9), reason: 'centre x');
        expect(d.centre.y, closeTo(8192, 1e-9), reason: 'centre y');
        expect(d.radius, closeTo(170, 1e-9), reason: 'inner radius');
        expect(d.outerRadius, closeTo(302, 1e-9), reason: 'outer radius');
        expect(d.direction, closeTo(-math.pi / 2, 1e-9), reason: 'heading');
        expect(d.span, closeTo(math.pi / 2, 1e-9), reason: 'span');
        expect(h.server.applies, isEmpty);
      });

      testWidgets('the preview has no on-map grips for radius, edges or '
          'heading, and offers Size, rotation, span and centre moves on the '
          'bar', (tester) async {
        final h = await _mount(tester);
        await openPreview(tester, h);

        for (final grip in const [
          Key('constellation.sector.radius'),
          Key('constellation.sector.outerRadius'),
          Key('constellation.sector.startEdge'),
          Key('constellation.sector.endEdge'),
          Key('constellation.sector.direction'),
        ]) {
          expect(find.byKey(grip), findsNothing, reason: 'no $grip grip');
        }
        for (final key in [
          sizeUp,
          sizeDown,
          rotateLeft,
          rotateRight,
          width,
          for (final (key, _, _) in moves) key,
        ]) {
          expect(find.byKey(key), findsOneWidget, reason: '$key');
        }
        // The shape itself is the centre-drag surface.
        expect(find.byKey(const Key('constellation.sector.shape')), findsOne);
      });

      testWidgets('Size scales both radii by the same factor and keeps the '
          'centre, heading and span', (tester) async {
        final h = await _mount(tester);
        final start = await openPreview(tester, h);

        await tapControl(tester, sizeUp);
        final bigger = draft(h);
        final up = bigger.radius / start.radius;
        expect(up, greaterThan(1), reason: 'Size up grows the sector');
        expect(bigger.outerRadius / start.outerRadius, closeTo(up, 1e-9));
        expectSameExcept(start, bigger, radii: true);

        await tapControl(tester, sizeDown);
        await tapControl(tester, sizeDown);
        final smaller = draft(h);
        final down = smaller.radius / bigger.radius;
        expect(down, lessThan(1), reason: 'Size down shrinks the sector');
        expect(smaller.outerRadius / bigger.outerRadius, closeTo(down, 1e-9));
        expectSameExcept(bigger, smaller, radii: true);
        expect(h.server.applies, isEmpty);
      });

      testWidgets('rotating keeps the span and changing the span keeps the '
          'heading', (tester) async {
        final h = await _mount(tester);
        final start = await openPreview(tester, h);

        await tapControl(tester, rotateRight);
        final right = draft(h);
        expect(
          turn(start.direction, right.direction),
          closeTo(math.pi / 12, 1e-9),
        );
        expectSameExcept(start, right, direction: true);

        await tapControl(tester, rotateLeft);
        await tapControl(tester, rotateLeft);
        final left = draft(h);
        expect(
          turn(right.direction, left.direction),
          closeTo(-math.pi / 6, 1e-9),
        );
        expectSameExcept(right, left, direction: true);

        await tester.drag(find.byKey(width), const Offset(-60, 0));
        await tester.pumpAndSettle();
        final narrower = draft(h);
        expect(narrower.span, isNot(left.span), reason: 'the slider moved');
        expectSameExcept(left, narrower, span: true);
        expect(h.server.applies, isEmpty);
      });

      for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
        testWidgets('${kind.name}: dragging inside the shape moves only its '
            'centre, by the dragged distance', (tester) async {
          final h = await _mount(tester);
          final before = await openPreview(tester, h);
          final scale = h.cubit.graphController.cameraScale;
          final from = insideShape(tester, h);
          const by = Offset(-50, 30);

          final gesture = await tester.startGesture(from, kind: kind);
          await _frames(tester);
          for (var i = 1; i <= 8; i++) {
            await gesture.moveTo(from + by * (i / 8));
            await tester.pump(const Duration(milliseconds: 16));
          }
          await gesture.up();
          await _frames(tester);

          final after = draft(h);
          expect(after.centre.x - before.centre.x, closeTo(by.dx / scale, 2));
          expect(after.centre.y - before.centre.y, closeTo(by.dy / scale, 2));
          expectSameExcept(before, after, centre: true);
          expect(h.server.applies, isEmpty);
        });
      }

      testWidgets('the bar moves the centre in each direction without a '
          'pointer drag, and nothing else', (tester) async {
        final h = await _mount(tester);
        await openPreview(tester, h);
        for (final (key, dx, dy) in moves) {
          final before = draft(h);
          await tapControl(tester, key);
          final after = draft(h);
          expectMovedAlong(before, after, dx, dy, '$key');
          expectSameExcept(before, after, centre: true);
        }
        expect(h.server.applies, isEmpty);
      });

      testWidgets('adjusting Size, rotation, span and centre writes nothing '
          'and leaves every node where it was', (tester) async {
        final h = await _mount(tester);
        final start = await openPreview(tester, h);
        final nodes = {
          for (final id in ['a', 'b', 'ego']) id: tester.getCenter(_node(id)),
        };

        await tapControl(tester, sizeUp);
        await tapControl(tester, rotateRight);
        await tester.drag(find.byKey(width), const Offset(40, 0));
        await tester.pumpAndSettle();
        await tapControl(tester, moves[1].$1);
        await _drag(
          tester,
          insideShape(tester, h),
          insideShape(tester, h) + const Offset(30, 20),
        );
        await _settle(tester);

        expect(draft(h), isNot(start), reason: 'the preview changed');
        expect(h.server.applies, isEmpty, reason: 'nothing written');
        expect(h.server.historyAndWrites, isEmpty, reason: 'no history');
        expect(h.server.anchors, isEmpty);
        for (final MapEntry(key: id, value: centre) in nodes.entries) {
          expect(tester.getCenter(_node(id)), centre, reason: '$id stays');
        }
      });

      testWidgets('a second finger during a centre drag hands the gesture '
          'to the camera and freezes the draft', (tester) async {
        final h = await _mount(tester);
        await openPreview(tester, h);
        final camera = _cameraMatrix(tester);
        final from = insideShape(tester, h);

        final first = await tester.startGesture(from);
        await _frames(tester);
        for (var i = 1; i <= 4; i++) {
          await first.moveTo(from + Offset(10.0 * i, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        final secondAt = from + const Offset(40, 80);
        final second = await tester.startGesture(secondAt);
        await _frames(tester);
        final atSecondFinger = draft(h);

        for (var i = 1; i <= 8; i++) {
          await first.moveTo(from + Offset(40 - 12.0 * i, 6.0 * i));
          await second.moveTo(secondAt + Offset(-12.0 * i, 6.0 * i));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await first.up();
        await second.up();
        await _settle(tester);

        expect(draft(h), atSecondFinger, reason: 'the draft stays');
        expect(
          _cameraMatrix(tester).storage,
          isNot(camera.storage),
          reason: 'the map moved',
        );
        expect(h.server.applies, isEmpty);
      });

      testWidgets('one Escape closes only the preview: the targets and '
          'Arranging stay and nothing is written', (tester) async {
        final h = await _mount(tester);
        await openPreview(tester, h);
        await tapControl(tester, sizeUp);
        await tapControl(tester, rotateRight);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _settle(tester);

        expect(h.selection.state.sector, isNull);
        expect(h.selected, {_ann, _bob});
        expect(h.selection.state.arranging, isTrue);
        expect(h.server.applies, isEmpty);
      });

      /// A notice saying the arrangement was cancelled: one text that names
      /// the arrangement and its cancelling, in [ru] or English.
      Finder cancelNotice({required bool ru}) {
        final arrangement = ru
            ? RegExp('расстан|расстав|располож|сектор', caseSensitive: false)
            : RegExp('arrang|sector', caseSensitive: false);
        final cancelled = ru
            ? RegExp('отмен|прерв', caseSensitive: false)
            : RegExp('cancel', caseSensitive: false);
        return find.byWidgetPredicate((widget) {
          final text = switch (widget) {
            Text(:final data?) => data,
            Text(:final textSpan?) => textSpan.toPlainText(),
            RichText(:final text) => text.toPlainText(),
            _ => null,
          };
          return text != null &&
              arrangement.hasMatch(text) &&
              cancelled.hasMatch(text);
        });
      }

      // Each way a target stops being one: deselected, gone from the Field
      // after a fresh read, or hidden from the Field on this device.
      final removals = <String, Future<void> Function(WidgetTester, _Harness)>{
        'deselecting a target': (tester, h) async {
          h.selection.toggle(_bob);
          await _settle(tester);
        },
        'a target leaving the Field': (tester, h) async {
          h.server.people.removeWhere((person) => person.id == 'b');
          await tester.runAsync(
            () => h.store.requestRefresh(ConstellationRefreshReason.load),
          );
          await _settle(tester);
          expect(_node('b'), findsNothing, reason: 'Bob left the Field');
        },
        'hiding a target from the Field': (tester, h) async {
          expect(
            h.cubit.beginHideFromField(
              targetKind: ConstellationFieldTargetKind.person,
              beaconId: 'b',
            ),
            isNotNull,
          );
          await _settle(tester);
          expect(_node('b'), findsNothing, reason: 'Bob is hidden');
        },
      };

      for (final ru in [false, true]) {
        final language = ru ? 'Russian phone' : 'English';
        for (final MapEntry(key: removal, value: remove) in removals.entries) {
          testWidgets('$language: $removal closes the preview with a notice '
              'that the arrangement was cancelled, and writes nothing', (
            tester,
          ) async {
            final h = await _mount(tester, phoneRu: ru);
            await openPreview(tester, h);
            expect(cancelNotice(ru: ru), findsNothing);

            await remove(tester, h);

            expect(h.selection.state.sector, isNull);
            expect(cancelNotice(ru: ru), findsOneWidget);
            if (ru) {
              expect(cancelNotice(ru: false), findsNothing, reason: 'no EN');
            }
            expect(tester.takeException(), isNull, reason: 'no overflow');
            expect(h.server.applies, isEmpty);
          });
        }
      }

      testWidgets('a remote move during the preview shows on the map but '
          'leaves the preview destinations as they were at the start', (
        tester,
      ) async {
        final h = await _mount(tester);
        await openPreview(tester, h);
        final d = draft(h);
        final context = tester.element(find.byType(ConstellationBody));
        final items = constellationSectorItems(h.cubit, h.selection.state);
        final spacing = constellationSectorSpacing(
          context,
          h.cubit,
          items.targets.values,
        );
        final atStart = preview(tester, h);
        final annStart = _sceneCentre(h.cubit, 'a');
        final bobStart = _sceneCentre(h.cubit, 'b');
        final bobId = items.targets.entries
            .firstWhere((entry) => entry.value == _bob)
            .key;

        // A place for Bob that changes where a fresh arrangement would put
        // him: beside Ann on her other side.
        final ann = _sceneCentre(h.cubit, 'a');
        final reach = (ann - d.centre.offset).distance;
        final annAngle = math.atan2(
          ann.dy - d.centre.y,
          ann.dx - d.centre.x,
        );
        Offset? remote;
        for (final side in [0.6, -0.6, 1.2, -1.2]) {
          final angle = annAngle + side;
          final candidate =
              d.centre.offset +
              Offset(math.cos(angle), math.sin(angle)) * reach;
          final fresh = arrangeConstellationSector(
            centre: d.centre,
            members: [
              for (final member in items.members)
                if (member.id == bobId)
                  (id: member.id, position: candidate.lPoint)
                else
                  member,
            ],
            direction: d.direction,
            span: d.span,
            innerRadius: d.radius,
            outerRadius: d.outerRadius,
            minSpacing: spacing,
          );
          if ((fresh.targets[bobId]!.offset - atStart[_bob]!).distance > 1) {
            remote = candidate;
            break;
          }
        }
        expect(remote, isNotNull, reason: 'the test needs a telling move');
        final remoteAt = remote!;

        h.server.revision++;
        h.server.anchors[_bob] = ConstellationAnchor(
          target: _bob,
          position: constellationPointToV1Anchor(remoteAt.lPoint),
          revision: _revision(h.server.revision),
          placedAt: DateTime.utc(2026, 10, 23),
        );
        await tester.runAsync(
          () => h.store.requestRefresh(ConstellationRefreshReason.load),
        );
        await _settle(tester);

        final bobNow = _sceneCentre(h.cubit, 'b');
        expect(
          (bobNow - remoteAt).distance,
          lessThan(2),
          reason: 'the remote move of Bob is shown, not lost',
        );
        expect(h.selection.state.sector, d, reason: 'the draft stays');
        expectGhostsAt(tester, h, atStart);
        expectGhostsFor(tester, h, atStart, {
          _ann: [annStart],
          _bob: [bobStart, bobNow],
        });
        expect(h.server.applies, isEmpty);
      });

      testWidgets('keyboard alone reaches and changes every adjustment', (
        tester,
      ) async {
        final h = await _mount(tester);
        await openPreview(tester, h);

        var before = draft(h);
        await tabTo(tester, sizeUp);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await _frames(tester);
        expect(draft(h).radius, greaterThan(before.radius), reason: 'Size up');

        before = draft(h);
        await tabTo(tester, sizeDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await _frames(tester);
        expect(draft(h).radius, lessThan(before.radius), reason: 'Size down');

        before = draft(h);
        await tabTo(tester, rotateRight);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await _frames(tester);
        expect(
          turn(before.direction, draft(h).direction),
          closeTo(math.pi / 12, 1e-9),
        );

        before = draft(h);
        await tabTo(tester, rotateLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await _frames(tester);
        expect(
          turn(before.direction, draft(h).direction),
          closeTo(-math.pi / 12, 1e-9),
        );

        before = draft(h);
        await tabTo(tester, width);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await _frames(tester);
        expect(draft(h).span, lessThan(before.span), reason: 'span');
        expect(draft(h).direction, before.direction);

        for (final (key, dx, dy) in moves) {
          before = draft(h);
          await tabTo(tester, key);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await _frames(tester);
          expectMovedAlong(before, draft(h), dx, dy, '$key by keyboard');
          expectSameExcept(before, draft(h), centre: true);
        }
        expect(h.selection.state.sector, isNotNull, reason: 'still open');
        expect(h.server.applies, isEmpty);
      });

      // Another device moves Bob while this Apply is on its way, so the
      // server refuses this device's write for Bob and accepts Ann's. The
      // assertions are on what the user sees after a fresh read.
      for (final reason in ['conflict', 'reset']) {
        testWidgets('Apply keeps accepted moves when the server answers '
            '$reason for one target while a remote move lands', (
          tester,
        ) async {
          ConstellationAnchor placed(
            ConstellationAnchorTarget target,
            double x,
            double y,
            int revision,
          ) => ConstellationAnchor(
            target: target,
            position: ConstellationAnchorPosition(
              xUnits: x,
              yUnits: y,
              coordinateSpaceVersion: kConstellationCoordinateSpaceVersionV1,
            ),
            revision: _revision(revision),
            placedAt: DateTime.utc(2026, 10, 22),
          );

          final h = await _mount(
            tester,
            seed: (server) {
              server.anchors[_ann] = placed(_ann, -2, 0, server.revision);
              server.anchors[_bob] = placed(_bob, 2, 0, server.revision);
            },
          );
          await openPreview(tester, h);
          final annDestination = preview(tester, h)[_ann]!;
          expect(h.cubit.canUndoArrangement, isFalse, reason: 'fresh start');

          final remote = placed(_bob, 1.5, 1.5, 0);
          h.server
            ..refuseTarget = _bob
            ..refuseReason = reason
            ..beforeRefusing = () {
              h.server.revision++;
              h.server.anchors[_bob] = placed(
                _bob,
                1.5,
                1.5,
                h.server.revision,
              );
            };
          await apply(tester);
          await tester.runAsync(
            () => h.store.requestRefresh(ConstellationRefreshReason.load),
          );
          await _settle(tester);

          expect(h.server.applies, hasLength(1), reason: 'no rollback');
          expect(
            (_sceneCentre(h.cubit, 'a') - annDestination).distance,
            lessThan(1),
            reason: 'Ann stays at the previewed destination',
          );
          final bobRemote = constellationV1AnchorToPoint(remote.position);
          expect(
            (_sceneCentre(h.cubit, 'b') - bobRemote.offset).distance,
            lessThan(1),
            reason: 'the remote move of Bob is shown',
          );
          expect(
            h.cubit.canUndoArrangement,
            isTrue,
            reason: 'Undo is available for the accepted move',
          );
        });
      }

      // Row, Grid and Circle formations beside the sector: the same frozen
      // preview and bar controls, deterministic targets, overflow and
      // collision warnings, and Cancel that writes nothing.
      group('Row, Grid and Circle formations', () {
        const formationKeys = <String, Key>{
          'sector': Key('constellation.selection.formation.sector'),
          'row': Key('constellation.selection.formation.row'),
          'grid': Key('constellation.selection.formation.grid'),
          'circle': Key('constellation.selection.formation.circle'),
        };
        const labels = <String, (String, String)>{
          'sector': ('Sector', 'Сектор'),
          'row': ('Row', 'Ряд'),
          'grid': ('Grid', 'Сетка'),
          'circle': ('Circle', 'Круг'),
        };
        const formations = ['row', 'grid', 'circle'];
        const offFieldKey = Key('constellation.selection.sector_off_field');
        const cancelKey = Key('constellation.selection.sector_cancel');
        const arrangeKey = Key('constellation.selection.arrange');
        // One press of the rotate buttons, shared with the sector.
        const rotateStep = ConstellationSelectionBar.rotateStep;

        /// Adds people until the Field holds [total] of them.
        void seedPeople(_Server server, int total) {
          for (var i = server.people.length; i < total; i++) {
            server.people.add(
              ConstellationPerson(id: 'p$i', displayName: 'Person $i'),
            );
          }
        }

        List<ConstellationAnchorTarget> everyone(_Harness h) => [
          for (final person in h.server.people)
            ConstellationAnchorTarget.person(person.id),
        ];

        Future<void> pick(WidgetTester tester, String formation) =>
            tapControl(tester, formationKeys[formation]!);

        /// The warning [key] is itself announced: its nearest Semantics
        /// wrapper is a live region (not merely some region further up).
        void expectOwnLiveRegion(WidgetTester tester, Key key) {
          final wrappers = find.ancestor(
            of: find.byKey(key),
            matching: find.byType(Semantics),
          );
          expect(wrappers, findsWidgets, reason: '$key has a Semantics');
          expect(
            tester.widget<Semantics>(wrappers.first).properties.liveRegion,
            isTrue,
            reason: '$key is wrapped in its own live region',
          );
        }

        /// The new copy the collision warning must show, from the ARB files
        /// (read at run time so a missing entry fails as an assertion).
        String collisionCopy({required bool ru}) {
          final arb =
              jsonDecode(
                    File('l10n/app_${ru ? 'ru' : 'en'}.arb').readAsStringSync(),
                  )
                  as Map<String, dynamic>;
          final copy = arb['constellationArrangeCollision'];
          expect(
            copy,
            isA<String>().having((c) => c.trim(), 'text', isNotEmpty),
            reason:
                'app_${ru ? 'ru' : 'en'}.arb has the collision warning copy '
                'constellationArrangeCollision',
          );
          expect(
            copy,
            isNot(arb['constellationArrangeOffField']),
            reason: 'the collision copy is not the off-field copy',
          );
          return copy as String;
        }

        Offset rotated(Offset point, Offset centre, double radians) =>
            turned(point, centre, radians);

        void expectSameTargets(
          Map<ConstellationAnchorTarget, Offset> actual,
          Map<ConstellationAnchorTarget, Offset> expected,
          String reason,
        ) {
          expect(actual.keys.toSet(), expected.keys.toSet(), reason: reason);
          for (final MapEntry(key: target, value: point) in expected.entries) {
            expect(
              actual[target]!.dx,
              closeTo(point.dx, 1e-6),
              reason: '$reason: ${target.id} x',
            );
            expect(
              actual[target]!.dy,
              closeTo(point.dy, 1e-6),
              reason: '$reason: ${target.id} y',
            );
          }
        }

        const collisionKey = Key(
          'constellation.selection.formation_collision',
        );

        /// String keys of every widget on screen whose key names a
        /// constellation selection or sector control.
        Set<String> editorKeys(WidgetTester tester) => {
          for (final element
              in find
                  .byWidgetPredicate(
                    (widget) =>
                        widget.key is ValueKey<String> &&
                        ((widget.key! as ValueKey<String>).value.startsWith(
                              'constellation.selection.',
                            ) ||
                            (widget.key! as ValueKey<String>).value.startsWith(
                              'constellation.sector.',
                            )),
                  )
                  .evaluate())
            (element.widget.key! as ValueKey<String>).value,
        };

        /// The closest two targets of [targets].
        double nearestPair(Iterable<Offset> targets) {
          final points = targets.toList();
          var nearest = double.infinity;
          for (var i = 0; i < points.length; i++) {
            for (var j = i + 1; j < points.length; j++) {
              nearest = math.min(nearest, (points[i] - points[j]).distance);
            }
          }
          return nearest;
        }

        for (final ru in [false, true]) {
          final language = ru ? 'Russian phone' : 'English';
          testWidgets('$language: the editor offers Sector, Row, Grid and '
              'Circle, opens on Sector, keeps the shared bar controls for '
              'each and shows no audience radius', (tester) async {
            final semantics = tester.ensureSemantics();
            final h = await _mount(tester, phoneRu: ru);
            await openPreview(tester, h);
            final sectorTargets = preview(tester, h);
            final sectorDraft = draft(h);
            final sectorControls = editorKeys(tester);
            expect(sectorControls, isNotEmpty);

            for (final MapEntry(key: name, value: key)
                in formationKeys.entries) {
              final chip = find.byKey(key);
              expect(chip, findsOneWidget, reason: '$name is offered');
              final (en, rus) = labels[name]!;
              expect(
                find.descendant(of: chip, matching: find.text(ru ? rus : en)),
                findsOneWidget,
                reason: '$name is labelled in ${ru ? 'Russian' : 'English'}',
              );
              expect(
                tester.getSemantics(chip),
                isSemantics(isSelected: name == 'sector'),
                reason: 'the editor opens on Sector',
              );
            }

            for (final name in [...formations, 'sector']) {
              await pick(tester, name);
              expect(
                tester.getSemantics(find.byKey(formationKeys[name]!)),
                isSemantics(isSelected: true),
                reason: '$name is now chosen',
              );
              expect(
                find.byKey(const Key('constellation.sector.shape')),
                findsOne,
                reason: '$name shows the same frozen preview',
              );
              for (final key in [
                sizeUp,
                sizeDown,
                rotateLeft,
                rotateRight,
                for (final (key, _, _) in moves) key,
                cancelKey,
                const Key('constellation.selection.sector_apply'),
              ]) {
                expect(find.byKey(key), findsOneWidget, reason: '$name: $key');
              }
              final audience = RegExp(
                'audience|аудитор|radius|радиус',
                caseSensitive: false,
              );
              expect(
                find.byWidgetPredicate(
                  (widget) =>
                      (widget is Text &&
                          audience.hasMatch(
                            widget.data ?? widget.textSpan?.toPlainText() ?? '',
                          )) ||
                      (widget is Tooltip &&
                          audience.hasMatch(widget.message ?? '')) ||
                      (widget is Semantics &&
                          audience.hasMatch(widget.properties.label ?? '')),
                ),
                findsNothing,
                reason: '$name shows no audience radius text or label',
              );
              final controls = editorKeys(tester);
              expect(
                controls.where(
                  (k) => k.contains('audience') || k.contains('radius'),
                ),
                isEmpty,
                reason: '$name has no audience or radius control',
              );
              expect(
                controls.difference(sectorControls),
                isEmpty,
                reason:
                    '$name adds no control, ring or label the Sector '
                    'editor lacks',
              );
              expect(
                find.descendant(
                  of: find.byKey(const Key('constellation.sector.shape')),
                  matching: find.byType(CustomPaint),
                ),
                findsNothing,
                reason:
                    '$name paints in the one shared preview, no extra '
                    'ring layer',
              );
              final targets = preview(tester, h);
              expect(targets.keys, unorderedEquals([_ann, _bob]));
              expectGhostsAt(tester, h, targets);
            }
            expect(tester.takeException(), isNull, reason: 'no overflow');
            expect(
              draft(h).centre,
              sectorDraft.centre,
              reason: 'switching formation keeps the centre',
            );
            expectSameTargets(
              preview(tester, h),
              sectorTargets,
              'Sector keeps its targets after a round trip',
            );
            expect(h.server.applies, isEmpty);
            semantics.dispose();
          });
        }

        for (final formation in formations) {
          for (final count in [2, 256]) {
            testWidgets('$formation with $count selected: one rotate-right '
                'and one move-right step turn the opened targets about the '
                'old centre and shift them by the move, the same every time', (
              tester,
            ) async {
              final h = await _mount(
                tester,
                includePosts: false,
                seed: (server) => seedPeople(server, count),
              );
              final targets = count == 2 ? [_ann, _bob] : everyone(h);
              expect(targets, hasLength(count));

              Future<Map<ConstellationAnchorTarget, Offset>> run() async {
                await open(tester, h, targets);
                await pick(tester, formation);
                final opened = preview(tester, h);
                final centre = draft(h).centre.offset;
                expect(opened, hasLength(count), reason: 'all are arranged');
                expect(
                  nearestPair(opened.values),
                  closeTo(draft(h).inputs.minSpacing, 1e-6),
                  reason: 'neighbours are one footprint apart when opened',
                );

                await tapControl(tester, rotateRight);
                await tapControl(tester, moves[1].$1);
                final shift = draft(h).centre.offset - centre;
                expect(shift.dx, greaterThan(0), reason: 'moved right');
                final adjusted = preview(tester, h);
                expectSameTargets(adjusted, {
                  for (final MapEntry(key: target, value: point)
                      in opened.entries)
                    target: rotated(point, centre, rotateStep) + shift,
                }, 'rotated about the old centre, then moved');
                // The raw rotated row can extend beyond the field. The
                // ghosts show the writable positions, not the overflow.
                expectGhostsAt(tester, h, {
                  for (final entry in adjusted.entries)
                    entry.key: constellationClampToDragBounds(entry.value.lPoint).offset,
                });

                await tapControl(tester, cancelKey);
                expect(h.selection.state.sector, isNull);
                return adjusted;
              }

              final first = await run();
              final second = await run();
              expectSameTargets(second, first, 'the same steps repeat');
              expect(h.server.applies, isEmpty);
            });
          }

          for (final count in [2, 256]) {
            testWidgets('$formation with $count selected: the preview lays '
                'the places out as a $formation centred on the preview '
                'centre, turned to its direction, neighbours one footprint '
                'apart', (tester) async {
              final h = await _mount(
                tester,
                includePosts: false,
                seed: (server) => seedPeople(server, count),
              );
              final targets = count == 2 ? [_ann, _bob] : everyone(h);
              await open(tester, h, targets);
              await pick(tester, formation);
              final d = draft(h);
              final spacing = d.inputs.minSpacing;
              final centre = d.centre.offset;
              final u = Offset(math.cos(d.direction), math.sin(d.direction));
              final v = Offset(-u.dy, u.dx);
              final places = preview(tester, h).values.toList();
              expect(places, hasLength(count), reason: 'all are placed');
              // Coordinates along and across the preview direction.
              final along = [
                for (final p in places)
                  (p - centre).dx * u.dx + (p - centre).dy * u.dy,
              ];
              final across = [
                for (final p in places)
                  (p - centre).dx * v.dx + (p - centre).dy * v.dy,
              ];
              const eps = 1e-6;
              List<double> distinct(List<double> values) {
                final sorted = [...values]..sort();
                final out = <double>[];
                for (final x in sorted) {
                  if (out.isEmpty || x - out.last > 1e-3) out.add(x);
                }
                return out;
              }

              void expectEvenlySpaced(List<double> levels, String what) {
                for (var i = 1; i < levels.length; i++) {
                  expect(
                    levels[i] - levels[i - 1],
                    closeTo(spacing, eps),
                    reason: '$what are one footprint apart',
                  );
                }
                expect(
                  (levels.first + levels.last) / 2,
                  closeTo(0, eps),
                  reason: '$what are centred on the preview centre',
                );
              }

              switch (formation) {
                case 'row':
                  for (final a in across) {
                    expect(a, closeTo(0, eps), reason: 'on one line');
                  }
                  final levels = distinct(along);
                  expect(levels, hasLength(count), reason: 'no two share');
                  expectEvenlySpaced(levels, 'row neighbours');
                case 'grid':
                  final columns = math.sqrt(count).ceil();
                  final rows = (count / columns).ceil();
                  final xs = distinct(along);
                  final ys = distinct(across);
                  expect(xs, hasLength(columns), reason: 'columns');
                  expect(ys, hasLength(rows), reason: 'rows');
                  expectEvenlySpaced(xs, 'columns');
                  if (rows > 1) expectEvenlySpaced(ys, 'rows');
                  expect(
                    places
                        .map((p) => '${p.dx.round()},${p.dy.round()}')
                        .toSet(),
                    hasLength(count),
                    reason: 'every grid cell holds one place',
                  );
                default:
                  final radius = spacing / (2 * math.sin(math.pi / count));
                  final angles = <double>[];
                  for (var i = 0; i < count; i++) {
                    expect(
                      math.sqrt(along[i] * along[i] + across[i] * across[i]),
                      closeTo(radius, eps),
                      reason:
                          'on the smallest circle that keeps '
                          'neighbours one footprint apart',
                    );
                    angles.add(math.atan2(across[i], along[i]));
                  }
                  angles.sort();
                  for (var i = 1; i < count; i++) {
                    expect(
                      angles[i] - angles[i - 1],
                      closeTo(2 * math.pi / count, eps),
                      reason: 'equal steps round the circle',
                    );
                  }
              }
              expect(h.server.applies, isEmpty);
            });
          }

          testWidgets('$formation: a target past the Field bounds shows the '
              'off-field warning as a live region until the preview is moved '
              'back inside', (tester) async {
            final h = await _mount(tester);
            await openPreview(tester, h);
            await pick(tester, formation);
            final inside = draft(h);
            expect(find.byKey(offFieldKey), findsNothing);

            const envelopeLeft =
                kConstellationCanvasCentre +
                kConstellationCoordinateMinUnits * kConstellationRingUnitPixels;
            // With the centre at the left edge, a facing that lays the two
            // places across x puts one past it; which facing does depends
            // on the formation, so the first one that does is kept.
            for (final direction in [inside.direction, 0.0]) {
              h.selection.editSector(
                inside.copyWith(
                  centre: (x: envelopeLeft + 1, y: kConstellationCanvasCentre),
                  direction: direction,
                ),
              );
              await _frames(tester);
              if (preview(tester, h).values.any((p) => p.dx < envelopeLeft)) {
                break;
              }
            }
            expect(
              preview(tester, h).values.any((p) => p.dx < envelopeLeft),
              isTrue,
              reason: 'the test needs a place off the field',
            );
            expect(find.byKey(offFieldKey), findsOneWidget);
            expect(
              find.text(
                'Some places fall outside the field: those items will be '
                'placed at the edge of the field.',
              ),
              findsOneWidget,
            );
            expectOwnLiveRegion(tester, offFieldKey);

            h.selection.editSector(
              draft(h).copyWith(
                centre: inside.centre,
                direction: inside.direction,
              ),
            );
            await _frames(tester);
            expect(find.byKey(offFieldKey), findsNothing);
            expect(h.server.applies, isEmpty);
          });

          for (final ru in [false, true]) {
            final language = ru ? 'Russian phone' : 'English';
            testWidgets('$language: $formation warns of a collision when '
                'Size down puts two places closer than one footprint, and '
                'stops once Size up restores the spacing', (tester) async {
              final h = await _mount(tester, phoneRu: ru);
              await openPreview(tester, h);
              await pick(tester, formation);
              final copy = collisionCopy(ru: ru);
              expect(
                find.byKey(collisionKey),
                findsNothing,
                reason: 'no collision at the opened size',
              );
              expect(find.text(copy), findsNothing);
              expect(find.byKey(offFieldKey), findsNothing);

              // Size down, a bounded number of steps, until two places are
              // closer than one footprint: the step size is not pinned.
              var downs = 0;
              while (nearestPair(preview(tester, h).values) >=
                      draft(h).inputs.minSpacing - 1e-6 &&
                  downs < 12) {
                await tapControl(tester, sizeDown);
                downs++;
              }
              expect(
                nearestPair(preview(tester, h).values),
                lessThan(draft(h).inputs.minSpacing - 1e-6),
                reason: 'Size down brought two places together',
              );
              final warning = find.byKey(collisionKey);
              expect(warning, findsOneWidget, reason: 'collision warned');
              final text = tester.widget<Text>(warning);
              expect(
                text.data ?? text.textSpan!.toPlainText(),
                copy,
                reason:
                    'the warning shows the new '
                    '${ru ? 'Russian' : 'English'} collision copy',
              );
              expect(
                text.style?.color,
                Theme.of(tester.element(warning)).colorScheme.error,
                reason: 'the warning is in the error colour',
              );
              expectOwnLiveRegion(tester, collisionKey);
              expect(tester.takeException(), isNull, reason: 'no overflow');

              for (var i = 0; i < downs; i++) {
                await tapControl(tester, sizeUp);
              }
              expect(
                nearestPair(preview(tester, h).values),
                greaterThanOrEqualTo(draft(h).inputs.minSpacing - 1e-6),
                reason: 'Size up restored the spacing',
              );
              expect(find.byKey(collisionKey), findsNothing);
              expect(find.text(copy), findsNothing);
              expect(h.server.applies, isEmpty);
            });
          }
        }

        for (final how in ['Cancel', 'Escape', 'Back']) {
          testWidgets('$how after changing formation, rotating, moving and '
              'resizing writes nothing, leaves every anchor, and reopening '
              'starts from the same Sector draft', (tester) async {
            final semantics = tester.ensureSemantics();
            final h = await _mount(tester, withScreen: how == 'Back');
            FieldArrangingBrowserBackSync? history;
            if (how == 'Back') {
              history = FieldArrangingBrowserBackSync(
                pushState: () {},
                back: () {},
                replaceState: () {},
              );
              bindFieldHistory(
                h.selection,
                history,
                onPop: Navigator.of(
                  tester.element(find.byType(ConstellationBody)),
                ).maybePop,
              );
            }
            enterConstellationArrangingForTests(h.selection);
            h.selection.addAll([_ann, _bob]);
            await _frames(tester);
            final nodes = {
              for (final id in ['a', 'b', 'ego'])
                id: tester.getCenter(_node(id)),
            };
            final anchors = {...h.server.anchors};

            await tapChromeButton(tester, arrangeKey);
            final first = draft(h);
            final firstTargets = preview(tester, h);

            await pick(tester, 'grid');
            await tapControl(tester, rotateRight);
            await tapControl(tester, moves[1].$1);
            await tapControl(tester, sizeUp);
            await pick(tester, 'circle');
            expect(draft(h).centre, isNot(first.centre), reason: 'adjusted');

            switch (how) {
              case 'Cancel':
                await tapControl(tester, cancelKey);
              case 'Escape':
                await tester.sendKeyEvent(LogicalKeyboardKey.escape);
              default:
                expect(history!.sentinelPushed, isTrue);
                expect(history.onPopState(), isTrue);
            }
            await _settle(tester);
            // Leaving the screen at teardown drops the sentinel with its own
            // traversal, so this is checked here rather than in the fake.
            expect(
              history?.backInvocationCount ?? 0,
              0,
              reason: 'a user Back must not trigger a second traversal',
            );
            expect(
              h.selection.state.arranging,
              isTrue,
              reason: '$how closes only the editor, not Arrange',
            );
            expect(h.selected, {_ann, _bob}, reason: 'selection kept');

            expect(h.selection.state.sector, isNull, reason: 'closed');
            expect(h.server.applies, isEmpty, reason: 'nothing written');
            expect(h.server.anchors, anchors, reason: 'anchors unchanged');
            for (final MapEntry(key: id, value: centre) in nodes.entries) {
              expect(tester.getCenter(_node(id)), centre, reason: '$id stays');
            }

            await tapChromeButton(tester, arrangeKey);
            final again = draft(h);
            expect(again.centre, first.centre, reason: 'centre');
            expect(again.radius, first.radius, reason: 'inner radius');
            expect(again.outerRadius, first.outerRadius, reason: 'outer');
            expect(again.direction, first.direction, reason: 'direction');
            expect(again.span, first.span, reason: 'span');
            expect(
              tester.getSemantics(find.byKey(formationKeys['sector']!)),
              isSemantics(isSelected: true),
              reason: 'reopens on Sector',
            );
            expectSameTargets(preview(tester, h), firstTargets, 'reopened');
            expect(h.server.applies, isEmpty);
            semantics.dispose();
          });
        }

        for (final (count, reason) in const [
          (0, 'Select at least two people, Requests or Posts'),
          (1, 'Select at least two people, Requests or Posts'),
          (257, 'You can arrange up to 256 at a time'),
        ]) {
          testWidgets('with $count selected there is no arrange action and no '
              'formation editor', (tester) async {
            final h = await _mount(
              tester,
              includePosts: false,
              seed: (server) => seedPeople(server, math.max(count, 2)),
            );
            enterConstellationArrangingForTests(h.selection);
            h.selection.addAll(everyone(h).take(count));
            await _frames(tester);
            expect(h.selected, hasLength(count));

            final button = find.byKey(arrangeKey);
            if (count == 0 && button.evaluate().isEmpty) {
              // An empty selection hides the bar's actions while arranging:
              // there is no action to take.
              expect(find.byKey(arrangeKey).hitTestable(), findsNothing);
            } else {
              expect(
                button,
                findsOneWidget,
                reason: 'the arrange action is shown, disabled',
              );
              expect(tester.widget<FilledButton>(button).onPressed, isNull);
              final tooltip = tester.widget<Tooltip>(
                find.ancestor(of: button, matching: find.byType(Tooltip)).first,
              );
              expect(tooltip.message, reason);
            }
            if (button.evaluate().isNotEmpty) {
              await tester.tap(button, warnIfMissed: false);
            }
            await _frames(tester);
            expect(h.selection.state.sector, isNull);
            expect(
              find.byKey(const Key('constellation.selection.sector_editor')),
              findsNothing,
            );
            for (final key in formationKeys.values) {
              expect(find.byKey(key), findsNothing);
            }
            expect(h.server.applies, isEmpty, reason: 'no placement written');
          });
        }
      });
    });
  });
}

void _shapeApply() {
  for (final language in ['en', 'ru']) {
    testWidgets(
      '$language: Arrange explains ten locked picks and paints and writes only the 250 eligible picks',
      (tester) async {
        final field = LayoutHistoryServer()..peerCount = 250;
        final people = [
          for (var i = 1; i <= 250; i++)
            ConstellationAnchorTarget.person('p$i'),
        ];
        final locked = [
          for (var i = 1; i <= 10; i++) pinShapeRequest(field, i, locked: true),
        ];
        final (:server, :h, :selection) = await openShapePreview(
          tester,
          field: field,
          selected: [...people, ...locked],
          language: language,
        );
        final hint = tester.widget<Text>(
          find.byKey(const Key('constellation.selection.sector_hint')),
        );
        expect(
          hint.data,
          contains(
            language == 'en'
                ? "10 selected items can't be placed and stay where they are"
                : '10 выбранных объектов нельзя расставить — они останутся на месте',
          ),
        );
        aimShapeLeft(selection);
        await tester.pumpAndSettle();
        expect(paintedShapeLines(tester), hasLength(250));
        final painted = paintedShapeTargets(tester, h.cubit, people);
        await applyShape(tester);
        expectShapeOps(server, painted);
      },
    );
  }

  for (final keyboard in [false, true]) {
    testWidgets(
      'double ${keyboard ? 'Enter' : 'tap'} during history preparation saves, writes and records Undo only once',
      (tester) async {
        final (:server, :h, :selection) = await openShapePreview(tester);
        final gate = server.snapshotGate = shapeResponseGate();
        await tester.ensureVisible(shapeApply);
        await tester.pumpAndSettle();
        if (keyboard) await focusShapeApply(tester);
        for (var i = 0; i < 2; i++) {
          if (keyboard) {
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          } else {
            await tester.tap(shapeApply);
          }
        }
        await pumpShapeWire(tester);
        expect(server.snapshotSaves, 1);
        expect(server.batches, isEmpty);
        final preparing = selection.state.sector;
        gate.complete();
        await pumpShapeWire(tester);
        expect(server.snapshotSaves, 1);
        expect(
          server.batches.single.map((op) => op['targetId']),
          unorderedEquals(['p1', 'p2']),
        );
        expect(h.placement.history.length, 1);
        expect(
          preparing,
          isNotNull,
          reason:
              'the pending proposal must survive until preparation succeeds',
        );
        expect(selection.state.sector, isNull);
      },
    );
  }

  for (final language in ['en', 'ru']) {
    for (final rejected in [true, false]) {
      testWidgets(
        '$language: a ${rejected ? 'failed' : 'null'} snapshot keeps the preview open with a new error and no writes',
        (tester) async {
          final (:server, :h, :selection) = await openShapePreview(
            tester,
            language: language,
          );
          final draft = selection.state.sector;
          final error = find.textContaining(
            RegExp(
              language == 'ru'
                  ? 'не удалось|ошибк|попробуйте|не получилось|не сохран|повторите'
                  : 'could not|couldn.t|failed|error|try again|not saved|unable',
              caseSensitive: false,
            ),
          );
          expect(error, findsNothing);
          server.rejectSnapshot = rejected;
          final gate = server.snapshotGate = shapeResponseGate();
          await applyShape(tester);
          expect(server.mutationRequests, ['ConstellationLayoutSnapshotSave']);
          if (!rejected) h.placement.history.clear();
          gate.complete();
          await pumpShapeWire(tester);
          expect(server.batches, isEmpty);
          expect(h.cubit.canUndoArrangement, isFalse);
          expect(selection.state.sector, draft);
          expect(error, findsWidgets);
          expect(await tester.runAsync(h.cubit.listLayoutSnapshots), isEmpty);
        },
      );
    }
  }
}
