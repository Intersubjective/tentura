@Tags(['pg'])
library;

import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import 'oauth_authorize_pg_fixture.dart';
import 'oauth_page_test_support.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_CONSENT_FORM_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_consent_form',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthAuthorizeFixture fixture;
  late Uri authorizeUri;
  setUpAll(() async {
    fixture = await OAuthAuthorizeFixture.start(target);
    authorizeUri = Uri.parse(fixture.origin).resolve('/oauth/authorize');
  });
  setUp(() => fixture.reset());

  Future<RenderedOAuthForm> consentForm(
    BrowserSession session,
    String decision,
  ) async {
    final response = await fixture.authorize(session: session);
    expect(response.headers['referrer-policy'], 'no-referrer');
    final page = await expectOAuthHtml(response);
    final submit = page.querySelector('[name="decision"][value="$decision"]');
    expect(submit, isNotNull, reason: 'consent offers $decision');
    return RenderedOAuthForm.fromSubmit(page, submit!, authorizeUri);
  }

  // Replay the request headers Chrome sends on a same-origin form navigation
  // from a no-referrer page, using the actual controls rendered by the server.
  Future<Response> submitForm(
    RenderedOAuthForm form,
    BrowserSession session, {
    String? fetchSite = 'same-origin',
    Map<String, List<String>>? fields,
  }) async => fixture.api(
    Request(
      'POST',
      form.action,
      headers: {
        'content-type': 'application/x-www-form-urlencoded',
        'cookie': session.cookie,
        'origin': 'null',
        'sec-fetch-site': ?fetchSite,
      },
      body: Uri(queryParameters: fields ?? form.fields).query,
    ),
  );

  for (final (decision, label) in [
    ('approve', 'approval redirects with an authorization code'),
    ('deny', 'denial redirects with access_denied'),
  ]) {
    test('$label from a same-origin form with an opaque Origin', () async {
      final session = await fixture.session();
      final form = await consentForm(session, decision);
      final approve = decision == 'approve';
      if (approve) {
        for (final fetchSite in [null, 'same-site', 'cross-site']) {
          final refused = await submitForm(form, session, fetchSite: fetchSite);
          expect(refused.statusCode, 403, reason: 'Sec-Fetch-Site: $fetchSite');
        }
        final badToken = await submitForm(
          form,
          session,
          fields: {
            ...form.fields,
            'csrf': ['invalid-token'],
          },
        );
        expect(badToken.statusCode, 403, reason: 'invalid consent token');
        await fixture.expectIssued(grants: 0, codes: 0);
      }

      final response = await submitForm(form, session);
      expect(response.statusCode, 302, reason: await response.readAsString());
      final destination = Uri.parse(response.headers['location']!);
      final query = Map<String, String>.of(destination.queryParameters);
      expect(query.remove('state'), authorizeState);
      expect(query.remove('iss'), fixture.origin);
      expect(query.remove('code'), approve ? isNotEmpty : isNull);
      expect(query.remove('error'), approve ? isNull : 'access_denied');
      expect(
        destination.replace(queryParameters: query),
        Uri.parse(authorizeRedirect),
      );
      await fixture.expectIssued(
        grants: approve ? 1 : 0,
        codes: approve ? 1 : 0,
      );
    });
  }

  test(
    'switching accounts from a same-origin form with an opaque Origin returns to sign-in',
    () async {
      final session = await fixture.session();
      final form = await consentForm(session, 'switch_account');
      final tx = form.fields['tx']!.single;

      final response = await submitForm(form, session);
      expect(response.statusCode, 303, reason: await response.readAsString());
      final destination = form.action.resolve(response.headers['location']!);
      expect(destination, authorizeUri.replace(queryParameters: {'tx': tx}));
      final resumed = await fixture.api(
        Request('GET', destination, headers: {'cookie': session.cookie}),
      );
      expectLoginPage(await expectOAuthHtml(resumed), tx);
      await fixture.expectIssued(grants: 0, codes: 0);
    },
  );
}
