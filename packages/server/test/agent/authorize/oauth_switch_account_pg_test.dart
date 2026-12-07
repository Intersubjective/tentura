@Tags(['pg'])
library;

import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import 'oauth_authorize_pg_fixture.dart';
import 'oauth_page_test_support.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_SWITCH_ACCOUNT_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_switch',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  const otherUser = 'Uoauthswitchother';
  late OAuthAuthorizeFixture fixture;
  late Uri authorizeUri;
  setUpAll(() async {
    fixture = await OAuthAuthorizeFixture.start(target);
    authorizeUri = Uri.parse(fixture.origin).resolve('/oauth/authorize');
    await fixture.query(
      'INSERT INTO public."user" (id, display_name, public_key) '
      'VALUES (@id, @id, @key)',
      {'id': otherUser, 'key': pgTestPublicKey('oauthauthorize', 2)},
    );
  });
  setUp(() => fixture.reset());

  Future<Response> resume(String tx, {BrowserSession? session}) async =>
      fixture.api(
        Request(
          'GET',
          authorizeUri.replace(queryParameters: {'tx': tx}),
          headers: {if (session != null) 'cookie': session.cookie},
        ),
      );

  Future<Object?> revokedAt(BrowserSession session) async {
    final rows = await fixture.query(
      'SELECT revoked_at FROM public.account_session WHERE id = @id',
      {'id': session.id},
    );
    return rows.single.single;
  }

  Future<RenderedOAuthForm> consentFor(BrowserSession session) async {
    final form = switchAccountForm(
      await expectOAuthHtml(await fixture.authorize(session: session)),
      authorizeUri,
    );
    expect(
      await authorizeBinding(fixture, form.fields['tx']!.single),
      [session.id, session.user, isNotEmpty],
    );
    return form;
  }

  for (final invalid in ['missing CSRF', 'wrong CSRF', 'cross-site Origin']) {
    test(
      'switch account refuses $invalid and preserves the session and binding',
      () async {
        final session = await fixture.session();
        final form = await consentFor(session);
        final tx = form.fields['tx']!.single;
        final before = await authorizeBinding(fixture, tx);
        expect(await revokedAt(session), isNull);

        final fields = Map<String, List<String>>.of(form.fields);
        if (invalid == 'missing CSRF') fields.remove('csrf');
        if (invalid == 'wrong CSRF') {
          fields['csrf'] = ['${fields['csrf']!.single}-wrong'];
        }
        final response = await form.send(
          fixture,
          session,
          submittedFields: fields,
          origin: invalid == 'cross-site Origin'
              ? 'https://other.example.test'
              : null,
        );
        expect(response.statusCode, 403, reason: await response.readAsString());
        expectOAuthHeaders(response, page: 'refused switch account');
        expect(await revokedAt(session), isNull);
        expect(await authorizeBinding(fixture, tx), before);
      },
    );
  }

  test(
    'switch account revokes the old cookie, clears consent and returns to login for the same transaction',
    () async {
      final session = await fixture.session();
      final form = await consentFor(session);
      final tx = form.fields['tx']!.single;

      var response = await form.send(fixture, session);
      expect(response.statusCode, anyOf(200, 302, 303));
      expectOAuthHeaders(response, page: 'successful switch account');
      expect(await revokedAt(session), isA<DateTime>());
      expect(await authorizeBinding(fixture, tx), [null, null, null]);
      if (response.statusCode != 200) {
        final location = response.headers['location'];
        expect(location, isNotNull);
        final destination = form.action.resolve(location!);
        expect(destination.origin, fixture.origin);
        expect(destination.path, authorizeUri.path);
        expect(destination.queryParameters['tx'], tx);
        response = await fixture.api(Request('GET', destination));
      }
      expectLoginPage(await expectOAuthHtml(response), tx);
      expectLoginPage(
        await expectOAuthHtml(await resume(tx, session: session)),
        tx,
      );
      expect(await authorizeBinding(fixture, tx), [null, null, null]);
    },
  );

  test(
    'after switching users, only the new account’s consent token can authorize the same transaction',
    () async {
      final first = await fixture.session();
      final form = await consentFor(first);
      final tx = form.fields['tx']!.single;
      final oldCsrf = form.fields['csrf']!.single;

      final switched = await form.send(fixture, first);
      expect(switched.statusCode, anyOf(200, 302, 303));
      expect(await authorizeBinding(fixture, tx), [null, null, null]);

      final second = await fixture.session(user: otherUser);
      final newPage = await expectOAuthHtml(await resume(tx, session: second));
      final newForm = switchAccountForm(newPage, authorizeUri);
      expect(newForm.fields['tx'], [tx]);
      final newCsrf = newForm.fields['csrf']!.single;
      expect(newCsrf, isNot(oldCsrf));
      expect(
        await authorizeBinding(fixture, tx),
        [second.id, second.user, isNotEmpty],
      );

      final refused = await fixture.decide(
        tx: tx,
        session: second,
        csrf: oldCsrf,
        originHeader: fixture.origin,
      );
      expect(refused.statusCode, 403, reason: await refused.readAsString());
      await fixture.expectIssued(grants: 0, codes: 0);

      final approved = await fixture.decide(
        tx: tx,
        session: second,
        csrf: newCsrf,
        originHeader: fixture.origin,
      );
      expect(approved.statusCode, 302, reason: await approved.readAsString());
      await fixture.expectIssued(grants: 1, codes: 1);
      expect(await fixture.query('SELECT user_id FROM public.agent_grant'), [
        [second.user],
      ]);
    },
  );
}
