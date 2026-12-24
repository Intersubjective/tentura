import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/dev_request_deadline_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';

import 'deadline_reminder_sweep_case.dart';
import 'stale_request_reminder_sweep_case.dart';

enum DevDeadlinePhase { beforeDue, afterDue }

typedef DevDeadlineEvidence = ({
  List<DevDeadlineNotice> before,
  List<DevDeadlineNotice> after,
});

/// Moves only one puppet-owned Request and runs the same writers as the worker.
final class DevRequestDeadlineCase {
  const DevRequestDeadlineCase(
    this._requests,
    this._unitOfWork,
    this._reminders,
    this._stale,
  );

  final DevRequestDeadlinePort _requests;
  final MutatingUnitOfWorkPort _unitOfWork;
  final DeadlineReminderSweepCase _reminders;
  final StaleRequestReminderSweepCase _stale;

  Future<DevDeadlineEvidence> run({
    required String requestId,
    required String authorId,
    required DevDeadlinePhase phase,
  }) {
    final now = DateTime.timestamp();
    // The existing system sweeps join this transaction: neither the time move
    // nor the new receipt can commit without the other.
    return _unitOfWork.run(
      action: () async {
        final request = await _requests.lockRequest(requestId);
        if (request == null) throw IdNotFoundException(id: requestId);
        if (request.authorId != authorId) {
          throw const ClosureException.notAuthor();
        }
        if (request.status != BeaconStatus.open) {
          throw const ClosureException.wrongStatus();
        }

        final before = await _requests.notifications(requestId);
        final current = request.endAt;
        switch (phase) {
          case DevDeadlinePhase.beforeDue:
            final tomorrow = DeadlineReminderSweepCase.nextUtcDayStart(now);
            if (current == null ||
                current.isBefore(tomorrow) ||
                !current.isBefore(tomorrow.add(const Duration(days: 1)))) {
              await _requests.setEndAt(requestId, tomorrow);
            }
            // A reminder may already exist from before a deadline edit. Do not
            // replay its key with different immutable notification facts.
            final key = DeadlineReminderSweepCase.sourceEventKey(
              requestId,
              tomorrow,
            );
            if (!before.any((notice) => notice.sourceEventKey == key)) {
              await _reminders.runDue(now: now, beaconId: requestId);
            }
          case DevDeadlinePhase.afterDue:
            if (current == null || !current.isBefore(now)) {
              await _requests.setEndAt(
                requestId,
                now.subtract(const Duration(seconds: 1)),
              );
            }
            await _stale.runDue(now: now, beaconId: requestId);
        }
        return (
          before: before,
          after: await _requests.notifications(requestId),
        );
      },
    );
  }
}
