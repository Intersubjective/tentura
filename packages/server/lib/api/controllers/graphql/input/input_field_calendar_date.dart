part of '_input_types.dart';

final _calendarDatePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// The UTC date [value] names as canonical `YYYY-MM-DD`, or null.
DateTime? tryParseCalendarDate(String value) {
  if (!_calendarDatePattern.hasMatch(value)) return null;
  final [year, month, day] = value.split('-').map(int.parse).toList();
  final date = DateTime.utc(year, month, day);
  // DateTime normalizes calendar overflows.
  return date.month == month && date.day == day ? date : null;
}

/// Strict ISO calendar-date parser: canonical `YYYY-MM-DD` only.
DateTime parseCalendarDate(String value, {String fieldName = 'resumeOn'}) =>
    tryParseCalendarDate(value) ??
    (throw ArgumentError.value(
      value,
      fieldName,
      'must be a valid canonical ISO calendar date YYYY-MM-DD',
    ));

class InputFieldCalendarDate {
  InputFieldCalendarDate({required String fieldName})
    : field = GraphQLFieldInput(fieldName, graphQLString.nonNullable());

  final GraphQLFieldInput<String, String> field;

  DateTime fromArgsNonNullable(Map<String, dynamic> args) {
    final raw = args[field.name];
    if (raw is! String) {
      throw ArgumentError.value(
        raw,
        field.name,
        'required calendar date argument is missing or invalid',
      );
    }
    return parseCalendarDate(raw, fieldName: field.name);
  }
}
