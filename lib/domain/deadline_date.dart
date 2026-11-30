final _calendarDatePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// A deadline's display value is either a calendar day or an instant.
({DateTime value, bool dateOnly})? parseDeadlineDisplay(String wire) {
  final dateOnly = _calendarDatePattern.hasMatch(wire);
  final value = DateTime.tryParse(dateOnly ? '${wire}T00:00:00Z' : wire);
  if (value == null || dateOnly && calendarDateToWire(value) != wire) {
    return null;
  }
  return (value: value, dateOnly: dateOnly);
}

/// Serializes the calendar components without applying a timezone offset.
String calendarDateToWire(DateTime value) => DateTime.utc(
  value.year,
  value.month,
  value.day,
).toIso8601String().split('T').first;
