import 'package:flutter/widgets.dart' show StringCharacters;

/// Mirrors `packages/server/lib/consts/beacon_room_consts.dart`.
abstract final class BeaconParticipantRoleBits {
  static const author = 0;
  static const steward = 1;
  static const helper = 2;
  static const candidate = 3;
  static const watcher = 4;
  static const forwarder = 5;
  static const addressee = 6;
}

abstract final class RoomAccessBits {
  static const none = 0;
  static const requested = 1;
  static const invited = 2;
  static const admitted = 3;
  static const muted = 4;
  static const left = 5;
}

/// Mirrors `packages/server/lib/consts/beacon_participant_status_bits.dart`.
/// Mirrors server [BeaconNextMoveSourceBits].
abstract final class BeaconNextMoveSourceBits {
  static const unspecified = 0;
  static const self = 1;
  static const stewardOrAuthor = 2;
}

/// Mirrors server [BeaconNextMoveStatusBits] (`beacon_participant.next_move_status`).
abstract final class BeaconNextMoveStatusBits {
  static const active = 0;
  static const requested = 1;
  static const done = 2;
  static const declined = 3;
  static const obsolete = 4;
}

/// Mirrors server [BeaconRoomSemanticMarker].
abstract final class BeaconRoomSemanticMarker {
  static const updatePlan = 1;
  static const pinFactPublic = 2;
  static const pinFactPrivate = 3;
  static const participantStatusChanged = 4;
  static const blocker = 5;
  static const needInfo = 6;
  static const done = 7;

  /// Inline poll message — body is empty; poll data arrives in `pollDataJson`.
  static const poll = 8;

  /// Participant admitted to the shared chat.
  static const participantJoined = 9;

  /// Fact card text edited (system line).
  static const factEdited = 10;

  /// Fact card unpinned / removed (system line).
  static const factUnpinned = 11;

  /// «Who'll take it?» baton resolved with a taker (system line).
  static const batonTaken = 12;

  /// «Who'll take it?» message; `body` is the ask (may be empty when it
  /// replies to the message it is about), the baton rides on `baton`.
  static const baton = 13;

  /// Request plan revised: save, restore or an assignee leaving (#220).
  static const planRevised = 14;

  /// Plan steps ticked; consecutive ticks coalesce into one line (#220).
  static const planStepsDone = 15;

  /// «Не успеваю»: an assignee moved or handed over their step (#220).
  static const planCantMake = 16;

  /// The plan was copied from another Request on publish (#220).
  static const planCopied = 17;

  /// An admitted helper withdrew and left the room. `systemPayloadJson`
  /// carries `leftUserId`, `withdrawReason` (key) and an optional `note`.
  static const participantLeft = 18;

  /// The author ended an admitted helper's participation. `systemPayloadJson`
  /// carries only `removedUserId`: no actor, no reason (U41, #489).
  static const participantRemoved = 19;

  /// Several fact cards copied into this Room (system line; count in payload).
  static const factsBrought = 20;

  /// The author changed or removed the Request's schedule (#1316); a
  /// [BeaconRoomSystemMessageKind.requestEdited] line (`RoomScheduleChange`).
  static const scheduleChanged = 21;
}

/// Mirrors server [BeaconRoomSystemMessageKind].
abstract final class BeaconRoomSystemMessageKind {
  static const hierarchyLifecycle = 1;
  static const childCreated = 2;
  static const closureStory = 3;
  static const convertedToRequest = 4;

  /// A Post closed by budding; payload `{childBeaconId, title}`.
  static const postClosed = 5;

  /// Request plan lines (markers 14..17, #220).
  static const plan = 6;

  /// A Request's status changed (U090); payload
  /// `{version: 1, fromStatus, toStatus, reason}` (smallint statuses).
  /// Author is the actor, empty for an automatic change.
  static const statusChanged = 7;

  /// #528: someone changed the Request's next step, title or schedule
  /// ([BeaconRoomSemanticMarker.scheduleChanged]); a text edit's payload is
  /// `{version: 1, field, from, to, edits?}` (`RequestEditField`). Author is
  /// the actor. A run of one person's edits is one line ([RoomRequestEdit]).
  static const requestEdited = 8;
}

/// Quick-picker emojis for room message reactions (`RoomMessageReactionToggle`).
abstract final class BeaconRoomMessageReaction {
  static const quickPickerEmojis = <String>[
    '\u2764\uFE0F',
    '\u{1F64F}',
    '\u{1F91D}',
    '\u{1F4AA}',
    '\u{1F64C}',
    '\u{1F60A}',
    '\u{1F60C}',
    '\u{1F604}',
    '\u{1F62E}',
    '\u{1F914}',
    '\u{1F615}',
    '\u{1F61F}',
    '\u{1F622}',
    '\u{1F620}',
    '\u{1F62C}',
    '\u{1F614}',
  ];
}

/// Mirrors server [BeaconRoomMessageAttachmentKind].
abstract final class BeaconRoomMessageAttachmentKind {
  static const image = 1;
  static const file = 2;
}

/// Mirrors the server's maximum grapheme count for a trimmed room message.
const kMaxRoomMessageBodyLength = 4000;

/// Mirrors server [kMaxRoomMessageAttachments].
const kMaxRoomMessageAttachments = 10;

/// Mirrors server [kMaxRoomMessageAttachmentBytes] (10 MiB).
const kMaxRoomMessageAttachmentBytes = 10 * 1024 * 1024;

/// Mirrors server [kBeaconRoomCurrentLineMaxLength].
const kBeaconRoomCurrentLineMaxLength = 60;

/// Truncates user-authored room current line for compact HUD display.
String clipBeaconRoomCurrentLine(String raw) {
  final t = raw.trim();
  if (t.length <= kBeaconRoomCurrentLineMaxLength) return t;
  // Cut on a character boundary, never half an emoji (#603).
  const room = kBeaconRoomCurrentLineMaxLength - 1;
  var end = 0;
  for (final char in t.characters) {
    if (end + char.length > room) break;
    end += char.length;
  }
  return '${t.substring(0, end)}…';
}

abstract final class BeaconParticipantStatusBits {
  static const watching = 0;
  static const offeredHelp = 1;
  static const candidate = 2;
  static const admitted = 3;
  static const checking = 4;
  static const committed = 5;
  static const needsInfo = 6;
  static const blocked = 7;
  static const done = 8;
  static const withdrawn = 9;
}
