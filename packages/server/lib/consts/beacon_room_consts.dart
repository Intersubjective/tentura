/// Role on `beacon_participant.role`.
abstract final class BeaconParticipantRoleBits {
  static const author = 0;
  static const steward = 1;
  static const helper = 2;
  static const candidate = 3;
  static const watcher = 4;
  static const forwarder = 5;

  /// Admitted by an inbound forward edge (Post), or kept after conversion.
  static const addressee = 6;
}

/// `beacon_room_message.semantic_marker` — sparse system semantics.
abstract final class BeaconRoomSemanticMarker {
  /// System line emitted when coordinated plan text changes (`beacon_room_state`).
  static const updatePlan = 1;

  /// Pinned fact with `BeaconFactCardVisibilityBits.public`.
  static const pinFactPublic = 2;

  /// Pinned fact visible to Room members only.
  static const pinFactPrivate = 3;

  /// Participant next-move / cue line (participant row updated).
  static const participantStatusChanged = 4;

  /// Message linked to a coordination-item blocker.
  static const blocker = 5;

  /// Need-info request attached to a message / participant cue.
  static const needInfo = 6;

  /// Explicit "mark done" on a message (no inference from chat text).
  static const done = 7;

  /// Inline poll message — body is empty; poll data is in `linkedPollingId`.
  static const poll = 8;

  /// Participant admitted to the shared chat (`systemPayload` carries reason).
  static const participantJoined = 9;

  /// Fact card text edited (system line).
  static const factEdited = 10;

  /// Fact card unpinned / removed (system line).
  static const factUnpinned = 11;

  /// «Who'll take it?» baton resolved with a taker (system line).
  static const batonTaken = 12;

  /// «Who'll take it?» baton message; `body` is the ask (may be empty when it
  /// replies to the message it is about). The baton row hangs off this id.
  static const baton = 13;

  /// Request plan revised: save, restore or an assignee leaving (#220).
  static const planRevised = 14;

  /// Plan steps ticked; consecutive ticks coalesce into one line (#220).
  static const planStepsDone = 15;

  /// «Не успеваю»: an assignee moved or handed over their step (#220).
  static const planCantMake = 16;

  /// The plan was copied from another Request on publish (#220).
  static const planCopied = 17;

  /// An admitted helper withdrew and left the room. `systemPayload` carries
  /// `leftUserId`, `withdrawReason` (key) and an optional `note` (B084).
  static const participantLeft = 18;

  /// The author ended an admitted helper's participation. `systemPayload`
  /// carries only `removedUserId`: no actor, no reason (U41, #489).
  static const participantRemoved = 19;

  /// Several fact cards copied into this Room (system line; count in payload).
  static const factsBrought = 20;

  /// The author changed or removed a published Request's schedule (#1316).
  /// A `requestEdited` system line (kind 8), so it never counts as unread;
  /// `systemPayload` is `{version: 1, field: "schedule", startAt, endAt,
  /// deadlineDate, edits?}` with the schedule after the change.
  static const scheduleChanged = 21;
}

/// Membership lines remain visible in previews but never count as unread.
const kBeaconRoomMembershipLineMarkers = {
  BeaconRoomSemanticMarker.participantJoined,
  BeaconRoomSemanticMarker.participantLeft,
  BeaconRoomSemanticMarker.participantRemoved,
};

/// `beacon_participant.next_move_status` (sparse UX enum).
abstract final class BeaconNextMoveStatusBits {
  static const active = 0;
  static const requested = 1;
  static const done = 2;
  static const declined = 3;
  static const obsolete = 4;
}

/// `beacon_participant.next_move_source` hint for UX.
abstract final class BeaconNextMoveSourceBits {
  static const unspecified = 0;
  static const self = 1;
  static const stewardOrAuthor = 2;
}

/// `beacon_room_message_attachment.kind`
abstract final class BeaconRoomMessageAttachmentKind {
  static const image = 1;
  static const file = 2;
}

/// Max attachments per room message (images + files).
const kMaxRoomMessageAttachments = 10;

/// Max explicit id-anchored text mentions accepted per message.
const kMaxExplicitMentionsPerRoomMessage = 20;

/// Max upload size per attachment (bytes).
const kMaxRoomMessageAttachmentBytes = 10 * 1024 * 1024;

/// Max extended grapheme clusters in a room message body after trimming.
const kMaxRoomMessageBodyLength = 4000;

/// Max length for beacon room `currentLine` (HUD NOW row + plan sync).
const kBeaconRoomCurrentLineMaxLength = 60;

/// `beacon_participant.room_access`.
abstract final class RoomAccessBits {
  static const none = 0;
  static const requested = 1;
  static const invited = 2;
  static const admitted = 3;
  static const muted = 4;
  static const left = 5;
}

/// Admission reason stored in chat join `systemPayload` / activity `diff`.
abstract final class BeaconRoomAdmissionReason {
  static const autoAdmit = 'autoAdmit';
  static const accept = 'accept';
  static const admit = 'admit';
}
