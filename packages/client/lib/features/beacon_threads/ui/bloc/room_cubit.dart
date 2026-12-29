import 'dart:async';
import 'dart:convert';

import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart'
    show BeaconFactOrigin;
import 'package:tentura/features/beacon_threads/domain/exception/now_line_changed_exception.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_root/domain/entity/localizable.dart';
import 'package:tentura_root/domain/plan/plan.dart' as plan_model;
import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/features/beacon_lobby/domain/entity/beacon_lobby.dart';
import 'package:tentura/domain/entity/beacon_room_state.dart';
import 'package:tentura/domain/entity/coordination_item.dart';
import 'package:tentura/domain/entity/quoted_fact.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/entity/room_baton_data.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_message_mention_span.dart';
import 'package:tentura/domain/entity/room_poll_data.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/domain/entity/room_read_watermark.dart';
import 'package:tentura/domain/util/beacon_pinned_facts.dart';
import 'package:tentura/domain/util/burst_coalescer.dart';
import 'package:tentura/features/beacon_plan/domain/use_case/beacon_plan_case.dart';
import 'package:tentura/features/beacon_plan/domain/exception/beacon_plan_exceptions.dart';
import 'package:tentura/features/beacon_plan/ui/bloc/plan_edit_state.dart'
    show PlanLimits;
import 'package:tentura/domain/port/network_reachability_port.dart';
import 'package:tentura/domain/port/unsaved_changes_guard_port.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';

import '../../data/service/beacon_room_composer_draft_store.dart';
import 'package:tentura/ui/bloc/state_base.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';

import '../../domain/coordination_item_room_sync.dart';
import '../../domain/entity/baton_select_result.dart';
import '../../domain/entity/beacon_room_invalidation.dart';
import '../../domain/entity/room_composer_intent.dart';
import '../../domain/entity/committed_mention.dart';
import '../../domain/entity/request_thread.dart';
import '../../domain/room_read_watermark_store.dart';
import '../../domain/entity/room_seen_outcome.dart';
import '../../domain/entity/room_typing_signal.dart';
import '../../domain/exception/beacon_fact_already_pinned_exception.dart';
import '../../domain/room_host.dart';
import '../../domain/exception/beacon_fact_card_exceptions.dart';
import '../../domain/use_case/beacon_threads_case.dart';
import '../../domain/use_case/room_send_outbox.dart';
import '../message/baton_plan_step_messages.dart';
import '../message/beacon_room_fact_messages.dart';
import '../message/discussion_read_only_message.dart';
import '../util/room_reply_excerpt.dart';
import 'fact_picker_cubit.dart';
import 'room_message_reaction_local.dart';
import 'room_state.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

export '../../domain/entity/baton_select_result.dart';
export 'room_state.dart';

enum _RoomRefreshScope { messages, facts, participants, roomState, full }

/// Observations that arrived after the active refresh began (and delete
/// tombstones for that same refresh). Discarded when the refresh ends.
final class _MessageRefreshOverlay {
  final carriedById = <String, RoomMessage>{};
  final deletedIds = <String>{};
}

class RoomCubit extends Cubit<RoomState> {
  RoomCubit({
    required String beaconId,
    String? threadItemId,
    BeaconLobbyAccess? lobbyAccess,
    this._loadQuestionsAccess,
    DateTime? initialUnreadAnchorAt,
    BeaconThreadsCase? beaconRoomCase,
    CoordinationItemRoomSync? coordinationItemRoomSync,
    PresenceRepository? presenceRepository,
    UiEffectPort? effects,
    BeaconPlanCase? planCase,
    String Function()? newPlanStepId,
    this.capabilities = const RoomCapabilities.request(),
    this._focusFactId,
  }) : _case = beaconRoomCase ?? GetIt.I<BeaconThreadsCase>(),
       _reachability = GetIt.I.maybeGet<NetworkReachabilityPort>(),
       _planCaseOverride = planCase,
       _newPlanStepId = newPlanStepId ?? plan_model.newPlanStepId,
       _itemSync =
           coordinationItemRoomSync ?? GetIt.I<CoordinationItemRoomSync>(),
       _presenceRepository =
           presenceRepository ?? GetIt.I<PresenceRepository>(),
       _effects = effects ?? GetIt.I<UiEffectPort>(),
       super(
         RoomState(
           beaconId: beaconId,
           threadItemId: threadItemId,
           lobbyCanPost: lobbyAccess?.canPost,
           unreadAnchorAt: initialUnreadAnchorAt,
           myUserId: GetIt.I<ProfileCubit>().state.profile.id,
           status: const StateIsLoading(),
         ),
       ) {
    _refreshSub = _case.beaconRoomInvalidations.listen(_onRoomInvalidation);
    _catchUpsSub = _case.catchUps.listen(
      (_) {
        // Typing intents sent while the socket was down are lost: a name
        // kept from before would only leave at its expiry.
        _forgetTypists();
        unawaited(_requestRefresh(scope: _RoomRefreshScope.full));
      },
      cancelOnError: false,
    );
    _typingSub = _case.roomTypingSignals.listen(_onTypingSignal);
    _readWatermarkSub = _case.threadReadWatermarkChanges
        .where(
          (key) =>
              key.beaconId == beaconId &&
              key.threadId == (threadItemId ?? RequestThread.generalId),
        )
        .listen((_) => _followReadWatermark());
    if (threadItemId == null) {
      _itemSyncSub = _itemSync.changes
          .where((item) => item.beaconId == beaconId)
          .listen(applyCoordinationItemSnapshot);
    }
    final profile = GetIt.I<ProfileCubit>();
    final sends = _case.roomSends
      ..watchAccount(
        profile,
        state.myUserId,
        () => profile.stream.map((state) => state.profile.id).distinct(),
        clearDrafts: clearAllBeaconRoomComposerDrafts,
      );
    _outbox = sends.attach(this, beaconId, threadItemId);
    _outboxSub = _outbox.changes.listen(_onOutboxUpdate);
    _reachabilitySub = _reachability?.onlineChanges.listen((online) {
      if (online && !_blocksDiscussionWrite && _hasSendAccount) {
        sends.retryOffline(this);
      }
      if (state.outbox case final view?
          when view.isOffline != _isOffline &&
              view.failures.any(
                (failure) => failure.reason == RoomSendFailure.transport,
              )) {
        emit(_withSendView(state));
      }
    });
    _onOutboxUpdate((delivered: null, failed: null, error: null));
    _restoreComposerDraftFromStore();
    unawaited(load());
  }

  void _restoreComposerDraftFromStore() {
    final body = readBeaconRoomComposerDraft(state.beaconId);
    if (body == null || body.isEmpty) return;
    emit(
      state.copyWith(
        composerPrefill: body,
        composerPrefillSeq: state.composerPrefillSeq + 1,
      ),
    );
  }

  void _syncUnsavedLeaveGuard(String text) {
    if (!GetIt.I.isRegistered<UnsavedChangesGuardPort>()) return;
    GetIt.I<UnsavedChangesGuardPort>().setDirty(this, text.trim().isNotEmpty);
  }

  final BeaconThreadsCase _case;
  final Future<BeaconLobbyAccess> Function()? _loadQuestionsAccess;

  /// Request-only fetches this room skips when a capability is off.
  final RoomCapabilities capabilities;

  final CoordinationItemRoomSync _itemSync;

  final PresenceRepository _presenceRepository;

  final UiEffectPort _effects;

  final BeaconPlanCase? _planCaseOverride;

  /// Mints the id of a plan step offered after a baton pick (#479).
  final String Function() _newPlanStepId;

  /// Resolved only when a plan intent fires: most rooms never record one.
  BeaconPlanCase get _planCase =>
      _planCaseOverride ?? GetIt.I<BeaconPlanCase>();

  void _showMessage(LocalizableMessage message) {
    _effects.emit(ShowMessage(message));
  }

  void _showSnackError(Object error) {
    _effects.emit(ShowError(error));
    if (!isClosed) {
      emit(state.copyWith(status: const StateIsSuccess(), loadError: null));
    }
  }

  /// Sync lifecycle from the Request detail host through `ThreadHostCubit`.
  /// Clears an in-progress reply when writes become locked.
  void syncBeaconStatus(BeaconStatus status, {String? authorId}) =>
      _syncLifecycle(
        state.copyWith(
          beaconStatus: status,
          beaconAuthorId: authorId ?? state.beaconAuthorId,
        ),
      );

  /// Sync a Post passing its `expiresAt` (status may still be open), from
  /// the Post's host or its expiry clock. Locks writes like a closed status.
  void syncBeaconExpired(bool expired) =>
      _syncLifecycle(state.copyWith(beaconExpired: expired));

  void _syncLifecycle(RoomState next) {
    if (isClosed) return;
    final clearReply =
        state.canWriteDiscussion &&
        !next.canWriteDiscussion &&
        state.replyTarget != null;
    emit(clearReply ? next.copyWith(replyTarget: null) : next);
  }

  /// Null status → let the server decide (tests / before content load).
  bool get _blocksDiscussionWrite {
    if (state.lobbyCanPost != null) return !state.lobbyCanPost!;
    if (state.beaconExpired) return true;
    final s = state.beaconStatus;
    if (s == null) return false;
    return !s.allowsDiscussionWrites;
  }

  bool get _blocksPlanUpdate {
    final s = state.beaconStatus;
    if (s == null) return false;
    return !s.allowsCoordination || !state.isPlanEditor;
  }

  bool _rejectIfDiscussionReadOnly() {
    if (!_blocksDiscussionWrite) return false;
    _showMessage(const DiscussionReadOnlyMessage());
    return true;
  }

  bool _rejectIfPlanUpdateBlocked() {
    if (!_blocksPlanUpdate) return false;
    _showMessage(const DiscussionPlanUpdateBlockedMessage());
    return true;
  }

  late final StreamSubscription<BeaconRoomInvalidation> _refreshSub;

  late final StreamSubscription<void> _catchUpsSub;

  late final StreamSubscription<RoomTypingSignal> _typingSub;

  late final StreamSubscription<RoomReadWatermarkKey> _readWatermarkSub;

  /// The server relays one typing intent per sender every 3 s, so a typist
  /// who keeps typing is refreshed about that often.
  static const _typingRefreshInterval = Duration(seconds: 3);

  /// A typist stays listed this long without a refresh: past a skipped
  /// relay (6 s between two), short enough that a lost stop does not
  /// leave the name up.
  static const _typingExpiry = Duration(seconds: 8);

  final _typingExpiryTimers = <String, Timer>{};

  /// When the viewer's last typing start was sent; null when not typing.
  DateTime? _typingSentAt;

  void _onTypingSignal(RoomTypingSignal signal) {
    if (isClosed ||
        signal.beaconId != state.beaconId ||
        signal.userId == state.myUserId) {
      return;
    }
    final userId = signal.userId;
    _typingExpiryTimers.remove(userId)?.cancel();
    if (!signal.typing) {
      _dropTypist(userId);
      return;
    }
    _typingExpiryTimers[userId] = Timer(_typingExpiry, () {
      _typingExpiryTimers.remove(userId);
      _dropTypist(userId);
    });
    if (!state.typingUserIds.contains(userId)) {
      _setTypingUsers([...state.typingUserIds, userId]);
    }
  }

  void _dropTypist(String userId) => _setTypingUsers([
    for (final id in state.typingUserIds)
      if (id != userId) id,
  ]);

  void _setTypingUsers(List<String> userIds) {
    if (isClosed || userIds.length == state.typingUserIds.length) return;
    emit(state.copyWith(typingUserIds: userIds));
  }

  void _forgetTypists() {
    for (final timer in _typingExpiryTimers.values) {
      timer.cancel();
    }
    _typingExpiryTimers.clear();
    _setTypingUsers(const []);
  }

  /// The composer's current text, on every edit: tells the room's other
  /// members the viewer is typing (at most once per
  /// [_typingRefreshInterval]) and that they stopped when the text is empty.
  void composerTextChanged(String text) {
    if (!_hasSendAccount) return;
    writeBeaconRoomComposerDraft(beaconId: state.beaconId, body: text);
    _syncUnsavedLeaveGuard(text);
    if (_blocksDiscussionWrite) return;
    if (text.trim().isEmpty) {
      _stopTyping();
      return;
    }
    final sentAt = _typingSentAt;
    final now = DateTime.now();
    if (sentAt != null && now.difference(sentAt) < _typingRefreshInterval) {
      return;
    }
    _typingSentAt = now;
    _case.sendRoomTyping(beaconId: state.beaconId, typing: true);
  }

  void _stopTyping() {
    if (_typingSentAt == null) return;
    _typingSentAt = null;
    _case.sendRoomTyping(beaconId: state.beaconId, typing: false);
  }

  StreamSubscription<CoordinationItem>? _itemSyncSub;

  ({String id, bool allowMissing})? _pendingThreadMessage;
  String? _pendingThreadItemId;

  static const _uuid = Uuid();

  final Set<String> _pendingLocalMessageIds = {};

  late final RoomOutbox _outbox;
  late final StreamSubscription<RoomOutboxUpdate> _outboxSub;
  final NetworkReachabilityPort? _reachability;
  late final StreamSubscription<bool>? _reachabilitySub;

  bool get _isOffline => _reachability?.isOnline == false;
  DateTime? _lastSubmittedAt;

  bool get _hasSendAccount =>
      _outbox.acceptsSendsFrom(GetIt.I<ProfileCubit>().state.profile.id);

  final Map<String, RoomMessage> _deferredOwnPaintByServerId = {};

  _MessageRefreshOverlay? _activeMessageRefreshOverlay;

  final Set<String> _pendingLocalDeleteIds = {};

  static const _kMaxPinnedOffWindow = 20;

  final _pinnedOffWindowMessages = <String, RoomMessage>{};

  /// Wall-clock time of the last bottom-of-list callback (`markReadToBottom`).
  DateTime? _atBottomSince;

  /// Wall-clock time when the newest peer-authored message was first observed.
  DateTime? _lastInboundAt;

  /// Fact to focus after the first fact load (the room route's focus_fact).
  String? _focusFactId;

  /// The unread band is taken once per visit (#528); later refreshes and
  /// read-to-bottom leave it alone.
  bool _unreadBandTaken = false;
  bool _refreshInProgress = false;
  _RoomRefreshScope? _queuedRefreshScope;
  bool _queuedRefreshSilent = true;

  late final _hintRefreshRequests = BurstCoalescer<_RoomRefreshScope>(
    (scopes) => unawaited(
      _requestRefresh(
        scope: scopes.length == 1 ? scopes.single : _RoomRefreshScope.full,
      ),
    ),
  );

  void _onRoomInvalidation(BeaconRoomInvalidation invalidation) {
    if (isClosed || invalidation.beaconId != state.beaconId) return;

    if (invalidation.entityType == BeaconRoomEntityType.roomMessage &&
        invalidation.operation == RealtimeOperation.delete) {
      final id = invalidation.messageId?.trim();
      if (id != null && id.isNotEmpty) {
        _applyConfirmedMessageDelete(id);
      }
      _hintRefreshRequests.request(_RoomRefreshScope.messages);
      return;
    }

    if (invalidation.entityType == BeaconRoomEntityType.roomMessage &&
        invalidation.operation == RealtimeOperation.insert &&
        invalidation.paint != null) {
      final paint = invalidation.paint!;
      if (paint.threadItemId != state.threadItemId) {
        return;
      }
      final message = _case.roomMessageFromPaint(
        paint: paint,
        currentMessages: state.messages,
        participants: state.participants,
      );
      if (message.authorId == state.myUserId &&
          _pendingLocalMessageIds.isNotEmpty) {
        _deferredOwnPaintByServerId[message.id] = message;
        return;
      }
      _activeMessageRefreshOverlay?.carriedById[message.id] = message;
      _mergePaintedMessage(message);
      return;
    }

    if (invalidation.entityType == BeaconRoomEntityType.roomSeenPeer) {
      final seenPeer = invalidation.seenPeer;
      if (seenPeer != null) {
        _applyPeerWatermark(seenPeer.userId, seenPeer.lastSeenAt);
      }
      return;
    }

    final scope = switch (invalidation.entityType) {
      BeaconRoomEntityType.roomMessage ||
      BeaconRoomEntityType.roomReaction ||
      BeaconRoomEntityType.roomPoll ||
      BeaconRoomEntityType.roomBaton => _RoomRefreshScope.messages,
      BeaconRoomEntityType.factCard => _RoomRefreshScope.facts,
      BeaconRoomEntityType.roomState => _RoomRefreshScope.roomState,
      _ => _RoomRefreshScope.full,
    };
    _hintRefreshRequests.request(scope);
  }

  void _mergePaintedMessage(RoomMessage message) {
    if (isClosed) return;
    if (message.authorId != state.myUserId) {
      _lastInboundAt = DateTime.now().toUtc();
    }
    emit(
      state.copyWith(
        messages: _sortMessages(
          _dedupeMessages([...state.messages, message]),
        ),
      ),
    );
    _refreshParticipantsForUnknown([message]);
  }

  /// Joined users already asked for, so the list is re-read once per id.
  final _participantRefreshRequested = <String>{};

  /// #742: a live admission line («X was admitted…») arrives before the
  /// participant list has X, so the line had no name for X. Re-read the list
  /// once per such id; the line re-renders with the name when it lands.
  void _refreshParticipantsForUnknown(Iterable<RoomMessage> messages) {
    if (isClosed || !state.participantsLoaded || state.lobbyCanPost != null) {
      return;
    }
    final known = {for (final p in state.participants) p.userId};
    final unknown = <String>{
      for (final message in messages)
        if (_joinedUserId(message) case final id?)
          if (!known.contains(id) &&
              id != state.myUserId &&
              !_participantRefreshRequested.contains(id))
            id,
    };
    if (unknown.isEmpty) return;
    _participantRefreshRequested.addAll(unknown);
    refreshParticipants();
  }

  /// Re-reads the shared participant projection when Post Details opens.
  void refreshParticipants() {
    if (state.lobbyCanPost == null) {
      unawaited(_requestRefresh(scope: _RoomRefreshScope.participants));
    }
  }

  Future<void> _refetchParticipants() async {
    try {
      final participants = await _case.fetchParticipants(state.beaconId);
      if (isClosed) return;
      emit(state.copyWith(participants: participants));
    } on Object {
      // Best effort: the next full refresh re-reads the list anyway.
    }
  }

  static String? _joinedUserId(RoomMessage message) {
    final raw = message.systemPayloadJson;
    if (raw == null || !raw.contains('joinedUserId')) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final id = decoded['joinedUserId'];
      return id is String && id.trim().isNotEmpty ? id.trim() : null;
    } on Object {
      return null;
    }
  }

  void _flushDeferredOwnPaints() {
    if (_deferredOwnPaintByServerId.isEmpty || isClosed) {
      return;
    }
    var messages = List<RoomMessage>.from(state.messages);
    for (final painted in _deferredOwnPaintByServerId.values) {
      _activeMessageRefreshOverlay?.carriedById[painted.id] = painted;
      messages = _replaceOrAppendMessage(messages, painted);
    }
    _deferredOwnPaintByServerId.clear();
    emit(
      state.copyWith(
        messages: _sortMessages(_dedupeMessages(messages)),
      ),
    );
  }

  void _carryAcrossActiveRefresh(RoomMessage message) {
    _activeMessageRefreshOverlay?.carriedById[message.id] = message;
  }

  void _applyConfirmedMessageDelete(String id) {
    final overlay = _activeMessageRefreshOverlay;
    if (overlay != null) {
      overlay.carriedById.remove(id);
      overlay.deletedIds.add(id);
    }
    _outbox.removeConfirmed(id);
    _deferredOwnPaintByServerId.remove(id);
    _pinnedOffWindowMessages.remove(id);
    if (isClosed) return;
    final clearReply = state.replyTarget?.id == id;
    emit(
      state.copyWith(
        messages: state.messages.where((m) => m.id != id).toList(),
        pinnedJumpMessageIds: _pinnedOffWindowMessages.keys.toList(
          growable: false,
        ),
        replyTarget: clearReply ? null : state.replyTarget,
      ),
    );
  }

  Future<void> _requestRefresh({
    required _RoomRefreshScope scope,
    bool silent = true,
  }) async {
    if (isClosed) return;
    if (_refreshInProgress) {
      final alreadyQueued = _queuedRefreshScope != null;
      final queued = _queuedRefreshScope;
      _queuedRefreshScope = queued == null || queued == scope
          ? scope
          : _RoomRefreshScope.full;
      _queuedRefreshSilent = alreadyQueued
          ? _queuedRefreshSilent && silent
          : silent;
      return;
    }
    await _runRefresh(scope: scope, silent: silent);
  }

  Future<void> _runRefresh({
    required _RoomRefreshScope scope,
    required bool silent,
  }) async {
    _refreshInProgress = true;
    final overlay = _MessageRefreshOverlay();
    _activeMessageRefreshOverlay = overlay;
    try {
      switch (scope) {
        case _RoomRefreshScope.full:
          await _fetchFullSnapshot(silent: silent, overlay: overlay);
        case _RoomRefreshScope.messages:
          await _fetchMessagesSnapshot(silent: silent, overlay: overlay);
        case _RoomRefreshScope.facts:
          await _fetchFactCardsSnapshot(silent: silent);
        case _RoomRefreshScope.participants:
          await _refetchParticipants();
        case _RoomRefreshScope.roomState:
          await _fetchRoomStateSnapshot();
      }
    } finally {
      if (identical(_activeMessageRefreshOverlay, overlay)) {
        _activeMessageRefreshOverlay = null;
      }
      _refreshInProgress = false;
      if (_queuedRefreshScope != null && !isClosed) {
        final nextScope = _queuedRefreshScope!;
        final nextSilent = _queuedRefreshSilent;
        _queuedRefreshScope = null;
        _queuedRefreshSilent = true;
        unawaited(_requestRefresh(scope: nextScope, silent: nextSilent));
      }
    }
  }

  /// Re-reads the fact list after a fact was pinned outside this cubit (the
  /// host's Add-fact form, #481): the room must not wait for a realtime
  /// echo of the viewer's own write, which the server may not send.
  Future<void> refreshFactCards() =>
      _requestRefresh(scope: _RoomRefreshScope.facts);

  /// Fact-list-only refresh (factCard invalidation, fact edits); leaves
  /// messages and participants untouched.
  Future<void> _fetchFactCardsSnapshot({required bool silent}) async {
    if (state.threadItemId != null || !capabilities.facts) return;
    try {
      final factCards = await _case.fetchFactCards(state.beaconId);
      if (!isClosed) emit(state.copyWith(factCards: factCards));
    } on Object catch (e) {
      if (!isClosed && !silent) _showSnackError(e);
    }
  }

  /// Room-state-only refresh (a `beacon` update: the NOW line moved, #509).
  /// A failure keeps the shown line and stays quiet; the next push or
  /// catch-up converges it.
  Future<void> _fetchRoomStateSnapshot() async {
    if (state.threadItemId != null || !capabilities.plan) return;
    try {
      final roomState = await _case.fetchBeaconRoomState(state.beaconId);
      if (!isClosed) {
        emit(
          state.copyWith(
            roomState: newestRoomState(state.roomState, roomState),
          ),
        );
      }
    } on Object catch (_) {
      // Keep the shown NOW line.
    }
  }

  /// Patches joined item snapshots on all messages referencing the item.
  /// Patches each message's linked-item reply counts from [items] (keyed by id).
  static List<RoomMessage> _joinCoordinationCounts(
    List<RoomMessage> messages,
    List<CoordinationItem> items,
  ) {
    if (items.isEmpty) return messages;
    final byId = <String, CoordinationItem>{
      for (final it in items) it.id: it,
    };
    return [
      for (final m in messages)
        if (m.linkedItemId != null && byId[m.linkedItemId] != null)
          m.copyWith(
            linkedItemMessageCount: byId[m.linkedItemId]!.messageCount,
            linkedItemUnreadCount: byId[m.linkedItemId]!.unreadCount,
          )
        else
          m,
    ];
  }

  void applyCoordinationItemSnapshot(CoordinationItem item) {
    if (isClosed || state.threadItemId != null) return;
    final patched = state.messages.map((m) {
      if (m.linkedItemId != item.id) return m;
      return m.copyWith(
        linkedItemKind: item.kind.value,
        linkedItemStatus: item.status.value,
        linkedItemTitle: item.title,
        linkedItemBody: item.body,
        linkedItemCreatorId: item.creatorId,
        linkedItemCreatedAt: item.createdAt,
        linkedItemUpdatedAt: item.updatedAt,
        linkedItemLinkedMessageId: item.linkedMessageId,
        linkedItemResolvedAt: item.resolvedAt,
      );
    }).toList();
    emit(state.copyWith(messages: patched));
  }

  Future<void> load() =>
      _requestRefresh(scope: _RoomRefreshScope.full, silent: false);

  Future<void> reloadMessages({bool silent = false}) =>
      _requestRefresh(scope: _RoomRefreshScope.full, silent: silent);

  void clearScrollToMessageTarget() {
    if (!isClosed && state.scrollToMessageId != null) {
      emit(state.copyWith(scrollToMessageId: null));
    }
  }

  /// Puts fact [factId] in focus (the room route's focus_fact): now when its
  /// facts are already loaded, otherwise after the first fact load.
  void focusFact(String? factId) {
    _focusFactId = factId;
    if (factId != null && state.factCards.any((f) => f.id == factId)) {
      _focusFactId = null;
      emit(state.copyWith(pendingFactsFocusFactId: factId));
    }
  }

  /// The origin answer that led to source fact [factId], if any.
  BeaconFactOrigin? factArrival(String factId) => _case.factArrival(factId);

  void clearPendingFactsFocus() {
    if (state.pendingFactsFocusFactId != null) {
      emit(state.copyWith(pendingFactsFocusFactId: null));
    }
  }

  void requestScrollToMessage(String messageId) {
    emit(state.copyWith(scrollToMessageId: messageId));
  }

  /// Ineligible when the message has no server id yet.
  static bool canReplyTo(RoomMessage m) => !m.id.startsWith('local:');

  void startReplyTo(RoomMessage message) {
    if (!canReplyTo(message)) return;
    emit(state.copyWith(replyTarget: message));
  }

  void cancelReply() {
    if (state.replyTarget != null) {
      emit(state.copyWith(replyTarget: null));
    }
  }

  void setPendingQuotedFact(BeaconFactCard card) {
    emit(
      state.copyWith(
        pendingQuotedFact: QuotedFact(
          factCardId: card.id,
          seq: card.revisionSeq,
          currentSeq: card.revisionSeq,
          status: card.status,
          factText: card.factText,
          pinnedById: card.pinnedBy,
          pinnedByTitle: card.pinnedByTitle,
          visibility: card.visibility,
          attachments: card.attachments,
        ),
      ),
    );
  }

  /// The composer fact picker's controller (quote mode): this room's live
  /// facts; a read-only room cannot copy, so it offers no other scope.
  FactPickerCubit factPicker() => FactPickerCubit(
    threadsCase: _case,
    destinationBeaconId: state.beaconId,
    mode: FactPickerMode.quote,
    hereFacts: activePinnedFacts(state.factCards).toList(),
    canCopy: state.canWriteDiscussion,
  );

  /// Brings fact [sourceFactCardId] from another episode into this room,
  /// reloads the room's facts and quotes the copy (plan D19). An
  /// `alreadyThere` answer quotes the existing copy. Copy failures are
  /// thrown for the caller to word.
  Future<void> quoteFactFromElsewhere(String sourceFactCardId) async {
    final copy = await _case.copyFact(
      sourceFactCardId: sourceFactCardId,
      destinationBeaconId: state.beaconId,
    );
    final factCards = await _case.fetchFactCards(state.beaconId);
    if (isClosed) return;
    emit(state.copyWith(factCards: factCards));
    for (final card in factCards) {
      if (card.id == copy.factCardId) return setPendingQuotedFact(card);
    }
  }

  /// Puts [intent]'s text into the composer and waits for the message that
  /// carries it (see [RoomComposerIntent.planCantMake]). A later intent
  /// replaces an earlier one.
  void armComposerIntent(RoomComposerIntent intent) {
    if (isClosed) return;
    _armedComposerIntent = intent;
    emit(
      state.copyWith(
        composerPrefill: intent.prefill,
        composerPrefillSeq: state.composerPrefillSeq + 1,
      ),
    );
  }

  /// The composer took [RoomState.composerPrefill]; a remount must not
  /// put it back.
  void clearComposerPrefill() {
    if (isClosed || state.composerPrefill == null) return;
    emit(state.copyWith(composerPrefill: null));
  }

  RoomComposerIntent? _armedComposerIntent;

  void _fireArmedComposerIntent(String sentBody) {
    final armed = _armedComposerIntent;
    if (armed == null || !armed.matches(sentBody)) return;
    _armedComposerIntent = null;
    final cantMake = armed.planCantMake;
    if (cantMake != null) {
      unawaited(_recordPlanCantMake(cantMake, armed.wordsOf(sentBody)));
    }
  }

  Future<void> _recordPlanCantMake(
    PlanCantMakeInChat cantMake,
    String excerpt,
  ) async {
    try {
      await _planCase.cantMakeInChat(
        stepId: cantMake.stepId,
        baseRevisionSeq: cantMake.baseRevisionSeq,
        excerpt: excerpt,
      );
    } on Object catch (e) {
      if (!isClosed) _effects.emit(ShowError(e));
    }
  }

  void clearPendingQuotedFact() {
    if (state.pendingQuotedFact != null) {
      emit(state.copyWith(pendingQuotedFact: null));
    }
  }

  Future<bool> jumpToRepliedMessage(String messageId) async {
    final id = messageId.trim();
    if (id.isEmpty) return false;
    if (state.messages.any((m) => m.id == id)) {
      requestScrollToMessage(id);
      return true;
    }
    RoomMessage? target;
    try {
      target = await _case.fetchMessageTarget(
        beaconId: state.beaconId,
        messageId: id,
      );
    } on Object {
      target = null;
    }
    if (isClosed) return false;
    if (target == null) {
      _showMessage(const RoomReplyTargetUnavailableMessage());
      return false;
    }
    _pinOffWindow(target);
    emit(
      state.copyWith(
        messages: _mergeMessages(
          serverRows: state.messages,
          overlay: _activeMessageRefreshOverlay,
        ),
        pinnedJumpMessageIds: _pinnedOffWindowMessages.keys.toList(
          growable: false,
        ),
        scrollToMessageId: id,
      ),
    );
    return true;
  }

  void _pinOffWindow(RoomMessage target) {
    if (_pinnedOffWindowMessages.containsKey(target.id)) {
      _pinnedOffWindowMessages.remove(target.id);
    } else if (_pinnedOffWindowMessages.length >= _kMaxPinnedOffWindow) {
      _pinnedOffWindowMessages.remove(_pinnedOffWindowMessages.keys.first);
    }
    _pinnedOffWindowMessages[target.id] = target;
  }

  Future<List<({RoomMessage before, RoomMessage? current})>>
  _fetchPinnedMessageUpdates(List<RoomMessage> page) {
    final pageById = {for (final message in page) message.id: message};
    return Future.wait(
      _pinnedOffWindowMessages.values.map((before) async {
        try {
          final current =
              pageById[before.id] ??
              await _case.fetchMessageTarget(
                beaconId: state.beaconId,
                messageId: before.id,
              );
          return (before: before, current: current);
        } on Exception {
          // Only a successful lookup returning null confirms absence.
          return (before: before, current: before);
        }
      }),
    );
  }

  void _applyPinnedMessageUpdates(
    List<({RoomMessage before, RoomMessage? current})> updates,
    RoomMessage Function(RoomMessage) withCounts,
  ) {
    for (final (:before, :current) in updates) {
      // A jump or deletion can change the pin while the lookup is in flight.
      if (!identical(_pinnedOffWindowMessages[before.id], before)) continue;
      if (current == null) {
        _pinnedOffWindowMessages.remove(before.id);
      } else {
        _pinnedOffWindowMessages[before.id] = withCounts(current);
      }
    }
  }

  List<RoomMessage> _mergeMessages({
    required List<RoomMessage> serverRows,
    _MessageRefreshOverlay? overlay,
  }) {
    final deleted = <String>{
      ...?overlay?.deletedIds,
      ..._pendingLocalDeleteIds,
    };
    _outbox.reconcile(serverRows);
    final merged = _dedupeMessages([
      ..._pinnedOffWindowMessages.values,
      ..._outbox.confirmed,
      ...?overlay?.carriedById.values,
      ...serverRows,
      ...state.messages.where(
        (m) => _pendingLocalMessageIds.contains(m.id),
      ),
    ]);
    final filtered = deleted.isEmpty
        ? merged
        : [
            for (final m in merged)
              if (!deleted.contains(m.id)) m,
          ];
    return _sortMessages(filtered);
  }

  /// Queues scrolling to a coordination item’s room thread after messages load
  /// (or immediately if messages are already present). A message target is
  /// cleared once applied or confirmed absent.
  void prepareThreadScroll({
    String? messageId,
    String? coordinationItemId,
  }) => _prepareThreadScroll(
    messageId: messageId,
    coordinationItemId: coordinationItemId,
  );

  /// The Post's opening card can use its preview if the message lookup is empty.
  void preparePostOpeningScroll(String messageId) =>
      _prepareThreadScroll(messageId: messageId, allowMissingMessage: true);

  void _prepareThreadScroll({
    String? messageId,
    String? coordinationItemId,
    bool allowMissingMessage = false,
  }) {
    final id = _trimOrNull(messageId);
    _pendingThreadMessage = id == null
        ? null
        : (id: id, allowMissing: allowMissingMessage);
    _pendingThreadItemId = _trimOrNull(coordinationItemId);
    if ((state.firstLoadDone || state.messages.isNotEmpty) &&
        (id != null || _pendingThreadItemId != null)) {
      if (id != null && !state.messages.any((m) => m.id == id)) {
        unawaited(
          _requestRefresh(scope: _RoomRefreshScope.full),
        );
        return;
      }
      _applyPendingThreadScroll(state.messages);
    }
  }

  static String? _trimOrNull(String? s) {
    if (s == null) return null;
    final t = s.trim();
    return t.isEmpty ? null : t;
  }

  void _applyPendingThreadScroll(
    List<RoomMessage> messages, {
    bool allowMissingMessage = false,
  }) {
    if (_pendingThreadMessage == null && _pendingThreadItemId == null) {
      return;
    }
    var target = _pendingThreadMessage?.id;
    if (target == null ||
        (!allowMissingMessage && !messages.any((m) => m.id == target))) {
      target = null;
      final iid = _pendingThreadItemId;
      if (iid != null) {
        for (final m in messages) {
          if (m.linkedItemId == iid) {
            target = m.id;
            break;
          }
        }
      }
    }
    if (target == null) {
      return;
    }
    _pendingThreadMessage = null;
    _pendingThreadItemId = null;
    emit(state.copyWith(scrollToMessageId: null));
    if (!isClosed) {
      emit(state.copyWith(scrollToMessageId: target));
    }
  }

  /// Moves the read watermark to the newest loaded message (clears in-chat unread).
  void _advanceReadAnchorToLatestLoaded() {
    final messages = state.messages;
    if (messages.isEmpty || isClosed) return;
    final latest = messages.last.createdAt;
    final anchor = state.unreadAnchorAt;
    if (anchor == null || latest.isAfter(anchor)) {
      emit(state.copyWith(unreadAnchorAt: latest));
    }
    _case.observeReadThrough(
      state.beaconId,
      latest,
      threadId: state.threadItemId ?? RequestThread.generalId,
    );
  }

  /// The reader's watermark for this room moved (a read in this or another
  /// session of theirs): unread follows it without refetching the room.
  void _followReadWatermark() {
    if (isClosed) return;
    final threadId = state.threadItemId ?? RequestThread.generalId;
    final readThrough = _case.readThrough(state.beaconId, threadId: threadId);
    final anchor = state.unreadAnchorAt;
    if (readThrough == null ||
        (anchor != null && !readThrough.isAfter(anchor))) {
      return;
    }
    final syncedAt = _case.syncedAt(state.beaconId, threadId: threadId);
    final messages = state.messages;
    emit(
      state.copyWith(
        unreadAnchorAt: readThrough,
        pendingMarkSeen:
            messages.isNotEmpty &&
            (syncedAt == null || messages.last.createdAt.isAfter(syncedAt)),
      ),
    );
  }

  /// Records when peer-authored messages first appear locally, so [close]
  /// can tell whether the reader reached the bottom after the last inbound
  /// message arrived.
  void _noteInboundMessages(
    List<RoomMessage> previous,
    List<RoomMessage> next,
  ) {
    final previousIds = {for (final message in previous) message.id};
    for (final message in next) {
      if (!previousIds.contains(message.id) &&
          message.authorId != state.myUserId) {
        _lastInboundAt = DateTime.now().toUtc();
        return;
      }
    }
  }

  /// Advances the read watermark to the newest loaded message and flushes seen
  /// to the server. Called when the user reaches the bottom of the list.
  Future<void> markReadToBottom() async {
    if (state.messages.isEmpty) return;

    _atBottomSince = DateTime.now().toUtc();
    _advanceReadAnchorToLatestLoaded();
    await markSeenNowIfNeeded();
  }

  /// Flushes the read watermark to the server when the newest loaded message
  /// is newer than the last server-confirmed watermark (idle readers keep
  /// advancing it). With [force] the watermark check is skipped — used by
  /// [close] after it has decided the reader was at the bottom.
  Future<void> markSeenNowIfNeeded({bool force = false}) async {
    if (!state.firstLoadDone) {
      return;
    }
    final newestLoaded = state.messages.isEmpty
        ? null
        : state.messages.last.createdAt;
    if (!force) {
      final syncedAt = _case.syncedAt(
        state.beaconId,
        threadId: state.threadItemId ?? RequestThread.generalId,
      );
      if (newestLoaded == null ||
          (syncedAt != null && !newestLoaded.isAfter(syncedAt))) {
        return;
      }
    }
    _advanceReadAnchorToLatestLoaded();
    final readThrough = state.unreadAnchorAt ?? newestLoaded;
    if (readThrough == null) {
      return;
    }
    try {
      final outcome = await _case.markRoomSeenIfAllowed(
        beaconId: state.beaconId,
        threadItemId: state.threadItemId,
        readThroughAt: readThrough,
      );
      switch (outcome) {
        case RoomSeenSucceeded():
          if (!isClosed) {
            emit(state.copyWith(pendingMarkSeen: false));
          }
        case RoomSeenDenied():
        case RoomSeenFailed():
      }
    } on Object {
      /* non-fatal; retry on next bottom / exit */
    }
  }

  Future<void> _fetchFullSnapshot({
    required bool silent,
    required _MessageRefreshOverlay overlay,
  }) async {
    if (isClosed) return;
    if (!silent) {
      emit(state.copyWith(status: const StateIsLoading()));
    }
    try {
      final inThread = state.threadItemId != null;
      final loadQuestionsAccess = _loadQuestionsAccess;
      final questionsAccess = !_unreadBandTaken && loadQuestionsAccess != null
          ? await loadQuestionsAccess()
          : null;
      final rawMessages = await _case.fetchMessages(
        beaconId: state.beaconId,
        threadItemId: state.threadItemId,
      );
      final pendingMessage = _pendingThreadMessage;
      RoomMessage? target;
      if (pendingMessage != null &&
          !rawMessages.any((message) => message.id == pendingMessage.id)) {
        target = await _case.fetchMessageTarget(
          beaconId: state.beaconId,
          messageId: pendingMessage.id,
        );
        if (target == null &&
            !pendingMessage.allowMissing &&
            _pendingThreadMessage == pendingMessage) {
          _pendingThreadMessage = null;
        }
      }
      // The server refuses the participant list outside the room.
      final participantsF = state.lobbyCanPost != null
          ? Future.value(const <BeaconParticipant>[])
          : _case.fetchParticipants(state.beaconId);
      final roomStateF = inThread || !capabilities.plan
          ? Future<BeaconRoomState?>.value()
          : _case.fetchBeaconRoomState(state.beaconId);
      final factCardsF = inThread || !capabilities.facts
          ? Future.value(const <BeaconFactCard>[])
          : _case.fetchFactCards(state.beaconId);
      final openCoordinationBlockerF = inThread || !capabilities.blocker
          ? Future<CoordinationItem?>.value()
          : _case.fetchOpenCoordinationBlocker(state.beaconId);
      final currentCoordinationPlanF = inThread || !capabilities.plan
          ? Future<CoordinationItem?>.value()
          : _case.fetchCurrentCoordinationPlan(state.beaconId);
      // Join thread reply counts (messageCount/unreadCount) onto messages by
      // linkedItemId — these are not in the gql message snapshot.
      final coordinationItemsF = inThread || !capabilities.coordinationItems
          ? Future.value(const <CoordinationItem>[])
          : _case.fetchCoordinationItems(state.beaconId);
      // Non-fatal: a watermark failure must not fail the room load.
      final watermarksF = inThread
          ? Future<List<RoomReadWatermark>?>.value()
          : _case
                .fetchMainRoomReadWatermarks(state.beaconId)
                .then<List<RoomReadWatermark>?>(
                  (value) => value,
                  onError: (Object _) => null,
                );
      final (
        participants,
        roomState,
        factCards,
        openCoordinationBlocker,
        currentCoordinationPlan,
        coordinationItems,
        fetchedWatermarks,
        pinnedUpdates,
      ) = await (
        participantsF,
        roomStateF,
        factCardsF,
        openCoordinationBlockerF,
        currentCoordinationPlanF,
        coordinationItemsF,
        watermarksF,
        _fetchPinnedMessageUpdates(rawMessages),
      ).wait;
      if (isClosed || !identical(_activeMessageRefreshOverlay, overlay)) return;

      final readWatermarks = _mergeReadWatermarks(
        state.readWatermarks,
        fetchedWatermarks,
      );
      _applyPinnedMessageUpdates(
        pinnedUpdates,
        (message) =>
            _joinCoordinationCounts([message], coordinationItems).single,
      );
      if (target != null &&
          _pendingThreadMessage == pendingMessage &&
          !overlay.deletedIds.contains(target.id) &&
          !_pendingLocalDeleteIds.contains(target.id)) {
        _pinOffWindow(
          _joinCoordinationCounts([target], coordinationItems).single,
        );
      }
      final messages = _mergeMessages(
        serverRows: _joinCoordinationCounts(rawMessages, coordinationItems),
        overlay: overlay,
      );

      var anchor = state.unreadAnchorAt;
      if (questionsAccess != null && messages.isNotEmpty) {
        // The Overview probe counts visible peer messages after the persisted
        // Questions cursor. Recover that boundary in the loaded history, even
        // after a reload has discarded the session watermark store.
        final peers = messages
            .where((message) => message.authorId != state.myUserId)
            .toList();
        final readCount = peers.length - questionsAccess.unreadCount;
        if (questionsAccess.unreadCount == 0) {
          anchor = messages.last.createdAt;
        } else if (readCount > 0) {
          anchor = peers[readCount - 1].createdAt;
        }
      }
      final localSeen = _case.readThrough(
        state.beaconId,
        threadId: state.threadItemId ?? RequestThread.generalId,
      );
      if (localSeen != null && (anchor == null || localSeen.isAfter(anchor))) {
        anchor = localSeen;
      }
      if (!inThread) {
        final myId = GetIt.I<ProfileCubit>().state.profile.id;
        DateTime? serverSeen;
        for (final p in participants) {
          if (p.userId == myId) {
            serverSeen = p.lastSeenRoomAt;
            break;
          }
        }
        // Authors without a participant row still get an anchor from their
        // own read watermark.
        final watermarkSeen =
            (readWatermarks ?? state.readWatermarks)[myId]?.lastSeenAt;
        if (watermarkSeen != null &&
            (serverSeen == null || watermarkSeen.isAfter(serverSeen))) {
          serverSeen = watermarkSeen;
        }
        if (serverSeen != null) {
          _case.observeServerReadThrough(state.beaconId, serverSeen);
        }
        if (anchor == null) {
          anchor = serverSeen;
        } else if (serverSeen != null && serverSeen.isAfter(anchor)) {
          anchor = serverSeen;
        }
      }

      if (!isClosed) {
        _noteInboundMessages(state.messages, messages);
        final syncedAt = _case.syncedAt(
          state.beaconId,
          threadId: state.threadItemId ?? RequestThread.generalId,
        );
        var next = state.copyWith(
          messages: messages,
          pinnedJumpMessageIds: _pinnedOffWindowMessages.keys.toList(
            growable: false,
          ),
          participants: participants,
          participantsLoaded: true,
          readWatermarks: readWatermarks ?? state.readWatermarks,
          readWatermarksLoaded:
              state.readWatermarksLoaded || readWatermarks != null,
          factCards: factCards,
          roomState: newestRoomState(state.roomState, roomState),
          openCoordinationBlocker: openCoordinationBlocker,
          currentCoordinationPlan: currentCoordinationPlan,
          unreadAnchorAt: anchor,
          myUserId: GetIt.I<ProfileCubit>().state.profile.id,
          pendingMarkSeen:
              messages.isNotEmpty &&
              (syncedAt == null || messages.last.createdAt.isAfter(syncedAt)),
          loadError: null,
          status: const StateIsSuccess(),
          firstLoadDone: true,
        );
        // focus_fact: the room body opens that fact once the facts are in.
        final focusFactId = _focusFactId;
        if (focusFactId != null && factCards.any((f) => f.id == focusFactId)) {
          _focusFactId = null;
          next = next.copyWith(pendingFactsFocusFactId: focusFactId);
        }
        if (!_unreadBandTaken) {
          _unreadBandTaken = true;
          next = next.copyWith(
            unreadBandMessageId: next.firstUnreadMessageId,
            unreadBandCount: next.unreadCount,
          );
        }
        emit(next);
        if (!inThread) {
          _watchRoomPresence(participants);
        }
        if (!isClosed) {
          _applyPendingThreadScroll(
            messages,
            allowMissingMessage:
                pendingMessage?.allowMissing == true &&
                _pendingThreadMessage == pendingMessage,
          );
        }
      }
    } on Object catch (e) {
      if (!isClosed) {
        if (state.messages.isEmpty) {
          emit(state.copyWith(loadError: e, status: const StateIsSuccess()));
        } else if (!silent) {
          _showSnackError(e);
        }
      }
    } finally {
      /* refresh queue handled by _runRefresh */
    }
  }

  Future<void> _fetchMessagesSnapshot({
    required bool silent,
    required _MessageRefreshOverlay overlay,
  }) async {
    if (isClosed) return;
    try {
      final rawMessages = await _case.fetchMessages(
        beaconId: state.beaconId,
        threadItemId: state.threadItemId,
      );
      final pinnedUpdates = await _fetchPinnedMessageUpdates(rawMessages);
      final preservedCounts = <String, ({int messageCount, int unreadCount})>{};
      for (final message in state.messages) {
        if (_pendingLocalMessageIds.contains(message.id)) {
          continue;
        }
        final linkedItemId = message.linkedItemId;
        if (linkedItemId != null) {
          preservedCounts[linkedItemId] = (
            messageCount: message.linkedItemMessageCount,
            unreadCount: message.linkedItemUnreadCount,
          );
        }
      }
      RoomMessage withCounts(RoomMessage message) {
        final counts = preservedCounts[message.linkedItemId];
        return counts == null
            ? message
            : message.copyWith(
                linkedItemMessageCount: counts.messageCount,
                linkedItemUnreadCount: counts.unreadCount,
              );
      }

      if (!isClosed) {
        _applyPinnedMessageUpdates(pinnedUpdates, withCounts);
        final merged = _mergeMessages(
          serverRows: rawMessages.map(withCounts).toList(),
          overlay: overlay,
        );
        _noteInboundMessages(state.messages, merged);
        emit(
          state.copyWith(
            messages: merged,
            pinnedJumpMessageIds: _pinnedOffWindowMessages.keys.toList(
              growable: false,
            ),
            loadError: null,
          ),
        );
        _refreshParticipantsForUnknown(merged);
      }
    } on Object catch (e) {
      if (!isClosed && !silent) {
        _showSnackError(e);
      }
    }
  }

  /// Presence-only patch: writes max(existing, incoming) into a new map;
  /// emits only when the watermark advances.
  void _applyPeerWatermark(String userId, DateTime lastSeenAt) {
    if (isClosed) return;
    final existing = state.readWatermarks[userId];
    if (existing != null && !lastSeenAt.isAfter(existing.lastSeenAt)) {
      return;
    }
    final updated = Map<String, RoomReadWatermark>.of(state.readWatermarks);
    updated[userId] = existing == null
        ? RoomReadWatermark(userId: userId, lastSeenAt: lastSeenAt)
        : existing.copyWith(lastSeenAt: lastSeenAt);
    emit(state.copyWith(readWatermarks: updated));
  }

  /// Per-user max(fetched, existing) merge; null when [fetched] is null
  /// (watermark fetch failed or item-thread scope) so state stays untouched.
  static Map<String, RoomReadWatermark>? _mergeReadWatermarks(
    Map<String, RoomReadWatermark> existing,
    List<RoomReadWatermark>? fetched,
  ) {
    if (fetched == null) return null;
    final merged = Map<String, RoomReadWatermark>.of(existing);
    for (final watermark in fetched) {
      final current = merged[watermark.userId];
      if (current == null || watermark.lastSeenAt.isAfter(current.lastSeenAt)) {
        merged[watermark.userId] = watermark;
      }
    }
    return merged;
  }

  static List<RoomMessage> _dedupeMessages(List<RoomMessage> messages) {
    final byId = <String, RoomMessage>{};
    for (final message in messages) {
      byId[message.id] = message;
    }
    return byId.values.toList(growable: false);
  }

  static List<RoomMessage> _sortMessages(List<RoomMessage> messages) {
    final sorted = List<RoomMessage>.from(messages)
      ..sort((a, b) {
        final byTime = a.createdAt.compareTo(b.createdAt);
        if (byTime != 0) {
          return byTime;
        }
        return a.id.compareTo(b.id);
      });
    return sorted;
  }

  static List<RoomMessage> _replaceOrAppendMessage(
    List<RoomMessage> messages,
    RoomMessage message,
  ) {
    final idx = messages.indexWhere((m) => m.id == message.id);
    if (idx >= 0) {
      final updated = List<RoomMessage>.from(messages);
      updated[idx] = message;
      return updated;
    }
    return [...messages, message];
  }

  /// Saves the next step on top of [baseRevision], the `currentLineRevision`
  /// the editor opened with (required, so no caller writes blind). When
  /// someone else changed it meanwhile the server refuses the save: the room
  /// reloads to show their line, and the refusal is returned so the caller
  /// can reopen its editor with the person's text on top of the newer
  /// revision (B085, #517). Returns null otherwise (errors go to a snackbar).
  Future<NowLineChangedException?> updatePlan(
    String currentLine, {
    required int baseRevision,
  }) async {
    if (_rejectIfPlanUpdateBlocked()) return null;
    // Optimistically reflect the new pinned plan/status line so the HUD strip
    // updates instantly; load() below reconciles (and restores on error).
    final optimisticRoomState = state.roomState?.copyWith(
      currentLine: currentLine,
    );
    emit(
      state.copyWith(
        status: const StateIsLoading(),
        roomState: optimisticRoomState ?? state.roomState,
      ),
    );
    try {
      final saved = await _case.updateRoomNowLine(
        beaconId: state.beaconId,
        currentLine: currentLine,
        baseRevision: baseRevision,
      );
      // The server's answer first (its revision is the next base), then the
      // reload; a reload that fails or is skipped must not leave the old one.
      if (!isClosed) emit(state.copyWith(roomState: saved));
      await load();
    } on NowLineChangedException catch (e) {
      // Drop the optimistic line: show what is really saved now, at once,
      // whether or not the reload below succeeds.
      final shown = state.roomState;
      if (!isClosed && shown != null) {
        emit(
          state.copyWith(
            roomState: shown.copyWith(
              currentLine: e.currentLine,
              currentLineRevision: e.currentRevision,
              updatedBy: e.updatedBy ?? shown.updatedBy,
            ),
          ),
        );
      }
      await load();
      return e;
    } on Object catch (e) {
      _showSnackError(e);
    }
    return null;
  }

  Future<void> pinFactFromMessage({
    required String sourceMessageId,
    required String factText,
    required int visibility,
  }) async {
    if (_rejectIfDiscussionReadOnly()) return;
    final existing = state.factCards
        .where(
          (f) => f.sourceMessageId == sourceMessageId,
        )
        .firstOrNull;
    if (existing != null) {
      _showMessage(
        BeaconFactAlreadyPinnedSnackMessage(
          onOpenFacts: () => emit(
            state.copyWith(pendingFactsFocusFactId: existing.id),
          ),
        ),
      );
      return;
    }

    emit(state.copyWith(status: const StateIsLoading()));
    try {
      await _case.pinFact(
        beaconId: state.beaconId,
        factText: factText,
        visibility: visibility,
        sourceMessageId: sourceMessageId,
      );
      await load();
      _showMessage(const BeaconFactPinSuccessMessage());
    } on BeaconFactAlreadyPinnedException catch (e) {
      _showMessage(
        BeaconFactAlreadyPinnedSnackMessage(
          onOpenFacts: () => emit(
            state.copyWith(pendingFactsFocusFactId: e.factCardId),
          ),
        ),
      );
    } on Object catch (e) {
      _showSnackError(e);
    }
  }

  /// The Add-fact form of a Post (plan §6.6): posts [messageBody] to the
  /// room, then pins that message as [factText]. True when pinned.
  Future<bool> pinFactFromComposer({
    required String messageBody,
    required String factText,
    required int visibility,
    List<RoomPendingUpload> uploads = const [],
  }) async {
    if (_rejectIfDiscussionReadOnly()) return false;
    try {
      final messageId = await _case.createMessage(
        beaconId: state.beaconId,
        body: messageBody,
        uploads: uploads,
      );
      if (messageId == null) return false;
      await _case.pinFact(
        beaconId: state.beaconId,
        factText: factText,
        visibility: visibility,
        sourceMessageId: messageId,
      );
    } on Object catch (e) {
      _showSnackError(e);
      return false;
    }
    await load();
    _showMessage(const BeaconFactPinSuccessMessage());
    return true;
  }

  /// [baseRevisionSeq] is the revision of the card the edit sheet opened
  /// with, never a re-fetched one (plan §14.6).
  Future<void> correctFact({
    required String factCardId,
    required String newText,
    required int baseRevisionSeq,
    String? attachmentsJson,
  }) async {
    if (_rejectIfDiscussionReadOnly()) return;
    emit(
      state.copyWith(status: const StateIsLoading(), factEditConflict: null),
    );
    try {
      await _case.correctFact(
        beaconId: state.beaconId,
        factCardId: factCardId,
        newText: newText,
        baseRevisionSeq: baseRevisionSeq,
        attachmentsJson: attachmentsJson,
      );
      await _requestRefresh(scope: _RoomRefreshScope.facts, silent: false);
      if (!isClosed) emit(state.copyWith(status: const StateIsSuccess()));
      _showMessage(const BeaconFactEditSuccessMessage());
    } on BeaconFactEditConflictException {
      await _requestRefresh(scope: _RoomRefreshScope.facts, silent: false);
      if (isClosed) return;
      emit(
        state.copyWith(
          status: const StateIsSuccess(),
          factEditConflict: state.factCards
              .where((f) => f.id == factCardId)
              .firstOrNull,
        ),
      );
    } on Object catch (e) {
      _showSnackError(e);
    }
  }

  void clearFactEditConflict() {
    if (state.factEditConflict != null) {
      emit(state.copyWith(factEditConflict: null));
    }
  }

  Future<void> removeFact({required String factCardId}) async {
    if (_rejectIfDiscussionReadOnly()) return;
    emit(state.copyWith(status: const StateIsLoading()));
    try {
      await _case.removeFact(
        beaconId: state.beaconId,
        factCardId: factCardId,
      );
      await load();
      _showMessage(const BeaconFactRemoveSuccessMessage());
    } on Object catch (e) {
      _showSnackError(e);
    }
  }

  Future<void> setFactVisibility({
    required String factCardId,
    required int visibility,
  }) async {
    if (_rejectIfDiscussionReadOnly()) return;
    emit(state.copyWith(status: const StateIsLoading()));
    try {
      await _case.setFactVisibility(
        beaconId: state.beaconId,
        factCardId: factCardId,
        visibility: visibility,
      );
      await load();
      _showMessage(const BeaconFactVisibilitySuccessMessage());
    } on Object catch (e) {
      _showSnackError(e);
    }
  }

  Future<bool> sendMessage({
    required String body,
    List<RoomPendingUpload> uploads = const [],
    List<CommittedMention> explicitMentions = const [],
  }) =>
      _enqueueMessage(body, uploads, explicitMentions, detachDraft: false) ??
      Future.value(false);

  /// Returns a delivery future only after accepting the submitted snapshot.
  /// A locally refused submission still belongs to the editable field.
  Future<bool>? enqueueMessage(
    String body,
    List<RoomPendingUpload> uploads,
    List<CommittedMention> explicitMentions,
  ) => _enqueueMessage(body, uploads, explicitMentions, detachDraft: true);

  Future<bool>? _enqueueMessage(
    String body,
    List<RoomPendingUpload> uploads,
    List<CommittedMention> explicitMentions, {
    required bool detachDraft,
  }) {
    if (!_hasSendAccount || _rejectIfDiscussionReadOnly()) return null;
    final trimmed = body.trim();
    final quotedFact = state.pendingQuotedFact;
    if (trimmed.isEmpty && uploads.isEmpty && quotedFact == null) return null;
    _stopTyping();
    final leading = body.length - body.trimLeft().length;
    final trailing = body.trimRight().length;
    final mentions = [
      for (final mention in explicitMentions)
        if (mention.start >= leading && mention.end <= trailing)
          (
            userId: mention.userId,
            start: mention.start - leading,
            end: mention.end - leading,
          ),
    ];
    final target = state.replyTarget;
    final key = _uuid.v4();
    final profile = GetIt.I<ProfileCubit>().state.profile;
    final now = DateTime.now().toUtc();
    final last = _lastSubmittedAt;
    final createdAt = last != null && !now.isAfter(last)
        ? last.add(const Duration(microseconds: 1))
        : now;
    _lastSubmittedAt = createdAt;
    final send = RoomSend(
      key: key,
      submittedBody: body,
      uploads: uploads,
      mentions: mentions,
      replyTarget: target,
      quotedFact: quotedFact,
      message: RoomMessage(
        id: 'local:$key',
        beaconId: state.beaconId,
        authorId: profile.id,
        body: trimmed,
        createdAt: createdAt,
        author: profile,
        threadItemId: state.threadItemId,
        replyToMessageId: target?.id,
        replyToAuthorId: target?.authorId,
        replyToAuthorTitle: target?.author.shownName,
        replyToBodyExcerpt: target != null ? roomReplyExcerpt(target) : null,
        replyToHasAttachments: target?.attachments.isNotEmpty ?? false,
        mentionSpans: [
          for (final mention in mentions)
            RoomMessageMentionSpan(
              userId: mention.userId,
              offset: mention.start,
              length: mention.end - mention.start,
            ),
        ],
      ),
    );
    final storedDraft = readBeaconRoomComposerDraft(state.beaconId);
    void consumeSubmittedDraft() {
      final clearReply = target != null && identical(state.replyTarget, target);
      final clearQuote =
          quotedFact != null && identical(state.pendingQuotedFact, quotedFact);
      if (clearReply || clearQuote) {
        emit(
          state.copyWith(
            replyTarget: clearReply ? null : state.replyTarget,
            pendingQuotedFact: clearQuote ? null : state.pendingQuotedFact,
          ),
        );
      }
      if (readBeaconRoomComposerDraft(state.beaconId) == storedDraft) {
        clearBeaconRoomComposerDraft(state.beaconId);
        _syncUnsavedLeaveGuard('');
      }
    }

    // The queued composer hands off its draft on acceptance. A caller of
    // sendMessage retains its draft, including reply and quote, until delivery.
    if (detachDraft) consumeSubmittedDraft();
    return _outbox.submit(send).then((sent) {
      if (sent && !detachDraft && !isClosed && _hasSendAccount) {
        consumeSubmittedDraft();
      }
      return sent;
    });
  }

  void retrySend(String key) {
    if (!_hasSendAccount || _rejectIfDiscussionReadOnly()) return;
    unawaited(_outbox.retry(key));
  }

  void cancelUpload(String key) => _outbox.cancel(key);

  void acknowledgeSendRestore(String key) {
    if (_outbox.acknowledgeRestore(key) case final restore?) {
      emit(
        state.copyWith(
          replyTarget: state.replyTarget ?? restore.replyTarget,
          pendingQuotedFact: state.pendingQuotedFact ?? restore.quotedFact,
        ),
      );
    }
  }

  RoomState _withSendView(RoomState next) {
    final view = _outbox.view(isOffline: _isOffline);
    final failure = view.failures.lastOrNull?.reason;
    return next.copyWith(
      outbox: view,
      sendFailedOffline: view.isOfflineFailure(failure),
      sendUnconfirmed: failure == RoomSendFailure.unconfirmed,
    );
  }

  void _onOutboxUpdate(RoomOutboxUpdate update) {
    final optimistic = _outbox.optimistic.toList();
    final current = _hasSendAccount;
    final messages = state.messages
        .where(
          (m) =>
              !_pendingLocalMessageIds.contains(m.id) &&
              (current || m.authorId != _outbox.accountId),
        )
        .toList();
    _pendingLocalMessageIds
      ..clear()
      ..addAll(optimistic.map((m) => m.id));
    final delivered = update.delivered;
    if (delivered != null) {
      final returned = delivered.message;
      final reconciled =
          _deferredOwnPaintByServerId.remove(returned.id) ?? returned;
      _carryAcrossActiveRefresh(reconciled);
      messages.add(reconciled);
    } else {
      // Prefer a hydrated server row already in this view to the local fallback.
      final shown = messages.map((m) => m.id).toSet();
      messages.addAll(_outbox.confirmed.where((m) => !shown.contains(m.id)));
    }
    emit(
      _withSendView(
        state.copyWith(
          myUserId: current ? _outbox.accountId : state.myUserId,
          messages: _sortMessages(
            _dedupeMessages([...messages, ...optimistic]),
          ),
          unreadBandMessageId: delivered == null
              ? state.unreadBandMessageId
              : null,
          unreadBandCount: delivered == null ? state.unreadBandCount : 0,
          loadError: null,
        ),
      ),
    );
    if (_pendingLocalMessageIds.isEmpty) _flushDeferredOwnPaints();
    if (delivered != null) {
      if (current && update.failed == null) {
        _fireArmedComposerIntent(delivered.send.message.body);
      }
      unawaited(markSeenNowIfNeeded());
      if (delivered.send.uploads.isNotEmpty) {
        unawaited(_requestRefresh(scope: _RoomRefreshScope.messages));
      }
    } else if (update.failed != null) {
      unawaited(_requestRefresh(scope: _RoomRefreshScope.messages));
    }
    if (update.failed?.reason
        case RoomSendFailure.rejected || RoomSendFailure.attachments) {
      if (update.error case final error?) _showSnackError(error);
    }
  }

  Future<void> toggleReaction({
    required String messageId,
    required String emoji,
  }) async {
    if (_rejectIfDiscussionReadOnly()) return;
    final idx = state.messages.indexWhere((m) => m.id == messageId);
    final previousMessages = idx >= 0
        ? List<RoomMessage>.from(state.messages)
        : null;

    if (idx >= 0) {
      final optimistic = List<RoomMessage>.from(state.messages);
      optimistic[idx] = toggleRoomMessageReactionLocally(
        optimistic[idx],
        emoji,
        GetIt.I<ProfileCubit>().state.profile,
      );
      emit(state.copyWith(messages: optimistic));
    }

    try {
      await _case.toggleReaction(
        beaconId: state.beaconId,
        messageId: messageId,
        emoji: emoji,
      );
    } on Object catch (e) {
      if (previousMessages != null) {
        emit(state.copyWith(messages: previousMessages));
      }
      _showSnackError(e);
    }
  }

  Future<void> editMessage({
    required String messageId,
    required String newBody,
  }) async {
    if (_rejectIfDiscussionReadOnly()) return;
    emit(state.copyWith(status: const StateIsLoading()));
    try {
      await _case.editMessage(
        beaconId: state.beaconId,
        messageId: messageId,
        body: newBody,
      );
      await load();
    } on Object catch (e) {
      _showSnackError(e);
    }
  }

  Future<void> deleteMessage({required String messageId}) async {
    final archivedPostOwnMessage =
        capabilities.pinnedStrip == RoomPinnedStrip.postRoot &&
        (state.beaconExpired || state.beaconStatus == BeaconStatus.closed) &&
        (state.messages.any(
              (message) =>
                  message.id == messageId && message.authorId == state.myUserId,
            ) ||
            _pinnedOffWindowMessages[messageId]?.authorId == state.myUserId);
    if (!archivedPostOwnMessage && _rejectIfDiscussionReadOnly()) return;
    final previousMessages = List<RoomMessage>.from(state.messages);
    final previousReplyTarget = state.replyTarget;
    final previousPinnedJumpIds = state.pinnedJumpMessageIds;
    final previousPinned = Map<String, RoomMessage>.from(
      _pinnedOffWindowMessages,
    );
    _pendingLocalDeleteIds.add(messageId);
    emit(
      state.copyWith(
        messages: state.messages.where((m) => m.id != messageId).toList(),
        replyTarget: state.replyTarget?.id == messageId
            ? null
            : state.replyTarget,
        pinnedJumpMessageIds: [
          for (final id in state.pinnedJumpMessageIds)
            if (id != messageId) id,
        ],
      ),
    );
    _pinnedOffWindowMessages.remove(messageId);
    try {
      await _case.deleteMessage(
        beaconId: state.beaconId,
        messageId: messageId,
      );
      _applyConfirmedMessageDelete(messageId);
      _pendingLocalDeleteIds.remove(messageId);
    } on Object catch (e) {
      _pendingLocalDeleteIds.remove(messageId);
      _pinnedOffWindowMessages
        ..clear()
        ..addAll(previousPinned);
      emit(
        state.copyWith(
          messages: previousMessages,
          replyTarget: previousReplyTarget,
          pinnedJumpMessageIds: previousPinnedJumpIds,
        ),
      );
      _showSnackError(e);
    }
  }

  Future<void> markMessageSemanticDone({required String messageId}) async {
    if (_rejectIfDiscussionReadOnly()) return;
    emit(state.copyWith(status: const StateIsLoading()));
    try {
      await _case.markMessageSemanticDone(
        beaconId: state.beaconId,
        messageId: messageId,
      );
      await load();
    } on Object catch (e) {
      _showSnackError(e);
    }
  }

  Future<void> votePoll({
    required String messageId,
    required String pollingId,
    required List<String> variantIds,
    int? score,
  }) async {
    if (_rejectIfDiscussionReadOnly()) return;
    final idx = state.messages.indexWhere((m) => m.id == messageId);
    List<RoomMessage>? previousMessages;
    if (idx >= 0) {
      final msg = state.messages[idx];
      final poll = RoomPollData.tryParse(msg.pollDataJson);
      if (poll != null) {
        previousMessages = List<RoomMessage>.from(state.messages);
        final optimisticPoll = poll.withOptimisticVote(
          variantIds: variantIds,
          score: score,
        );
        final updated = msg.copyWith(pollDataJson: optimisticPoll.encode());
        final optimistic = List<RoomMessage>.from(state.messages)
          ..[idx] = updated;
        emit(state.copyWith(messages: optimistic));
      }
    }

    try {
      await _case.votePoll(
        pollingId: pollingId,
        variantIds: variantIds,
        score: score,
      );
      // Silent refresh: an optimistic vote is already shown, so reconcile in
      // the background without flipping to StateIsLoading — that would disable
      // the composer and block the keyboard right after voting on a poll.
      unawaited(_requestRefresh(scope: _RoomRefreshScope.messages));
    } on Object catch (e) {
      emit(
        state.copyWith(
          messages: previousMessages ?? state.messages,
        ),
      );
      _showSnackError(e);
    }
  }

  /// Posts a «Who'll take it?» message ([text], optionally replying to
  /// [replyToMessageId]) that asks [candidates], then refetches so it shows at
  /// the end of the room like a freshly sent message.
  Future<void> batonCreate({
    required String text,
    required List<({String userId, int tier})> candidates,
    String? replyToMessageId,
  }) async {
    if (_rejectIfDiscussionReadOnly()) return;
    try {
      await _case.batonCreate(
        beaconId: state.beaconId,
        text: text,
        candidates: candidates,
        replyToMessageId: replyToMessageId,
      );
      await markSeenNowIfNeeded();
      if (!isClosed) {
        emit(
          state.copyWith(
            unreadAnchorAt: null,
            unreadBandMessageId: null,
            unreadBandCount: 0,
          ),
        );
      }
      await _requestRefresh(scope: _RoomRefreshScope.messages);
    } on Object catch (e) {
      _showSnackError(e);
    }
  }

  /// Records the viewer's answer to a «Who'll take it?» baton, showing it
  /// at once and rolling it back when the request fails.
  Future<void> batonRespond({
    required String messageId,
    required String batonId,
    required bool canHelp,
    String? partnerUserId,
  }) async {
    if (_rejectIfDiscussionReadOnly()) return;
    final idx = state.messages.indexWhere((m) => m.id == messageId);
    List<RoomMessage>? previousMessages;
    if (idx >= 0) {
      final msg = state.messages[idx];
      final baton = msg.baton;
      if (baton is RoomBatonCandidateData) {
        previousMessages = List<RoomMessage>.from(state.messages);
        final optimisticPartner = partnerUserId != null && canHelp
            ? RoomBatonMyPartner(
                id: partnerUserId,
                title:
                    state.participants
                        .where((p) => p.userId == partnerUserId)
                        .map((p) => p.userTitle)
                        .firstOrNull ??
                    '',
                status: 'pending',
              )
            : null;
        final updated = msg.copyWith(
          baton: RoomBatonCandidateData(
            id: baton.id,
            status: baton.status,
            myResponse: canHelp
                ? RoomBatonResponse.canHelp
                : RoomBatonResponse.cantHelp,
            outcome: baton.outcome,
            taker: baton.taker,
            coTaker: baton.coTaker,
            myPartner: optimisticPartner,
            partnerInvites: baton.partnerInvites,
          ),
        );
        emit(
          state.copyWith(
            messages: List<RoomMessage>.from(state.messages)..[idx] = updated,
          ),
        );
      }
    }

    try {
      await _case.batonRespond(
        batonId: batonId,
        canHelp: canHelp,
        partnerUserId: partnerUserId,
      );
      // Silent refresh, like [votePoll]: the answer is already shown.
      unawaited(_requestRefresh(scope: _RoomRefreshScope.messages));
    } on Object catch (e) {
      emit(state.copyWith(messages: previousMessages ?? state.messages));
      _showSnackError(e);
    }
  }

  /// A named partner's answer to a together invitation; refetches so the
  /// card shows the server's projection.
  Future<void> batonPartnerRespond({
    required String messageId,
    required String batonId,
    required String inviterUserId,
    required bool accept,
  }) async {
    if (_rejectIfDiscussionReadOnly()) return;
    try {
      await _case.batonPartnerRespond(
        batonId: batonId,
        inviterUserId: inviterUserId,
        accept: accept,
      );
      await _requestRefresh(scope: _RoomRefreshScope.messages);
    } on Object catch (e) {
      _showSnackError(e);
    }
  }

  /// Author: picks who takes the baton (`null` user id = server picks), then
  /// refetches so the card shows the taker.
  ///
  /// The result carries the taker the server resolved and, on a Request
  /// whose plan the author may edit, the plan step to offer (#479, D9). It
  /// is returned to the one caller that picked; a realtime refresh of the
  /// card never produces it, so the offer cannot come back by itself.
  Future<BatonSelectResult> batonSelect({
    required String batonId,
    String? userId,
  }) async {
    if (_rejectIfDiscussionReadOnly()) return const BatonSelectFailed();
    final RoomBatonData? view;
    try {
      view = await _case.batonSelect(batonId: batonId, userId: userId);
    } on Object catch (e) {
      _showSnackError(e);
      return const BatonSelectFailed();
    }
    try {
      await _requestRefresh(scope: _RoomRefreshScope.messages);
    } on Object catch (e) {
      _showSnackError(e);
    }
    final taken =
        view is RoomBatonAuthorData && view.status == RoomBatonStatus.taken
        ? view
        : null;
    final taker = taken?.taker;
    if (taker == null) return const BatonSelected();
    final coTaker = taken?.coTaker;
    return BatonSelected(
      taker: taker,
      coTaker: coTaker,
      planStepOffer: await _batonPlanStepOffer(
        batonId: batonId,
        taker: taker,
        coTaker: coTaker,
      ),
    );
  }

  /// The plan step to offer for a taken baton, or null when the room has no
  /// plan, the plan cannot be read, or the viewer may not edit it.
  Future<BatonPlanStepOffer?> _batonPlanStepOffer({
    required String batonId,
    required RoomBatonTaker taker,
    RoomBatonTaker? coTaker,
  }) async {
    if (!capabilities.plan || isClosed) return null;
    try {
      final plan = await _planCase.fetch(state.beaconId);
      if (!plan.editable) return null;
    } on Object catch (_) {
      // No offer is better than an offer that cannot be saved.
      return null;
    }
    return BatonPlanStepOffer(
      beaconId: state.beaconId,
      batonId: batonId,
      stepId: _newPlanStepId(),
      assigneeId: taker.id,
      assigneeName: taker.title,
      coAssigneeName: coTaker?.title,
      title: _batonAskTitle(batonId),
    );
  }

  /// The baton's ask as a step title: its message text, or, for a reply
  /// without one, the quoted message; cut to the plan's title limit.
  String _batonAskTitle(String batonId) {
    for (final m in state.messages) {
      if (m.baton?.id != batonId) continue;
      final ask = m.body.trim().isNotEmpty
          ? m.body
          : (m.replyToBodyExcerpt ?? '');
      final line = ask.trim().replaceAll(RegExp(r'\s+'), ' ');
      // The server counts UTF-16 units; never split a surrogate pair.
      final title = StringBuffer();
      for (final rune in line.runes) {
        final char = String.fromCharCode(rune);
        if (title.length + char.length > PlanLimits.maxTitleLength) break;
        title.write(char);
      }
      return title.toString();
    }
    return '';
  }

  /// Saves the plan step the author accepted from a [BatonPlanStepOffer]
  /// (with their edited [title]), creating the plan when there is none.
  /// Returns a typed failure for the sheet, or null when the step is present.
  /// Retrying uses the same step id and reads the plan before any write.
  Future<Exception?> createBatonPlanStep(
    BatonPlanStepOffer offer, {
    required String title,
  }) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return const PlanInvalidException();
    try {
      await _planCase.appendStep(
        beaconId: offer.beaconId,
        step: plan_model.PlanStepSnapshot(
          id: offer.stepId,
          title: trimmed,
          assigneeId: offer.assigneeId,
        ),
      );
      _showMessage(const BatonPlanStepCreatedMessage());
      return null;
    } on PlanAssigneeNotAdmittedException {
      return BatonPlanStepAssigneeLeftMessage(name: offer.assigneeName);
    } on Exception catch (e) {
      return e;
    }
  }

  /// Author: cancels the baton, then refetches so the card goes away.
  /// Author: saves an edit of a collecting baton (the ask and who is asked),
  /// then refetches so the card and the message text update.
  Future<void> batonUpdate({
    required String batonId,
    required String text,
    required List<({String userId, int tier})> candidates,
  }) async {
    if (_rejectIfDiscussionReadOnly()) return;
    try {
      await _case.batonUpdate(
        batonId: batonId,
        text: text,
        candidates: candidates,
      );
      await _requestRefresh(scope: _RoomRefreshScope.messages);
    } on Object catch (e) {
      _showSnackError(e);
    }
  }

  Future<void> batonCancel({required String batonId}) async {
    if (_rejectIfDiscussionReadOnly()) return;
    try {
      await _case.batonCancel(batonId: batonId);
      await _requestRefresh(scope: _RoomRefreshScope.messages);
    } on Object catch (e) {
      _showSnackError(e);
    }
  }

  /// Creates a poll; returns whether the server took it. On `false` the error
  /// has already been shown and the caller keeps its draft (the sheet stays
  /// open instead of throwing the question and options away). A duplicate
  /// options refusal (code 1346) is rethrown as [PollDuplicateVariantException]
  /// so the sheet can show its own localized message.
  Future<bool> createPoll({
    required String question,
    required List<String> variants,
    String pollType = 'single',
    bool isAnonymous = true,
    bool allowRevote = true,
  }) async {
    if (_rejectIfDiscussionReadOnly()) return false;
    emit(state.copyWith(status: const StateIsLoading()));
    try {
      await _case.createPoll(
        beaconId: state.beaconId,
        question: question,
        variants: variants,
        pollType: pollType,
        isAnonymous: isAnonymous,
        allowRevote: allowRevote,
      );
    } on PollDuplicateVariantException {
      // The composer owns validation feedback and must remain open for editing.
      if (!isClosed) emit(state.copyWith(status: const StateIsSuccess()));
      rethrow;
    } on Object catch (e) {
      _showSnackError(e);
      return false;
    }
    try {
      await markSeenNowIfNeeded();
      if (!isClosed) {
        emit(
          state.copyWith(
            unreadAnchorAt: null,
            unreadBandMessageId: null,
            unreadBandCount: 0,
          ),
        );
      }
      await load();
    } on Object catch (e) {
      _showSnackError(e);
    }
    return true;
  }

  void _watchRoomPresence(List<BeaconParticipant> participants) {
    final myId = state.myUserId;
    final peerIds = {
      for (final p in participants)
        if (p.userId.isNotEmpty && p.userId != myId) p.userId,
    };
    _presenceRepository.watch('room:${state.beaconId}', peerIds);
  }

  @override
  Future<void> close() async {
    if (GetIt.I.isRegistered<UnsavedChangesGuardPort>()) {
      GetIt.I<UnsavedChangesGuardPort>().setDirty(this, false);
    }
    _hintRefreshRequests.dispose();
    _pinnedOffWindowMessages.clear();
    _pendingLocalDeleteIds.clear();
    _activeMessageRefreshOverlay = null;
    _presenceRepository.unwatch('room:${state.beaconId}');
    // Not awaited: a cancel() with no teardown work returns a root-zone
    // completed future, and awaiting it never resumes under a widget-test
    // fake clock, which left close() (and the host awaiting it) pending.
    unawaited(_refreshSub.cancel());
    unawaited(_catchUpsSub.cancel());
    _case.roomSends.detach(this);
    unawaited(_outboxSub.cancel());
    unawaited(_reachabilitySub?.cancel());
    unawaited(_typingSub.cancel());
    unawaited(_readWatermarkSub.cancel());
    unawaited(_itemSyncSub?.cancel());
    _stopTyping();
    for (final timer in _typingExpiryTimers.values) {
      timer.cancel();
    }
    _typingExpiryTimers.clear();
    // close() is not a read: flush only when the last bottom-of-list callback
    // happened after the last inbound message arrived.
    final atBottomSince = _atBottomSince;
    final lastInbound = _lastInboundAt;
    if (atBottomSince != null &&
        (lastInbound == null || !lastInbound.isAfter(atBottomSince))) {
      await markSeenNowIfNeeded(force: true);
    }
    return super.close();
  }
}
