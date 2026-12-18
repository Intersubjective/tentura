import 'package:tentura/features/constellation/ui/widget/constellation_rearrange_preview_bar.dart';
import 'fixtures/field_layout_recovery_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/lazy_write_notice.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_placement_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/scene/constellation_scene_controller.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/ui/util/rearrange_preview_scheduler.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/graph/domain/use_case/graph_trust_write_case.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/features/graph/ui/util/graph_scene_ids.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';

import '../../support/constellation_apply_via_writes.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/fake_clock_port.dart';
import '../../support/fake_wake_up_port.dart';
import '../../support/test_forward_case.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'fixtures/constellation_case_builders.dart';
import 'fixtures/constellation_field_test_harness.dart';

/// «Rearrange everyone, including pinned»: a preview that writes nothing and
/// counts the people who would move, Cancel that leaves the Field as it was,
/// Apply as one history snapshot plus one anchor batch for every pinned
/// target, and one Undo that puts all of them back.

const _ego = Profile(id: 'ego', displayName: 'Ego');
final _loadedAt = DateTime.utc(2026, 9, 11, 12);

final _p1 = ConstellationAnchorTarget.person('p1');
final _p2 = ConstellationAnchorTarget.person('p2');
final _p3 = ConstellationAnchorTarget.person('p3');
final _p4 = ConstellationAnchorTarget.person('p4');

const _pinnedAt = <String, ConstellationAnchorPosition>{
  'p1': ConstellationAnchorPosition(
    xUnits: 1,
    yUnits: 2,
    coordinateSpaceVersion: 1,
  ),
  'p2': ConstellationAnchorPosition(
    xUnits: 3,
    yUnits: 4,
    coordinateSpaceVersion: 1,
  ),
};

/// Two people are pinned (p1, p2); p3 and p4 are placed by the automatic
/// layout, so a full re-layout has pins to override and free nodes to re-lay.
ConstellationField _fieldWithPinnedAndFreePeople() {
  const peers = [
    ConstellationPerson(id: 'p1', displayName: 'Peer one'),
    ConstellationPerson(id: 'p2', displayName: 'Peer two'),
    ConstellationPerson(id: 'p3', displayName: 'Peer three'),
    ConstellationPerson(id: 'p4', displayName: 'Peer four'),
  ];
  return ConstellationField(
    loadedAt: _loadedAt,
    context: '',
    peers: peers,
    anchorProjection: ConstellationAnchorProjection(
      revision: ConstellationAnchorRevision(BigInt.one),
      anchors: [
        for (final entry in _pinnedAt.entries)
          ConstellationAnchor(
            target: ConstellationAnchorTarget.person(entry.key),
            position: entry.value,
            revision: ConstellationAnchorRevision(BigInt.one),
            placedAt: DateTime.utc(2026, 9, 11),
          ),
      ],
      pinnedPeers: peers,
      pinnedRequests: const [],
      supportPeers: const [],
      supportEdges: const [],
      serverFilteredBeaconIds: const [],
      serverFilteredBeaconCount: 0,
    ),
  );
}

final class _FieldRepository implements ConstellationRepositoryPort {
  _FieldRepository(this.field);

  final ConstellationField field;
  int fetchCount = 0;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async {
    fetchCount++;
    return field;
  }
}

/// A server that keeps its anchors and saved layouts, and logs every write.
final class _AnchorServer implements ConstellationWriteFake {
  _AnchorServer(Map<ConstellationAnchorTarget, ConstellationAnchorPosition> at)
    : _anchors = {...at};

  /// Writes in the order they reached the server: `save:<reason>`, `apply`,
  /// `restore`, `reset`.
  final events = <String>[];

  /// Every batch of an `apply`, in order.
  final batches = <List<ConstellationAnchorApplyOp>>[];

  final Map<ConstellationAnchorTarget, ConstellationAnchorPosition> _anchors;
  final _snapshots =
      <String, Map<ConstellationAnchorTarget, ConstellationAnchorPosition>>{};
  String? _latestSnapshotId;
  var _revision = BigInt.from(10);

  Map<ConstellationAnchorTarget, ConstellationAnchorPosition> get anchors => {
    ..._anchors,
  };

  List<String> get savedReasons => [
    for (final event in events)
      if (event.startsWith('save:')) event.substring('save:'.length),
  ];

  String _saveCurrent() {
    final id = 'LS${_snapshots.length + 1}';
    _snapshots[id] = {..._anchors};
    return _latestSnapshotId = id;
  }

  /// Saves the viewer's current layout as a history snapshot.
  @override
  Future<String> saveLayoutSnapshot({
    required String reason,
    required String clientOpId,
  }) async {
    events.add('save:$reason');
    return _saveCurrent();
  }

  @override
  Future<String> restoreLayoutSnapshot({
    required String snapshotId,
    required String clientOpId,
  }) async {
    events.add('restore');
    final source =
        _snapshots[snapshotId == kLatestLayoutSnapshotId
            ? _latestSnapshotId
            : snapshotId]!;
    final replaced = _saveCurrent();
    _anchors
      ..clear()
      ..addAll(source);
    _revision += BigInt.one;
    return replaced;
  }

  @override
  Future<ConstellationAnchorResetResult> reset({
    required String clientOpId,
    bool saveHistory = false,
  }) async {
    events.add('reset');
    throw UnimplementedError('reset is not used by this test');
  }

  @override
  Future<ConstellationAnchorApplyResult> apply({
    required List<ConstellationAnchorApplyOp> ops,
    required ConstellationFieldMembershipFilters params,
  }) async {
    events.add('apply');
    batches.add(ops);
    final before = ConstellationAnchorRevision(_revision);
    final results = <ConstellationAnchorOpResult>[];
    for (final op in ops) {
      _revision += BigInt.one;
      final revision = ConstellationAnchorRevision(_revision);
      if (op.kind == ConstellationAnchorOpKind.delete) {
        _anchors.remove(op.target);
      } else {
        _anchors[op.target] = op.position!;
      }
      results.add(
        ConstellationAnchorOpResult(
          clientOpId: op.clientOpId,
          status: ConstellationAnchorOpStatus.ok,
          resultingTargetRevision: revision,
          target: op.target,
          anchor: op.kind == ConstellationAnchorOpKind.delete
              ? null
              : ConstellationAnchor(
                  target: op.target,
                  position: op.position!,
                  revision: revision,
                  placedAt: DateTime.utc(2026, 9, 11, 1),
                ),
        ),
      );
    }
    return ConstellationAnchorApplyResult(
      beforeRevision: before,
      afterRevision: ConstellationAnchorRevision(_revision),
      results: results,
    );
  }

  @override
  Future<ConstellationAnchorUpsertResult> upsert({
    required ConstellationAnchorTarget target,
    required ConstellationAnchorPosition position,
  }) => throw UnimplementedError('single writes are not used by this test');

  @override
  Future<ConstellationAnchorDeleteResult> delete({
    required ConstellationAnchorTarget target,
  }) => throw UnimplementedError('single writes are not used by this test');
}

final class _FakeForwardRepository implements ForwardRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubContextCubit extends Cubit<GraphPersonContextState>
    implements GraphPersonContextCubit {
  _StubContextCubit() : super(const GraphPersonContextState());

  @override
  Stream<LazyWriteNotice> get lazyWriteNotices => const Stream.empty();

  @override
  Future<void> retryTrust([GraphTrustRevert? revert]) async {}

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

Future<
  ({
    ConstellationCubit cubit,
    _FieldRepository fieldRepo,
    ConstellationPlacementCase placement,
    _AnchorServer server,
    _SingleStepRearrangePreviewScheduler? singleStepPreview,
  })
>
_harness({RearrangePreviewScheduler? rearrangePreviewScheduler}) async {
  final fieldRepo = _FieldRepository(_fieldWithPinnedAndFreePeople());
  final server = _AnchorServer({
    for (final entry in _pinnedAt.entries)
      ConstellationAnchorTarget.person(entry.key): entry.value,
  });
  final sync = buildTestRealtimeSync();
  final store = ConstellationStoreFixture(
    fieldRepo,
    accountId: 'ego',
    realtime: sync.case_,
  ).store;
  final sched =
      rearrangePreviewScheduler ?? _ImmediateRearrangePreviewScheduler();
  final _SingleStepRearrangePreviewScheduler? single =
      sched is _SingleStepRearrangePreviewScheduler ? sched : null;
  final placement = ConstellationPlacementCase(
    server,
    store,
    FakeClockPort(),
    FakeWakeUpPort(),
    realtime: sync.case_,
    env: const Env.fromEnvironment(),
    logger: Logger('ConstellationRearrangeEveryoneTest'),
  );
  addTearDown(placement.dispose);
  final cubit = ConstellationCubit(
    case_: store,
    anchorCase: buildTestAnchorCase(),
    placementCase: placement,
    viewer: _ego,
    forwardCase: buildTestForwardCase(_FakeForwardRepository()),
    loadOnCreate: false,
    scene: ConstellationSceneController(rearrangePreviewScheduler: sched),
  );
  await cubit.load();
  return (
    cubit: cubit,
    fieldRepo: fieldRepo,
    placement: placement,
    server: server,
    singleStepPreview: single,
  );
}

Future<void> _pumpShell(
  WidgetTester tester,
  ConstellationCubit cubit, {
  Locale locale = const Locale('en'),
}) async {
  await tester.binding.setSurfaceSize(const Size(1200, 900));
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: MultiBlocProvider(
          providers: [
            BlocProvider<ConstellationCubit>.value(value: cubit),
            BlocProvider(
              create: (_) => constellationSelectionForFieldBodyTests(),
            ),
            BlocProvider<GraphPersonContextCubit>(
              create: (_) => _StubContextCubit(),
            ),
            BlocProvider<ScreenCubit>(
              create: (_) => ScreenCubit(FakeUiEffectPort()),
            ),
          ],
          child: Scaffold(
            body: ConstellationBody(
              legendExpanded: false,
              onToggleLegend: () {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pumpAndSettle(const Duration(milliseconds: 400));
}

/// Scene position of every graph node, keyed by its graph id.
Map<String, Offset> _nodePositions(ConstellationCubit cubit) => {
  for (final node in cubit.graphController.nodes)
    tenturaGraphNodeId(node): cubit.graphController.getPositionForId(
      tenturaGraphNodeId(node),
    ),
};

bool _moved(
  Map<String, Offset> before,
  Map<String, Offset> after,
  String personId,
) {
  final id = '${TenturaGraphNodeKind.fieldPerson}:$personId';
  return (after[id]! - before[id]!).distance > 0.5;
}

/// Anchor position the cubit currently shows for every anchored target.
Map<ConstellationAnchorTarget, ConstellationAnchorPosition> _shownAnchors(
  ConstellationCubit cubit,
) => {
  for (final anchor in cubit.state.composition!.anchorOverlay.anchors)
    anchor.target: anchor.position,
};

const _previewCopySuffix = ' · your current layout is saved to history';

final class _ImmediateRearrangePreviewScheduler
    implements RearrangePreviewScheduler {
  @override
  void start({
    required bool Function(int units) step,
    required void Function() onComplete,
  }) {
    while (!step(1)) {}
    onComplete();
  }

  @override
  void cancel() {}

  @override
  void cancelJob(void Function() onComplete) {}

  @override
  void dispose() {}
}

final class _SingleStepRearrangePreviewScheduler
    implements RearrangePreviewScheduler {
  bool Function(int units)? _step;
  void Function()? _onComplete;

  @override
  void start({
    required bool Function(int units) step,
    required void Function() onComplete,
  }) {
    _step = step;
    _onComplete = onComplete;
  }

  /// One [FrameSliceScheduler] slice (`step(1)`). Completes the job when [step]
  /// returns true.
  bool runOneSlice() {
    final s = _step;
    final done = _onComplete;
    if (s == null || done == null) {
      return false;
    }
    if (s(1)) {
      _step = null;
      _onComplete = null;
      done();
      return true;
    }
    return false;
  }

  @override
  void cancel() {
    _step = null;
    _onComplete = null;
  }

  @override
  void cancelJob(void Function() onComplete) {
    if (identical(_onComplete, onComplete)) {
      cancel();
    }
  }

  @override
  void dispose() => cancel();
}

Finder _previewMessage(int count) =>
    find.text('$count people will move$_previewCopySuffix');

void main() {
  final pinnedTargets = {_p1, _p2};
  final freeTargets = {_p3, _p4};
  final originalAnchors = {
    for (final entry in _pinnedAt.entries)
      ConstellationAnchorTarget.person(entry.key): entry.value,
  };

  Future<
    ({
      ConstellationCubit cubit,
      _FieldRepository fieldRepo,
      ConstellationPlacementCase placement,
      _AnchorServer server,
      _SingleStepRearrangePreviewScheduler? singleStepPreview,
    })
  >
  openField(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    RearrangePreviewScheduler? rearrangePreviewScheduler,
  }) async {
    final harness = await _harness(
      rearrangePreviewScheduler:
          rearrangePreviewScheduler ?? _ImmediateRearrangePreviewScheduler(),
    );
    addTearDown(harness.cubit.close);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _pumpShell(tester, harness.cubit, locale: locale);
    return harness;
  }

  for (final apply in [false, true]) {
    testWidgets(
      'Deeper Rearrange everyone previews before ${apply ? 'applying one batch' : 'cancelling without writes'}',
      (tester) async {
        final h = await openField(tester);
        final copy = fieldLayoutCopy(tester);
        final before = _nodePositions(h.cubit);
        final history = h.placement.history;
        final undo = history.canUndo;
        final redo = history.canRedo;
        final length = history.length;
        await openAutomaticLayoutActions(tester);
        await tapLayoutControl(
          tester,
          find.text(copy.constellationRearrangeEveryone),
        );
        await _settle(tester);
        final bar = find.byType(ConstellationRearrangePreviewBar);
        expect(bar, findsOneWidget);
        final preview = _nodePositions(h.cubit);
        final count = [
          _p1,
          _p2,
          _p3,
          _p4,
        ].where((t) => _moved(before, preview, t.id)).length;
        expect(count, greaterThan(0));
        expect(
          find.descendant(
            of: bar,
            matching: find.text(copy.constellationRearrangePreview(count)),
          ),
          findsOneWidget,
        );
        expect(h.server.events, isEmpty);
        expect(h.server.anchors, originalAnchors);
        expect(history.length, length);
        await tapLayoutControl(
          tester,
          find.descendant(
            of: bar,
            matching: find.text(apply ? copy.planEditApply : copy.buttonCancel),
          ),
        );
        await _settle(tester);
        expect(bar, findsNothing);
        final after = _nodePositions(h.cubit);
        final expected = apply ? preview : before;
        expect(after.keys, unorderedEquals(expected.keys));
        for (final id in expected.keys) {
          expect(
            (after[id]! - expected[id]!).distance,
            lessThan(0.5),
            reason: id,
          );
        }
        if (apply) {
          expect(h.server.events, ['save:rebuild', 'apply']);
          final batch = h.server.batches.single;
          final movedPins = pinnedTargets
              .where((target) => _moved(before, preview, target.id))
              .toSet();
          expect(
            movedPins,
            pinnedTargets,
            reason: 'both fixture pins move in the preview',
          );
          expect(batch, hasLength(movedPins.length));
          expect(batch.map((op) => op.target), unorderedEquals(movedPins));
          for (final op in batch) {
            expect(op.kind, ConstellationAnchorOpKind.upsert);
            expect(op.position, isNotNull);
            final written = constellationV1AnchorToPoint(op.position!);
            final id = '${TenturaGraphNodeKind.fieldPerson}:${op.target.id}';
            final destination = preview[id]!;
            expect(written.x, closeTo(destination.dx, 0.01), reason: '$id x');
            expect(written.y, closeTo(destination.dy, 0.01), reason: '$id y');
            expect(h.server.anchors[op.target], op.position, reason: id);
          }
          expect(_shownAnchors(h.cubit), h.server.anchors);
          expect(history.length, length + 1);
        } else {
          expect(h.server.events, isEmpty);
          expect(h.server.anchors, originalAnchors);
          expect(history.length, length);
          expect(history.canUndo, undo);
          expect(history.canRedo, redo);
        }
      },
    );
  }

  group('Rearrange everyone including pinned', () {
    testWidgets('the preview counts exactly the people who then move', (
      tester,
    ) async {
      final h = await openField(tester);
      expect(h.cubit.state.rearrangePreview, isNull);
      final before = _nodePositions(h.cubit);

      h.cubit.previewRearrangeAll();
      await _settle(tester);
      final count = h.cubit.state.rearrangePreview!.movingCount;
      await h.cubit.applyRearrangePreview();
      await _settle(tester);

      final after = _nodePositions(h.cubit);
      final moved = {
        for (final target in [..._pinnedAt.keys, 'p3', 'p4'])
          if (_moved(before, after, target)) target,
      };
      // Both pinned people leave their pins.
      expect(moved, containsAll(['p1', 'p2']));
      expect(count, moved.length);
    });

    testWidgets(
      'the preview shows how many people will move with Apply and Cancel',
      (tester) async {
        final h = await openField(tester);
        expect(find.textContaining('people will move'), findsNothing);

        h.cubit.previewRearrangeAll();
        await _settle(tester);

        final count = h.cubit.state.rearrangePreview!.movingCount;
        expect(_previewMessage(count), findsOneWidget);
        expect(find.text('Apply'), findsOneWidget);
        expect(find.text('Cancel'), findsOneWidget);
      },
    );

    testWidgets('the preview message is shown in Russian too', (tester) async {
      final h = await openField(tester, locale: const Locale('ru'));

      h.cubit.previewRearrangeAll();
      await _settle(tester);

      final count = h.cubit.state.rearrangePreview!.movingCount;
      expect(
        find.text(
          'Сдвинется $count чел. · текущая расстановка сохранится в истории',
        ),
        findsOneWidget,
      );
    });

    testWidgets('previewing writes nothing and shows the people who would '
        'move in their new places', (tester) async {
      final h = await openField(tester);
      final positionsBefore = _nodePositions(h.cubit);
      final shownBefore = _shownAnchors(h.cubit);
      final fetchesBefore = h.fieldRepo.fetchCount;

      h.cubit.previewRearrangeAll();
      await _settle(tester);

      expect(h.server.events, isEmpty);
      expect(h.server.anchors, originalAnchors);
      expect(_shownAnchors(h.cubit), shownBefore);
      final previewed = _nodePositions(h.cubit);
      final moved = {
        for (final target in [..._pinnedAt.keys, 'p3', 'p4'])
          if (_moved(positionsBefore, previewed, target)) target,
      };
      expect(moved, containsAll(['p1', 'p2']));
      expect(moved.length, h.cubit.state.rearrangePreview!.movingCount);
      expect(previewed['fp:ego'], positionsBefore['fp:ego']);
      expect(h.fieldRepo.fetchCount, fetchesBefore);
      expect(h.cubit.canUndoArrangement, isFalse);
    });

    testWidgets(
      'cancelling mid preview leaves no preview and writes nothing',
      (tester) async {
        final single = _SingleStepRearrangePreviewScheduler();
        final h = await openField(
          tester,
          rearrangePreviewScheduler: single,
        );
        final fetchesBefore = h.fieldRepo.fetchCount;

        h.cubit.previewRearrangeAll();
        await tester.pump();
        expect(h.cubit.state.rearrangePreview, isNull);

        expect(single.runOneSlice(), isFalse);
        await tester.pump();
        expect(h.cubit.state.rearrangePreview, isNull);

        h.cubit.cancelRearrangePreview();
        for (var i = 0; i < 200; i++) {
          if (single.runOneSlice()) {
            fail('preview should not complete after cancel');
          }
          await tester.pump();
        }
        expect(h.cubit.state.rearrangePreview, isNull);
        expect(h.server.events, isEmpty);
        expect(h.fieldRepo.fetchCount, fetchesBefore);
      },
    );

    testWidgets('cancelling the preview leaves the Field as it was', (
      tester,
    ) async {
      final h = await openField(tester);
      final positionsBefore = _nodePositions(h.cubit);
      final shownBefore = _shownAnchors(h.cubit);

      h.cubit.previewRearrangeAll();
      await _settle(tester);
      h.cubit.cancelRearrangePreview();
      await _settle(tester);

      expect(h.cubit.state.rearrangePreview, isNull);
      expect(_nodePositions(h.cubit), positionsBefore);
      expect(_shownAnchors(h.cubit), shownBefore);
      expect(h.server.events, isEmpty);
      expect(h.server.anchors, originalAnchors);
      expect(h.cubit.canUndoArrangement, isFalse);
    });

    testWidgets('the Cancel button closes the preview without writing', (
      tester,
    ) async {
      final h = await openField(tester);
      final positionsBefore = _nodePositions(h.cubit);

      h.cubit.previewRearrangeAll();
      await _settle(tester);
      await tester.tap(find.text('Cancel'));
      await _settle(tester);

      expect(h.cubit.state.rearrangePreview, isNull);
      expect(find.textContaining('people will move'), findsNothing);
      expect(_nodePositions(h.cubit), positionsBefore);
      expect(h.server.events, isEmpty);
    });

    testWidgets(
      'applying saves one history snapshot, then writes one batch that '
      'upserts only the pinned targets',
      (tester) async {
        final h = await openField(tester);

        h.cubit.previewRearrangeAll();
        await _settle(tester);
        final applied = await h.cubit.applyRearrangePreview();
        await _settle(tester);

        expect(applied, isTrue);
        expect(h.cubit.state.rearrangePreview, isNull);
        // The snapshot is taken before anything is written.
        expect(h.server.events, ['save:rebuild', 'apply']);
        expect(h.server.batches, hasLength(1));
        final batch = h.server.batches.single;
        expect(batch.map((op) => op.kind).toSet(), {
          ConstellationAnchorOpKind.upsert,
        });
        expect(batch.map((op) => op.target).toSet(), pinnedTargets);
        expect(batch, hasLength(pinnedTargets.length));
        // Pinned people move to a new place, they do not become automatic;
        // free people are re-laid out locally and never become pinned.
        expect(h.server.anchors.keys.toSet(), pinnedTargets);
        for (final target in pinnedTargets) {
          expect(
            h.server.anchors[target],
            isNot(originalAnchors[target]),
            reason: '${target.id} is written to its new position',
          );
          expect(h.cubit.isAnchored(target), isTrue);
        }
        for (final target in freeTargets) {
          expect(h.cubit.isAnchored(target), isFalse, reason: target.id);
        }
        expect(_shownAnchors(h.cubit), h.server.anchors);
      },
    );

    testWidgets('the Apply button applies the previewed arrangement', (
      tester,
    ) async {
      final h = await openField(tester);

      h.cubit.previewRearrangeAll();
      await _settle(tester);
      await tester.tap(find.text('Apply'));
      await _settle(tester);

      expect(h.cubit.state.rearrangePreview, isNull);
      expect(h.server.events, ['save:rebuild', 'apply']);
      expect(
        h.server.batches.single.map((op) => op.target).toSet(),
        pinnedTargets,
      );
    });

    testWidgets('applying records exactly one undoable step', (tester) async {
      final h = await openField(tester);
      expect(h.cubit.canUndoArrangement, isFalse);

      h.cubit.previewRearrangeAll();
      await _settle(tester);
      await h.cubit.applyRearrangePreview();
      await _settle(tester);

      expect(h.cubit.canUndoArrangement, isTrue);
      expect(await h.cubit.undoArrangement(), isTrue);
      await _settle(tester);
      expect(h.cubit.canUndoArrangement, isFalse);
      expect(h.cubit.canRedoArrangement, isTrue);
    });

    testWidgets(
      'one undo puts every node back, on the server and on screen',
      (tester) async {
        final h = await openField(tester);
        final positionsBefore = _nodePositions(h.cubit);
        final shownBefore = _shownAnchors(h.cubit);

        h.cubit.previewRearrangeAll();
        await _settle(tester);
        await h.cubit.applyRearrangePreview();
        await _settle(tester);
        expect(h.server.anchors, isNot(originalAnchors));
        expect(_shownAnchors(h.cubit), isNot(shownBefore));

        expect(await h.cubit.undoArrangement(), isTrue);
        await _settle(tester);

        expect(h.server.anchors, originalAnchors);
        expect(_shownAnchors(h.cubit), shownBefore);
        final positionsAfter = _nodePositions(h.cubit);
        expect(positionsAfter.keys.toSet(), positionsBefore.keys.toSet());
        for (final entry in positionsBefore.entries) {
          expect(
            positionsAfter[entry.key]!.dx,
            closeTo(entry.value.dx, 0.01),
            reason: entry.key,
          );
          expect(
            positionsAfter[entry.key]!.dy,
            closeTo(entry.value.dy, 0.01),
            reason: entry.key,
          );
        }
        for (final target in freeTargets) {
          expect(h.cubit.isAnchored(target), isFalse, reason: target.id);
        }
      },
    );
  });
}
