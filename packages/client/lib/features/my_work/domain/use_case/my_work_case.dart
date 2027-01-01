import 'dart:async';

import 'package:injectable/injectable.dart';

import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura/data/service/bookkeeping_refresh_signal.dart';
import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/attention/entity/attention_clear.dart';
import 'package:tentura/domain/attention/entity/my_work_beacon_attention.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_plan/data/repository/beacon_plan_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_room_hints_repository.dart';
import 'package:tentura/features/beacon_threads/domain/entity/beacon_room_invalidation.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/help_offer_event.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_room_card_hints.dart';

import '../../data/repository/archive_repository.dart';
import '../../data/repository/my_work_repository.dart';
import 'package:tentura/features/beacon_view/data/repository/beacon_display_repository.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/closure/domain/entity/closure_state.dart';
import '../derive_my_work_cards.dart';
import '../entity/my_work_card_view_model.dart';
import '../entity/my_work_desk_load_types.dart';

@Order(3)
@singleton
final class MyWorkCase {
  static const _maxAttentionIdsPerRequest = 500;

  MyWorkCase(
    this._repository,
    this._archiveRepository,
    this._forwardRepository,
    this._beaconRepository,
    this._beaconRoomCase,
    this._roomHints,
    this._displayRepository,
    this._closureRepository,
    this._realtimeSyncCase,
    this._bookkeepingRefreshSignal,
    this._attentionCase,
    this._planRepository, [
    this.hides,
  ]);

  final ConstellationFieldHideCase? hides;
  Set<String> get _hidden => hides?.requestIds ?? const {};

  final MyWorkRepository _repository;

  final ArchiveRepository _archiveRepository;

  final ForwardRepository _forwardRepository;

  final BeaconRepository _beaconRepository;

  final BeaconThreadsCase _beaconRoomCase;

  final BeaconRoomHintsRepository _roomHints;

  final BeaconDisplayRepository _displayRepository;
  final ClosureRepository _closureRepository;
  final RealtimeSyncCase _realtimeSyncCase;

  final BookkeepingRefreshSignal _bookkeepingRefreshSignal;

  final AttentionCase _attentionCase;

  /// Request plan writes from My Work rows (#220 §5.8).
  final BeaconPlanRepository _planRepository;

  /// Requests whose plan changed on the server (realtime `beacon_plan`).
  Stream<String> get planChanges => _planRepository.changes;

  /// «Готово» on the viewer's plan step.
  Future<void> planStepDone(String stepId) =>
      _planRepository.setDone(stepId: stepId, done: true);

  /// «Понятно» on plan changes up to [uptoSeq].
  Future<void> planAck({required String beaconId, required int uptoSeq}) =>
      _planRepository.ack(beaconId: beaconId, uptoSeq: uptoSeq);

  Stream<RepositoryEvent<Beacon>> get beaconChanges =>
      _beaconRepository.changes;

  Stream<HelpOfferEvent> get helpOfferChanges =>
      _forwardRepository.helpOfferChanges;

  Stream<String> get forwardChanges => _forwardRepository.forwardChanges;

  Stream<String> get readWatermarkChanges =>
      _beaconRoomCase.readWatermarkChanges;

  Stream<String> get deskRelevantChanges => _beaconRoomCase.deskRelevantChanges;

  Stream<BeaconRoomInvalidation> get deskRelevantInvalidations =>
      _beaconRoomCase.deskRelevantInvalidations;

  Stream<void> get bookkeepingRefresh => _bookkeepingRefreshSignal.stream;

  Stream<void> get catchUps => _realtimeSyncCase.catchUps.map((_) {});

  Future<MyWorkInitResult> fetchInit({required String userId}) async {
    await hides?.ensureLoaded();
    final obligationBeaconIds = await _attentionCase.liveObligationBeacons();
    final init = await _repository.fetchInit(
      hiddenRequestIds: _hidden,
      userId: userId,
      obligationBeaconIds: obligationBeaconIds.toList(),
    );
    final hidden = _hidden;
    if (hidden.isEmpty) return init;
    return (
      authoredNonArchived: init.authoredNonArchived
          .where((b) => !hidden.contains(b.id))
          .toList(),
      helpOfferedNonArchived: init.helpOfferedNonArchived
          .where((r) => !hidden.contains(r.beacon.id))
          .toList(),
      obligationBeacons: init.obligationBeacons
          .where((r) => !hidden.contains(r.beacon.id))
          .toList(),
      archivedCountHint: init.archivedCountHint,
    );
  }

  Future<MyWorkArchivedResult> fetchArchived({required String userId}) async {
    await hides?.ensureLoaded();
    final result = await _repository.fetchArchived(userId: userId);
    final hidden = _hidden;
    if (hidden.isEmpty) return result;
    return (
      authoredArchived: result.authoredArchived
          .where((b) => !hidden.contains(b.id))
          .toList(),
      helpOfferedArchived: result.helpOfferedArchived
          .where((r) => !hidden.contains(r.beacon.id))
          .toList(),
    );
  }

  Future<void> archiveBeacon({
    required String beaconId,
    required String userId,
  }) async {
    await _archiveRepository.archive(beaconId);
    // Notify mounted desk (e.g. under Home while request detail is on root stack).
    _bookkeepingRefreshSignal.notify();
  }

  Future<void> unarchiveBeacon({
    required String beaconId,
    required String userId,
  }) => _archiveRepository.unarchive(beaconId: beaconId, userId: userId);

  Future<bool> withdrawOffer({
    required String beaconId,
    required String message,
    required String reason,
  }) => _forwardRepository.withdraw(
    beaconId: beaconId,
    message: message,
    withdrawReason: reason,
  );

  Future<MyWorkDeskInitLoad> loadDeskInit({required String userId}) async {
    final init = await fetchInit(userId: userId);
    final obligationBeacons = init.obligationBeacons;
    final nonArchived = buildNonArchivedViewModels(
      authoredNonArchived: init.authoredNonArchived,
      helpOfferedNonArchived: init.helpOfferedNonArchived,
      obligationBeacons: obligationBeacons,
    );
    final enriched = await _enrichDeskCards(nonArchived);
    return (
      nonArchivedCards: enriched,
      archivedCountHint: init.archivedCountHint,
    );
  }

  /// Lets the author close a wrapping-up Request from its desk card once the
  /// closure state allows it. A card whose state cannot be read stays as is.
  Future<List<MyWorkCardViewModel>> loadClosureStates(
    List<MyWorkCardViewModel> cards,
  ) async {
    final authoredWrappingUp = [
      for (final c in cards)
        if (c.beacon.status == BeaconStatus.reviewOpen &&
            c.role == MyWorkCardRole.authored)
          c.beaconId,
    ];
    if (authoredWrappingUp.isEmpty) {
      return cards;
    }
    final states = <String, ClosureState>{};
    await Future.wait([
      for (final id in authoredWrappingUp)
        () async {
          try {
            states[id] = await _closureRepository.fetchState(id);
          } on Object catch (_) {
            // Never infer Close now from partial data.
          }
        }(),
    ]);
    return [
      for (final card in cards)
        if (states[card.beaconId]?.canCloseNow == true)
          card.copyWith(showCloseNowCta: true)
        else
          card,
    ];
  }

  Future<Map<String, MyWorkBeaconAttention>> loadMyWorkAttention(
    Set<String> beaconIds,
  ) async {
    if (beaconIds.isEmpty) {
      return const {};
    }
    final ids = beaconIds.toList(growable: false);
    final byBeacon = <String, MyWorkBeaconAttention>{};
    for (
      var offset = 0;
      offset < ids.length;
      offset += _maxAttentionIdsPerRequest
    ) {
      final nextOffset = offset + _maxAttentionIdsPerRequest;
      final end = nextOffset < ids.length ? nextOffset : ids.length;
      final rows = await _attentionCase.myWorkAttention(
        ids.sublist(offset, end).toSet(),
      );
      for (final row in rows) {
        byBeacon[row.beaconId] = row;
      }
    }
    return byBeacon;
  }

  /// Clears one optional event — the clear axis (D02/U10b), not `markSeen`.
  ///
  /// There is no settlement counterpart: generic obligation settlement was
  /// removed in U07b and the server refuses it. Obligations end only through
  /// their source transitions (D04).
  ///
  /// R6 — the result is **returned**. Dropping it on the floor made a
  /// `skipped` and a `denied` answer look exactly like success, so a refusal
  /// left the row hidden and the card dark over live attention.
  Future<AttentionClearResult> clearReceipt(String receiptId) =>
      _attentionCase.clearReceipt(receiptId: receiptId);

  /// Closes the viewer's card for an obligation with nothing left to answer.
  Future<void> dismissObligation(String receiptId) =>
      _attentionCase.dismissReceipt(receiptId);

  /// A Request whose surface or state changed and has to be re-read (U13c).
  Stream<String> get requestInvalidations =>
      _attentionCase.requestInvalidations;

  Future<MyWorkDeskArchivedLoad> loadDeskArchived({
    required String userId,
  }) async {
    final archivedResult = await fetchArchived(userId: userId);
    final archived = buildArchivedViewModels(
      authoredArchived: archivedResult.authoredArchived,
      helpOfferedArchived: archivedResult.helpOfferedArchived,
    );
    final enriched = await _enrichDeskCards(archived);
    return (archivedCards: enriched);
  }

  Future<List<MyWorkCardViewModel>> attachLastActivityEvents(
    List<MyWorkCardViewModel> cards,
  ) async {
    if (cards.isEmpty) {
      return cards;
    }
    final byBeacon = await _repository.fetchLastActivityEventsByBeaconId(
      cards.map((c) => c.beaconId).toList(),
    );
    return [
      for (final card in cards)
        () {
          final last = byBeacon[card.beaconId];
          return last == null ? card : card.copyWith(lastActivityEvent: last);
        }(),
    ];
  }

  Future<List<MyWorkCardViewModel>> _enrichDeskCards(
    List<MyWorkCardViewModel> cards,
  ) async {
    if (cards.isEmpty) {
      return cards;
    }
    // Each read needs only the membership IDs, not another read's result.
    final (withLastEvents, hints, rows) = await (
      attachLastActivityEvents(cards),
      _roomHints.fetchByBeaconIds(cards.map((c) => c.beaconId)),
      _displayRepository.fetchDisplayStatuses([
        for (final c in cards)
          if (c.role == MyWorkCardRole.authored) c.beaconId,
      ]),
    ).wait;
    final byBeacon = {for (final row in rows) row.beaconId: row};
    return _applyRoomInboxSubtitles([
      for (final card in withLastEvents)
        byBeacon.containsKey(card.beaconId)
            ? card.copyWith(displayStatus: byBeacon[card.beaconId])
            : card,
    ], hints);
  }

  List<MyWorkCardViewModel> _applyRoomInboxSubtitles(
    List<MyWorkCardViewModel> cards,
    Map<String, InboxRoomCardHints> hints,
  ) {
    if (cards.isEmpty) {
      return cards;
    }
    return [
      for (final c in cards)
        () {
          final h = hints[c.beaconId];
          if (h == null) {
            return c;
          }
          // #487 — the parent link is not a room detail: a non-member's
          // card still says which Request it is part of.
          final withParent = c.copyWith(
            parentBeaconId: h.parentBeaconId,
            parentTitle: h.parentTitle,
          );
          final unreadFields = (
            roomUnreadCount: h.roomUnreadCount > 0 ? h.roomUnreadCount : 0,
            unreadRoom: h.unreadRoom,
            roomLastSeenAt: h.lastSeenAt,
          );
          if (!h.isRoomMember) {
            return withParent.copyWith(
              roomUnreadCount: unreadFields.roomUnreadCount,
              unreadRoom: unreadFields.unreadRoom,
              roomLastSeenAt: unreadFields.roomLastSeenAt,
            );
          }
          return withParent.copyWith(
            planSlice: h.planSlice,
            roomCurrentLine: h.currentLineSnippet,
            roomOpenBlockerTitle: h.openBlockerTitle,
            roomOpenBlocker: h.openBlocker,
            roomNextMove: h.myNextMove,
            roomLastActivityAt: h.lastActivityAt,
            roomLatestMessageText: h.lastMessageText,
            roomLatestMessageAuthorId: h.lastMessageAuthorId,
            roomLatestMessageAuthorName: h.lastMessageAuthorName,
            roomLatestMessageAt: h.lastMessageAt,
            roomLatestMessageKind: h.lastMessageKind,
            roomUnreadCount: unreadFields.roomUnreadCount,
            unreadRoom: unreadFields.unreadRoom,
            roomLastSeenAt: unreadFields.roomLastSeenAt,
          );
        }(),
    ].map(resolveRoomUnread).toList();
  }

  /// Applies the reader's local Discussion read watermark to [card]'s server
  /// unread count; returns [card] itself when nothing changes.
  MyWorkCardViewModel resolveRoomUnread(MyWorkCardViewModel card) {
    if (card.roomUnreadCount == 0) return card;
    final unread = _beaconRoomCase.resolveUnread(
      beaconId: card.beaconId,
      serverCount: card.roomUnreadCount,
      serverSeenAt: card.roomLastSeenAt,
    );
    return unread == card.roomUnreadCount
        ? card
        : card.copyWith(roomUnreadCount: unread);
  }
}
