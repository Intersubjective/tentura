@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io' show File;

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../authorize/oauth_page_test_support.dart';
import 'oauth_email_test_support.dart'
    show EmailBrowser, expectNoSessionCookie, sessionCookie;
import 'oauth_google_test_support.dart'
    show oauthBrowserAccount, openOAuthTransaction;
import 'oauth_telegram_test_support.dart';

// Bearer tokens are accepted only for ids in the production format.
const _emailMember = 'Ub2b2b2b2b2b2';

/// The whole of Telegram sign-in, one person after another, through the router.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_TELEGRAM_JOURNEY_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_telegram_journey',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthAuthorizeFixture fixture;

  /// `[accounts, credentials, unrevoked sessions]`.
  Future<List<Object?>> totals() async => (await fixture.query('''
SELECT (SELECT count(*) FROM public."user"),
       (SELECT count(*) FROM public.account_credential),
       (SELECT count(*) FROM public.account_session WHERE revoked_at IS NULL)
''')).single.toList();

  Future<String> createInvite() async => (await getIt<InvitationCase>().create(
    userId: oauthBrowserAccount,
    addresseeName: 'New member',
  )).id;

  void useServer({required bool telegram}) {
    setUpAll(() async {
      fixture = await OAuthAuthorizeFixture.start(
        target,
        setUpDatabase: (target) => setUpTelegramDatabase(
          target,
          needInvite: true,
          telegram: telegram,
        ),
      );
    });
  }

  Future<void> addMember() => fixture.query(
    'INSERT INTO public."user" (id, display_name, public_key) '
    'VALUES (@id, @id, @key)',
    {'id': _emailMember, 'key': pgTestPublicKey('telegramjourney', 1)},
  );

  Future<Response> credentialsApi(
    String method,
    String bearer, [
    String path = '',
  ]) async => fixture.api(
    Request(
      method,
      Uri.parse('${fixture.origin}/api/v2/accounts/me/credentials$path'),
      headers: {'authorization': 'Bearer $bearer'},
    ),
  );

  Future<Map<String, Object?>> signInMethods(String bearer) async {
    final response = await credentialsApi('GET', bearer);
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return jsonDecode(body) as Map<String, Object?>;
  }

  group('With Telegram settings and invites required', () {
    useServer(telegram: true);

    test('invite, sign-up, sign-out, sign-in, linking, conflict and '
        'removal', () async {
      const first = 'tg-journey-first';
      const second = 'tg-journey-second';
      const linked = '/#/settings/sign-in-methods?linked=';

      await addMember();
      await fixture.query(
        'INSERT INTO public.account_credential '
        '(id, account_id, type, identifier) '
        "VALUES ('CjourneyEmail', @account, 'email_otp', "
        "'journey@example.test')",
        {'account': _emailMember},
      );
      final invite = await createInvite();
      expect(await totals(), [2, 1, 0], reason: 'before anyone signs in');

      // Invite → Telegram → confirmation.
      final signUp = await TelegramSignIn.begin(
        fixture,
        returnTo: '/invite/$invite',
        invite: invite,
      );
      final confirmation = await TelegramConfirmation.read(
        signUp.browser,
        await signUp.complete(telegramPerson(first)),
      );
      expect(await totals(), [2, 1, 0], reason: 'asked, nothing created');

      // → new account.
      final created = await confirmation.createProfile();
      expect(sessionCookie(created), isNotEmpty);
      final newMember = (await signedInAccount(created))!;
      expect(await totals(), [3, 2, 1], reason: 'new account');

      // Sign out.
      final signOut = await signUp.browser.send(
        signUp.browser.uri('/api/v2/session/logout'),
        fields: const {},
      );
      expect(signOut.statusCode, 200);
      expect(await totals(), [3, 2, 0], reason: 'signed out');

      // Sign in with Telegram.
      final signIn = await TelegramSignIn.begin(fixture);
      final back = await signIn.complete(telegramPerson(first));
      expect(await signedInAccount(back), newMember);
      expect(await totals(), [3, 2, 1], reason: 'signed in again');

      // The email member links another Telegram in Settings.
      final emailSession = await fixture.session(user: _emailMember);
      expect(await totals(), [3, 2, 2], reason: 'email member signed in');

      Future<Response> link(String subject) async {
        final browser = signedInBrowser(fixture, emailSession);
        final attempt = TelegramSignIn(
          browser,
          await browser.send(await telegramLinkUrl(fixture, emailSession)),
        );
        return attempt.complete(telegramPerson(subject));
      }

      final linking = await link(second);
      expect(
        linking.headers['location'],
        '${fixture.origin}${linked}telegram',
      );
      expectNoSessionCookie(linking);
      expect(await totals(), [3, 3, 2], reason: 'Telegram linked');

      // Signs in with it.
      final linkedSignIn = await TelegramSignIn.begin(fixture);
      final asEmailMember = await linkedSignIn.complete(telegramPerson(second));
      expect(await signedInAccount(asEmailMember), _emailMember);
      expect(await totals(), [3, 3, 3], reason: 'signed in as email member');

      // Tries to link the first member's Telegram.
      final conflict = await link(first);
      expect(
        conflict.headers['location'],
        '${fixture.origin}${linked}conflict',
      );
      expectNoSessionCookie(conflict);
      expect(await totals(), [3, 3, 3], reason: 'conflict changes nothing');
      expect(
        (await telegramCredentials(fixture, first)).single.last,
        newMember,
      );

      // Removes Telegram: the session it signed in ends with it.
      final bearer = await bearerFor(fixture, emailSession);
      final credential = (await telegramCredentials(
        fixture,
        second,
      )).single.first;
      final removal = await credentialsApi('DELETE', bearer, '/$credential');
      expect(removal.statusCode, 200);
      expect(await totals(), [3, 2, 2], reason: 'Telegram removed');
      expect(await signedInAccount(asEmailMember), isNull);
      expect(
        (await signInMethods(bearer))['linkableProviders'],
        ['oidc:telegram'],
      );

      // That Telegram identity now leads to the invite-required page.
      final stranger = await TelegramSignIn.begin(fixture);
      final refusal = await stranger.complete(telegramPerson(second));
      expect(refusal.statusCode, 403);
      expect(refusal.mimeType, 'text/html');
      expect(
        await refusal.readAsString(),
        contains('Tentura is a private network.'),
      );
      expectNoSessionCookie(refusal);
      expect(confirmationCookies(refusal), isEmpty);
      expect(await totals(), [3, 2, 2], reason: 'refused');
    });
  });

  group('Without Telegram settings', () {
    useServer(telegram: false);

    test('the journey cannot start and nothing offers Telegram', () async {
      await addMember();
      final invite = await createInvite();
      expect(await totals(), [2, 0, 0]);

      final start = await TelegramSignIn.begin(
        fixture,
        returnTo: '/invite/$invite',
        invite: invite,
      );
      expect(start.start.statusCode, 503);
      expect(await totals(), [2, 0, 0], reason: 'start');

      final browser = EmailBrowser(fixture);
      final page = await expectOAuthHtml(
        await browser.send(await openOAuthTransaction(fixture)),
      );
      expect(page.outerHtml.toLowerCase(), isNot(contains('telegram')));
      expect(await totals(), [2, 0, 0], reason: 'authorization page');

      final session = await fixture.session(user: _emailMember);
      final methods = await signInMethods(await bearerFor(fixture, session));
      expect(methods['linkableProviders'], isNot(contains('oidc:telegram')));
      expect(await totals(), [2, 0, 1], reason: 'sign-in methods');
    });

    test('the packaged landing config leaves Telegram off', () {
      expect(
        File('../landing/config.js').readAsStringSync(),
        matches(RegExp(r'^\s*telegramEnabled:\s*false,', multiLine: true)),
      );
    });
  });
}
