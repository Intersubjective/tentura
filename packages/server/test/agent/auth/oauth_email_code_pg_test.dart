@Tags(['pg'])
library;

import 'dart:async';

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import 'oauth_email_test_support.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_EMAIL_CODE_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_email_code',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthEmailFixture fixture;
  setUpAll(() async => fixture = await OAuthEmailFixture.start(target));
  setUp(() => fixture.reset());

  group('OAuth email', () {
    test(
      'one email contains both credentials and stores a fresh code hash',
      () async {
        final login = await fixture.openLogin('email-delivery');
        await login.startEmail(registeredEmail);

        expect(fixture.mail, hasLength(1));
        final mail = fixture.mail.single;
        expect(mail.payload['to'], [registeredEmail]);
        expect(mail.magicLink.origin, login.resumeUri.origin);
        expect(mail.code, matches(RegExp(r'^[0-9]{6}$')));

        final row = await fixture.emailTransaction(registeredEmail);
        expect(row['oauth_tx_id'], login.tx);
        expect(
          row['code_hash'],
          allOf(isA<String>(), isNotEmpty, isNot(mail.code)),
        );
        expect(row['code_attempts'], 0);
        final ttl = DateTime.parse(
          row['expires_at']! as String,
        ).difference(DateTime.parse(row['created_at']! as String));
        expect(ttl.inSeconds, closeTo(15 * 60, 2));
      },
    );

    test(
      'entering the emailed code opens consent for the same transaction',
      () async {
        final login = await fixture.openLogin('code-login');
        final form = await login.startEmail(registeredEmail);

        await login.expectConsent(await form.enter(fixture.mail.single.code));

        expect(await fixture.sessionCount(account: emailAccount), 1);
      },
    );

    test(
      'confirming the magic link in the same browser opens the same consent',
      () async {
        final login = await fixture.openLogin('link-login');
        await login.startEmail(registeredEmail);
        final confirmation = await login.browser.openMagicLink(
          fixture.mail.single.magicLink,
        );
        expect(
          await fixture.sessionCount(),
          0,
          reason: 'opening the link only renders confirmation',
        );

        await login.expectConsent(await login.browser.submit(confirmation));

        expect(await fixture.sessionCount(account: emailAccount), 1);
      },
    );

    for (final (label, enterCorrectCode) in [
      ('a sixth wrong code is refused', false),
      ('the correct code is refused after five wrong entries', true),
    ]) {
      test(label, () async {
        final login = await fixture.openLogin('code-attempts');
        var form = await login.startEmail(registeredEmail);
        final correctCode = fixture.mail.single.code;
        final wrongCode = correctCode == '000000' ? '000001' : '000000';
        for (var attempt = 1; attempt <= 5; attempt++) {
          form = await form.expectRetry(await form.enter(wrongCode));
          final row = await fixture.emailTransaction(registeredEmail);
          expect(row['code_attempts'], attempt);
        }

        await form.expectRetry(
          await form.enter(enterCorrectCode ? correctCode : wrongCode),
        );

        final row = await fixture.emailTransaction(registeredEmail);
        expect(row['code_attempts'], 5);
        expect(await fixture.sessionCount(), 0);
      });
    }

    test(
      'the code and magic link expire with their shared transaction',
      () async {
        final login = await fixture.openLogin('code-expiry');
        final form = await login.startEmail(registeredEmail);
        final mail = fixture.mail.single;
        final rows = await fixture.oauth.query(
          'UPDATE public.email_auth_transaction '
          "SET created_at = now() - interval '16 minutes', "
          "expires_at = now() - interval '1 minute' "
          'WHERE normalized_email = @email',
          {'email': registeredEmail},
        );
        expect(rows.affectedRows, 1);

        final response = await form.enter(mail.code);
        expectNoSessionCookie(response);
        await login.browser.htmlAfter(
          response,
          form.form.action,
          allowRefusal: true,
        );
        final expiredLink = await login.browser.send(mail.magicLink);
        expect(expiredLink.statusCode, 410);
        expect(await fixture.sessionCount(), 0);
      },
    );

    test('code login consumes both the code and the magic link', () async {
      final login = await fixture.openLogin('code-single-use');
      final form = await login.startEmail(registeredEmail);
      final mail = fixture.mail.single;
      final confirmation = await login.browser.openMagicLink(mail.magicLink);
      final replayBrowser = login.browser.fork();

      await login.expectConsent(await form.enter(mail.code));

      // Submit the same rendered forms without the session from the first sign-in.
      final replay = await replayBrowser.send(
        form.form.action,
        fields: {
          ...form.form.fields,
          form.field: [mail.code],
        },
      );
      expectNoSessionCookie(replay);
      await replayBrowser.htmlAfter(
        replay,
        form.form.action,
        allowRefusal: true,
      );
      final usedLink = await replayBrowser.submit(confirmation);
      expectNoSessionCookie(usedLink);
      expect(usedLink.statusCode, 410);
      expect(await usedLink.readAsString(), contains('already used'));
      expect(await fixture.sessionCount(account: emailAccount), 1);
    });

    test(
      'a code from one transaction is refused on another code form',
      () async {
        final original = await fixture.openLogin('original-tx');
        final originalForm = await original.startEmail(registeredEmail);
        final originalCode = fixture.mail.single.code;
        final other = await fixture.openLogin('other-tx');
        expect(other.tx, isNot(original.tx));
        var otherForm = await other.startEmail(secondRegisteredEmail);
        // A coincidentally identical credential would be valid in both flows.
        if (fixture.mail.last.code == originalCode) {
          final retry = await fixture.openLogin('other-tx-with-distinct-code');
          otherForm = await retry.startEmail(secondRegisteredEmail);
        }
        expect(fixture.mail.last.code, isNot(originalCode));

        await otherForm.expectRetry(await otherForm.enter(originalCode));
        expect(await fixture.sessionCount(), 0);

        await original.expectConsent(await originalForm.enter(originalCode));
      },
    );

    test(
      'ordinary email login sends a link and keeps the landing redirect',
      () async {
        final browser = EmailBrowser(fixture.oauth);
        final start = await browser.startOrdinaryEmail(registeredEmail);
        expect(start.statusCode, 200);
        expect(fixture.mail, hasLength(1));
        final mail = fixture.mail.single;
        expect(mail.sixDigitNumbers, isEmpty);
        final requestLogs = <String>[];
        final confirmation = await runZoned(
          () => browser.openMagicLink(mail.magicLink),
          zoneSpecification: ZoneSpecification(
            print: (_, _, _, line) => requestLogs.add(line),
          ),
        );
        final verifyQuery = '${mail.magicLink.path}?';
        expect(
          requestLogs.where((line) => line.contains(verifyQuery)).length,
          1,
        );
        expect(
          requestLogs.any(
            (line) => line.contains('${verifyQuery}t=<redacted>'),
          ),
          isTrue,
          reason: 'The verify request log must redact the delivered token',
        );
        final response = await browser.submit(confirmation);
        expect(sessionCookie(response), isNotEmpty);
        expect(response.statusCode, 302);
        expect(response.headers['location'], browser.uri('/').toString());
        expect(await fixture.sessionCount(account: emailAccount), 1);

        final row = await fixture.emailTransaction(registeredEmail);
        expect(row, containsPair('oauth_tx_id', null));
        expect(row, containsPair('code_hash', null));
      },
    );
  });
}
