/// #528 — who changed what on a Request, told in its discussion.
///
/// The one writer for Request **edit** lines (next step, title, schedule). Together
/// with the status line (`BeaconRepositoryPort.recordBeaconStatusTransition`)
/// and the leave line (`BeaconRoomRepositoryPort.recordParticipantLeft`) it
/// follows one pattern: a General system line every member sees, plus the
/// paired `beacon_activity_event` (linked by `source_message_id`) for the
/// Request's log. Who must also be *told* is the producer's attention
/// intent, recorded in the same unit of work. See
/// `docs/features/request-change-events.md`.
abstract interface class RequestChangeLogPort {
  /// Records that [actorId] changed [field] (`RequestEditField`) of the
  /// Request [beaconId] from [from] to [to]. Runs inside the caller's unit
  /// of work. A Post or an unchanged value writes nothing.
  ///
  /// A run of edits coalesces: when the newest General message is still this
  /// person's line for the same field and younger than
  /// `kRequestEditLineCoalesceWindow`, that line takes the new value (and
  /// moves to now) instead of a second line being added. The activity log
  /// keeps every edit.
  Future<void> recordEdit({
    required String beaconId,
    required String actorId,
    required String field,
    required String from,
    required String to,
  });

  /// Records that [actorId] changed the schedule of the Request [beaconId]
  /// to the given dates; none at all means it was removed. The caller has
  /// already found the change. A run coalesces as in [recordEdit]. Only the
  /// chat line is written, no activity event. A Post writes nothing.
  Future<void> recordScheduleChange({
    required String beaconId,
    required String actorId,
    required DateTime? startAt,
    required DateTime? endAt,
    required DateTime? deadlineDate,
  });
}
