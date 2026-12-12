@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';

import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_page_test_support.dart';
import 'oauth_email_test_support.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_EMAIL_INVITE_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_email_invite',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthEmailFixture fixture;
  setUpAll(
    () async =>
        fixture = await OAuthEmailFixture.start(target, needInvite: true),
  );
  setUp(() => fixture.reset());

  group('OAuth email on an invite-only server', () {
    test(
      'an unregistered email without an invite gets an invite prompt',
      () async {
        const email = 'visitor-without-invite@example.test';
        final login = await fixture.openLogin('missing-invite');
        expect(await fixture.accountsForEmail(email), isEmpty);
        final accountsBefore = await fixture.oauth.query(
          'SELECT count(*) FROM public."user"',
        );

        final start = await login.requestEmail(email);

        expectNoSessionCookie(start.response);
        expect(start.response.statusCode, isNot(403));
        final page = await login.browser.htmlAfter(
          start.response,
          start.action,
          allowRefusal: true,
        );
        expectLoginPage(page.document, login.tx);
        expect(page.document.querySelector(inviteInput), isNotNull);
        expect(
          pageText(page.document.body?.text),
          matches(RegExp(r'\b(invit\w*|invite code)\b', caseSensitive: false)),
        );
        expect(fixture.mail, isEmpty);
        expect(await fixture.accountsForEmail(email), isEmpty);
        expect(
          await fixture.oauth.query('SELECT count(*) FROM public."user"'),
          accountsBefore,
        );
        expect(await fixture.sessionCount(), 0);
      },
    );

    test(
      'a valid invite lets a new member sign up by code and resume OAuth',
      () async {
        const email = 'new-member@example.test';
        final invite = await getIt<InvitationCase>().create(
          userId: emailAccount,
          addresseeName: 'New member',
        );
        final login = await fixture.openLogin('valid-invite');
        expect(await fixture.accountsForEmail(email), isEmpty);

        final form = await login.startEmail(email, invite: invite.id);
        expect(fixture.mail, hasLength(1));
        expect(fixture.mail.single.payload['to'], [email]);
        expect(await fixture.accountsForEmail(email), isEmpty);

        final response = await form.enter(fixture.mail.single.code);

        login.expectContinuation(response);
        final accounts = await fixture.accountsForEmail(email);
        expect(accounts, hasLength(1));
        expect(accounts.single, isNot(emailAccount));
        expect(await fixture.sessionCount(account: accounts.single), 1);
        expect(await fixture.sessionCount(), 1);
        final accepted = await fixture.oauth.query(
          'SELECT invited_id FROM public.invitation WHERE id = @id',
          {'id': invite.id},
        );
        expect(accepted.single.single, accounts.single);
      },
    );
  });
}
