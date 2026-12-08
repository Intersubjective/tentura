import '../util/contact_match_key_ring.dart';
import '../util/email_auth_util.dart';

enum AgentPrivateTextMatch { contactDetail, privateNoteFragment }

typedef AgentPrivateText = ({
  Set<({int version, String digest})> emailHashes,
  List<String> phones,
  List<String> notes,
});

final class AgentExfiltrationPolicy {
  const AgentExfiltrationPolicy(this._readPrivateText, this._keyRing);

  final Future<AgentPrivateText> Function(String ownerId) _readPrivateText;
  final ContactMatchKeyRing _keyRing;

  static const _fragmentLength = 41;
  static final _email = RegExp(
    r'(?<![a-z0-9._%+\-])[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}(?![a-z0-9-])',
    caseSensitive: false,
  );
  static final _phone = RegExp(
    r'(?<![\w+])\(?\+?\(?[0-9](?:[0-9(). \t-]*[0-9])?(?!\w)',
  );
  static final _nonDigit = RegExp('[^0-9]');
  static final _phonePrefix = RegExp(r'^[\s(]+');

  /// Returns only the category of the match. Private values stay internal.
  Future<AgentPrivateTextMatch?> check(
    String ownerId,
    Iterable<String> outwardText,
  ) async {
    final texts = outwardText.where((text) => text.isNotEmpty).toList();
    if (texts.isEmpty) return null;
    final private = await _readPrivateText(ownerId);
    final versions = private.emailHashes.map((hash) => hash.version).toSet();
    final phones = private.phones.map(_normalizePhone).toSet();
    for (final text in texts) {
      for (final match in _email.allMatches(text)) {
        final email = normalizeAuthEmail(match[0] ?? '');
        final hashes = _keyRing.candidateHashesForNormalizedEmail(
          email,
          versions,
        );
        if (hashes.any(
          (hash) => private.emailHashes.contains(
            (version: hash.version, digest: hash.digest.toString()),
          ),
        )) {
          return AgentPrivateTextMatch.contactDetail;
        }
      }
      if (_phone
          .allMatches(text)
          .any(
            (match) => phones.contains(_normalizePhone(match[0] ?? '')),
          )) {
        return AgentPrivateTextMatch.contactDetail;
      }
    }

    if (private.notes.isNotEmpty) {
      final fragments = texts.expand(_fragments).toSet();
      if (private.notes.expand(_fragments).any(fragments.contains)) {
        return AgentPrivateTextMatch.privateNoteFragment;
      }
    }
    return null;
  }

  static String _normalizePhone(String value) {
    final prefix = value.replaceFirst(_phonePrefix, '').startsWith('+')
        ? '+'
        : '';
    return prefix + value.replaceAll(_nonDigit, '');
  }

  static Iterable<String> _fragments(String text) sync* {
    final runes = text.runes.toList();
    for (var start = 0; start + _fragmentLength <= runes.length; start++) {
      yield String.fromCharCodes(runes, start, start + _fragmentLength);
    }
  }
}
