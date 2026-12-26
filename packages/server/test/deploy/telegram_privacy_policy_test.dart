// Long policy sentences and patterns are split over several literals.
// ignore_for_file: no_adjacent_strings_in_list
// ignore_for_file: missing_whitespace_between_adjacent_strings
@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

String _repoFile(String path) => File('../../$path').readAsStringSync();

const _markdownPath = 'docs/legal/privacy.md';
const _htmlPath = 'packages/landing/privacy.html';
const _servicePath =
    'packages/server/lib/data/service/oidc/telegram_oidc_service.dart';

const _googleSentence =
    'Google sign-in can provide an account identifier, email address, '
    'verification status, name and profile picture information.';

/// The rest of the Authentication row that is not about Telegram.
const _otherAuthenticationSentences = [
  'Email sign-in links or codes, authentication transactions, sessions and '
      'device-key credentials.',
  _googleSentence,
  'Sign-in protection can use hashed IP-address and browser user-agent values.',
  'Recovery and invitation flows process information needed to complete those '
      'steps.',
];

const _googleProviderRow = [
  'Google sign-in',
  'Information needed to authenticate or link a Google account',
  'Google Ireland Limited (users in the EEA) or Google LLC, independent '
      'controller for its own account service',
  'European Economic Area and United States',
  "Google's own terms; Google LLC participates in the EU-US Data Privacy "
      'Framework',
];

/// One form of the published policy, reduced to plain text.
class _Policy {
  _Policy.markdown()
    : path = _markdownPath,
      tableRows = [
        for (final line in _repoFile(_markdownPath).split('\n'))
          if (line.startsWith('|'))
            line
                .substring(1, line.lastIndexOf('|'))
                .split('|')
                .map(_plain)
                .toList(),
      ],
      storageBullets = [
        for (final line in _section(
          _repoFile(_markdownPath),
          start: RegExp(r'^### Necessary storage.*$', multiLine: true),
          end: RegExp('^##', multiLine: true),
        ).split('\n'))
          if (line.startsWith('- ')) _plain(line.substring(2)),
      ];

  _Policy.html()
    : path = _htmlPath,
      tableRows = [
        for (final row in RegExp(
          '<tr>(.*?)</tr>',
          dotAll: true,
        ).allMatches(_repoFile(_htmlPath)))
          [
            for (final cell in RegExp(
              r'<t[dh]\b[^>]*>(.*?)</t[dh]>',
              dotAll: true,
            ).allMatches(row[1]!))
              _plain(cell[1]!),
          ],
      ],
      storageBullets = [
        for (final item in RegExp('<li>(.*?)</li>', dotAll: true).allMatches(
          _section(
            _repoFile(_htmlPath),
            start: RegExp('>Necessary storage</h[1-6]>'),
            end: RegExp('<h[1-6]'),
          ),
        ))
          _plain(item[1]!),
      ];

  final String path;
  final List<List<String>> tableRows;
  final List<String> storageBullets;

  String get authentication =>
      tableRows.singleWhere((row) => row.first == 'Authentication')[1];

  /// What the Authentication row says besides what it already said before
  /// Telegram sign-in existed.
  String get telegramAuthentication {
    var rest = authentication;
    for (final sentence in _otherAuthenticationSentences) {
      rest = rest.replaceFirst(sentence, ' ');
    }
    return rest.trim();
  }
}

String _section(String source, {required Pattern start, required RegExp end}) {
  final from = start.allMatches(source).single.end;
  final rest = source.substring(from);
  final to = end.firstMatch(rest)?.start ?? rest.length;
  return rest.substring(0, to);
}

/// Keeps link targets, written as Markdown writes them, in both forms.
String _plain(String text) => text
    .replaceAllMapped(
      RegExp(r'<a\b[^>]*?href="([^"]*)"[^>]*>(.*?)</a>', dotAll: true),
      (m) => '[${m[2]}](${m[1]})',
    )
    .replaceAll(RegExp('<[^>]+>'), '')
    .replaceAll('&#x27;', "'")
    .replaceAll('&#39;', "'")
    .replaceAll('&quot;', '"')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&amp;', '&')
    .replaceAll('’', "'")
    .replaceAll('`', '')
    .replaceAll('**', '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

List<String> _sentences(String text) => text
    .split(RegExp(r'(?<=[.!?])\s+|;\s*|,?\s+but\s+(?=we\b)'))
    .where((s) => s.isNotEmpty)
    .toList();

RegExp _words(String pattern) => RegExp(pattern, caseSensitive: false);

final _negation = _words(r"\b(not|never|neither|nor|no)\b|n't\b");

final _whereOffered = _words(r'\bwhere\b[^.!?;]{0,60}\boffered\b');

/// A statement that Tentura does not ask for [what].
bool _saysNotAsked(String text, RegExp what) => _sentences(text).any(
  (s) =>
      _words(r'\b(ask|asks|request|requests)\b').hasMatch(s) &&
      _negation.hasMatch(s) &&
      what.hasMatch(s),
);

final _phoneNumber = _words(r'\bphone number\b');
final _messagingPermission = _words(
  r'\bpermission\b[^.!?;]{0,30}\b(messages?|messaging)\b'
  r'|\bmessaging permission\b',
);

/// Where the permissions Tentura requests from Telegram contradict what
/// [policyText] says is not asked for.
List<String> _scopeContradictions(String serviceSource, String policyText) {
  final scope = RegExp(r"'scope':\s*'([^']*)'").firstMatch(serviceSource);
  if (scope == null) return ['the requested scope cannot be read'];
  final requested = scope[1]!.split(RegExp(r'\s+'));
  return [
    if (requested.contains('phone') && _saysNotAsked(policyText, _phoneNumber))
      'the scope asks for phone, the policy says no phone number is asked for',
    if (requested.contains('telegram:bot_access') &&
        _saysNotAsked(policyText, _messagingPermission))
      'the scope asks for telegram:bot_access, the policy says no permission '
          'to send messages is asked for',
  ];
}

/// Problems with how [policy] describes the two sign-in cookies, judged by the
/// names and lifetimes in [consts], the source of lib/consts.dart.
List<String> _cookieProblems(_Policy policy, String consts) {
  String constant(String name, String value) => RegExp(
    '^const(?:\\s+\\w+)?\\s+$name\\s*=\\s*$value;',
    multiLine: true,
  ).firstMatch(consts)![1]!;

  final oauth = constant('kCookieOAuthStateName', "'([^']+)'");
  final confirm = constant('kCookieOidcConfirmationName', "'([^']+)'");
  final oauthSeconds = int.parse(constant('kOAuthStateExpiresIn', r'(\d+)'));
  final confirmSeconds = int.parse(
    constant('kOidcConfirmationExpiresIn', r'(\d+)'),
  );
  final problems = <String>[];

  void check(
    String name,
    String other,
    int seconds,
    Map<String, RegExp> says,
  ) {
    final bullets = policy.storageBullets
        .where((b) => RegExp('${RegExp.escape(name)}(?![\\w-])').hasMatch(b))
        .toList();
    if (bullets.length != 1) {
      problems.add('$name needs one bullet, found ${bullets.length}');
      return;
    }
    if (bullets.single.contains(other)) {
      problems.add('$name shares its bullet with $other');
    }
    // The cookie name itself must not count as an explanation.
    final text = bullets.single.replaceAll(name, ' ');
    for (final entry in says.entries) {
      if (!entry.value.hasMatch(text)) {
        problems.add('the $name bullet does not say: ${entry.key}');
      }
    }
    final durations = _words(
      r'\b(\d+)[ -](second|minute|hour|day)s?\b',
    ).allMatches(text).map((m) => '${m[1]} ${m[2]!.toLowerCase()}').toList();
    final expected = '${seconds ~/ 60} minute';
    if (seconds % 60 != 0 ||
        durations.length != 1 ||
        durations.single != expected) {
      problems.add('the $name bullet gives $durations, not ${expected}s');
    }
  }

  check(oauth, confirm, oauthSeconds, {
    'temporary': _words(r'\btemporar'),
    'Google': _words(r'\bGoogle\b'),
    'Telegram': _words(r'\bTelegram\b'),
    'where offered': _whereOffered,
  });
  check(confirm, oauth, confirmSeconds, {
    'a verified sign-in': _words(r'\bverified sign-?in\b'),
    'confirmation': _words(r'\bconfirm'),
    'a new profile': _words(r'\bnew (Tentura )?profile\b'),
  });
  return problems;
}

void main() {
  final policies = [_Policy.markdown, _Policy.html];
  final paths = [_markdownPath, _htmlPath];

  for (var i = 0; i < policies.length; i++) {
    group(paths[i], () {
      late _Policy policy;
      setUp(() => policy = policies[i]());

      test('says what Tentura receives from Telegram sign-in where it is '
          'offered and used', () {
        final received = _sentences(policy.telegramAuthentication).where(
          (s) =>
              _words(r'\bTelegram\b').hasMatch(s) &&
              _words(r'\boffered\b').hasMatch(s) &&
              _words(r'\b(receives?|provides?)\b').hasMatch(s),
        );
        expect(
          received,
          hasLength(1),
          reason: policy.telegramAuthentication,
        );
        final sentence = received.single;
        for (final said in [
          r'\bwhere\b[^.!?]{0,60}\boffered\b',
          r'\b(use|uses|choose|chooses)\b',
          r'\baccount identifier\b',
          r'\bname\b',
          r'\busername\b',
          r'\bprofile[- ]picture link\b|\blink to [^,.]{0,20}profile picture\b',
        ]) {
          expect(sentence, matches(_words(said)));
        }
      });

      test('keeps the existing Google sign-in sentence', () {
        expect(policy.authentication, contains(_googleSentence));
      });

      test('says the Telegram identifiers and username are kept', () {
        final keeping = _sentences(policy.telegramAuthentication).where((s) {
          final negation = _negation.firstMatch(s);
          final claim = s.substring(0, negation?.start ?? s.length);
          return _words(
                r'\b(keep|keeps|kept|store|stores|stored)\b',
              ).hasMatch(claim) &&
              // Both identifiers: the account one and the Telegram id.
              (_words(r'\bidentifiers\b').hasMatch(claim) ||
                  (_words(r'\bidentifier\b').hasMatch(claim) &&
                      _words(r'\bID\b').hasMatch(claim))) &&
              _words(r'\busername\b').hasMatch(claim);
        });
        expect(keeping, isNotEmpty, reason: policy.telegramAuthentication);
      });

      test('says the Telegram name is used for a new profile', () {
        expect(
          policy.telegramAuthentication,
          matches(
            _words(
              r'\bname\b[^.;]{0,60}\bnew (Tentura )?profile\b'
              r'|\bnew (Tentura )?profile\b[^.;]{0,60}\bname\b',
            ),
          ),
        );
      });

      test('says the Telegram profile picture link is not kept', () {
        const keep = '(keep|kept|store|stored|save|saved)';
        expect(
          policy.telegramAuthentication,
          matches(
            _words(
              '\\bpicture\\b[^.;]{0,40}\\b(not|never)\\b[^.;]{0,15}\\b$keep\\b'
              '|\\b(not|never)\\b[^.;]{0,15}\\b$keep\\b[^.;]{0,40}\\bpicture\\b'
              r'|\bbut not\b[^.;]{0,30}\bpicture\b'
              r'|\bdiscard[^.;]{0,30}\bpicture\b',
            ),
          ),
        );
      });

      test('says no phone number is asked for', () {
        expect(
          _saysNotAsked(policy.telegramAuthentication, _phoneNumber),
          isTrue,
          reason: policy.telegramAuthentication,
        );
      });

      test('says no permission to send messages is asked for', () {
        expect(
          _saysNotAsked(policy.telegramAuthentication, _messagingPermission),
          isTrue,
          reason: policy.telegramAuthentication,
        );
      });

      test('describes both sign-in cookies with the names and lifetimes the '
          'server uses', () {
        expect(_cookieProblems(policy, _repoFile('lib/consts.dart')), isEmpty);
      });

      for (final (constant, changed) in [
        ('kCookieOAuthStateName', "'__Host-renamed_oauth'"),
        ('kCookieOidcConfirmationName', "'__Host-renamed_confirm'"),
        ('kOAuthStateExpiresIn', '900'),
        ('kOidcConfirmationExpiresIn', '900'),
      ]) {
        test('no longer matches the server if $constant changes', () {
          final consts = _repoFile('lib/consts.dart');
          expect(_cookieProblems(policy, consts), isEmpty);
          final altered = consts.replaceFirstMapped(
            RegExp('($constant\\s*=\\s*)[^;]+;'),
            (m) => '${m[1]}$changed;',
          );
          expect(altered, isNot(consts));
          expect(_cookieProblems(policy, altered), isNotEmpty);
        });
      }

      test('lists Telegram sign-in once as an independent provider, where '
          'offered and used', () {
        final rows = policy.tableRows
            .where((row) => row.first.contains('Telegram'))
            .toList();
        expect(rows, hasLength(1));
        final row = rows.single;
        expect(row.first, 'Telegram sign-in');
        expect(row, hasLength(5));
        expect(row, everyElement(isNotEmpty));
        expect(row[2], matches(_words(r'\bindependent controller\b')));
        expect(row[2], matches(_words(r'\bown account service\b')));
        final whole = row.join('. ');
        expect(whole, matches(_whereOffered));
        expect(whole, matches(_words(r'\b(use|uses|used)\b')));
      });

      test("relies on Telegram's own terms for the transfer, without a "
          'guessed mechanism', () {
        final transfer = policy.tableRows
            .singleWhere((row) => row.first == 'Telegram sign-in')
            .last;
        expect(transfer, matches(_words(r"\bTelegram's (own )?terms\b")));
        // A link does not prove that the page states the mechanism: that still
        // needs a manual check against the cited page.
        // Telegram's privacy policy states no Data Privacy Framework basis, so
        // naming one needs a link to the Telegram page that does state it.
        if (_words(r'Data Privacy Framework|\bDPF\b').hasMatch(transfer)) {
          expect(
            transfer,
            matches(_words(r'https://telegram\.org/(privacy|tos)\b')),
          );
        }
        // Telegram's privacy policy states these clauses only for sharing with
        // its own group companies, so they may only be named as that.
        if (_words(
          r'standard contract(ual)? clauses|\bSCCs?\b',
        ).hasMatch(transfer)) {
          expect(transfer, matches(_words(r'\bgroup compan')));
        }
      });

      test('keeps the Google sign-in provider row', () {
        expect(
          policy.tableRows.singleWhere((row) => row.first == 'Google sign-in'),
          _googleProviderRow,
        );
      });

      for (final (permission, asked) in [
        ('phone', 'phone number'),
        ('telegram:bot_access', 'permission to send messages'),
      ]) {
        test('is contradicted if the requested scope gains $permission, since '
            'it says no $asked is asked for', () {
          final source = _repoFile(_servicePath);
          final text = policy.telegramAuthentication;
          expect(_scopeContradictions(source, text), isEmpty);

          final altered = source.replaceFirstMapped(
            RegExp(r"('scope':\s*'[^']*)'"),
            (m) => "${m[1]} $permission'",
          );
          expect(altered, isNot(source));
          expect(
            _scopeContradictions(altered, text),
            [contains('asks for $permission,')],
          );
        });
      }
    });
  }
}
