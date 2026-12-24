import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/beacon_room_state.dart';
import 'package:tentura/domain/entity/coordination_item.dart';
import 'package:tentura/domain/entity/quoted_fact.dart';
import 'package:tentura/domain/entity/room_baton_data.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_read_watermark.dart';
import 'package:tentura/ui/bloc/state_base.dart';

import '../../domain/use_case/room_send_outbox.dart';

part 'room_state.freezed.dart';

@freezed
abstract class RoomState extends StateBase with _$RoomState {
  const factory RoomState({
    @Default('') String beaconId,

    // DORMANT(item-threads): non-null selects item-thread UI mode; always null in production.
    // Rooms are General-only (guard: beacon_room_message_general_only_guard, DiscussionScopeDisabledException); thread_item_id is always NULL for new rows. Do not design for this path. See #192.
    /// Non-null when viewing a coordination item thread (not main room).
    String? threadItemId,

    /// Viewer user id; own-authored messages never count as unread.
    @Default('') String myUserId,
    @Default(<RoomMessage>[]) List<RoomMessage> messages,
    @Default(<BeaconParticipant>[]) List<BeaconParticipant> participants,

    /// True after [participants] has been populated at least once this session.
    @Default(false) bool participantsLoaded,

    /// Peer (and own) room read watermarks keyed by userId; merged per-user
    /// with max(fetched, existing) so a refresh never regresses a newer value.
    @Default(<String, RoomReadWatermark>{})
    Map<String, RoomReadWatermark> readWatermarks,

    /// Other members typing in this room right now, in the order they began;
    /// never the viewer.
    @Default(<String>[]) List<String> typingUserIds,

    /// True after [readWatermarks] has been fetched successfully at least once.
    @Default(false) bool readWatermarksLoaded,
    @Default(<BeaconFactCard>[]) List<BeaconFactCard> factCards,
    BeaconRoomState? roomState,
    CoordinationItem? openCoordinationBlocker,
    CoordinationItem? currentCoordinationPlan,

    /// Synced from `BeaconViewCubit` via `ThreadHostCubit`; null until content
    /// has loaded. Unknown is locked for UI (see [canWriteDiscussion]).
    BeaconStatus? beaconStatus,

    /// The host's Post is past its `expiresAt` (status may still be open),
    /// synced with [beaconStatus]; locks writes like a closed status.
    @Default(false) bool beaconExpired,

    /// Questions mode only: the server's `canPost` for the viewer, which
    /// replaces the Request-status rule. Null in every other room.
    bool? lobbyCanPost,

    /// Request author's user id, synced with [beaconStatus]. The author has
    /// no participant row, so this is how [isPlanEditor] knows them (#379).
    String? beaconAuthorId,
    @Default(StateIsSuccess()) StateStatus status,

    /// The first full room snapshot has arrived. Refreshes, realtime rows and
    /// secondary slices never set or reset this first-load latch.
    @Default(false) bool firstLoadDone,

    /// Message the composer is replying to; null when reply mode is off.
    RoomMessage? replyTarget,

    /// Fact the composer is quoting; null when no quote is pending. Cleared
    /// only after a successful send, like [replyTarget].
    QuotedFact? pendingQuotedFact,

    /// Text to put into the composer (another surface asked for it, e.g.
    /// plan «Не успеваю»); [composerPrefillSeq] bumps per request. Cleared
    /// once the composer has taken it.
    String? composerPrefill,
    @Default(0) int composerPrefillSeq,

    /// Off-window jump targets merged into [messages]; excluded from unread.
    @Default(<String>[]) List<String> pinnedJumpMessageIds,
    String? scrollToMessageId,
    String? pendingFactsFocusFactId,

    /// Current (refreshed) card after a correctFact revision conflict; null
    /// when there is no unresolved conflict.
    BeaconFactCard? factEditConflict,

    /// Live read watermark: advances when the reader reaches the bottom and
    /// is what gets flushed to the server.
    DateTime? unreadAnchorAt,

    /// «Unread · N» band, snapshotted from [unreadAnchorAt] on the first
    /// successful load of this visit and kept while reading to the bottom
    /// (#528). Cleared when the viewer posts; null when nothing was unread.
    String? unreadBandMessageId,
    @Default(0) int unreadBandCount,

    /// Cleared after mark-seen is flushed (`markSeenNowIfNeeded`) this session.
    @Default(true) bool pendingMarkSeen,

    /// The last send failed because the network was unreachable; the
    /// composer keeps the text and shows «Not sent» with Retry (#513).
    @Default(false) bool sendFailedOffline,

    /// The last send timed out: it may or may not be saved. The composer keeps
    /// the text and offers Retry, which reuses the send's idempotency key, so
    /// it can not post the message twice (#654).
    @Default(false) bool sendUnconfirmed,
    RoomOutboxView? outbox,
    Object? loadError,
  }) = _RoomState;

  const RoomState._();

  int get outstandingBatonAsks => {
    for (final message in messages)
      if (message.baton case RoomBatonCandidateData(
        :final id,
        status: RoomBatonStatus.collecting,
        myResponse: RoomBatonResponse.waiting,
      ))
        id,
  }.length;

  bool get hasError => loadError != null;

  /// Ordinary discussion writes: the status allows them and the Post is not
  /// expired. Unknown ([beaconStatus] null) is locked.
  bool get canWriteDiscussion =>
      lobbyCanPost ??
      (beaconStatus != null &&
          beaconStatus!.allowsDiscussionWrites &&
          !beaconExpired);

  /// Author / steward / admitted may edit the plan when coordination is allowed.
  bool get isPlanEditor {
    if (myUserId.isEmpty) return false;
    if (beaconAuthorId == myUserId) return true;
    for (final p in participants) {
      if (p.userId != myUserId) continue;
      if (p.role == BeaconParticipantRoleBits.author ||
          p.role == BeaconParticipantRoleBits.steward) {
        return true;
      }
      return p.roomAccess == RoomAccessBits.admitted;
    }
    return false;
  }

  /// Plan / NOW-line updates. Unknown locked; uses `allowsCoordination`.
  bool get canUpdatePlan =>
      (beaconStatus?.allowsCoordination ?? false) && isPlanEditor;

  bool _isUnreadForViewer(RoomMessage m, DateTime? anchor) {
    if (m.systemMessageKind != null ||
        const {
          BeaconRoomSemanticMarker.participantJoined,
          BeaconRoomSemanticMarker.participantLeft,
          BeaconRoomSemanticMarker.participantRemoved,
        }.contains(m.semanticMarker)) {
      return false;
    }
    if (pinnedJumpMessageIds.contains(m.id)) {
      return false;
    }
    if (myUserId.isNotEmpty && m.authorId == myUserId) {
      return false;
    }
    return anchor == null || m.createdAt.isAfter(anchor);
  }

  /// Earliest unread row: `createdAt` strictly after the snapshotted watermark; all unread when watermark is null.
  /// Own-authored rows are never unread.
  String? get firstUnreadMessageId {
    final anchor = unreadAnchorAt;
    for (final m in messages) {
      if (_isUnreadForViewer(m, anchor)) {
        return m.id;
      }
    }
    return null;
  }

  int get unreadCount {
    final anchor = unreadAnchorAt;
    if (messages.isEmpty) return 0;
    var n = 0;
    for (final m in messages) {
      if (_isUnreadForViewer(m, anchor)) {
        n++;
      }
    }
    return n;
  }

  /// Logical list position of [firstUnreadMessageId] among rows that participate
  /// in unread state — [pinnedJumpMessageIds] are navigation-only and omitted.
  /// Differs from the physical [messages] index when a historical pin precedes
  /// the first unread row. `-1` if nothing unread / list empty.
  int get firstUnreadIndex {
    final id = firstUnreadMessageId;
    if (id == null) return -1;
    var logical = 0;
    for (final m in messages) {
      if (pinnedJumpMessageIds.contains(m.id)) {
        continue;
      }
      if (m.id == id) {
        return logical;
      }
      logical++;
    }
    return -1;
  }

  List<BeaconParticipant> participantsMatchingQuery(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) {
      return participants
          .where(
            (p) =>
                p.roomAccess == RoomAccessBits.admitted && p.handle.isNotEmpty,
          )
          .toList(growable: false);
    }
    return participants
        .where(
          (p) =>
              p.roomAccess == RoomAccessBits.admitted &&
              p.handle.isNotEmpty &&
              p.handle.toLowerCase().contains(q),
        )
        .toList(growable: false);
  }

  /// Active or corrected fact originating from [message].
  BeaconFactCard? factForRoomMessage(RoomMessage message) {
    final lid = message.linkedFactCardId;
    if (lid != null && lid.isNotEmpty) {
      for (final f in factCards) {
        if (f.id == lid) {
          return f;
        }
      }
    }
    for (final f in factCards) {
      if (f.sourceMessageId == message.id) {
        return f;
      }
    }
    return null;
  }
}
