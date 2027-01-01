import 'package:tentura_server/domain/exception.dart';

/// Stored independently of beacon kind so later Field target kinds can extend
/// this protocol without changing the key or introducing another hide store.
enum FieldTargetKind {
  request(0),
  post(1),
  person(2);

  const FieldTargetKind(this.value);
  final int value;

  static FieldTargetKind parse(int value) => switch (value) {
    0 => request,
    1 => post,
    2 => person,
    _ => throw IdWrongException(id: 'Field target kind $value'),
  };
}

enum FieldHideDuration {
  day('DAY', 24),
  week('WEEK', 168),
  forever('FOREVER', null);

  const FieldHideDuration(this.wireName, this.hours);
  final String wireName;
  final int? hours;

  static FieldHideDuration parse(String? value) => value == null
      ? forever
      : values.firstWhere(
          (term) => term.wireName == value,
          orElse: () =>
              throw const FormatException('Unknown Field hide duration'),
        );
}

typedef FieldHiddenItem = ({
  FieldTargetKind targetKind,
  String targetId,
  String title,
  String authorId,
  String? authorName,
  DateTime hiddenAt,
  DateTime? expiresAt,
});
