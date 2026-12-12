import 'dart:io';

import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_schedule.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/beacon_schedule_presenter.dart';
import 'package:tentura/ui/util/schedule_date_format.dart';

import '../../support/request_schedule_cases.dart';

const _viewerOffsets = {
  'UTC': Duration.zero,
  'Europe/Amsterdam': Duration(hours: 2),
  'Pacific/Kiritimati': Duration(hours: 14),
  'America/Los_Angeles': Duration(hours: -7),
};

const _isTimezoneProbe = bool.fromEnvironment('COMPACT_DEADLINE_TZ_PROBE');

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en');
  });

  final l10n = lookupL10n(const Locale('en'));
  if (_isTimezoneProbe) {
    _testCalendarDeadlines(l10n);
    return;
  }

  group('Request schedule display', () {
    for (final example in requestScheduleCases) {
      test(example.name, () {
        final presentation = beaconSchedulePresentation(
          beacon: example.applyTo(Beacon.empty),
          l10n: l10n,
          now: example.now,
        );

        expect(presentation?.visibleText, example.schedule);
        if (example.quiet) expect(presentation?.urgent, isFalse);
        if (example.overdue) expect(presentation?.urgent, isTrue);
      });
    }
  });

  final now = DateTime(2026, 6, 15, 12);

  Beacon beacon({
    DateTime? startAt,
    DateTime? endAt,
    BeaconStatus status = BeaconStatus.open,
  }) => Beacon.empty.copyWith(
    startAt: startAt,
    endAt: endAt,
    status: status,
  );

  BeaconSchedulePresentation present(Beacon b) =>
      beaconSchedulePresentation(beacon: b, l10n: l10n, now: now)!;

  test('returns null when no schedule dates', () {
    expect(
      beaconSchedulePresentation(beacon: beacon(), l10n: l10n, now: now),
      isNull,
    );
  });

  group('event', () {
    test('upcoming beyond threshold shows absolute date, not urgent', () {
      final p = present(beacon(startAt: now.add(const Duration(days: 5))));
      expect(p.phase, BeaconSchedulePhase.notStarted);
      expect(p.visibleText, 'Jun 20');
      expect(p.urgent, isFalse);
      expect(p.semanticsLabel, l10n.beaconCardScheduleScheduledFor('Jun 20'));
    });

    test('upcoming window beyond threshold shows absolute range', () {
      final p = present(
        beacon(
          startAt: now.add(const Duration(days: 5)),
          endAt: now.add(const Duration(days: 8)),
        ),
      );
      expect(p.visibleText, 'Jun 20 – Jun 23');
      expect(p.urgent, isFalse);
    });

    test('starting within threshold (>24h) shows countdown, not urgent', () {
      final p = present(beacon(startAt: now.add(const Duration(days: 2))));
      expect(p.phase, BeaconSchedulePhase.notStarted);
      expect(p.visibleText, l10n.beaconCardScheduleStartsIn('2d 0h'));
      expect(p.urgent, isFalse);
    });

    test('starting under 24h is urgent', () {
      final p = present(beacon(startAt: now.add(const Duration(hours: 5))));
      expect(p.visibleText, l10n.beaconCardScheduleStartsIn('5h 0m'));
      expect(p.urgent, isTrue);
    });

    test('in progress with far end shows "until" absolute date', () {
      final p = present(
        beacon(
          startAt: now.subtract(const Duration(days: 1)),
          endAt: now.add(const Duration(days: 5)),
        ),
      );
      expect(p.phase, BeaconSchedulePhase.inProgress);
      expect(p.visibleText, l10n.beaconCardScheduleUntil('Jun 20'));
      expect(p.urgent, isFalse);
    });

    test('in progress ending within threshold shows countdown', () {
      final p = present(
        beacon(
          startAt: now.subtract(const Duration(days: 1)),
          endAt: now.add(const Duration(days: 2, hours: 3)),
        ),
      );
      expect(p.visibleText, l10n.beaconCardScheduleEndsIn('2d 3h'));
      expect(p.urgent, isFalse);
    });

    test('in progress without end shows "happening now"', () {
      final p = present(
        beacon(startAt: now.subtract(const Duration(hours: 1))),
      );
      expect(p.visibleText, l10n.beaconCardScheduleHappeningNow);
      expect(p.urgent, isFalse);
    });

    test('finished event is quiet absolute date, never overdue', () {
      final p = present(
        beacon(
          startAt: now.subtract(const Duration(days: 5)),
          endAt: now.subtract(const Duration(hours: 3)),
        ),
      );
      expect(p.phase, BeaconSchedulePhase.finished);
      expect(p.visibleText, 'Jun 10 – Jun 15');
      expect(p.urgent, isFalse);
      expect(
        p.semanticsLabel,
        l10n.beaconCardScheduleEndedOn('Jun 10 – Jun 15'),
      );
    });
  });

  group('deadline (endAt only)', () {
    test('beyond threshold shows "by {date}", not urgent', () {
      final p = present(beacon(endAt: now.add(const Duration(days: 5))));
      expect(p.phase, BeaconSchedulePhase.inProgress);
      expect(p.visibleText, l10n.beaconCardScheduleDeadlineBy('Jun 20'));
      expect(p.urgent, isFalse);
    });

    test('within threshold (>24h) shows "due in", not urgent', () {
      final p = present(beacon(endAt: now.add(const Duration(days: 2))));
      expect(p.visibleText, l10n.beaconCardScheduleDueIn('2d 0h'));
      expect(p.urgent, isFalse);
    });

    test('under 24h is urgent', () {
      final p = present(beacon(endAt: now.add(const Duration(hours: 5))));
      expect(p.visibleText, l10n.beaconCardScheduleDueIn('5h 0m'));
      expect(p.urgent, isTrue);
    });

    test('passed deadline is overdue and urgent', () {
      final p = present(beacon(endAt: now.subtract(const Duration(hours: 3))));
      expect(p.phase, BeaconSchedulePhase.finished);
      expect(p.visibleText, l10n.beaconCardScheduleOverdue);
      expect(p.urgent, isTrue);
    });
  });

  group('hand-off to STATUS axis', () {
    test('reviewOpen renders quiet date with no countdown / no urgency', () {
      final b = beacon(
        startAt: now.subtract(const Duration(days: 5)),
        endAt: now.subtract(const Duration(hours: 3)),
        status: BeaconStatus.reviewOpen,
      );
      final p = present(b);
      expect(p.visibleText, 'Jun 10 – Jun 15');
      expect(p.urgent, isFalse);
      expect(p.phase, BeaconSchedulePhase.finished);
      expect(beaconScheduleNeedsLiveTimer(b, now: now), isFalse);
    });

    test('closed lifecycle hands off even with a future deadline', () {
      final b = beacon(
        endAt: now.add(const Duration(days: 5)),
        status: BeaconStatus.closed,
      );
      final p = present(b);
      expect(p.urgent, isFalse);
      expect(beaconScheduleNeedsLiveTimer(b, now: now), isFalse);
    });
  });

  group('calendar deadlines on compact Request cards', () {
    for (final viewerTimezone in _viewerOffsets.keys) {
      test('preserve the picked day for a viewer in $viewerTimezone', () async {
        // The local timezone is process-wide. A child also keeps this suite
        // from changing the timezone of other tests when CI bundles them.
        final result = await Process.run(
          'timeout',
          [
            '--kill-after=5s',
            '90s',
            'flutter',
            'test',
            '--no-pub',
            '--no-test-assets',
            '--dart-define=COMPACT_DEADLINE_TZ_PROBE=true',
            '--reporter=expanded',
            'test/ui/utils/beacon_schedule_presenter_test.dart',
          ],
          environment: {'TZ': viewerTimezone},
        );
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
      }, timeout: const Timeout(Duration(minutes: 2)));
    }
  });

  group('beaconScheduleNeedsLiveTimer', () {
    test('true only for live countdowns', () {
      expect(
        beaconScheduleNeedsLiveTimer(
          beacon(startAt: now.add(const Duration(hours: 5))),
          now: now,
        ),
        isTrue,
      );
      // Absolute date (beyond threshold) → no timer.
      expect(
        beaconScheduleNeedsLiveTimer(
          beacon(startAt: now.add(const Duration(days: 5))),
          now: now,
        ),
        isFalse,
      );
      // Overdue / finished → no timer.
      expect(
        beaconScheduleNeedsLiveTimer(
          beacon(endAt: now.subtract(const Duration(hours: 3))),
          now: now,
        ),
        isFalse,
      );
    });
  });
}

void _testCalendarDeadlines(L10n l10n) {
  group('calendar deadlines on compact Request cards', () {
    // June 15 at midnight for the UTC+3 author is June 14 at 21:00 UTC.
    final endAt = DateTime.utc(2026, 6, 14, 21);
    final deadlineDate = DateTime.utc(2026, 6, 15);
    final beforeDeadline = DateTime.utc(2026, 6, 1, 12);
    setUpAll(() {
      final viewerTimezone = Platform.environment['TZ'];
      expect(_viewerOffsets, contains(viewerTimezone));
      expect(
        deadlineDate.toLocal().timeZoneOffset,
        _viewerOffsets[viewerTimezone],
        reason: 'The child must run in the selected viewer timezone.',
      );
    });

    final request = Beacon.empty.copyWith(
      endAt: endAt,
      deadlineDate: deadlineDate,
      status: BeaconStatus.open,
    );

    BeaconSchedulePresentation card(Beacon request, DateTime now) =>
        beaconSchedulePresentation(beacon: request, l10n: l10n, now: now)!;

    test('upcoming deadline shows the picked day and agrees with details', () {
      final timed = card(request.copyWith(deadlineDate: null), beforeDeadline);
      expect(
        timed.visibleText,
        l10n.beaconCardScheduleDeadlineBy(
          DateFormat.MMMd('en').format(endAt.toLocal()),
        ),
        reason: 'A timed deadline uses the viewer’s local day.',
      );

      // June 16 at local midnight is the calendar deadline's cutoff.
      final countdown = card(request, DateTime(2026, 6, 14));
      expect(countdown.visibleText, l10n.beaconCardScheduleDueIn('2d 0h'));
      expect(countdown.urgent, isFalse);

      final overdue = card(request, DateTime(2026, 6, 16));
      expect(overdue.visibleText, l10n.beaconCardScheduleOverdue);
      expect(overdue.urgent, isTrue);

      final upcoming = card(request, beforeDeadline);
      final expected = l10n.beaconCardScheduleDeadlineBy('Jun 15');
      final details = formatScheduleSummary(
        null,
        endAt,
        l10n: l10n,
        now: beforeDeadline,
        deadlineDate: deadlineDate,
      );
      expect(
        (
          visibleText: upcoming.visibleText,
          semanticsLabel: upcoming.semanticsLabel,
        ),
        (visibleText: expected, semanticsLabel: expected),
        reason: 'The card should show the same deadline as details ($details).',
      );
      expect(upcoming.visibleText, details);
    });

    test('closed Request shows the picked day in its ended label', () {
      final closed = card(
        request.copyWith(status: BeaconStatus.closed),
        beforeDeadline,
      );
      expect(
        (
          visibleText: closed.visibleText,
          semanticsLabel: closed.semanticsLabel,
        ),
        (
          visibleText: 'Jun 15',
          semanticsLabel: l10n.beaconCardScheduleEndedOn('Jun 15'),
        ),
      );
    });

    test('Request in review shows the picked day without urgency', () {
      final review = card(
        request.copyWith(status: BeaconStatus.reviewOpen),
        beforeDeadline,
      );
      expect(review.urgent, isFalse);
      expect(review.visibleText, 'Jun 15');
    });
  });
}
