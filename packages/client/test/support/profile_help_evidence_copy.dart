import 'dart:convert';
import 'dart:io';

/// The message must tell the viewer the list has nothing to display. The
/// acceptance criteria do not prescribe exact wording for this one message.
final noEvidenceCopy = RegExp(
  "^(?:(?:there (?:is|are)|there['’]s) )?(?:"
  r'no\b.*\b(?:evidence|events|details)|nothing (?:to show|to display))\b',
  caseSensitive: false,
);

final _placeholder = RegExp(r'\{\w+\}');

Map<String, dynamic> readEvidenceArb(String language) =>
    jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
        as Map<String, dynamic>;

// Find messages by their user-facing contract, not an ARB key that has not
// been chosen yet. This also allows reusing a matching existing action label.
enum EvidenceCopy {
  details('View details'),
  outcome('confirmed after {value}', 'Airport pickup'),
  forward('forwarded you to them for {value}', 'Transport'),
  seed('picked by people in your network'),
  hiddenActor('someone in your network'),
  hiddenRequest('a Request you cannot see'),
  loadMore('Load more'),
  empty('Empty evidence list');

  const EvidenceCopy(this.english, [this.example]);

  final String english;
  final String? example;

  Iterable<MapEntry<String, String>> entries(
    Map<String, dynamic> catalog,
  ) sync* {
    for (final MapEntry(:key, :value) in catalog.entries) {
      if (key.startsWith('@') || value is! String) continue;
      if (this == empty) {
        if (noEvidenceCopy.hasMatch(value.trim())) {
          yield MapEntry(key, value);
        }
      } else {
        final normalized = value
            .replaceAll(_placeholder, '{value}')
            .trim()
            .replaceFirst(RegExp(r'[.!]$'), '');
        if (normalized.toLowerCase() == english.toLowerCase()) {
          yield MapEntry(key, value);
        }
      }
    }
  }

  String render(String template, {String? value}) =>
      template.replaceAll(_placeholder, value ?? example ?? '').trim();
}

List<String> missingEvidenceTranslations() {
  final en = readEvidenceArb('en');
  final ru = readEvidenceArb('ru');
  return [
    for (final copy in EvidenceCopy.values)
      if (!copy.entries(en).any((entry) {
        final translation = ru[entry.key];
        return translation is String &&
            translation.trim().isNotEmpty &&
            translation.trim() != entry.value.trim() &&
            RegExp('[А-Яа-яЁё]').hasMatch(translation) &&
            (copy.example == null || _placeholder.hasMatch(translation));
      }))
        copy.english,
  ];
}
