@Tags(['pg', 'multi-connection'])
library;

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import 'oauth_email_test_support.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_EMAIL_RACE_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_email_race',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  test(
    'OAuth email code and magic-link confirmations issue one session in parallel',
    () async {
      final fixture = await OAuthEmailFixture.start(
        target,
        maxConnectionCount: 4,
      );
      final login = await fixture.openLogin('concurrent-email-confirmation');
      final codeForm = await login.startEmail(registeredEmail);
      final mail = fixture.mail.single;
      final confirmation = await login.browser.openMagicLink(mail.magicLink);
      final code = mail.code;
      final before = await fixture.sessionCount(account: emailAccount);

      final [codeResponse, linkResponse] = await Future.wait([
        codeForm.enter(code),
        login.browser.submit(confirmation),
      ]);

      final successes = [
        codeResponse,
        linkResponse,
      ].where((response) => sessionCookie(response)?.isNotEmpty ?? false);
      expect(successes, hasLength(1));
      await login.expectConsent(successes.single);
      if (identical(successes.single, codeResponse)) {
        expectNoSessionCookie(linkResponse);
        expect(linkResponse.statusCode, 410);
        expect(
          await linkResponse.readAsString(),
          contains('already used'),
        );
      } else {
        expectNoSessionCookie(codeResponse);
        await login.browser.htmlAfter(
          codeResponse,
          codeForm.form.action,
          allowRefusal: true,
        );
      }
      expect(await fixture.sessionCount(account: emailAccount), before + 1);
    },
  );
}
