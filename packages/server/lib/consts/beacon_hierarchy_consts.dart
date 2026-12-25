/// Persisted `beacon_child_commands.result_state` values.
abstract final class BeaconChildCommandResultState {
  static const created = 0;
  static const replayed = 1;
  static const alreadyPromoted = 2;
}

/// Persisted `beacon_hierarchy_deliveries.direction` wire values.
abstract final class BeaconHierarchyDeliveryDirectionWire {
  static const ancestor = 'ancestor';
  static const child = 'child';
}

/// Persisted `beacon_hierarchy_deliveries.state` wire values.
abstract final class BeaconHierarchyDeliveryStateWire {
  static const pending = 'pending';
  static const leased = 'leased';
  static const delivered = 'delivered';
  static const suppressed = 'suppressed';
  static const parked = 'parked';
}

/// `beacon_room_message.system_message_kind` discriminator for system-authored rows.
abstract final class BeaconRoomSystemMessageKind {
  static const hierarchyLifecycle = 1;
  static const childCreated = 2;
  static const closureStory = 3;
  static const convertedToRequest = 4;

  /// A Post closed by budding (plan C5); payload `{childBeaconId, title}`.
  static const postClosed = 5;

  /// Request plan lines (markers 14..17, #220).
  static const plan = 6;

  /// A Request's status changed (U090). Author is the actor, null for an
  /// automatic change; payload `{version: 1, fromStatus, toStatus, reason}`
  /// (smallint statuses, `BeaconLifecycleChangeReason`).
  static const statusChanged = 7;

  /// #528: someone changed the Request's next step, title or schedule. Author
  /// is the actor; payload `{version: 1, field, from, to}` (`RequestEditField`),
  /// or the new dates under `BeaconRoomSemanticMarker.scheduleChanged`.
  /// A run of edits of one field by one person coalesces into one line
  /// ([kRequestEditLineCoalesceWindow]).
  static const requestEdited = 8;
}

/// #528: an edit joins the previous `requestEdited` line when that line is
/// still the newest one in General, is the same person's edit of the same
/// field, and is younger than this.
const kRequestEditLineCoalesceWindow = Duration(minutes: 10);

/// Opaque hierarchy list cursor version.
const kBeaconHierarchyCursorVersion = 1;
