import 'dart:convert';

import 'package:tentura_root/domain/deadline_date.dart';

import 'package:tentura/domain/entity/beacon_activity_event_consts.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/room_message.dart';

/// What a `scheduleChanged` system line says (server contract, #1316):
/// payload `{version: 1, field: "schedule", startAt, endAt, deadlineDate}`
/// with the Request's schedule after the change. No date at all means the
/// schedule was removed. The actor is the line's author.
class RoomScheduleChange {
  const RoomScheduleChange({this.startAt, this.endAt, this.deadlineDate});

  /// Null for any other row or an unreadable payload.
  static RoomScheduleChange? fromMessage(RoomMessage m) {
    if (m.semanticMarker != BeaconRoomSemanticMarker.scheduleChanged) {
      return null;
    }
    final raw = m.systemPayloadJson;
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['version'] != 1 ||
          decoded['field'] != RequestEditField.schedule) {
        return null;
      }
      return RoomScheduleChange(
        startAt: _date(decoded['startAt'], dateOnly: false),
        endAt: _date(decoded['endAt'], dateOnly: false),
        deadlineDate: _date(decoded['deadlineDate'], dateOnly: true),
      );
    } on FormatException {
      return null;
    }
  }

  /// An unreadable date is an error, so it never reads as a removed one.
  static DateTime? _date(Object? wire, {required bool dateOnly}) {
    if (wire == null) return null;
    final date = wire is String ? parseDeadlineDisplay(wire) : null;
    if (date == null || date.dateOnly != dateOnly) {
      throw FormatException('Invalid schedule date', wire);
    }
    return date.value;
  }

  final DateTime? startAt;
  final DateTime? endAt;

  /// The calendar day the author picked; [endAt] is then only its cutoff.
  final DateTime? deadlineDate;
}
