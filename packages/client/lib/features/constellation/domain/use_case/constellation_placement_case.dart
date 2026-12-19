import 'dart:async';
import 'dart:math';

import 'package:injectable/injectable.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/lazy_write_notice.dart';
import 'package:tentura/domain/port/clock_port.dart';
import 'package:tentura/domain/port/wake_up_port.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/domain/use_case/use_case_base.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:uuid/uuid.dart';

import '../entity/constellation_field.dart';
import '../entity/constellation_layout_snapshot.dart';
import '../entity/placement_outbox.dart';
import 'package:tentura_root/domain/constellation/layout/layout_geometry.dart';
import '../placement_overlay.dart';
import '../port/constellation_anchor_repository_port.dart';
import 'constellation_arrangement_history.dart';
import 'constellation_field_store_case.dart';

/// Maximum writes per server apply, not per gesture.
const int kConstellationPlacementBatchCap = 400;

/// A preview is one command, even when the transport splits its writes.
/// Keep guarded inverses until every destination has settled.
final class _AutomaticPlacement {
  final inverses = <ConstellationAnchorTarget, PlacementSlot>{};
  bool refused = false;
}

/// Account-owned placement writes, separate from the store's read lifecycle.
@Order(2)
@singleton
final class ConstellationPlacementCase extends UseCaseBase {
  ConstellationPlacementCase(
    this._repository,
    this._store,
    this._clock,
    this._wakeUp, {
    required RealtimeSyncCase realtime,
    required super.env,
    required super.logger,
    @ignoreParam this.recordAutomaticHistory = kFieldArrangeV2Enabled,
  }) : _accountId = _store.accountId,
       _state = PlacementOutboxState(
         targets: const {},
         hasUserPlacements: false,
         generation: _store.current.generation,
       ) {
    _subscriptions = [
      _store.changes.listen((_) => _syncGeneration()),
      realtime.catchUps.listen((_) => _onCatchUp()),
    ];
    _store.holdCatchUpReads(() => _replayBarrier?.future);
    _store.holdAnchorHints(() => _applyBarrier?.future);
  }

  static const _batchCap = kConstellationPlacementBatchCap;
  static const _maxAttempts = 3;
  static const _baseBackoff = Duration(seconds: 1);
  static const _maxBackoff = Duration(seconds: 30);
  static const _maxReplayJitter = Duration(seconds: 5);
  static const _uuid = Uuid();

  final bool recordAutomaticHistory;
  final ConstellationAnchorRepositoryPort _repository;
  final ConstellationFieldStoreCase _store;
  final ClockPort _clock;
  final WakeUpPort _wakeUp;
  final _random = Random();
  late final List<StreamSubscription<Object?>> _subscriptions;
  final _changes = StreamController<PlacementOutboxState>.broadcast();
  final _notices = StreamController<LazyWriteNotice>.broadcast();
  PlacementOutboxState _state;
  String _accountId;
  BoundAnchorApply? _pendingApply;

  // A returning viewer's writes follow their outgoing queue, not another
  // viewer's. Only the last drain for each account owns its entry.
  final _outgoing = <String, Future<void>>{};

  /// One timer per first dispatch; a retry never adds one.
  final _overdueHandles = <WakeUpHandle>{};
  var _noticeRaised = false;
  bool _flushing = false;
  bool _disposed = false;

  /// Identifies the live flush loop; a reset or a newer loop replaces it.
  Object? _loopToken;

  /// Unknown writes whose backoff or replay wake-up has fired.
  final _dueIds = <String>{};
  WakeUpHandle? _retryHandle;
  bool _replayScheduled = false;

  /// Held by the store so a catch-up read follows the replay's dispatch.
  Completer<void>? _replayBarrier;

  /// Held by the store so a realtime anchor hint is judged only after the
  /// apply batch in flight (whose echo may beat its acknowledgement) settles.
  Completer<void>? _applyBarrier;

  Future<void> Function(Map<String, LPoint> positions)? _tagMagnetUndo;
  Future<void> Function(Map<String, LPoint>)? get tagMagnetUndo =>
      _tagMagnetUndo;

  /// Both local effects belong to the same mounted Field. Its unique magnet
  /// callback acts as the token, so an outgoing route cannot detach its heir.
  void Function() attachHistoryEffects({
    required Future<void> Function(Map<String, LPoint>) applyTagMagnets,
    required Future<void> Function(Map<String, LPoint>) applyTidyOffsets,
  }) {
    history.applyTidyOffsets = applyTidyOffsets;
    _tagMagnetUndo = applyTagMagnets;
    return () {
      if (!identical(tagMagnetUndo, applyTagMagnets)) return;
      _tagMagnetUndo = null;
      _history.applyTidyOffsets = null;
    };
  }

  /// A store event may still be queued when the new viewer first acts.
  ConstellationArrangementHistory get history {
    _syncGeneration();
    return _history;
  }

  late final _history = ConstellationArrangementHistory(
    applyOps: _applyHistoryOps,
    restoreSnapshot: _restoreSnapshot,
    applyLocalLayout: (_) async {},
    flushPlacementOutbox: flushPendingPlacements,
    saveSnapshot: _saveSnapshot,
    newOpId: _uuid.v4,
    restoreFavourite: _restoreFavouriteIfCurrent,
    applyTagMagnets: (positions) async {
      await tagMagnetUndo?.call(positions);
    },
  );

  ConstellationLayoutSnapshotRepositoryPort get _snapshots =>
      _repository as ConstellationLayoutSnapshotRepositoryPort;

  Future<List<ConstellationLayoutSnapshot>> listLayoutSnapshots() =>
      _snapshots.listLayoutSnapshots();

  /// The current favourite's id, or '' when there is none.
  Future<String> _favouriteId() async =>
      (await listLayoutSnapshots()).where((s) => s.kind == 0).firstOrNull?.id ??
      '';

  /// Saves the current layout as the favourite only while [expectedId] ('' for
  /// none) is still the favourite; null when the viewer changed meanwhile.
  /// Throws when nothing was saved.
  Future<FavouriteSaveOutcome?> saveFavourite({String expectedId = ''}) async {
    final generation = _store.current.generation;
    await flushPendingPlacements();
    if (!_isCurrent(generation)) return null;
    final previous = await _favouriteId();
    if (!_isCurrent(generation)) return null;
    if (previous != expectedId) return FavouriteChanged(previous);
    final saved = await _snapshots.saveFavourite(clientOpId: _uuid.v4());
    if (!_isCurrent(generation)) return null;
    history.record(
      FavouriteSnapshotEntry(beforeId: previous, afterId: saved),
    );
    try {
      if (await _favouriteId() == saved) return const FavouriteSaved();
    } on Object {
      // The save was acknowledged; only its read-back failed.
    }
    return const FavouriteSaveUncertain();
  }

  Future<String?> _restoreFavouriteIfCurrent({
    required String expectedId,
    required String snapshotId,
  }) async {
    if (await _favouriteId() != expectedId) return null;
    await _snapshots.restoreFavourite(
      snapshotId: snapshotId,
      clientOpId: _uuid.v4(),
    );
    return _favouriteId();
  }

  Future<bool> restoreLayoutSnapshot(String id) async {
    final generation = _store.current.generation;
    await flushPendingPlacements();
    if (!_isCurrent(generation)) return false;
    final inverse = await _restoreSnapshot(id);
    if (inverse == null || !_isCurrent(generation)) return false;
    history.record(SnapshotRestoreEntry(snapshotId: inverse));
    return true;
  }

  /// Await the actual acknowledgements, including queued writes coalesced in
  /// this turn. Unknown outcomes cannot be captured safely by a bulk action.
  Future<void> flushPendingPlacements() async {
    _syncGeneration();
    while (_flushing) {
      await _flushCompletion?.future;
    }
    if (_state.targets.values.any(
      (t) =>
          t.inFlight != null ||
          t.latestPending?.status == PlacementSlotStatus.queued,
    )) {
      throw StateError('Placements have not been acknowledged');
    }
  }

  Completer<void>? _flushCompletion;
  DateTime? _lastManualSnapshotAt;
  bool _manualSnapshotDue = false;

  Future<bool> undo() => history.undo();
  Future<bool> redo() => history.redo();

  /// Settlement of each watched write, or null if abandoned.
  final _outcomes = <String, Completer<ConstellationAnchorOpStatus?>>{};

  Future<ConstellationAnchorOpStatus?> _watch(PlacementOp op) =>
      (_outcomes[op.clientOpId] = Completer<ConstellationAnchorOpStatus?>())
          .future;

  /// Undo / redo writes go through the same outbox as the original drag.
  Future<bool> _applyHistoryOps(List<ConstellationAnchorApplyOp> ops) async {
    final clusterId = _uuid.v4();
    final placementOps = [
      for (final op in ops)
        switch (op.kind) {
          ConstellationAnchorOpKind.upsert => PlacementOp.upsert(
            clientOpId: op.clientOpId,
            clusterId: clusterId,
            target: op.target,
            ifRevision: op.ifRevision,
            position: op.position!,
            baseRevision: _baseRevision,
          ),
          ConstellationAnchorOpKind.delete => PlacementOp.delete(
            clientOpId: op.clientOpId,
            clusterId: clusterId,
            target: op.target,
            ifRevision: op.ifRevision,
            baseRevision: _baseRevision,
          ),
        },
    ];
    final outcomes = Future.wait(placementOps.map(_watch));
    _enqueue(placementOps, recordHistory: false);
    return (await outcomes).every((status) => status != null);
  }

  /// Link a prepared snapshot to the first write, not to the return of the
  /// save request. A cancelled proposal never publishes a history entry.
  Future<String?> prepareArrangement() async {
    final opId = '$kConstellationShapeOpPrefix${_uuid.v4()}';
    if (!recordAutomaticHistory) return opId;
    final id = await history.saveSnapshotBeforeBulkAction(
      'rebuild',
      prepare: (reason) => _repository.saveLayoutSnapshot(reason: reason, clientOpId: opId),
    );
    return id == null ? null : opId;
  }

  Future<String> _saveSnapshot(String reason) =>
      _repository.saveLayoutSnapshot(reason: reason, clientOpId: _uuid.v4());

  /// Undo / redo of a reset or restore: the server puts the saved layout back
  /// in one step; the id of the layout it replaced undoes it, null when the
  /// server refused.
  Future<String?> _restoreSnapshot(String snapshotId) async {
    final generation = _store.current.generation;
    final applying = _applyBarrier;
    if (applying != null) await applying.future;
    if (!_isCurrent(generation)) return null;
    try {
      return await _repository.restoreLayoutSnapshot(
        snapshotId: snapshotId,
        clientOpId: _uuid.v4(),
      );
    } on Object catch (error, stackTrace) {
      logger.warning('Constellation layout restore failed', error, stackTrace);
      return null;
    }
  }

  // One draft per gesture. Only accepted writes enter its changes; queued,
  // unknown slots keep it open. A rejected shape move is already settled:
  // the user can retry it separately, without delaying Undo for accepted moves.
  final _drafts = <String, AnchorBatchEntry>{};
  final _automaticPlacements = <String, _AutomaticPlacement>{};

  void _publishSettledGestures() {
    if (_drafts.isEmpty) return;
    final pending = <String>{
      for (final target in _state.targets.values) ...[
        ?target.inFlight?.op.clusterId,
        if (target.latestPending case final slot?)
          if (!slot.arrangement || slot.status != PlacementSlotStatus.rejected)
            slot.op.clusterId,
      ],
    };
    // Publish only the settled prefix in gesture order, not in reply order.
    while (_drafts.isNotEmpty) {
      final entry = _drafts.entries.first;
      if (pending.contains(entry.key)) break;
      _drafts.remove(entry.key);
      if (entry.value.changes.isNotEmpty) _history.record(entry.value);
    }
  }

  PlacementOutboxState get current => _state;
  Stream<PlacementOutboxState> get changes => _changes.stream;

  /// One event per overdue-acknowledgement episode (ARCH 5.9).
  Stream<LazyWriteNotice> get lazyWriteNotices => _notices.stream;

  /// Writes the user should be told about, as of the case's own clock.
  ({Map<ConstellationAnchorTarget, PlacementCue> cues, Duration? nextChange})
  get cues => placementCues(_state, now: _clock.now());

  void place({
    required ConstellationAnchorTarget parent,
    required ConstellationAnchorPosition position,
    required Iterable<
      ({
        ConstellationAnchorTarget target,
        ConstellationAnchorPosition position,
      })
    >
    companions,
    bool saveManualHistory = true,
    bool rollbackOnRejection = false,
    String? preparedOpId,
    ConstellationPerson? grabbedPerson,
    ConstellationRequest? grabbedRequest,
    Map<String, LPoint>? tagMagnetsBefore,
    Map<String, LPoint>? tagMagnetsAfter,
  }) {
    if (_disposed) return;
    _syncGeneration();
    // Shapes already saved their pre-action snapshot. Unlike Rearrange All,
    // each guarded destination succeeds or fails on its own.
    final arrangement = !rollbackOnRejection &&
        (preparedOpId != null || (!saveManualHistory && companions.isNotEmpty));
    final positions = {parent: position};
    for (final companion in companions) {
      positions[companion.target] = companion.position;
    }
    final field = _store.current.field;
    final projection = field?.resolvedAnchorProjection;
    final people = {
      for (final p in [
        ...?field?.peers,
        ...?projection?.pinnedPeers,
        ...?projection?.supportPeers,
      ])
        p.id: p,
    };
    final requests = {
      for (final r in [
        ...?field?.requests,
        ...?projection?.pinnedRequests,
      ])
        r.id: r,
    };
    final clusterId = _uuid.v4();
    final confirmed = _confirmed;
    final ops = [
      for (final entry in positions.entries)
        PlacementOp.upsert(
          clientOpId: entry.key == parent && preparedOpId != null ? preparedOpId : _uuid.v4(),
          clusterId: clusterId,
          target: entry.key,
          ifRevision: rollbackOnRejection || arrangement
              ? confirmed[entry.key]?.revision
              : null,
          position: entry.value,
          baseRevision: _baseRevision,
          capturedPerson: entry.key.kind == ConstellationAnchorTargetKind.person
              ? (entry.key == parent ? grabbedPerson : null) ??
                    people[entry.key.id]
              : null,
          capturedRequest:
              entry.key.kind == ConstellationAnchorTargetKind.beacon
              ? (entry.key == parent ? grabbedRequest : null) ??
                    requests[entry.key.id]
              : null,
        ),
    ];
    if (rollbackOnRejection) {
      _automaticPlacements[clusterId] = _AutomaticPlacement();
    }
    _manualSnapshotDue |= saveManualHistory && recordAutomaticHistory;
    _enqueue(
      ops,
      arrangement: arrangement,
      tagMagnetsBefore: tagMagnetsBefore,
      tagMagnetsAfter: tagMagnetsAfter,
    );
  }

  void unpin(ConstellationAnchorTarget target) {
    final op = PlacementOp.delete(
      clientOpId: _uuid.v4(),
      clusterId: _uuid.v4(),
      target: target,
      baseRevision: _baseRevision,
    );
    _enqueue([op]);
  }

  /// Unpins every one of [targets] as one batch and one history step.
  void unpinAll(Iterable<ConstellationAnchorTarget> targets) {
    final clusterId = _uuid.v4();
    final ops = [
      for (final target in targets)
        PlacementOp.delete(
          clientOpId: _uuid.v4(),
          clusterId: clusterId,
          target: target,
          baseRevision: _baseRevision,
        ),
    ];
    if (ops.isEmpty) return;
    _enqueue(ops);
  }

  Map<ConstellationAnchorTarget, ConstellationAnchor> get _confirmed => {
    for (final anchor
        in _store.current.field?.resolvedAnchorProjection.anchors ??
            const <ConstellationAnchor>[])
      anchor.target: anchor,
  };

  /// The account anchor revision the user is looking at; a write based on
  /// one older than a reset is refused by the server (#251).
  ConstellationAnchorRevision? get _baseRevision =>
      _store.current.field?.resolvedAnchorProjection.revision;

  /// True while [resetAll] runs: nothing is sent until it settles.
  bool _resetting = false;

  /// «Сбросить позиции» (#251): removes every user-placed position of the
  /// account, hidden and off-screen ones included.
  ///
  /// Every write made so far predates the reset and is dropped at once: the
  /// reset removes whatever of them committed, and the server refuses any
  /// that still arrives, since each is based on a pre-reset revision. A batch
  /// already sent settles before the reset is sent, so its acknowledgement
  /// cannot reach the server or the store after it. Placements made while
  /// the reset runs are kept and sent after it, based on the reset revision.
  /// The reset is retried under one operation id, so a retry never resets
  /// twice; concurrent calls share one reset; a change of account abandons
  /// it before anything more is sent. With [saveHistory] the server saves the
  /// cleared layout in the same call and the reset becomes one undoable
  /// history entry.
  Future<ConstellationAnchorResetResult> resetAll({bool saveHistory = false}) =>
      _resetInFlight ??= _resetAll(
        saveHistory: saveHistory,
      ).whenComplete(() => _resetInFlight = null);

  Future<ConstellationAnchorResetResult>? _resetInFlight;

  Future<ConstellationAnchorResetResult> _resetAll({
    required bool saveHistory,
  }) async {
    if (_disposed) {
      throw StateError('The placement case is disposed');
    }
    _syncGeneration();
    final generation = _state.generation;
    _resetting = true;
    // The loop stops at its next check; an apply in flight finishes first.
    _loopToken = null;
    _flushing = false;
    final applying = _applyBarrier;
    _dropAllWrites();
    try {
      if (applying != null) await applying.future;
      final clientOpId = _uuid.v4();
      for (var attempt = 1; ; attempt++) {
        _requireAccount(generation);
        try {
          final result = await _repository.reset(
            clientOpId: clientOpId,
            saveHistory: saveHistory,
          );
          if (_isCurrent(generation)) {
            _store.applyReset(result.afterRevision);
            if (saveHistory) {
              history.record(
                const SnapshotRestoreEntry(snapshotId: kLatestLayoutSnapshotId),
              );
            }
          }
          return result;
        } on Object catch (error, stackTrace) {
          if (attempt >= _maxAttempts || !_isCurrent(generation)) {
            rethrow;
          }
          logger.warning('Constellation reset failed', error, stackTrace);
        }
      }
    } finally {
      _resetting = false;
      if (!_disposed) {
        _syncGeneration();
        _rebaseQueuedWrites();
        _kick();
      }
    }
  }

  bool _isCurrent(int generation) =>
      !_disposed && _store.current.generation == generation;

  /// A reset belongs to the account that asked for it.
  void _requireAccount(int generation) {
    if (!_isCurrent(generation)) {
      throw StateError('The account changed before the reset was sent');
    }
  }

  void _failOutcomes() {
    final pending = _outcomes.values.toList();
    _outcomes.clear();
    for (final outcome in pending) {
      outcome.complete(null);
    }
  }

  void _dropAllWrites({int? generation}) {
    _drafts.clear();
    _automaticPlacements.clear();
    _failOutcomes();
    _retryHandle?.cancel();
    _retryHandle = null;
    _replayScheduled = false;
    _dueIds.clear();
    _cancelOverdue();
    _replayBarrier?.complete();
    _replayBarrier = null;
    _emit(
      PlacementOutboxState(
        targets: const {},
        hasUserPlacements: false,
        generation: generation ?? _state.generation,
      ),
    );
  }

  /// Writes the user made while the reset ran come after it.
  void _rebaseQueuedWrites() {
    final base = _baseRevision;
    if (base == null || _state.targets.isEmpty) return;
    _emit(
      _state.copyWith(
        targets: {
          for (final entry in _state.targets.entries)
            entry.key: switch (entry.value.latestPending) {
              final PlacementSlot slot
                  when slot.status == PlacementSlotStatus.queued =>
                entry.value.copyWith(
                  latestPending: slot.copyWith(
                    op: switch (slot.op) {
                      final PlacementUpsert op => op.copyWith(
                        baseRevision: base,
                      ),
                      final PlacementDelete op => op.copyWith(
                        baseRevision: base,
                      ),
                    },
                  ),
                ),
              _ => entry.value,
            },
        },
      ),
    );
  }

  /// A rejection is resent as a new write; an unknown outcome replays its id.
  void retry(ConstellationAnchorTarget target) {
    if (_disposed) return;
    _syncGeneration();
    final state = _state.targets[target];
    final pending = state?.latestPending;
    if (pending != null && pending.status == PlacementSlotStatus.rejected) {
      final op = pending.op;
      // A fresh write, based on the revision the user sees now (#251).
      final fresh = switch (op) {
        PlacementUpsert() => op.copyWith(
          clientOpId: _uuid.v4(),
          clusterId: pending.arrangement ? _uuid.v4() : op.clusterId,
          ifRevision: pending.arrangement ? _confirmed[target]?.revision : op.ifRevision,
          baseRevision: _baseRevision,
        ),
        PlacementDelete() => op.copyWith(
          clientOpId: _uuid.v4(),
          baseRevision: _baseRevision,
        ),
      };
      if (pending.arrangement) {
        _enqueue([fresh], arrangement: true);
        return;
      }
      _emit(
        _state.copyWith(
          targets: {
            ..._state.targets,
            target: state!.copyWith(
              latestPending: PlacementSlot(
                op: fresh,
                status: PlacementSlotStatus.queued,
              ),
            ),
          },
        ),
      );
      _kick();
      return;
    }
    final unknown = state?.inFlight;
    if (unknown?.status == PlacementSlotStatus.commitUnknown) {
      _dueIds.add(unknown!.op.clientOpId);
      _kick();
    }
  }

  /// Drops an unsent or rejected write; unresolved writes settle before undoing.
  void discard(ConstellationAnchorTarget target) {
    if (_disposed) return;
    _syncGeneration();
    final state = _state.targets[target];
    if (state == null) return;
    final inFlight = state.inFlight;
    final PlacementTargetState next;
    if (state.latestPending != null) {
      next = state.copyWith(latestPending: null);
    } else if (inFlight?.status == PlacementSlotStatus.inFlight ||
        inFlight?.status == PlacementSlotStatus.commitUnknown) {
      next = state.copyWith(
        inFlight: inFlight!.copyWith(discardOnSettle: true),
      );
    } else {
      return;
    }
    final discarded = state.latestPending ?? inFlight;
    if (discarded != null) {
      final automatic = _automaticPlacements[discarded.op.clusterId];
      if (automatic != null) automatic.refused = true;
    }
    final targets = Map.of(_state.targets);
    if (next.inFlight == null && next.latestPending == null) {
      targets.remove(target);
    } else {
      targets[target] = next;
    }
    _emit(_state.copyWith(targets: targets));
    if (inFlight?.status == PlacementSlotStatus.commitUnknown &&
        next.inFlight?.discardOnSettle == true) {
      _dueIds.add(inFlight!.op.clientOpId);
      _kick();
    }
  }

  void _enqueue(
    List<PlacementOp> ops, {
    bool recordHistory = true,
    bool arrangement = false,
    Map<String, LPoint>? tagMagnetsBefore,
    Map<String, LPoint>? tagMagnetsAfter,
  }) {
    if (_disposed) return;
    _syncGeneration();
    if (recordHistory) {
      final immediate =
          !arrangement &&
          ops.length == 1 &&
          _drafts.isEmpty &&
          !_automaticPlacements.containsKey(ops.single.clusterId);
      final entry = AnchorBatchEntry.placement(
        changes: {},
        readConfirmed: immediate ? null : () => _confirmed,
        newOpId: _uuid.v4,
        tagMagnetsBefore: tagMagnetsBefore,
        tagMagnetsAfter: tagMagnetsAfter,
      );
      // A standalone write still offers immediate undo. A later write must
      // not get ahead of an unfinished group on the stack, though.
      if (immediate) {
        final op = ops.single;
        entry.changes[op.target] = (
          before: _confirmed[op.target]?.position,
          after: op is PlacementUpsert ? op.position : null,
        );
        _history.record(entry);
        final generation = _state.generation;
        unawaited(
          _watch(op).then((status) {
            if (status != ConstellationAnchorOpStatus.ok &&
                _isCurrent(generation)) {
              _history.markFailed(entry);
            }
          }),
        );
      } else {
        _drafts[ops.first.clusterId] = entry;
      }
    }
    final targets = Map.of(_state.targets);
    for (final op in ops) {
      final target = targets[op.target] ?? const PlacementTargetState();
      final superseded = target.latestPending;
      if (superseded != null) {
        final automatic = _automaticPlacements[superseded.op.clusterId];
        if (automatic != null) automatic.refused = true;
      }
      targets[op.target] = target.copyWith(
        latestPending: PlacementSlot(
          op: op,
          arrangement: arrangement,
          status: PlacementSlotStatus.queued,
        ),
      );
    }
    _emit(_state.copyWith(targets: targets, hasUserPlacements: true));
    _kick();
  }

  void _kick() {
    if (_flushing || _resetting) return;
    _flushing = true;
    final completed = _flushCompletion = Completer<void>();
    final token = _loopToken = Object();
    // Coalesce synchronous inputs without a real-time timer.
    scheduleMicrotask(() => unawaited(_flush(token, completed)));
  }

  /// Unknown writes that are due for a replay, then queued writes.
  ({List<PlacementSlot> slots, bool retry}) _nextBatch() {
    final unknown = <String, List<PlacementSlot>>{};
    final unknownIds = <String>{};
    for (final target in _state.targets.values) {
      final slot = target.inFlight;
      if (slot?.status != PlacementSlotStatus.commitUnknown) continue;
      unknownIds.add(slot!.op.clientOpId);
      if (_dueIds.contains(slot.op.clientOpId)) {
        unknown.putIfAbsent(slot.op.clusterId, () => []).add(slot);
      }
    }
    _dueIds.retainAll(unknownIds);
    final retry = _batches(unknown.values).firstOrNull;
    if (retry != null) return (slots: retry, retry: true);
    final ready = _queuedClusters.where(
      (cluster) => cluster.every(
        (slot) => _state.targets[slot.op.target]?.inFlight == null,
      ),
    );
    return (slots: _batches(ready).firstOrNull ?? [], retry: false);
  }

  Iterable<List<PlacementSlot>> get _queuedClusters {
    final clusters = <String, List<PlacementSlot>>{};
    for (final target in _state.targets.values) {
      final slot = target.latestPending;
      if (slot?.status == PlacementSlotStatus.queued) {
        clusters.putIfAbsent(slot!.op.clusterId, () => []).add(slot);
      }
    }
    return clusters.values;
  }

  Iterable<List<PlacementSlot>> _batches(
    Iterable<List<PlacementSlot>> clusters,
  ) sync* {
    var batch = <PlacementSlot>[];
    for (final cluster in clusters) {
      // Keep clusters whole when possible. Only the transport splits a
      // larger gesture; all its slots keep the same local cluster id.
      if (batch.isNotEmpty && batch.length + cluster.length > _batchCap) {
        yield batch;
        batch = [];
      }
      var start = 0;
      while (cluster.length - start > _batchCap) {
        yield cluster.sublist(start, start + _batchCap);
        start += _batchCap;
      }
      batch.addAll(cluster.skip(start));
    }
    if (batch.isNotEmpty) yield batch;
  }

  bool _isLive(Object token) {
    if (_disposed) return false;
    _syncGeneration();
    return identical(token, _loopToken);
  }

  Future<void> _flush(Object token, Completer<void> completed) async {
    try {
      final outgoing = _outgoing[_accountId];
      if (outgoing != null) await outgoing;
      while (_isLive(token)) {
        if (_manualSnapshotDue) {
          _manualSnapshotDue = false;
          final now = _clock.now();
          if (_lastManualSnapshotAt == null ||
              now.difference(_lastManualSnapshotAt!) >=
                  const Duration(minutes: 10)) {
            try {
              await _saveSnapshot('manual');
              if (!_isLive(token)) return;
              _lastManualSnapshotAt = now;
            } on Object catch (error, stackTrace) {
              if (!_isLive(token)) return;
              logger.warning(
                'Could not save manual layout history',
                error,
                stackTrace,
              );
            }
          }
        }

        final (slots: batch, :retry) = _nextBatch();
        if (retry) _dueIds.removeAll(batch.map((slot) => slot.op.clientOpId));
        _releaseBarrier();
        if (batch.isEmpty) return;
        final params = _store.projectionParams;
        final targets = Map.of(_state.targets);
        final confirmed = _confirmed;
        final now = _clock.now();
        for (final slot in batch) {
          // A replay keeps its id, payload and pre-op baseline.
          targets[slot.op.target] = retry
              ? targets[slot.op.target]!.copyWith(
                  inFlight: slot.copyWith(
                    status: PlacementSlotStatus.inFlight,
                    attempts: slot.attempts + 1,
                    inFlightSince: now,
                  ),
                )
              : targets[slot.op.target]!.copyWith(
                  latestPending: null,
                  inFlight: slot.copyWith(
                    status: PlacementSlotStatus.inFlight,
                    attempts: slot.attempts + 1,
                    preOpConfirmed: confirmed[slot.op.target],
                    inFlightSince: now,
                  ),
                );
        }
        _emit(_state.copyWith(targets: targets));
        if (!retry) {
          _watchOverdue({for (final slot in batch) slot.op.clientOpId});
        }
        final applying = _applyBarrier = Completer<void>();
        try {
          final result = await _repository.apply(
            ops: [for (final slot in batch) _applyOp(slot.op)],
            params: params.membershipFilters,
          );
          // A completion for a previous account must not reach the store.
          if (!_isLive(token)) return;
          final captured = [
            for (final slot in batch)
              if (slot.op case final PlacementUpsert op) op,
          ];
          _store.settle(
            result,
            () => _settleSlots(result),
            params: params,
            capturedPeers: [
              for (final op in captured) ?op.capturedPerson,
            ],
            capturedRequests: [
              for (final op in captured) ?op.capturedRequest,
            ],
          );
        } on Object catch (error, stackTrace) {
          if (!_isLive(token)) return;
          // A transport failure cannot prove that the write was rejected.
          final unknown = Map.of(_state.targets);
          for (final slot in batch) {
            final target = unknown[slot.op.target]!;
            unknown[slot.op.target] = target.copyWith(
              inFlight: target.inFlight!.copyWith(
                status: PlacementSlotStatus.commitUnknown,
              ),
            );
          }
          _emit(_state.copyWith(targets: unknown));
          _scheduleBackoff();
          logger.warning(
            'Constellation placement apply failed',
            error,
            stackTrace,
          );
        } finally {
          if (identical(_applyBarrier, applying)) _applyBarrier = null;
          // dispose() may already have released it.
          if (!applying.isCompleted) applying.complete();
        }
      }
    } finally {
      completed.complete();
      if (identical(token, _loopToken)) {
        _loopToken = null;
        _flushing = false;
      }
    }
  }

  /// Raises one notice if any of [ids] is still unacknowledged at the timeout.
  void _watchOverdue(Set<String> ids) {
    late final WakeUpHandle handle;
    handle = _wakeUp.schedule(kLazyWriteAckTimeout, () {
      _overdueHandles.remove(handle);
      if (_disposed || _noticeRaised) return;
      final overdue = _state.targets.values.any(
        (target) => ids.contains(target.inFlight?.op.clientOpId),
      );
      if (!overdue) return;
      _noticeRaised = true;
      _notices.add(const LazyWriteNotice());
    });
    _overdueHandles.add(handle);
  }

  void _cancelOverdue() {
    for (final handle in _overdueHandles) {
      handle.cancel();
    }
    _overdueHandles.clear();
    _noticeRaised = false;
  }

  bool get _hasUnknown => _state.targets.values.any(
    (target) => target.inFlight?.status == PlacementSlotStatus.commitUnknown,
  );

  void _markDue({required bool exhausted}) {
    for (final target in _state.targets.values) {
      final slot = target.inFlight;
      if (slot?.status == PlacementSlotStatus.commitUnknown &&
          (exhausted || slot!.attempts < _maxAttempts)) {
        _dueIds.add(slot!.op.clientOpId);
      }
    }
    _kick();
  }

  /// Backoff for unknown writes that still have automatic attempts left.
  void _scheduleBackoff() {
    if (_retryHandle != null) return;
    int? attempts;
    for (final target in _state.targets.values) {
      final slot = target.inFlight;
      if (slot?.status == PlacementSlotStatus.commitUnknown &&
          slot!.attempts < _maxAttempts) {
        attempts = min(attempts ?? slot.attempts, slot.attempts);
      }
    }
    if (attempts == null) return;
    final ceiling = min(
      _maxBackoff.inMilliseconds,
      _baseBackoff.inMilliseconds * (1 << (attempts - 1)),
    );
    final half = ceiling ~/ 2;
    _retryHandle = _wakeUp.schedule(
      Duration(milliseconds: half + _random.nextInt(half) + 1),
      () {
        _retryHandle = null;
        if (!_disposed) _markDue(exhausted: false);
      },
    );
  }

  /// A catch-up replays every unknown write once, jittered; the store's
  /// recovery read waits for that dispatch. Several catch-ups share one replay.
  void _onCatchUp() {
    if (_disposed) return;
    _syncGeneration();
    if (_replayScheduled || !_hasUnknown) return;
    _retryHandle?.cancel();
    _replayScheduled = true;
    _replayBarrier ??= Completer<void>();
    _retryHandle = _wakeUp.schedule(
      Duration(
        milliseconds: _random.nextInt(_maxReplayJitter.inMilliseconds) + 1,
      ),
      () {
        _retryHandle = null;
        _replayScheduled = false;
        if (_disposed) return;
        _markDue(exhausted: true);
        _releaseBarrier();
      },
    );
  }

  void _releaseBarrier() {
    if (_replayScheduled || _dueIds.isNotEmpty) return;
    _replayBarrier?.complete();
    _replayBarrier = null;
  }

  void _syncGeneration() {
    if (_store.current.generation == _state.generation) return;
    _history.clear();
    _lastManualSnapshotAt = null;
    _manualSnapshotDue = false;
    // A direct switch (not logout) leaves already-issued writes with the
    // outgoing account. Detach only unsent operations, never retries or the
    // incoming viewer's store, history or acknowledgement barrier.
    final owner = _accountId;
    _accountId = _store.accountId;
    final send = _pendingApply;
    if (send != null && _accountId.isNotEmpty) {
      // Switching away again while the live flush is waiting transfers
      // its place in line to the newly detached queue.
      final drain = _finishQueued(
        send,
        _queuedClusters,
        _applyBarrier?.future ?? _outgoing[owner],
      );
      _outgoing[owner] = drain;
      unawaited(
        drain.whenComplete(() {
          if (identical(_outgoing[owner], drain)) {
            unawaited(_outgoing.remove(owner));
          }
        }),
      );
    }
    _applyBarrier = null;
    _loopToken = null;
    _flushing = false;
    _dropAllWrites(generation: _store.current.generation);
  }

  Future<void> _finishQueued(
    BoundAnchorApply send,
    Iterable<List<PlacementSlot>> clusters,
    Future<void>? applying,
  ) async {
    if (applying != null) await applying;
    for (final batch in _batches(clusters)) {
      try {
        await send([for (final slot in batch) _applyOp(slot.op)]);
      } on Object catch (error, stackTrace) {
        logger.warning('Outgoing Field placement failed', error, stackTrace);
      }
    }
  }

  ConstellationAnchorApplyOp _applyOp(PlacementOp op) =>
      ConstellationAnchorApplyOp(
        clientOpId: op.clientOpId,
        kind: op is PlacementUpsert
            ? ConstellationAnchorOpKind.upsert
            : ConstellationAnchorOpKind.delete,
        target: op.target,
        position: op is PlacementUpsert ? op.position : null,
        ifRevision: op.ifRevision,
        baseRevision: switch (op) {
          PlacementUpsert(:final baseRevision) => baseRevision,
          PlacementDelete(:final baseRevision) => baseRevision,
        },
      );

  void _settleSlots(ConstellationAnchorApplyResult result) {
    final results = {for (final op in result.results) op.clientOpId: op};
    final targets = Map.of(_state.targets);
    for (final entry in _state.targets.entries) {
      final target = entry.value;
      final slot = target.inFlight;
      final outcome = results[slot?.op.clientOpId];
      if (slot == null || outcome == null) continue;
      final rejected = outcome.status == ConstellationAnchorOpStatus.rejected;
      final op = slot.op;
      final automatic = _automaticPlacements[op.clusterId];
      if (automatic != null) {
        if (rejected) {
          automatic.refused = true;
        } else if (!slot.discardOnSettle &&
            outcome.resultingTargetRevision != null) {
          final inverse = _compensation(slot, outcome, clusterId: op.clusterId);
          if (inverse != null) automatic.inverses[op.target] = inverse;
        }
      }
      _outcomes.remove(op.clientOpId)?.complete(outcome.status);
      if (rejected || !slot.discardOnSettle) {
        _history.acknowledgeOperation(outcome);
      }
      if (!rejected && !slot.discardOnSettle) {
        _drafts[op.clusterId]?.changes[op.target] = (
          before: slot.preOpConfirmed?.position,
          after:
              outcome.anchor?.position ??
              (op is PlacementUpsert ? op.position : null),
        );
      }
      final pending =
          target.latestPending ??
          (slot.discardOnSettle
              ? (rejected ? null : _compensation(slot, outcome))
              : rejected && automatic == null && (slot.arrangement || op.ifRevision == null)
              ? slot.copyWith(
                  status: PlacementSlotStatus.rejected,
                  reasonCode: outcome.reason,
                )
              : null);
      if (pending == null) {
        targets.remove(entry.key);
      } else {
        targets[entry.key] = target.copyWith(
          inFlight: null,
          latestPending: pending,
        );
      }
    }
    _emit(_state.copyWith(targets: targets));
  }

  /// Undoes a confirmed write the user discarded while it was in flight.
  PlacementSlot? _compensation(
    PlacementSlot slot,
    ConstellationAnchorOpResult outcome, {
    String? clusterId,
  }) {
    final baseline = slot.preOpConfirmed;
    final target = slot.op.target;
    final ifRevision = outcome.resultingTargetRevision;
    final PlacementOp op;
    if (baseline != null) {
      op = PlacementOp.upsert(
        clientOpId: _uuid.v4(),
        clusterId: clusterId ?? _uuid.v4(),
        target: target,
        position: baseline.position,
        ifRevision: ifRevision,
        baseRevision: _baseRevision,
      );
    } else if (slot.op is PlacementUpsert) {
      op = PlacementOp.delete(
        clientOpId: _uuid.v4(),
        clusterId: clusterId ?? _uuid.v4(),
        target: target,
        ifRevision: ifRevision,
        baseRevision: _baseRevision,
      );
    } else {
      return null;
    }
    return PlacementSlot(op: op, status: PlacementSlotStatus.queued);
  }

  PlacementOutboxState _finishAutomaticPlacements(PlacementOutboxState state) {
    if (_automaticPlacements.isEmpty) return state;
    final targets = Map.of(state.targets);
    for (final entry in _automaticPlacements.entries.toList()) {
      final id = entry.key;
      final placement = entry.value;
      if (placement.refused) {
        _drafts.remove(id);
        // Stop sending destinations from the rejected command. Keep unrelated
        // queued writes and wait for any uncertain replies before rolling back.
        for (final e in targets.entries.toList()) {
          if (e.value.latestPending?.op.clusterId != id) continue;
          if (e.value.inFlight == null) {
            targets.remove(e.key);
          } else {
            targets[e.key] = e.value.copyWith(latestPending: null);
          }
        }
      }
      if (targets.values.any(
        (target) =>
            target.inFlight?.op.clusterId == id ||
            target.latestPending?.op.clusterId == id,
      )) {
        continue;
      }
      _automaticPlacements.remove(id);
      if (!placement.refused) continue;
      for (final inverse in placement.inverses.entries) {
        // Don't replace a newer local write. The inverse's revision guard
        // likewise leaves a newer server move (or reset) alone.
        targets.putIfAbsent(
          inverse.key,
          () => PlacementTargetState(latestPending: inverse.value),
        );
      }
    }
    return state.copyWith(targets: targets);
  }

  void _emit(PlacementOutboxState state) {
    _state = _finishAutomaticPlacements(state);
    _publishSettledGestures();
    if (_repository case final AccountBoundAnchorRepositoryPort repository) {
      if (_state.targets.values.any(
        (target) => target.latestPending?.status == PlacementSlotStatus.queued,
      )) {
        _pendingApply ??= repository.bindApply(_accountId);
      } else {
        _pendingApply = null;
      }
    }
    // The episode ends once nothing is left unacknowledged.
    if (_state.targets.values.every((t) => t.inFlight == null)) {
      _noticeRaised = false;
    }
    _changes.add(_state);
  }

  // Repeated callers await the same cleanup, including while it is in flight.
  late final Future<void> _disposal = _dispose();
  Future<void> dispose() => _disposal;

  Future<void> _dispose() async {
    _disposed = true;
    _drafts.clear();
    _automaticPlacements.clear();
    _failOutcomes();
    _retryHandle?.cancel();
    _retryHandle = null;
    _cancelOverdue();
    _replayBarrier?.complete();
    _replayBarrier = null;
    _applyBarrier?.complete();
    _applyBarrier = null;
    _store
      ..holdCatchUpReads(null)
      ..holdAnchorHints(null);
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _history.dispose();
    await _changes.close();
    await _notices.close();
  }
}
