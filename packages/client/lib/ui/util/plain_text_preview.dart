/// Recognizable tag syntax, not comparisons or free text inside angles.
/// Attributes need an assignment so that e.g. `<b and c>` stays literal.
final _previewTag = RegExp(
  r'''</[a-zA-Z][\w:-]*[ \t]*>|<[a-zA-Z][\w:-]*(?:[ \t]+[a-zA-Z_:][\w:.-]*[ \t]*=[ \t]*(?:"[^"<>\r\n]*"|'[^'<>\r\n]*'|[^\s"'=<>`]+))*[ \t]*/?>''',
);
final _previewWhitespace = RegExp(r'\s+');

/// Shapes user-authored plain text for one-line previews (e.g. Activity).
/// Removes recognizable markup debris (#1109) without interpreting HTML or
/// decoding entities. Literal angle text such as `a<b and c>d` is preserved.
String stripAngleBracketRegionsForPlainPreview(String input) => input
    .replaceAll(_previewTag, '')
    .replaceAll(_previewWhitespace, ' ')
    .trim();

/// One-line/clamped preview of a Post's root excerpt from GQL (#1109).
String postRootExcerptForPlainPreview(String? raw) =>
    stripAngleBracketRegionsForPlainPreview(raw ?? '');
