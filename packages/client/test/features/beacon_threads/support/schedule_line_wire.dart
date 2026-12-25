// The chat line for a changed Request schedule, as the server sends it. The
// server's side of the same contract is asserted in packages/server/test/
// domain/use_case/request_schedule_room_line_pg_test.dart. The numbers are
// spelled out because they are the wire values, not the client's constants.

/// `semanticMarker` of the line.
const scheduleLineMarker = 21;

/// `systemMessageKind` of the line: a Request edit.
const scheduleLineKind = 8;

/// The schedule after the change. No date at all means it was removed.
Map<String, Object?> scheduleLinePayload({
  DateTime? startAt,
  DateTime? endAt,
  String? deadlineDate,
}) => {
  'version': 1,
  'field': 'schedule',
  'startAt': startAt?.toIso8601String(),
  'endAt': endAt?.toIso8601String(),
  'deadlineDate': deadlineDate,
};
