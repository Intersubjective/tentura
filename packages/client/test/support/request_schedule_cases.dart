import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/entity/beacon.dart';

/// Shared inputs, not computed expectations. Run the same table with the Dart
/// process in Europe/Amsterdam and Etc/GMT+8. The end instant is deliberately
/// on the previous viewer-local day in both; it must not drive the date label.
class RequestScheduleCase {
  const RequestScheduleCase({
    required this.name,
    required this.now,
    required this.endAt,
    required this.schedule,
    this.watching,
    this.deadlineDate,
    this.startAt,
    this.status = BeaconStatus.open,
    this.overdue = false,
    this.quiet = false,
  });

  final String name;
  final DateTime now;
  final DateTime endAt;
  final DateTime? deadlineDate;
  final DateTime? startAt;
  final BeaconStatus status;
  final String schedule;
  final String? watching;
  final bool overdue;
  final bool quiet;

  Beacon applyTo(Beacon beacon) => beacon.copyWith(
    startAt: startAt,
    endAt: endAt,
    deadlineDate: deadlineDate,
    status: status,
  );

  Map<String, Object?> get wireFields => {
    'start_at': startAt?.toUtc().toIso8601String(),
    'end_at': endAt.toUtc().toIso8601String(),
    'deadline_date': deadlineDate?.toIso8601String().split('T').first,
    'status': status.smallintValue,
  };
}

final requestScheduleCases = [
  for (final (month, day, season) in [(3, 29, 'spring'), (10, 25, 'autumn')])
    for (final (dayOffset, hour, minute, label, passed) in [
      (0, 21, 30, 'due today', false),
      (0, 23, 59, 'due today', false),
      (1, 0, 0, 'Deadline passed', true),
    ])
      RequestScheduleCase(
        name:
            '$season date-only deadline at ${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}',
        now: DateTime(2026, month, day + dayOffset, hour, minute),
        endAt: DateTime.utc(2026, month, day - 1, 21),
        deadlineDate: DateTime.utc(2026, month, day),
        schedule: label,
        watching: label,
        overdue: passed,
      ),
  RequestScheduleCase(
    name: 'distant date-only deadline retains the picked calendar day',
    now: DateTime(2026, 6, 1, 12),
    endAt: DateTime.utc(2026, 6, 14, 21),
    deadlineDate: DateTime.utc(2026, 6, 15),
    schedule: 'by Jun 15',
    watching: 'Jun 15, 2026',
    quiet: true,
  ),
  RequestScheduleCase(
    name: 'timed deadline still counts down before its instant',
    now: DateTime(2026, 6, 15, 21, 30),
    endAt: DateTime(2026, 6, 15, 22),
    schedule: 'due in 30m',
    watching: 'due today',
  ),
  RequestScheduleCase(
    name: 'timed deadline passes at its exact instant',
    now: DateTime(2026, 6, 15, 22),
    endAt: DateTime(2026, 6, 15, 22),
    schedule: 'Deadline passed',
    watching: 'Deadline passed',
    overdue: true,
  ),
  RequestScheduleCase(
    name: 'event ending at its exact instant is historical, not overdue',
    now: DateTime(2026, 6, 15, 22),
    startAt: DateTime(2026, 6, 15, 18),
    endAt: DateTime(2026, 6, 15, 22),
    schedule: 'Jun 15',
    watching: 'Ended',
    quiet: true,
  ),
  RequestScheduleCase(
    name: 'Final check keeps the picked day quiet after the old cutoff',
    now: DateTime(2026, 6, 16, 12),
    endAt: DateTime.utc(2026, 6, 14, 21),
    deadlineDate: DateTime.utc(2026, 6, 15),
    status: BeaconStatus.reviewOpen,
    schedule: 'Jun 15',
    quiet: true,
  ),
];
