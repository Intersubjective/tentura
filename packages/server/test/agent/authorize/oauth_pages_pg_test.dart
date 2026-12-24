@Tags(['pg'])
library;

// The HTML parser is resolved by the Flutter workspace for this test.
// ignore: depend_on_referenced_packages
import 'package:html/dom.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/agent_auth_repository_port.dart';

import '../../support/disposable_pg_target.dart';
import '../auth/oauth_google_test_support.dart' show setUpGoogleDatabase;
import '../client/chatgpt_cimd_fixture.dart';
import 'oauth_authorize_pg_fixture.dart';
import 'oauth_page_test_support.dart';

const _clientName = '<script>alert(1)</script>';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_PAGES_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_pages',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthAuthorizeFixture fixture;
  setUpAll(() async {
    fixture = await OAuthAuthorizeFixture.start(
      target,
      clientName: _clientName,
      setUpDatabase: (target) => setUpGoogleDatabase(target, preload: false),
    );
    await installChatGptCimdDocument();
  });
  setUp(() => fixture.reset());

  Future<Document> consent({
    String? resource,
    String? scopes,
    String? language,
  }) async => expectOAuthHtml(
    await fixture.authorize(
      session: await fixture.session(),
      acceptLanguage: language,
      overrides: {'resource': resource ?? fixture.resource, 'scope': scopes},
    ),
  );

  Future<String> storedTransaction() async {
    final rows = await fixture.query(
      'SELECT id::text FROM public.oauth_authorize_tx WHERE state = @state',
      {'state': authorizeState},
    );
    expect(rows, hasLength(1));
    return rows.single.single! as String;
  }

  test(
    'OAuth pages, redirects and errors send all four security headers',
    () async {
      final login = await fixture.authorize();
      expect(login.statusCode, 200);
      expectOAuthHeaders(login, page: 'login');

      final session = await fixture.session();
      final authenticated = await fixture.authorize(
        session: session,
        state: 'headers',
      );
      expect(authenticated.statusCode, 200);
      expectOAuthHeaders(authenticated, page: 'consent');

      final bad = await fixture.authorize(overrides: {'code_challenge': null});
      expect(bad.statusCode, 400);
      expectOAuthHeaders(bad, page: 'invalid authorization request');

      final transaction = await fixture.consent(
        session,
        state: 'decision headers',
      );
      final refused = await fixture.decide(
        tx: transaction.tx,
        session: session,
        originHeader: fixture.origin,
      );
      expect(refused.statusCode, 403);
      expectOAuthHeaders(refused, page: 'refused decision');

      final approved = await fixture.decide(
        tx: transaction.tx,
        session: session,
        csrf: transaction.csrf,
        originHeader: fixture.origin,
      );
      expect(approved.statusCode, 302);
      expectOAuthHeaders(approved, page: 'decision redirect');

      final page = await expectOAuthHtml(authenticated);
      final switchForm = switchAccountForm(
        page,
        Uri.parse(fixture.origin).resolve('/oauth/authorize'),
      );
      final switched = await switchForm.send(fixture, session);
      expect(switched.statusCode, anyOf(200, 302, 303));
      expectOAuthHeaders(switched, page: 'switch-account response');
    },
  );

  test('consent displays a DCR client name as escaped text', () async {
    final response = await fixture.authorize(session: await fixture.session());
    final source = await response.readAsString();
    expect(source, contains('&lt;script&gt;'));
    expect(source, isNot(contains('<script>alert')));
  });

  test(
    'consent uses the resource registry and explains attention receipts',
    () async {
      final mcp = await consent();
      expect(
        consentScopes(mcp).map((box) => box.attributes['value']),
        unorderedEquals(authorizeScopes),
      );
      expect(
        pageText(mcp.body?.text),
        matches(
          RegExp(r'acknowledg\w* attention receipts', caseSensitive: false),
        ),
      );
      final calendar = await consent(resource: fixture.limitedResource);
      expect(
        consentScopes(calendar).map((box) => box.attributes['value']),
        ['tentura.read'],
      );
      for (final scope in authorizeScopes.skip(1)) {
        expect(calendar.body?.text, isNot(contains(scope)));
      }
    },
  );

  test(
    'a visitor without a session gets an unbound HTML login continuation',
    () async {
      final response = await fixture.authorize();
      expect(response.statusCode, 200);
      final tx = await storedTransaction();
      expect(await authorizeBinding(fixture, tx), [null, null, null]);
      expectLoginPage(await expectOAuthHtml(response), tx);
    },
  );

  test('OAuth email login offers no device-key signup controls', () async {
    final login = await expectOAuthHtml(await fixture.authorize());
    expectLoginPage(login, await storedTransaction());
    _expectNoDeviceSignup(login);
    expect(
      login.querySelector(
        'form input[type="email"], form input[autocomplete="email"]',
      ),
      isNotNull,
      reason: 'email is a usable sign-in option on the OAuth login page',
    );
  });

  test(
    'OAuth login offers Google with the same authorization transaction',
    () async {
      await expectOAuthHtml(await fixture.authorize());
      final tx = await storedTransaction();
      final resumePath = '/oauth/authorize?tx=$tx';
      final resume = Uri.parse(fixture.origin).resolve(resumePath);
      final login = await expectOAuthHtml(
        await fixture.api(Request('GET', resume)),
      );

      expectLoginPage(login, tx);
      _expectNoDeviceSignup(login);
      final googleLinks = login
          .querySelectorAll('a[href]')
          .map((anchor) => resume.resolve(anchor.attributes['href']!))
          .where((link) => link.path == '/api/auth/google/start');
      expect(
        googleLinks,
        hasLength(1),
        reason: 'a Google sign-in link on OAuth login',
      );
      expect(googleLinks.single.origin, fixture.origin);
      expect(googleLinks.single.queryParametersAll['returnTo'], [resumePath]);
    },
  );

  test(
    'signed-in users must opt into reading discussions when that scope is requested',
    () async {
      for (final requested in [
        ['tentura.read'],
        authorizeScopes,
      ]) {
        final page = await consent(scopes: requested.join(' '));
        final scopes = consentScopes(page);
        expect(
          scopes.map((box) => box.attributes['value']),
          unorderedEquals(requested),
        );
        for (final box in scopes) {
          expect(
            box.attributes.containsKey('checked'),
            box.attributes['value'] != 'discussions.read',
            reason: box.outerHtml,
          );
          expect(
            box.attributes,
            isNot(contains('disabled')),
            reason: box.outerHtml,
          );
        }
      }
    },
  );

  test(
    'consent offers the policy choices and submits their default values',
    () async {
      final page = await consent();
      final defaults = formFields(page.body!);
      for (final (name, choices, defaultValue) in [
        (
          'confirm_mode',
          ['negative_only', 'all_outward', 'none'],
          'negative_only',
        ),
        ('admission_mode', ['any', 'known_only', 'off'], 'any'),
      ]) {
        expect(
          _policyChoices(page, name),
          unorderedEquals(choices),
          reason: name,
        );
        expect(defaults[name], [defaultValue], reason: name);
      }
      expect(
        _policyChoices(page, 'daily_outward_budget'),
        contains('unlimited'),
      );
      expect(defaults['daily_outward_budget'], ['200']);
    },
  );

  for (final language in ['en', 'ru']) {
    final russian = language == 'ru';
    for (final (label, scopes, limitedResource, full) in [
      ('all scopes', authorizeScopes.reversed.join(' '), false, true),
      ('read scope only', 'tentura.read', false, false),
      ('read and profile write', 'tentura.read profile.write', false, false),
      ('limited resource defaults', null, true, false),
    ]) {
      test('consent summary reflects $label ($language)', () async {
        final page = await consent(
          scopes: scopes,
          language: language,
          resource: limitedResource ? fixture.limitedResource : null,
        );
        expect(
          pageText(page.querySelector('h2')?.text),
          full
              ? (russian ? 'Запрошен полный доступ' : 'Full access requested')
              : (russian
                    ? 'Запрошен ограниченный доступ'
                    : 'Limited access requested'),
        );
        _expectTerms(page, russian: russian, full: full);
        expect(
          pageText(page.body?.text),
          isNot(
            contains(russian ? 'всё, что вы можете' : 'can do what you can'),
          ),
        );
      });
    }
  }

  for (final language in [null, 'de', 'ru']) {
    final russian = language == 'ru';
    test(
      'login and consent are ${russian ? 'Russian' : 'English'} for ${language ?? 'no language header'}',
      () async {
        final login = await expectOAuthHtml(
          await fixture.authorize(acceptLanguage: language),
        );
        expectLoginPage(login, await storedTransaction(), russian: russian);
        final page = await consent(language: language);
        final headings = page
            .querySelectorAll('h1, h2, h3')
            .map((h) => pageText(h.text));
        expect(
          headings,
          russian
              ? contains(
                  matches(
                    RegExp('запрошен полный доступ', caseSensitive: false),
                  ),
                )
              : contains('Full access requested'),
        );
        _expectTerms(page, russian: russian, full: true);
      },
    );
  }

  test(
    'ChatGPT CIMD consent labels the client unverified in EN and RU',
    () async {
      final session = await fixture.session();
      for (final (language, unverified, verified) in [
        ('en', 'Unverified client', 'Verified client'),
        ('ru', 'Непроверенный клиент', 'Проверенный клиент'),
      ]) {
        final page = await expectOAuthHtml(
          await fixture.authorize(
            session: session,
            acceptLanguage: language,
            overrides: chatGptAuthorizeParams,
          ),
        );
        final text = pageText(page.body?.text);
        expect(text, contains('ChatGPT'), reason: language);
        expect(text, contains(unverified), reason: language);
        expect(text, isNot(contains(verified)), reason: language);
        expect(
          await getIt<AgentAuthRepositoryPort>().readClient(chatGptClientId),
          (
            id: chatGptClientId,
            kind: 'cimd',
            verified: false,
          ),
        );
      }
    },
  );

  test(
    'the consent client badge reflects the current verification state',
    () async {
      final unverified = pageText((await consent()).body?.text);
      expect(unverified, contains(_clientName));
      expect(
        unverified,
        matches(RegExp(r'\bunverified\b', caseSensitive: false)),
      );

      await fixture.query(
        'UPDATE public.agent_client SET verified = true WHERE id = @client',
        {'client': fixture.clientId},
      );
      addTearDown(() async {
        await fixture.query(
          'UPDATE public.agent_client SET verified = false WHERE id = @client',
          {'client': fixture.clientId},
        );
      });
      final verified = pageText((await consent()).body?.text);
      expect(verified, contains(_clientName));
      expect(verified, matches(RegExp(r'\bverified\b', caseSensitive: false)));
      expect(
        verified,
        isNot(matches(RegExp(r'\bunverified\b', caseSensitive: false))),
      );
    },
  );

  test(
    'submitting the rendered approval creates one grant and returns code and state',
    () async {
      final session = await fixture.session();
      final page = await expectOAuthHtml(
        await fixture.authorize(session: session),
      );
      final approval = page
          .querySelectorAll('button, input[type="submit"]')
          .where(
            (control) =>
                control.attributes['value'] == 'approve' ||
                RegExp(
                  r'\b(allow|approve|authorize|connect)\b',
                  caseSensitive: false,
                ).hasMatch(pageText(control.text)),
          );
      expect(approval, hasLength(1), reason: 'the approval submit control');
      final form = RenderedOAuthForm.fromSubmit(
        page,
        approval.single,
        Uri.parse(fixture.origin).resolve('/oauth/authorize'),
      );
      expect(form.action.path, '/oauth/authorize/decision');
      expect(form.fields['tx'], [await storedTransaction()]);
      expect(form.fields['csrf'], [isNotEmpty]);
      expect(form.fields['decision'], ['approve']);

      final response = await form.send(fixture, session);
      expect(response.statusCode, 302, reason: await response.readAsString());
      final location = Uri.parse(response.headers['location']!);
      final callbackQuery = Map.of(location.queryParameters);
      expect(callbackQuery.remove('code'), isNotEmpty);
      expect(callbackQuery.remove('state'), authorizeState);
      callbackQuery.remove('iss');
      expect(
        location.replace(queryParameters: callbackQuery),
        Uri.parse(authorizeRedirect),
      );
      await fixture.expectIssued(grants: 1, codes: 1);
    },
  );
}

Iterable<String?> _policyChoices(Document page, String name) => page
    .querySelectorAll('select[name="$name"] option, input[name="$name"]')
    .map((option) => option.attributes['value']);

void _expectTerms(
  Document page, {
  required bool russian,
  required bool full,
}) {
  final phrases = russian
      ? [
          'от вашего имени|как вы',
          if (full)
            'если вы одобрите все запрошенные разрешения'
          else
            'только в пределах разрешений, которые вы одобрите',
          'провайдер|поставщик',
          'манипулиров|манипуляц',
          'вы отвечаете|вы нес[её]те ответственность|ответственность.*на вас',
          'ограничить|сузить',
          'отозвать|отключить',
          'настройк',
          'вход.*доступ',
        ]
      : [
          'act on your behalf',
          if (full)
            'if you approve all requested permissions'
          else
            'only within the permissions you approve',
          '(reads|read).*AI provider',
          '(text|messages).*others.*manipulate',
          "(you answer|you are responsible|you're responsible|you’re responsible)",
          '(narrow|limit|restrict)',
          'revoke',
          'settings',
          'sign-ins and access',
        ];
  final paragraphs = page.querySelectorAll('p').map((p) => pageText(p.text));
  expect(
    paragraphs,
    contains(
      allOf(
        phrases
            .map((phrase) => matches(RegExp(phrase, caseSensitive: false)))
            .toList(),
      ),
    ),
    reason: 'one assistant terms paragraph covers all five disclosures',
  );
}

void _expectNoDeviceSignup(Document login) {
  final deviceSignup = RegExp(
    r'\b(?:device[\s_/-]*(?:seed|key)|mnemonic|'
    r'(?:private|public)[\s_/-]*key|seed(?:[\s_/-]*phrase)?)\b',
    caseSensitive: false,
  );
  final controls = login.querySelectorAll('form, a, button, input');
  const attributes = [
    'action',
    'formaction',
    'href',
    'id',
    'name',
    'placeholder',
    'aria-label',
    'autocomplete',
  ];
  for (final control in controls) {
    final markers = [
      for (final attribute in attributes) ?control.attributes[attribute],
      if (control.localName == 'button' || control.localName == 'a')
        control.text,
    ];
    expect(
      markers.where(deviceSignup.hasMatch),
      isEmpty,
      reason: control.outerHtml,
    );
  }
}
