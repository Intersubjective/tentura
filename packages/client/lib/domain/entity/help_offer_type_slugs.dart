import 'dart:convert' show jsonDecode;

/// Parses `beacon_help_offers.help_type`: a single slug, or JSON array (server
/// stores jsonEncode of selected slugs; see server HelpOfferRepository).
List<String> helpOfferTypeSlugs(String? wire) {
  final t = wire?.trim() ?? '';
  if (t.isEmpty) return [];
  if (t.startsWith('[')) {
    try {
      final decoded = jsonDecode(t);
      if (decoded is List) {
        return decoded
            .map((e) => '$e'.trim())
            .where((s) => s.isNotEmpty)
            .toList();
      }
    } on Object {
      // Malformed JSON; fall through to single slug.
    }
  }
  return [t];
}
