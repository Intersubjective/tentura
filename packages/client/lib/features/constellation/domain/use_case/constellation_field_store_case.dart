import 'dart:async';

import 'package:injectable/injectable.dart';
import 'package:meta/meta.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/exception/parallel_wait_failure.dart';
import 'package:tentura/domain/port/clock_port.dart';
import 'package:tentura/domain/port/wake_up_port.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/domain/use_case/use_case_base.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../constellation_field_patches.dart';
import 'constellation_field_unread_realtime_patch.dart';
import '../entity/constellation_anchor_projection.dart';
import '../entity/constellation_field.dart';
import '../entity/constellation_field_store_state.dart';
import '../entity/constellation_projection_params.dart';
import '../port/constellation_account_port.dart';
import '../port/constellation_anchor_repository_port.dart';
import '../port/constellation_repository_port.dart';

export '../constellation_field_patches.dart' show ConstellationViewerRelation;
export '../entity/constellation_field_store_state.dart';
export '../entity/constellation_projection_params.dart';

/// D8 staleness window (ARCH 7.3): global invalidations refresh a visible
/// field at most once per window. The D8 load model pins its own copy to this.
const kLazyFieldRefreshInterval = Duration(minutes: 5);

/// ARCH 5.9: an anchor write unacknowledged this long after its first
/// dispatch is reported once as overdue.
const kLazyWriteAckTimeout = Duration(seconds: 15);

/// How far the store's reads had got when a targeted read started (#672,
/// #671). A targeted result stamped with it is applied only while no FULL that
/// started later has landed, and is held over every FULL that started
/// earlier.
@immutable
final class ConstellationFieldReadMark {
  const ConstellationFieldReadMark._({
    required this.generation,
    required this.paramsGeneration,
    required this.fullReadSeq,
    required this.tick,
  });

  final int generation;
  final int paramsGeneration;
  final int fullReadSeq;
  final int tick;
}

enum ConstellationRefreshReason {
  /// Explicit load: dispatched at once, sharing an in-flight read.
  load,

  /// Refresh after an acknowledged mutation, using a read started after it.
  localWrite,
  realtime,

  /// Realtime change that should use the lazy FULL refresh cadence.
  lazyRealtime,
  catchUp,
  resume,
  filters,
  preflight,
}

/// One screen's interest in the store; disposing it drops that interest.
abstract interface class StoreLease {
  void setVisible(bool visible);

  void dispose();
}

/// The one owner of constellation server state (read side).
///
/// The account generation follows [ConstellationAccountPort] and is
/// independent of leases. Refreshes are single-flight per params binding;
/// a result computed for an earlier binding or account generation is ignored.
@Order(2)
@singleton
final class ConstellationFieldStoreCase extends UseCaseBase {
  ConstellationFieldStoreCase(
    this._repository,
    ConstellationAccountPort account,
    this._clock,
    this._wakeUp,
    this._realtimeSyncCase, {
    required super.env,
    required super.logger,
    @ignoreParam bool? phantomsEnabled,
  }) : phantomsEnabled = phantomsEnabled ?? kPhantomsEnabled {
    _subscriptions = [
      account.currentAccountChanges.listen(_onAccountChanged),
      _realtimeSyncCase
          .changesFor({
            RealtimeEntityKind.beacon,
            RealtimeEntityKind.forward,
            RealtimeEntityKind.participant,
            RealtimeEntityKind.roomMessage,
            RealtimeEntityKind.roomSeen,
            RealtimeEntityKind.constellationField,
            if (this.phantomsEnabled) RealtimeEntityKind.phantom,
          })
          .listen(_onFieldChange),
      _realtimeSyncCase
          .changesFor(const {RealtimeEntityKind.constellationAnchor})
          .listen(_onAnchorChange),
      _realtimeSyncCase
          .changesFor(const {
            RealtimeEntityKind.forward,
            RealtimeEntityKind.helpOffer,
            RealtimeEntityKind.participant,
            RealtimeEntityKind.constellationField,
          })
          .listen((_) => _hideInvalidations.add(null)),
      _realtimeSyncCase.catchUps.listen((event) {
        if (event.accountId == _accountId) {
          unawaited(_onCatchUp(_state.generation));
        }
      }),
    ];
  }

  final ConstellationRepositoryPort _repository;
  final ClockPort _clock;
  final WakeUpPort _wakeUp;
  final RealtimeSyncCase _realtimeSyncCase;
  final bool phantomsEnabled;

  /// Minimum spacing between urgent realtime-driven FULL refreshes.
  static const _urgentSpacing = Duration(seconds: 2);
  static const _debounce = Duration(milliseconds: 220);

  /// Spacing of the one FULL a removed tier-1 edge of the viewer schedules.
  static const _trustRemovalSpacing = Duration(seconds: 10);

  late final List<StreamSubscription<Object?>> _subscriptions;
  final _changes = StreamController<ConstellationFieldStoreState>.broadcast();
  // Share the store's account boundary, clock and realtime subscriptions even
  // when there is no visible Field lease (e.g. cold start in Requests).
  final _hideInvalidations = StreamController<void>.broadcast();
  Stream<void> get hideInvalidations => _hideInvalidations.stream;
  DateTime get now => _clock.now();
  WakeUpHandle scheduleHideRefresh(Duration delay, void Function() refresh) =>
      _wakeUp.schedule(delay, refresh);
  bool get hasViewer => _accountId.isNotEmpty;
  final _hiddenBeacons = <String>{};
  void updateHiddenBeacons(Set<String> ids) {
    _hiddenBeacons
      ..clear()
      ..addAll(ids);
  }

  final _visibilityChanges = StreamController<bool>.broadcast();
  final _leases = <_StoreLease>{};
  final _accountReady = Completer<void>();

  var _state = ConstellationFieldStoreState(
    field: null,
    coveredRevision: ConstellationAnchorRevision.zero,
    generation: 0,
  );
  var _accountId = '';
  var _params = const ConstellationProjectionParams();
  var _paramsGeneration = 0;
  var _browserVisible = true;
  var _wasVisible = false;

  /// A trigger arrived while nothing could fetch; refresh once when shown.
  var _staleWhileHidden = false;

  WakeUpHandle? _timer;
  DateTime? _dueAt;
  DateTime? _lastFullAt;
  DateTime? _retryNotBefore;
  _FullFlight? _fullInFlight;
  var _queued = false;
  var _queuedUrgent = false;
  var _fullReadSeq = 0;
  var _lastAppliedReadSeq = 0;
  Future<void>? _anchorsInFlight;
  var _anchorsQueued = false;

  /// Newest revision among queued anchor hints, and whether any queued hint
  /// carried none; judged against coverage once the read in flight settles.
  BigInt? _queuedHintRevision;
  var _queuedHintUnreadable = false;

  /// Viewer relations and Requests learned outside a FULL (#672, #671),
  /// re-applied over every FULL that started before they were learned.
  final _heldRelations = <String, _HeldRelation>{};
  final _heldRequests = <String, _HeldRequest>{};
  final _heldSharedPhantomHides = <String, int>{};

  /// Snapshots for «Hide from Field» so list «Show» can restore without refetch.
  final _restorableHideSnapshots = <String, ConstellationFieldHideSnapshot>{};
  var _relationTick = 0;

  /// Most Requests added between two FULLs (#671); more wait for the FULL.
  static const maxHeldRequests = 50;

  /// Beacons the viewer muted locally (#256); suppresses unread bumps from
  /// room message invalidations.
  final _mutedBeaconIds = <String>{};

  /// Pending account-owned replays a catch-up read must wait for, if any.
  Future<void>? Function()? _catchUpHold;

  /// Pending anchor write whose realtime echo may precede its acknowledgement.
  Future<void>? Function()? _anchorHintHold;

  Stream<ConstellationFieldStoreState> get changes => _changes.stream;

  /// Effective visibility across the browser tab and the screen leases.
  Stream<bool> get visibilityChanges => _visibilityChanges.stream;

  ConstellationFieldStoreState get current => _state;
  ConstellationProjectionParams get projectionParams => _params;

  /// Settle operation slots, then merge the acknowledged rows (ARCH 5.3).
  ///
  /// Executed OK upserts replace their anchor row and bring the record
  /// captured at grab time; executed deletes drop the row and its record.
  /// Replayed and rejected results merge nothing, nor does an ack for
  /// obsolete [params]. Coverage advances only when the batch directly
  /// followed the covered revision.
  void settle(
    ConstellationAnchorApplyResult result,
    void Function() settleSlots, {
    ConstellationProjectionParams? params,
    Iterable<ConstellationPerson> capturedPeers = const [],
    Iterable<ConstellationRequest> capturedRequests = const [],
  }) {
    settleSlots();
    if (params != null && params != _params) return;
    final field =
        _state.field ??
        ConstellationField(
          loadedAt: _clock.now(),
          context: _params.context,
        );
    final held = field.resolvedAnchorProjection;
    final anchors = {for (final a in held.anchors) a.target: a};
    final peers = {for (final p in held.pinnedPeers) p.id: p};
    final requests = {for (final r in held.pinnedRequests) r.id: r};
    final peerRecords = {for (final p in capturedPeers) p.id: p};
    final requestRecords = {for (final r in capturedRequests) r.id: r};
    final covered = _state.coveredRevision;
    for (final op in result.results) {
      if (op.status != ConstellationAnchorOpStatus.ok || op.replayed) continue;
      // A projection already newer than this write holds its outcome, or
      // what replaced it (a reset on another device, #251): a late
      // acknowledgement must not bring a removed anchor back.
      final written = op.resultingTargetRevision;
      if (written != null && written.compareTo(covered) <= 0) continue;
      final anchor = op.anchor;
      final target = anchor?.target ?? op.target;
      if (target == null) continue;
      if (anchor == null) {
        anchors.remove(target);
        switch (target.kind) {
          case ConstellationAnchorTargetKind.person:
            peers.remove(target.id);
          case ConstellationAnchorTargetKind.beacon:
            requests.remove(target.id);
          case ConstellationAnchorTargetKind.phantom:
            break;
        }
        continue;
      }
      anchors[target] = anchor;
      switch (target.kind) {
        case ConstellationAnchorTargetKind.person:
          final record = peerRecords[target.id];
          if (record != null) peers[target.id] = record;
        case ConstellationAnchorTargetKind.beacon:
          final record = requestRecords[target.id];
          if (record != null) requests[target.id] = record;
        case ConstellationAnchorTargetKind.phantom:
          break;
      }
    }
    final advance =
        result.beforeRevision.compareTo(_state.coveredRevision) == 0;
    _emit(
      ConstellationFieldStoreState(
        field: keepUnpinnedRequests(
          field.copyWith(
            anchorProjection: ConstellationAnchorProjection(
              revision: advance ? result.afterRevision : held.revision,
              anchors: anchors.values.toList(growable: false),
              pinnedPeers: peers.values.toList(growable: false),
              pinnedRequests: requests.values.toList(growable: false),
              supportPeers: held.supportPeers,
              supportEdges: held.supportEdges,
              serverFilteredBeaconIds: held.serverFilteredBeaconIds,
              serverFilteredBeaconCount: held.serverFilteredBeaconCount,
            ),
          ),
          before: held.pinnedRequests,
        ),
        coveredRevision: advance
            ? result.afterRevision
            : _state.coveredRevision,
        generation: _state.generation,
      ),
    );
  }

  /// A reset (#251) removed every anchor of the account at [revision]: the
  /// held projection empties, and a FULL read brings back what only pins kept
  /// on the field. A projection already newer than the reset is kept; the
  /// anchor hint path settles it.
  void applyReset(ConstellationAnchorRevision revision) {
    final field = _state.field;
    if (field == null || revision.compareTo(_state.coveredRevision) < 0) {
      return;
    }
    _emit(
      ConstellationFieldStoreState(
        field: keepUnpinnedRequests(
          field.copyWith(
            anchorProjection: ConstellationAnchorProjection(
              revision: revision,
              anchors: const [],
              pinnedPeers: const [],
              pinnedRequests: const [],
              supportPeers: const [],
              supportEdges: const [],
              serverFilteredBeaconIds: const [],
              serverFilteredBeaconCount: 0,
            ),
          ),
          before: field.resolvedAnchorProjection.pinnedRequests,
        ),
        coveredRevision: revision,
        generation: _state.generation,
      ),
    );
    // Not the screen's own load: a failed read keeps the reset projection.
    unawaited(requestRefresh(ConstellationRefreshReason.catchUp));
  }

  /// Defer the catch-up read until the writer's replay has been dispatched.
  // ignore: use_setters_to_change_properties -- a hook, not a property
  void holdCatchUpReads(Future<void>? Function()? hold) => _catchUpHold = hold;

  /// Judge queued anchor hints only after the writer's apply in flight settles.
  // ignore: use_setters_to_change_properties -- a hook, not a property
  void holdAnchorHints(Future<void>? Function()? hold) =>
      _anchorHintHold = hold;

  /// Whether a read may run now: an account is set and a field is shown.
  bool get canFetch => _canFetch;

  /// The account the field belongs to (the viewer), or empty.
  String get accountId => _accountId;

  /// The current time on the store's clock, for presence that depends on time
  /// passing rather than on when the field was read.
  DateTime nowUtc() => _clock.now().toUtc();

  /// Take before a targeted read; stamp its result with it.
  ConstellationFieldReadMark readMark() => ConstellationFieldReadMark._(
    generation: _state.generation,
    paramsGeneration: _paramsGeneration,
    fullReadSeq: _fullReadSeq,
    tick: ++_relationTick,
  );

  /// The viewer's own acknowledged trust write to [personId] (#672): patched
  /// into the field at once, no read. A person not on the field yet has no
  /// node to patch; trusting them asks for one urgent FULL.
  void applyOwnTrust(String personId, {required bool trusts}) {
    if (_accountId.isEmpty || personId == _accountId) return;
    final field = _state.field;
    if (field != null &&
        trusts &&
        !constellationFieldHasPerson(field, personId)) {
      unawaited(requestRefresh(ConstellationRefreshReason.realtime));
      return;
    }
    applyRelations([
      ConstellationViewerRelation(personId: personId, viewerTrusts: trusts),
    ], readMark());
  }

  /// Opening a person on the Field clears their «new» highlight at once (#898).
  void applyAcknowledgedNew(Iterable<String> peerIds) {
    final field = _state.field;
    if (field == null || _accountId.isEmpty) {
      return;
    }
    final patched = patchAcknowledgedNew(field, peerIds);
    if (identical(patched, field)) {
      return;
    }
    _emit(
      ConstellationFieldStoreState(
        field: patched,
        coveredRevision: _state.coveredRevision,
        generation: _state.generation,
      ),
    );
  }

  /// Opening a Request or Post from the Field clears unread at once (#256).
  void applyOpenedFieldBeacon(String beaconId) {
    final field = _state.field;
    if (field == null || beaconId.isEmpty) {
      return;
    }
    final patched = patchFieldBeaconHasUnread(
      field,
      beaconId,
      hasUnread: false,
    );
    if (identical(patched, field)) {
      return;
    }
    _emit(
      ConstellationFieldStoreState(
        field: patched,
        coveredRevision: _state.coveredRevision,
        generation: _state.generation,
      ),
    );
  }

  /// Snapshot of a Request or Post before «Hide from Field» removes it (#255).
  ConstellationFieldHideSnapshot? hideSnapshotForBeacon(String beaconId) {
    final field = _state.field;
    if (field == null || beaconId.isEmpty) {
      return null;
    }
    return snapshotFieldHide(field, beaconId: beaconId);
  }

  /// Optimistically removes a Request or Post from the loaded field (#255).
  void applyFieldHide(String beaconId) {
    final field = _state.field;
    if (field == null || beaconId.isEmpty) {
      return;
    }
    final snapshot = snapshotFieldHide(field, beaconId: beaconId);
    if (snapshot != null) {
      _restorableHideSnapshots[beaconId] = snapshot;
    }
    _heldRequests.remove(beaconId);
    final patched = removeFieldBeacon(field, beaconId: beaconId);
    if (identical(patched, field)) {
      return;
    }
    _emit(
      ConstellationFieldStoreState(
        field: patched,
        coveredRevision: _state.coveredRevision,
        generation: _state.generation,
      ),
    );
  }

  /// Restores a Request or Post after undo or a failed hide (#255).
  void restoreFieldHide(ConstellationFieldHideSnapshot snapshot) {
    final field = _state.field;
    if (field == null) {
      return;
    }
    final beaconId = snapshot.request?.id ?? snapshot.post?.id;
    if (beaconId != null) {
      _restorableHideSnapshots.remove(beaconId);
    }
    final patched = reinsertFieldHide(field, snapshot);
    if (identical(patched, field)) {
      return;
    }
    _emit(
      ConstellationFieldStoreState(
        field: patched,
        coveredRevision: _state.coveredRevision,
        generation: _state.generation,
      ),
    );
  }

  ConstellationFieldHideSnapshot? takeRestorableHideSnapshot(String beaconId) {
    return _restorableHideSnapshots.remove(beaconId);
  }

  /// Apply a saved hide and carry it over any FULL already in flight.
  void applySharedPhantomHide(String phantomId) {
    _heldSharedPhantomHides[phantomId] = _fullReadSeq;
    _emitHeld();
  }

  /// A successful mute mutation for a beacon on the Field (#256).
  void noteBeaconMuted(String beaconId) {
    if (beaconId.isEmpty || !_mutedBeaconIds.add(beaconId)) {
      return;
    }
    applyOpenedFieldBeacon(beaconId);
  }

  /// A successful unmute mutation (#256).
  void noteBeaconUnmuted(String beaconId) {
    _mutedBeaconIds.remove(beaconId);
  }

  /// Relations read for [mark] (#672). Ignored when a FULL that started after
  /// [mark] has landed already (it is at least as new), and per direction
  /// when something newer was learned meanwhile.
  void applyRelations(
    Iterable<ConstellationViewerRelation> relations,
    ConstellationFieldReadMark mark,
  ) {
    if (mark.generation != _state.generation ||
        _accountId.isEmpty ||
        _lastAppliedReadSeq > mark.fullReadSeq) {
      return;
    }
    var changed = false;
    var removedTier1 = false;
    for (final relation in relations) {
      if (relation.personId == _accountId) continue;
      removedTier1 |=
          relation.viewerTrusts == false &&
          _hasTier1Edge(_accountId, relation.personId);
      final held = _heldRelations.putIfAbsent(
        relation.personId,
        _HeldRelation.new,
      );
      changed |= held.learn(relation, mark);
    }
    if (changed) _emitHeld();
    // Who the viewer can see follows a withdrawn trust: one spaced FULL.
    if (removedTier1) _schedule(spacing: _trustRemovalSpacing);
  }

  bool _hasTier1Edge(String src, String dst) =>
      _state.field?.edges.any(
        (e) => e.src == src && e.dst == dst && e.tier == 1,
      ) ??
      false;

  /// Requests read for [mark] (#671): added to the field until a FULL that
  /// started after [mark] lands. Ignored for an obsolete params binding, and
  /// when the field is at its Request cap (a FULL would not add them either)
  /// or already holds [maxHeldRequests] of them.
  void addRequests(
    Iterable<ConstellationRequest> requests,
    ConstellationFieldReadMark mark,
  ) {
    if (mark.generation != _state.generation ||
        mark.paramsGeneration != _paramsGeneration ||
        _lastAppliedReadSeq > mark.fullReadSeq ||
        (_state.field?.requestsCapped ?? false)) {
      return;
    }
    var changed = false;
    for (final request in requests) {
      if (_heldRequests.length >= maxHeldRequests &&
          !_heldRequests.containsKey(request.id)) {
        break;
      }
      _heldRequests[request.id] = _HeldRequest(request, mark.fullReadSeq);
      changed = true;
    }
    if (changed) _emitHeld();
  }

  void _emitHeld() {
    final field = _state.field;
    if (field == null) return;
    final patched = _withHeld(field);
    if (identical(patched, field)) return;
    _emit(
      ConstellationFieldStoreState(
        field: patched,
        coveredRevision: _state.coveredRevision,
        generation: _state.generation,
      ),
    );
  }

  /// [field] with every held change applied.
  ConstellationField _withHeld(ConstellationField field) {
    var result = field;
    if (_heldRelations.isNotEmpty) {
      result = patchViewerRelations(
        result,
        viewerId: _accountId,
        relations: [
          for (final entry in _heldRelations.entries)
            entry.value.asRelation(entry.key),
        ],
      );
    }
    if (_heldRequests.isNotEmpty) {
      result = addFieldRequests(result, [
        for (final held in _heldRequests.values) held.request,
      ]);
    }
    if (_heldSharedPhantomHides.isNotEmpty &&
        result.foreignPhantoms.any(
          (phantom) => _heldSharedPhantomHides.containsKey(phantom.id),
        )) {
      result = result.copyWith(
        foreignPhantoms: [
          for (final phantom in result.foreignPhantoms)
            if (!_heldSharedPhantomHides.containsKey(phantom.id)) phantom,
        ],
      );
    }
    return result;
  }

  /// A FULL that started as read [readSeq] supersedes everything learned
  /// before it started.
  void _releaseHeldBefore(int readSeq) {
    _heldRelations.removeWhere((_, held) => held.releaseBefore(readSeq));
    _heldRequests.removeWhere((_, held) => held.fullReadSeq < readSeq);
    _heldSharedPhantomHides.removeWhere(
      (_, heldReadSeq) => heldReadSeq < readSeq,
    );
  }

  /// The value [visibilityChanges] last reported, or would report now.
  bool get isVisible => _browserVisible && _leases.any((l) => l.visible);

  bool get _canFetch => _accountId.isNotEmpty && isVisible;

  StoreLease lease() {
    final lease = _StoreLease(this);
    _leases.add(lease);
    _onVisibilityChanged();
    return lease;
  }

  /// Browser-tab visibility.
  void setVisible(bool visible) {
    _browserVisible = visible;
    _onVisibilityChanged();
  }

  void setMembershipFilters(ConstellationFieldMembershipFilters filters) {
    setProjectionParams(_params.copyWith(membershipFilters: filters));
  }

  void setProjectionParams(ConstellationProjectionParams params) {
    if (params == _params) {
      return;
    }
    _params = params;
    _paramsGeneration++;
    // Requests read under the previous filters may not belong any more.
    _heldRequests.clear();
    // Anchors held were computed for the previous params binding.
    if (_state.coveredRevision.compareTo(ConstellationAnchorRevision.zero) !=
        0) {
      _emit(
        ConstellationFieldStoreState(
          field: _state.field,
          coveredRevision: ConstellationAnchorRevision.zero,
          generation: _state.generation,
        ),
      );
    }
    _cancelTimer();
    _queued = false;
    _queuedUrgent = false;
    _lastFullAt = null;
    _retryNotBefore = null;
    _schedule();
  }

  Future<void> requestRefresh(ConstellationRefreshReason reason) async {
    await _accountReady.future;
    if (reason == ConstellationRefreshReason.resume ||
        reason == ConstellationRefreshReason.catchUp) {
      _hideInvalidations.add(null);
    }
    if (!_canFetch) {
      _markStale();
      return Future<void>.value();
    }
    if (reason == ConstellationRefreshReason.load) {
      // The screen's own load learns why the read failed, so it can say so
      // and retry (#1110); background refreshes keep the last field.
      final failure = await _dispatch();
      if (failure != null) {
        Error.throwWithStackTrace(failure.error, failure.stackTrace);
      }
      return;
    }
    if (reason == ConstellationRefreshReason.localWrite) {
      await _fullInFlight?.future;
      await _dispatch();
      return;
    }
    if (reason == ConstellationRefreshReason.resume ||
        reason == ConstellationRefreshReason.catchUp) {
      await _dispatch();
      return;
    }
    _schedule(urgent: reason != ConstellationRefreshReason.lazyRealtime);
    return Future<void>.value();
  }

  Future<void> dispose() async {
    _cancelTimer();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _hideInvalidations.close();
    await _changes.close();
    await _visibilityChanges.close();
  }

  Future<void> _onCatchUp(int generation) async {
    // Writers hearing the same catch-up register their replay first.
    await Future<void>.value();
    final hold = _catchUpHold?.call();
    if (hold != null) await hold;
    if (generation == _state.generation) {
      await requestRefresh(ConstellationRefreshReason.catchUp);
    }
  }

  void _emit(ConstellationFieldStoreState state) {
    var next = state;
    final field = state.field;
    if (!phantomsEnabled && field != null) {
      final projection = field.anchorProjection;
      final visibleProjection = projection?.withoutPhantomAnchors();
      final hasMerges = field.peers.any((peer) => peer.mergedPhantom != null);
      if (field.phantoms.isNotEmpty ||
          field.foreignPhantoms.isNotEmpty ||
          field.linkHints.isNotEmpty ||
          hasMerges ||
          !identical(visibleProjection, projection)) {
        next = ConstellationFieldStoreState(
          field: field.copyWith(
            phantoms: const [],
            foreignPhantoms: const [],
            linkHints: const [],
            peers: hasMerges
                ? [
                    for (final peer in field.peers)
                      if (peer.mergedPhantom != null)
                        peer.copyWith(mergedPhantom: null)
                      else
                        peer,
                  ]
                : field.peers,
            anchorProjection: visibleProjection,
          ),
          coveredRevision: state.coveredRevision,
          generation: state.generation,
        );
      }
    }
    // A FULL or targeted read may have started before the hide command.
    var visible = next.field;
    if (visible != null && _hiddenBeacons.isNotEmpty) {
      final ids = {
        for (final entry in visible.requests) entry.id,
        for (final entry in visible.resolvedAnchorProjection.pinnedRequests)
          entry.id,
        for (final entry in visible.posts) entry.id,
        for (final anchor in visible.resolvedAnchorProjection.anchors)
          if (anchor.target.kind == ConstellationAnchorTargetKind.beacon)
            anchor.target.id,
        for (final web in visible.memberWebs) web.beaconId,
      };
      for (final id in ids.intersection(_hiddenBeacons)) {
        visible = removeFieldBeacon(visible!, beaconId: id);
      }
      if (!identical(visible, next.field)) {
        next = ConstellationFieldStoreState(
          field: visible,
          generation: next.generation,
          coveredRevision: next.coveredRevision,
        );
      }
    }
    _state = next;
    if (!_changes.isClosed) {
      _changes.add(next);
    }
  }

  void _onAccountChanged(String accountId) {
    if (!_accountReady.isCompleted) _accountReady.complete();
    if (accountId == _accountId) {
      return;
    }
    _accountId = accountId;
    _params = const ConstellationProjectionParams();
    _paramsGeneration++;
    _heldRelations.clear();
    _heldRequests.clear();
    _heldSharedPhantomHides.clear();
    _hiddenBeacons.clear();
    _restorableHideSnapshots.clear();
    _mutedBeaconIds.clear();
    _cancelTimer();
    _queued = false;
    _queuedUrgent = false;
    _staleWhileHidden = false;
    _lastFullAt = null;
    _retryNotBefore = null;
    _fullInFlight = null;
    _emit(
      ConstellationFieldStoreState(
        field: null,
        coveredRevision: ConstellationAnchorRevision.zero,
        generation: _state.generation + 1,
      ),
    );
    _hideInvalidations.add(null);
  }

  void _onVisibilityChanged() {
    final visible = isVisible;
    if (visible == _wasVisible) {
      return;
    }
    _wasVisible = visible;
    if (!_visibilityChanges.isClosed) _visibilityChanges.add(visible);
    if (!visible) {
      if (_timer != null) {
        _markStale();
      }
      _cancelTimer();
      return;
    }
    final last = _lastFullAt;
    final lazyWindowElapsed =
        last != null &&
        !_clock.now().isBefore(last.add(kLazyFieldRefreshInterval));
    if (_staleWhileHidden || lazyWindowElapsed) {
      _staleWhileHidden = false;
      unawaited(_dispatch());
    }
  }

  void _markStale() {
    if (_accountId.isNotEmpty) {
      _staleWhileHidden = true;
    }
  }

  void _onFieldChange(RealtimeEntityChange change) {
    final field = _state.field;
    final fieldBeaconIds = {
      ...?field?.requests.map((r) => r.id),
      ...?field?.posts.map((p) => p.id),
      ...?field?.resolvedAnchorProjection.pinnedRequests.map((r) => r.id),
    };
    final onField = fieldBeaconIds.contains(change.aggregateId);
    if (onField && field != null) {
      final patched = patchFieldHasUnreadFromRealtime(
        field,
        change,
        viewerId: _accountId,
        isBeaconMuted: _mutedBeaconIds.contains,
      );
      if (patched != null) {
        _emit(
          ConstellationFieldStoreState(
            field: patched,
            coveredRevision: _state.coveredRevision,
            generation: _state.generation,
          ),
        );
      }
      if (change.kind == RealtimeEntityKind.roomMessage ||
          change.kind == RealtimeEntityKind.roomSeen) {
        return;
      }
    }
    _schedule(
      urgent: switch (change.kind) {
        RealtimeEntityKind.constellationField =>
          // Global hints include Dashboard reads from our other devices.
          RealtimeSyncCase.isBlockMarker(change) &&
              change.actorUserId == _accountId,
        RealtimeEntityKind.roomMessage ||
        RealtimeEntityKind.roomSeen => onField,
        _ => true,
      },
    );
  }

  void _onAnchorChange(RealtimeEntityChange change) {
    if (_accountId.isEmpty || change.aggregateId != _accountId) {
      return;
    }
    if (!_canFetch) {
      _markStale();
      return;
    }
    final revision = change.revision;
    if (revision != null && revision <= _state.coveredRevision.value) {
      return;
    }
    if (revision == null) {
      _queuedHintUnreadable = true;
    } else if (_queuedHintRevision == null || revision > _queuedHintRevision!) {
      _queuedHintRevision = revision;
    }
    _anchorsQueued = true;
    unawaited(
      _anchorsInFlight ??= _runAnchorsRefresh().whenComplete(
        () => _anchorsInFlight = null,
      ),
    );
  }

  /// Coalesces realtime-driven FULL refreshes: one refresh per window, never
  /// sooner than [_urgentSpacing] after the previous read (or
  /// [kLazyFieldRefreshInterval] for changes that do not touch the field).
  /// A pending refresh is only ever moved earlier, so a steady event stream
  /// cannot postpone it forever.
  void _schedule({
    bool urgent = true,
    bool immediate = false,
    Duration? spacing,
  }) {
    if (!_canFetch) {
      _markStale();
      return;
    }
    if (_fullInFlight?.paramsGeneration == _paramsGeneration) {
      _queued = true;
      _queuedUrgent |= urgent;
      return;
    }
    final now = _clock.now();
    final gap =
        spacing ??
        (urgent
            ? _urgentSpacing
            : kLazyFieldRefreshInterval +
                  Duration(milliseconds: _accountId.hashCode.abs() % 3001));
    final last = _lastFullAt;
    var dueAt = immediate ? now : now.add(_debounce);
    if (!immediate && last != null && last.add(gap).isAfter(dueAt)) {
      dueAt = last.add(gap);
    }
    final retryNotBefore = _retryNotBefore;
    if (retryNotBefore != null && retryNotBefore.isAfter(dueAt)) {
      dueAt = retryNotBefore;
    }
    final pending = _dueAt;
    if (_timer != null && pending != null && !pending.isAfter(dueAt)) {
      return;
    }
    _timer?.cancel();
    _dueAt = dueAt;
    _timer = _wakeUp.schedule(dueAt.difference(now), () {
      _timer = null;
      _dueAt = null;
      if (_canFetch) {
        // Coalesce queued hints before starting the deadline's FULL.
        unawaited(Future<void>.microtask(_dispatch));
      } else {
        _markStale();
      }
    });
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
    _dueAt = null;
  }

  /// Completes with the FULL read's failure, or null.
  Future<_FullFailure?> _dispatch() {
    if (!_canFetch) {
      _markStale();
      return Future<_FullFailure?>.value();
    }
    final busy = _fullInFlight;
    if (busy != null && busy.paramsGeneration == _paramsGeneration) {
      return busy.future;
    }
    final retryNotBefore = _retryNotBefore;
    if (retryNotBefore != null && _clock.now().isBefore(retryNotBefore)) {
      _schedule(immediate: true);
      return Future<_FullFailure?>.value();
    }
    _cancelTimer();
    return _startFull();
  }

  Future<_FullFailure?> _startFull() {
    final generation = _state.generation;
    final params = _params;
    final paramsGeneration = _paramsGeneration;
    final readSeq = ++_fullReadSeq;
    _lastFullAt = _clock.now();
    final flight = _FullFlight(paramsGeneration);
    flight.future =
        _runFull(
          generation,
          params,
          paramsGeneration,
          readSeq,
        ).whenComplete(() {
          if (!identical(_fullInFlight, flight)) {
            return;
          }
          _fullInFlight = null;
          if (_queued) {
            final urgent = _queuedUrgent;
            _queued = false;
            _queuedUrgent = false;
            _schedule(urgent: urgent, immediate: _retryNotBefore != null);
          }
        });
    _fullInFlight = flight;
    return flight.future;
  }

  /// Completes with the read's failure, or null once applied (or superseded).
  Future<_FullFailure?> _runFull(
    int generation,
    ConstellationProjectionParams params,
    int paramsGeneration,
    int readSeq,
  ) async {
    try {
      final field = await _repository.fetch(
        membershipFilters: params.membershipFilters,
      );
      if (generation != _state.generation ||
          paramsGeneration != _paramsGeneration ||
          readSeq < _lastAppliedReadSeq) {
        return null;
      }
      _lastAppliedReadSeq = readSeq;
      _retryNotBefore = null;
      _releaseHeldBefore(readSeq);
      // FULL freshness follows read order; the anchor layer only follows
      // anchor revision.
      final incoming = field.resolvedAnchorProjection.revision;
      final adoptAnchors = incoming.compareTo(_state.coveredRevision) >= 0;
      _emit(
        ConstellationFieldStoreState(
          field: _withHeld(
            adoptAnchors
                ? field
                // The held anchors are newer: a Request this older read still
                // has pinned (and so left out of its Requests) but the held
                // projection no longer anchors stays on the field (#673).
                : keepUnpinnedRequests(
                    field.copyWith(
                      anchorProjection: _state.field?.anchorProjection,
                    ),
                    before: field.resolvedAnchorProjection.pinnedRequests,
                  ),
          ),
          coveredRevision: adoptAnchors ? incoming : _state.coveredRevision,
          generation: generation,
        ),
      );
      return null;
    } on Object catch (error, stackTrace) {
      // A loader reading in parallel wraps the rejection in a ParallelWaitError.
      final failure = unwrapRetryLater(error);
      if (failure is RemoteApiRetryLaterException &&
          generation == _state.generation &&
          paramsGeneration == _paramsGeneration) {
        _retryNotBefore = _clock.now().add(failure.retryAfter);
        _queued = true;
        logger.warning('Constellation FULL refresh failed', error, stackTrace);
        // Not a failed load: the store retries it after the server's delay.
        return null;
      }
      logger.warning('Constellation FULL refresh failed', error, stackTrace);
      if (generation != _state.generation ||
          paramsGeneration != _paramsGeneration) {
        // Superseded: the read is no longer anyone's load.
        return null;
      }
      return (error: error, stackTrace: stackTrace);
    }
  }

  Future<void> _runAnchorsRefresh() async {
    while (_anchorsQueued) {
      // A FULL in flight reads the anchors too; judge hints once it settles.
      final full = _fullInFlight;
      if (full != null && full.paramsGeneration == _paramsGeneration) {
        await full.future;
      }
      // An own write's echo beats its ack; the ack's settle() covers it.
      for (
        var hold = _anchorHintHold?.call();
        hold != null;
        hold = _anchorHintHold?.call()
      ) {
        await hold;
      }
      _anchorsQueued = false;
      final hinted = _queuedHintRevision;
      final unreadable = _queuedHintUnreadable;
      _queuedHintRevision = null;
      _queuedHintUnreadable = false;
      if (!_canFetch) {
        _markStale();
        return;
      }
      if (!unreadable &&
          hinted != null &&
          hinted <= _state.coveredRevision.value) {
        continue;
      }
      final generation = _state.generation;
      final params = _params;
      final paramsGeneration = _paramsGeneration;
      try {
        final field = await _repository.fetch(
          membershipFilters: params.membershipFilters,
          projection: ConstellationProjection.anchors,
        );
        if (generation != _state.generation ||
            paramsGeneration != _paramsGeneration) {
          // A FULL still pending for the new params reads the anchors too.
          if (generation == _state.generation && _timer != null) {
            _anchorsQueued = false;
          }
          continue;
        }
        _applyAnchors(field.resolvedAnchorProjection);
      } on Object catch (error, stackTrace) {
        logger.warning(
          'Constellation ANCHORS refresh failed',
          error,
          stackTrace,
        );
      }
    }
  }

  void _applyAnchors(ConstellationAnchorProjection projection) {
    final field =
        _state.field ??
        ConstellationField(
          loadedAt: _clock.now(),
          context: _params.context,
        );
    if (projection.revision.compareTo(_state.coveredRevision) < 0) {
      return;
    }
    _emit(
      ConstellationFieldStoreState(
        field: _withHeld(
          keepUnpinnedRequests(
            field.copyWith(anchorProjection: projection),
            before: field.resolvedAnchorProjection.pinnedRequests,
          ),
        ),
        coveredRevision: projection.revision,
        generation: _state.generation,
      ),
    );
  }
}

/// One person's relation learned outside a FULL; each direction keeps the
/// read it came from.
final class _HeldRelation {
  bool? viewerTrusts;
  bool? trustsViewer;
  var _viewerTick = -1;
  var _trustsTick = -1;
  var _viewerFullSeq = 0;
  var _trustsFullSeq = 0;

  /// Takes the known directions of [relation] unless something newer than
  /// [mark] is held already. Whether anything changed.
  bool learn(
    ConstellationViewerRelation relation,
    ConstellationFieldReadMark mark,
  ) {
    var changed = false;
    final viewer = relation.viewerTrusts;
    if (viewer != null && mark.tick > _viewerTick) {
      changed |= viewerTrusts != viewer;
      viewerTrusts = viewer;
      _viewerTick = mark.tick;
      _viewerFullSeq = mark.fullReadSeq;
    }
    final trusts = relation.trustsViewer;
    if (trusts != null && mark.tick > _trustsTick) {
      changed |= trustsViewer != trusts;
      trustsViewer = trusts;
      _trustsTick = mark.tick;
      _trustsFullSeq = mark.fullReadSeq;
    }
    return changed;
  }

  /// Forgets directions learned before FULL [readSeq] started; whether
  /// nothing is left.
  bool releaseBefore(int readSeq) {
    if (viewerTrusts != null && _viewerFullSeq < readSeq) {
      viewerTrusts = null;
    }
    if (trustsViewer != null && _trustsFullSeq < readSeq) {
      trustsViewer = null;
    }
    return viewerTrusts == null && trustsViewer == null;
  }

  ConstellationViewerRelation asRelation(String personId) =>
      ConstellationViewerRelation(
        personId: personId,
        viewerTrusts: viewerTrusts,
        trustsViewer: trustsViewer,
      );
}

final class _HeldRequest {
  const _HeldRequest(this.request, this.fullReadSeq);

  final ConstellationRequest request;
  final int fullReadSeq;
}

/// A FULL read that could not be applied.
typedef _FullFailure = ({Object error, StackTrace stackTrace});

final class _FullFlight {
  _FullFlight(this.paramsGeneration);

  final int paramsGeneration;

  /// The read's failure, or null.
  late final Future<_FullFailure?> future;
}

final class _StoreLease implements StoreLease {
  _StoreLease(this._store);

  final ConstellationFieldStoreCase _store;

  bool visible = true;

  @override
  void setVisible(bool visible) {
    if (!_store._leases.contains(this)) {
      return;
    }
    this.visible = visible;
    _store._onVisibilityChanged();
  }

  @override
  void dispose() {
    if (_store._leases.remove(this)) {
      _store._onVisibilityChanged();
    }
  }
}
