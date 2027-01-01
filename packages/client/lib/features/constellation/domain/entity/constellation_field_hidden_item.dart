import 'package:meta/meta.dart';

import 'constellation_field_target_kind.dart';

enum FieldHideDuration { day, week, forever }

@immutable
final class ConstellationFieldHiddenItem {
  const ConstellationFieldHiddenItem({
    required this.targetKind,
    required this.targetId,
    required this.title,
    required this.authorId,
    required this.hiddenAt,
    this.expiresAt,
    this.authorName,
  });

  final ConstellationFieldTargetKind targetKind;
  final String targetId;
  final String title;
  final String authorId;
  final String? authorName;
  final DateTime hiddenAt;
  final DateTime? expiresAt;
}
