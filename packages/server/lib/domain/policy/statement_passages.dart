/// Keep the original passage for context and add independent skills. Split
/// long prose at sentence boundaries and wrap very long lines so the 256-token
/// encoder sees the tail too. Bound the work even for lists of tiny bullets.
/// The multiline / 320 character backfill predicate is mirrored in m0445.
List<String> statementPassages(String text) {
  const width = 320;
  const limit = 16;
  final lines = text.split(RegExp(r'[\r\n]+'));
  final parts = <String>{};
  for (final line in lines) {
    final sentences = line.runes.length > width
        ? line.split(RegExp(r'(?<=[.!?;])\s+'))
        : [line];
    for (final sentence in sentences) {
      var rest = sentence.trim();
      while (rest.runes.length > width) {
        final prefix = String.fromCharCodes(rest.runes.take(width));
        final space = prefix.lastIndexOf(' ');
        final end = space > width ~/ 2 ? space : prefix.length;
        parts.add(rest.substring(0, end));
        rest = rest.substring(end).trimLeft();
      }
      if (rest.isNotEmpty) parts.add(rest);
    }
  }
  if (parts.isEmpty || (parts.length == 1 && parts.first == text.trim())) {
    return const [];
  }
  final size = (parts.length / limit).ceil();
  return {
    for (var i = 0; i < parts.length; i += size)
      parts.skip(i).take(size).join('\n'),
  }.toList();
}
