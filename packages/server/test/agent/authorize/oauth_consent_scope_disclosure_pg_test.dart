@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

// The HTML parser is resolved by the Flutter workspace for this test.
// ignore: depend_on_referenced_packages
import 'package:html/dom.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import 'oauth_authorize_pg_fixture.dart';
import 'oauth_page_test_support.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_CONSENT_SCOPE_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_consent_scopes',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthAuthorizeFixture fixture;
  setUpAll(() async => fixture = await OAuthAuthorizeFixture.start(target));
  setUp(() => fixture.reset());

  test(
    'Consent scope disclosures fit within a 375×667 phone in English and Russian',
    () async {
      final session = await fixture.session();
      final pages = <String, Object>{};
      for (final language in ['en', 'ru']) {
        for (final (kind, scopes) in [
          ('full', authorizeScopes),
          ('read', ['tentura.read']),
        ]) {
          final response = await fixture.authorize(
            session: session,
            acceptLanguage: language,
            overrides: {'scope': scopes.join(' ')},
          );
          final body = await response.readAsString();
          expect(response.statusCode, 200, reason: body);
          pages['$language-$kind'] = {
            'scopes': scopes,
            'response': {
              'status': 200,
              'headers': response.headers,
              'body': body,
            },
          };
        }
      }
      // The browser check needs Node with Playwright and Chrome; CI installs
      // them, a plain local server-pg run may not have them.
      if (!File(
        '../../scripts/e2e_focus/node_modules/playwright/package.json',
      ).existsSync()) {
        markTestSkipped('playwright is not installed in scripts/e2e_focus');
        return;
      }
      final scratch = await Directory.systemTemp.createTemp('oauth-phone-');
      addTearDown(() => scratch.delete(recursive: true));
      final input = await File('${scratch.path}/pages.json').writeAsString(
        jsonEncode({
          'url': '${fixture.origin}/oauth/authorize',
          'pages': pages,
        }),
      );
      // Chrome needs a short temporary path for its Unix sockets.
      final result = await Process.run(
        'timeout',
        [
          '60s',
          'node',
          '../../scripts/e2e_focus/oauth_consent_phone.mjs',
          input.path,
        ],
        environment: {...Platform.environment, 'TMPDIR': '/tmp'},
      );
      // Print the paths on both pass and failure for manual review.
      print(result.stdout);
      expect(result.exitCode, 0, reason: result.stderr.toString());
    },
    timeout: const Timeout(Duration(seconds: 70)),
  );

  Future<Document> consent(String language, {String? scopes}) async =>
      expectOAuthHtml(
        await fixture.authorize(
          session: await fixture.session(),
          acceptLanguage: language,
          overrides: {'scope': ?scopes},
        ),
      );

  for (final (language, tenturaRead, discussionsRead) in const [
    (
      'en',
      [
        'help[- ]offer',
        'private note',
        'assessment',
        'check whether given email addresses belong to Tentura accounts '
            'that can be found by email',
      ],
      [
        'other members',
        'message',
      ],
    ),
    (
      'ru',
      [
        'помощ',
        'заметк',
        'оценк',
        'проверять, принадлежат ли указанные адреса электронной почты '
            'аккаунтам Tentura, которые можно найти по почте',
      ],
      [
        'других участников',
        'сообщени',
      ],
    ),
  ]) {
    group('Consent scope disclosures ($language)', () {
      test(
        'read access names help offers, private notes, assessments and email discovery',
        () async {
          final label = _scopeLabel(await consent(language), 'tentura.read');
          _expectDisclosure(label, tenturaRead);
        },
      );

      test(
        'discussion read access names messages from other members',
        () async {
          final label = _scopeLabel(
            await consent(language),
            'discussions.read',
          );
          _expectDisclosure(label, discussionsRead);
        },
      );

      test(
        'all nine requested scopes have a plain-language explanation',
        () async {
          final page = await consent(language);
          final boxes = consentScopes(page);
          expect(
            boxes.map((box) => box.attributes['value']),
            unorderedEquals(authorizeScopes),
          );
          for (final scope in authorizeScopes) {
            final label = pageText(_scopeLabel(page, scope).text);
            expect(label.length, greaterThan(scope.length), reason: scope);
            final explanation = label.replaceAll(scope, '');
            expect(
              explanation,
              matches(
                language == 'ru'
                    ? RegExp('[А-Яа-яЁё]')
                    : RegExp(r'\b[A-Za-z]+\b'),
              ),
              reason: '$scope needs more than a bare scope ID',
            );
          }
        },
      );

      test(
        'a read-only request shows no unrequested scope disclosures',
        () async {
          final full = await consent(language);
          final page = await consent(language, scopes: 'tentura.read');
          expect(consentScopes(page).map((box) => box.attributes['value']), [
            'tentura.read',
          ]);
          final body = pageText(page.body?.text);
          for (final scope in authorizeScopes.where(
            (scope) => scope != 'tentura.read',
          )) {
            final label = pageText(_scopeLabel(full, scope).text);
            expect(body, isNot(contains(label)), reason: scope);
            final explanation = label.replaceAll(scope, '').trim();
            if (explanation.isNotEmpty) {
              expect(body, isNot(contains(explanation)), reason: scope);
            }
          }
          expect(
            body,
            isNot(matches(RegExp(discussionsRead.first, caseSensitive: false))),
          );
        },
      );

      test(
        'both read disclosures are shown without expanding permissions',
        () async {
          final page = await consent(language);
          final collapsed = <String>[];
          for (final scope in ['tentura.read', 'discussions.read']) {
            for (
              Element? ancestor = _scopeLabel(page, scope);
              ancestor != null;
              ancestor = ancestor.parent
            ) {
              if (ancestor.localName == 'details' &&
                  !ancestor.attributes.containsKey('open')) {
                collapsed.add(scope);
                break;
              }
            }
          }
          expect(
            collapsed,
            isEmpty,
            reason: 'read disclosures behind closed details',
          );
        },
      );
    });
  }
}

Element _scopeLabel(Document page, String scope) {
  final box = consentScopes(page).singleWhere(
    (box) => box.attributes['value'] == scope,
  );
  for (
    var ancestor = box.parent;
    ancestor != null;
    ancestor = ancestor.parent
  ) {
    if (ancestor.localName == 'label') return ancestor;
  }
  final id = box.id;
  final label = id.isEmpty
      ? null
      : page
            .querySelectorAll('label')
            .singleWhere(
              (label) => label.attributes['for'] == id,
            );
  expect(label, isNotNull, reason: '$scope has a checkbox label');
  return label!;
}

void _expectDisclosure(Element label, List<String> phrases) {
  expect(
    pageText(label.text),
    allOf(
      phrases
          .map((phrase) => matches(RegExp(phrase, caseSensitive: false)))
          .toList(),
    ),
  );
}
