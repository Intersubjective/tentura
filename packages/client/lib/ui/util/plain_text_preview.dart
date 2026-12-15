/// Shapes user-authored plain text for one-line previews (e.g. Activity).
///
/// Collapses runs of whitespace to a single space and trims ends. Flutter
/// [Text] never interprets HTML, so `<…>` in user copy is shown literally —
/// do not strip angle-bracket regions (#1484).
String collapseWhitespaceForPlainPreview(String input) {
  return input.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// One-line/clamped preview of a Post's root excerpt from GQL (#1109).
String postRootExcerptForPlainPreview(String? raw) {
  final trimmed = raw?.trim() ?? '';
  if (trimmed.isEmpty) return '';
  return collapseWhitespaceForPlainPreview(trimmed);
}
