@Tags(['pg'])
library;

// The Flutter workspace supplies the HTML parser used by the OAuth tests.
// ignore: depend_on_referenced_packages
import 'package:html/parser.dart' as html;
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/oauth/oauth_authorize_page.dart';
import 'package:tentura_server/domain/use_case/oauth_authorize_case.dart';

import '../../support/disposable_pg_target.dart';
import 'oauth_authorize_pg_fixture.dart';
import 'oauth_page_test_support.dart';

const _legalPaths = ['/terms/ai-assistants', '/privacy'];
const _approve = '[name="decision"][value="approve"]';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_CONSENT_LEGAL_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_consent_legal',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }
  late OAuthAuthorizeFixture fixture;
  setUpAll(() async => fixture = await OAuthAuthorizeFixture.start(target));
  setUp(() => fixture.reset());

  for (final (language, acceptance, assistant) in [
    (
      'en',
      r'\b(?:allow\w*|approv\w*)\b.*\b(?:accept\w*|agree\w*)\b.*\b(?:terms|addendum)\b',
      r'\bAI[\s\-‑–]+assistants?\b',
    ),
    (
      'ru',
      'разреш.*(?:принима|соглаша|соглас).*(?:услови|дополнени)',
      r'(?:ИИ[\s\-‑–]+(?:помощник|ассистент)|'
          '(?:помощник|ассистент)[а-яё]* (?:на базе ИИ|с искусственным интеллектом))',
    ),
  ]) {
    test(
      'OAuth in $language shows legal links and acceptance before Allow',
      () async {
        final login = await expectOAuthHtml(
          await fixture.authorize(
            acceptLanguage: language,
            state: 'before-sign-in',
          ),
        );
        final profile = html.parse(
          renderOAuthAuthorizePage(
            (
              tx: 'profile',
              step: const OAuthProfileSetup(csrf: 'token', displayName: ''),
            ),
            ru: language == 'ru',
            needInvite: false,
            googleEnabled: false,
          ),
        );
        for (final earlier in [login, profile]) {
          expect(earlier.querySelector(_approve), isNull);
          for (final path in _legalPaths) {
            expect(earlier.querySelector('a[href="$path"]'), isNull);
          }
        }

        final consent = await expectOAuthHtml(
          await fixture.authorize(
            session: await fixture.session(),
            acceptLanguage: language,
          ),
        );
        expect(consent.documentElement?.attributes['lang'], language);
        final allow = consent.querySelector(_approve);
        expect(allow, isNotNull);
        // DOM serialization retains the reading order. Limit checks to the
        // content before the real approval control, not head metadata or CSS.
        final rendered = consent.body!.innerHtml;
        final preceding = html.parseFragment(
          rendered.substring(0, rendered.indexOf(allow!.outerHtml)),
        );
        final acceptPattern = RegExp(acceptance, caseSensitive: false);
        final assistantPattern = RegExp(
          assistant,
          caseSensitive: false,
          unicode: true,
        );
        final acceptsAssistantTerms = pageText(preceding.text)
            .split(RegExp('[.!?]+'))
            .any(
              (sentence) =>
                  acceptPattern.hasMatch(sentence) &&
                  assistantPattern.hasMatch(sentence),
            );
        final missing = [
          for (final path in _legalPaths)
            if (pageText(
              preceding.querySelector('a[href="$path"]')?.text,
            ).isEmpty)
              'visible link to $path',
          if (!acceptsAssistantTerms)
            'sentence saying that allowing accepts the AI assistant terms',
        ];
        expect(missing, isEmpty, reason: 'Missing from consent before Allow');
      },
    );
  }
}
