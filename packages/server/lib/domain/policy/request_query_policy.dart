import 'dart:convert';

/// The encoder reads 256 tokens (`truncation` in the model manifest), and its
/// query prompt with the special tokens takes nine of them.
const _maxQueryTokens = 256 - 9;

final _whitespace = RegExp(r'\s+');

/// The text to search for a Request: its title, then its description, with
/// single spaces, cut after the last whole word that surely fits the encoder.
///
/// The server has no tokenizer while the encoder is off, and the text must not
/// depend on that. So this counts the most tokens that the words can take.
String requestSearchQuery({
  required String title,
  required String description,
}) {
  final query = StringBuffer();
  var tokens = 0;
  for (final word in '$title $description'.split(_whitespace)) {
    if (word.isEmpty) continue;
    final separator = query.isEmpty ? '' : ' ';
    tokens += separator.length + _maxTokens(word);
    if (tokens > _maxQueryTokens) break;
    query.write('$separator$word');
  }
  return query.toString();
}

/// Printable ASCII and Latin-1 and the letters from Ё to џ, without Ѝ, are in
/// the vocabulary, so each is one token at most. Any other character may fall
/// back to a token per byte.
int _maxTokens(String word) => word.runes.fold(
  0,
  (sum, rune) =>
      sum +
      switch (rune) {
        >= 0x21 && <= 0x7e ||
        >= 0xa1 && <= 0xff ||
        >= 0x401 && <= 0x40c ||
        >= 0x40e && <= 0x45f => 1,
        _ => utf8.encode(String.fromCharCode(rune)).length,
      },
);
