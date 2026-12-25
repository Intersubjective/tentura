final _previewWhitespace = RegExp(r'\s+');

/// Shapes user-authored plain text for one-line previews (e.g. Activity):
/// collapses whitespace runs and trims the ends. Tentura does not render HTML,
/// so typed tags and entities stay exactly as the person wrote them (#1484).
/// Despite the name, nothing between angle brackets is stripped.
String stripAngleBracketRegionsForPlainPreview(String input) =>
    input.replaceAll(_previewWhitespace, ' ').trim();

/// One-line/clamped preview of a Post's root excerpt from GQL.
String postRootExcerptForPlainPreview(String? raw) =>
    stripAngleBracketRegionsForPlainPreview(raw ?? '');
