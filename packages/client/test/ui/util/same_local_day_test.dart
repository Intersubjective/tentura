import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/ui/util/ui_utils.dart' as dates;

void main() {
  group('local calendar day equality', () {
    test('00:00 and 23:59 on the same day match', () {
      expect(
        dates.isSameLocalDay(
          DateTime(2026),
          DateTime(2026, 1, 1, 23, 59),
        ),
        isTrue,
      );
    });

    test('23:59 and 00:01 across midnight do not match', () {
      expect(
        dates.isSameLocalDay(
          DateTime(2026, 1, 1, 23, 59),
          DateTime(2026, 1, 2, 0, 1),
        ),
        isFalse,
      );
    });

    test('the same day and month in different years do not match', () {
      expect(
        dates.isSameLocalDay(DateTime(2025), DateTime(2026)),
        isFalse,
      );
    });

    test('a UTC instant and a local time on the same viewer day match', () {
      final localNoon = DateTime(2026, 1, 1, 12);
      // In a non-UTC zone, choose the edge whose UTC calendar date differs.
      final localEdge = localNoon.timeZoneOffset.isNegative
          ? DateTime(2026, 1, 1, 23, 59)
          : DateTime(2026);
      expect(dates.isSameLocalDay(localEdge.toUtc(), localNoon), isTrue);
    });
  });
}
