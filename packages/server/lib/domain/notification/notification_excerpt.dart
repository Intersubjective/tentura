import 'package:characters/characters.dart';

String notificationExcerpt(String text, {int maxChars = 80}) {
  final trimmed = text.trim();
  if (trimmed.length <= maxChars) return trimmed;
  final clusters = trimmed.characters;
  if (clusters.skip(maxChars).isEmpty) return trimmed;
  return '${clusters.take(maxChars - 1)}…';
}
