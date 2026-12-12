@Tags(['pg'])
library;

// The HTML parser is resolved by the Flutter workspace for this test.
// ignore: depend_on_referenced_packages
import 'package:html/dom.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/domain/util/email_auth_util.dart'
    show kNewMemberDisplayName;

import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../authorize/oauth_page_test_support.dart';
import 'oauth_email_test_support.dart' show EmailBrowser, sessionCookie;
import 'oauth_google_test_support.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_GOOGLE_NEW_ACCOUNT_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_google_new_account',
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
      setUpDatabase: (target) => setUpGoogleDatabase(target, preload: false),
    );
  });

  Future<void> setDisplayName(String name) async {
    await fixture.query(
      'UPDATE public."user" SET display_name = @name WHERE id = @account',
      {'name': name, 'account': oauthBrowserAccount},
    );
  }

  setUp(() async {
    await fixture.reset();
    await setDisplayName(kNewMemberDisplayName);
    await fixture.query(
      'DELETE FROM public.user_privacy_setting WHERE user_id = @account',
      {'account': oauthBrowserAccount},
    );
  });

  Future<List<Object?>> profile(String account) async {
    final rows = await fixture.query(
      'SELECT u.display_name, COALESCE(p.enabled, true) FROM public."user" u '
      'LEFT JOIN public.user_privacy_setting p ON p.user_id = u.id '
      'WHERE u.id = @account',
      {'account': account},
    );
    return rows.single.toList();
  }

  EmailBrowser signedInBrowser(BrowserSession session) =>
      EmailBrowser(fixture)
        ..receive(Response.ok('', headers: {'set-cookie': session.cookie}));

  Future<({EmailBrowser browser, Uri uri})> openPlaceholderTransaction() async {
    final uri = await openOAuthTransaction(fixture);
    return (browser: signedInBrowser(await fixture.session()), uri: uri);
  }

  test(
    'a Google account flagged as new sees profile setup even with a provider name',
    () async {
      const subject = 'google-new-with-provider-name';
      const providerName = 'Ada from Google';
      final resume = await openOAuthTransaction(fixture);
      final login = await GoogleSignIn.begin(
        fixture,
        returnTo: returnTo(resume),
      );
      final callback = await login.complete(
        subject: subject,
        name: providerName,
      );
      expect(sessionCookie(callback), isNotEmpty);
      final accounts = await googleAccounts(fixture, subject);
      expect(accounts, hasLength(1));
      expect((await profile(accounts.single)).first, providerName);

      final flagged = resume.replace(
        queryParameters: {...resume.queryParameters, 'new': '1'},
      );
      final page = await expectOAuthHtml(await login.browser.send(flagged));
      expectProfileSetupForm(page, flagged);
    },
  );

  test(
    'an account with the placeholder name sees profile setup without a flag',
    () async {
      final (:browser, :uri) = await openPlaceholderTransaction();
      final page = await expectOAuthHtml(await browser.send(uri));
      expectProfileSetupForm(page, uri);
    },
  );

  test(
    'a pending display name prevents approval from a previously opened consent form',
    () async {
      // Open a valid consent form first so the POST carries a genuine session,
      // transaction and CSRF token even when the profile step hides consent.
      await setDisplayName('Named Member');
      final session = await fixture.session();
      final consent = await fixture.consent(session);
      await setDisplayName(kNewMemberDisplayName);

      final approval = await fixture.decide(
        tx: consent.tx,
        session: session,
        csrf: consent.csrf,
        originHeader: fixture.origin,
      );

      final browser = signedInBrowser(session);
      final uri = browser.uri('/oauth/authorize?tx=${consent.tx}');
      final location = approval.headers['location'];
      final refused = approval.statusCode == 403;
      if (refused && approval.mimeType == 'text/plain') {
        expect(location, isNull);
        expect(await approval.readAsString(), 'authorization refused');
        final setup = await expectOAuthHtml(await browser.send(uri));
        expectProfileSetupForm(setup, uri);
      } else {
        expect(
          approval.statusCode,
          anyOf(200, 302, 303, 403),
          reason:
              'approval must be refused or return the user to profile setup',
        );
        final decisionUri = browser.uri('/oauth/authorize/decision');
        if (approval.statusCode == 302 || approval.statusCode == 303) {
          expect(location, isNotEmpty);
          final destination = decisionUri.resolve(location!);
          expect(
            destination.queryParametersAll['code'],
            isNull,
            reason: 'the approval must not return an authorization code',
          );
          expect(destination.origin, fixture.origin);
          expect(destination.path, uri.path);
          expect(destination.queryParametersAll['tx'], [consent.tx]);
        } else {
          expect(location, isNull);
        }
        final setup = await browser.htmlAfter(
          approval,
          decisionUri,
          allowRefusal: refused,
        );
        expectProfileSetupForm(setup.document, setup.uri);
      }
      await fixture.expectIssued(grants: 0, codes: 0);
    },
  );

  test(
    'a whitespace-only name keeps the profile step and shows a validation message',
    () async {
      final (:browser, :uri) = await openPlaceholderTransaction();
      final page = await expectOAuthHtml(await browser.send(uri));
      final setup = expectProfileSetupForm(page, uri);

      final response = await browser.send(
        setup.form.action,
        fields: {
          ...setup.form.fields,
          setup.nameField: ['   '],
        },
      );

      final retry = await browser.htmlAfter(
        response,
        setup.form.action,
        allowRefusal: true,
      );
      expectProfileSetupForm(retry.document, retry.uri);
      expect(await profile(oauthBrowserAccount), [kNewMemberDisplayName, true]);
      final previousText = _messages(page);
      final newText = _messages(retry.document).difference(previousText);
      final nameError = RegExp(
        '(name.{0,50}(required|must|characters|too short|cannot|empty)|'
        '(enter|choose|provide|invalid|valid|required).{0,35}name|'
        '(at least|minimum|between).{0,30}characters|field is required)',
        caseSensitive: false,
      );
      expect(
        newText.where(nameError.hasMatch),
        isNotEmpty,
        reason: 'profile setup explains why the name was refused',
      );
    },
  );

  test(
    'saving a name and turning email discoverability off opens consent',
    () async {
      final (:browser, :uri) = await openPlaceholderTransaction();
      expect(await profile(oauthBrowserAccount), [kNewMemberDisplayName, true]);
      final page = await expectOAuthHtml(await browser.send(uri));
      final setup = expectProfileSetupForm(page, uri);
      final fields = {
        ...setup.form.fields,
        setup.nameField: ['  Ada Lovelace  '],
      };
      _turnOffDiscoverability(setup.choices, fields);

      final response = await browser.send(setup.form.action, fields: fields);

      expect(await profile(oauthBrowserAccount), ['Ada Lovelace', false]);
      final consent = await browser.htmlAfter(response, setup.form.action);
      expectConsentDecision(
        consent.document,
        consent.uri,
        uri.queryParameters['tx']!,
      );
    },
  );
}

Set<String> _messages(Document page) => page
    .querySelectorAll('p, span, small, li, div, [role="alert"], [aria-live]')
    .map((element) => pageText(element.text))
    .where((text) => text.isNotEmpty)
    .toSet();

void _turnOffDiscoverability(
  List<Element> choices,
  Map<String, List<String>> fields,
) {
  final first = choices.first;
  final field = first.attributes['name']!;
  if (first.attributes['type'] == 'checkbox') {
    // Unchecking a checkbox removes its value but preserves any hidden input
    // the form uses to submit the unchecked value.
    final values = [...?fields[field]];
    if (first.attributes.containsKey('checked')) {
      values.remove(first.attributes['value'] ?? 'on');
    }
    if (values.isEmpty) {
      fields.remove(field);
    } else {
      fields[field] = values;
    }
    return;
  }

  final options = first.localName == 'select'
      ? first.querySelectorAll('option:not([disabled])')
      : choices;
  final off = options
      .map((option) => option.attributes['value'])
      .whereType<String>()
      .where((value) => ['false', 'off', 'no', '0'].contains(value));
  expect(off, hasLength(1), reason: 'an explicit discoverability-off choice');
  fields[field] = [off.single];
}
