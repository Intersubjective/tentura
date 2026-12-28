@Tags(['pg', 'multi-connection'])
library;

import 'dart:async';

import 'package:drift/drift.dart' show QueryExecutor, QueryInterceptor;
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/app/modules.dart' show disposeAuthDatabase;
import 'package:tentura_server/data/database/main_db_pool.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/fake_telegram_oidc.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/user_erasure_test_stack.dart'
    show buildDefaultUserRepository;
import '../authorize/oauth_authorize_pg_fixture.dart';
import 'oauth_email_test_support.dart' show expectNoSessionCookie;
import 'oauth_google_test_support.dart'
    show GoogleSignIn, accountCount, oauthBrowserAccount;
import 'oauth_telegram_test_support.dart';

/// An existing member who signs in with the provider and also by e-mail.
typedef _Member = ({
  String account,
  String subject,
  String providerCredential,
  String otherCredential,
});

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_TELEGRAM_UNLINK_RACE_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_telegram_unlink_race',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthAuthorizeFixture fixture;
  late _SqlGate gate;
  // A separate connection pool: the sign-in being raced holds its own.
  late TenturaDb removalDb;
  var members = 0;

  Future<void> start({required bool needInvite}) async {
    gate = _SqlGate();
    fixture = await OAuthAuthorizeFixture.start(
      target,
      setUpDatabase: (target) {
        getIt
          ..skipDoubleRegistration = true
          ..registerFactory<TenturaDb>(
            () => TenturaDb.scoped(
              getIt<MainDbPool>(),
              scopeInterceptor: () => gate,
            ),
          )
          ..registerLazySingleton<TenturaDb>(
            () => TenturaDb(getIt<Env>(), scopeInterceptor: () => gate),
            instanceName: 'auth',
            dispose: disposeAuthDatabase,
          );
        addTearDown(() => getIt.skipDoubleRegistration = false);
        return setUpTelegramDatabase(
          target,
          needInvite: needInvite,
          google: true,
        );
      },
    );
    removalDb = TenturaDb(getIt<Env>());
    addTearDown(() => removalDb.close());
  }

  Future<void> resetSignIns() async {
    gate.disarm();
    await fixture.reset();
    await fixture.query('DELETE FROM public.account_session');
  }

  Future<_Member> addMember(
    String subject, {
    CredentialType type = CredentialType.oidcTelegram,
  }) async {
    final n = ++members;
    final suffix = n.toString().padLeft(12, '0');
    final member = (
      account: 'U$suffix',
      subject: subject,
      providerCredential: 'Cprovider$n',
      otherCredential: 'Cother$n',
    );
    await fixture.query(
      'INSERT INTO public."user" (id, display_name, public_key) '
      'VALUES (@id, @id, @key)',
      {'id': member.account, 'key': pgTestPublicKey('unlinkrace', n)},
    );
    await fixture.query(
      'INSERT INTO public.account_credential (id, account_id, type, identifier) '
      'VALUES (@provider, @account, @type, @subject), '
      "(@other, @account, 'email_otp', @email)",
      {
        'provider': member.providerCredential,
        'other': member.otherCredential,
        'account': member.account,
        'type': type.wire,
        'subject': subject,
        'email': '$subject-other@example.test',
      },
    );
    return member;
  }

  /// The member removes the provider sign-in from Settings, and it commits.
  Future<void> unlink(String account, String credential) =>
      buildDefaultUserRepository(
        removalDb,
      ).removeCredential(accountId: account, credentialId: credential);

  Future<String> createInvite() async => (await getIt<InvitationCase>().create(
    userId: oauthBrowserAccount,
    addresseeName: 'New member',
  )).id;

  Future<Object?> claimantOf(String invite) async => (await fixture.query(
    'SELECT invited_id FROM public.invitation WHERE id = @id',
    {'id': invite},
  )).single.single;

  Future<List<Object?>> sessionIds() async => [
    for (final row in await sessionRows(fixture)) row.first,
  ];

  String failedLanding(String provider) =>
      '${fixture.origin}/?auth_error=${provider}_failed';

  Future<Response> signInWithTelegram(
    FakeTelegramOidc telegram, {
    String? invite,
  }) async {
    final login = await TelegramSignIn.begin(
      fixture,
      returnTo: invite == null ? null : '/invite/$invite',
      invite: invite,
    );
    return login.complete(telegram);
  }

  group('Provider sign-in on an invite-only server', () {
    setUpAll(() => start(needInvite: true));
    setUp(resetSignIns);

    test('Telegram removal after account resolution refuses sign-in and '
        'preserves the other sign-in method and session', () async {
      const subject = 'tg-unlink-before-id';
      final member = await addMember(subject);
      final otherToken = await getIt<SessionCase>().createSession(
        accountId: member.account,
        credentialId: member.otherCredential,
      );
      final sessions = await sessionRows(fixture);
      final signUpState = await signUpRows(fixture);
      final accounts = await accountCount(fixture);
      gate.afterAccountRead(
        member.account,
        () => unlink(member.account, member.providerCredential),
      );

      final callback = await signInWithTelegram(telegramPerson(subject));

      gate.expectFired();
      expect(await accountCount(fixture), accounts);
      expect(await signUpRows(fixture), [
        for (final row in signUpState)
          if (row[1] != member.providerCredential) row,
      ]);
      expect(await telegramCredentials(fixture, subject), isEmpty);
      expect(
        await getIt<SessionCase>().resolveAccountId(otherToken),
        member.account,
      );
      final revoked = await fixture.query(
        'SELECT revoked_at FROM public.account_session '
        'WHERE credential_id = @id',
        {'id': member.otherCredential},
      );
      expect(revoked.single.single, isNull);
      expect(await sessionRows(fixture), sessions);
      expect(callback.statusCode, 302);
      expect(callback.headers['location'], failedLanding('telegram'));
      expectNoSessionCookie(callback);
    });

    test('Telegram removal before the session write refuses sign-in '
        'without saving a session', () async {
      const subject = 'tg-unlink-before-session';
      final member = await addMember(subject);
      gate.beforeSessionInsert(
        () => unlink(member.account, member.providerCredential),
      );

      final callback = await signInWithTelegram(telegramPerson(subject));

      gate.expectFired();
      expect(callback.statusCode, 302);
      expect(callback.headers['location'], failedLanding('telegram'));
      expectNoSessionCookie(callback);
      expect(await sessionRows(fixture), isEmpty);
    });

    test('moving the Telegram identity after resolution never signs in '
        'the former owner', () async {
      const subject = 'tg-moved';
      final first = await addMember(subject);
      final second = await addMember('tg-moved-target');
      late String movedCredential;
      gate.afterAccountRead(first.account, () async {
        await unlink(first.account, first.providerCredential);
        movedCredential =
            (await buildDefaultUserRepository(removalDb).addCredential(
              accountId: second.account,
              type: CredentialType.oidcTelegram,
              identifier: subject,
            )).id;
      });

      final callback = await signInWithTelegram(telegramPerson(subject));

      gate.expectFired();
      expect(callback.headers['location'], failedLanding('telegram'));
      expectNoSessionCookie(callback);
      expect(await telegramCredentials(fixture, subject), [
        [movedCredential, second.account],
      ]);
      expect(
        (await sessionRows(fixture)).where((row) => row[1] == first.account),
        isEmpty,
        reason:
            'no session for the former owner, including a session '
            'attributed to the new owner’s credential',
      );
    });

    test(
      'Telegram removal after resolution refuses a repeated '
      '"Create a new profile" submission without starting a session',
      () async {
        const subject = 'tg-unlink-on-confirm';
        final invite = await createInvite();
        final page = await TelegramConfirmation.open(
          fixture,
          telegramPerson(subject),
          returnTo: '/invite/$invite',
          invite: invite,
        );
        final created = await page.createProfile();
        final [credential as String, account as String] =
            (await telegramCredentials(fixture, subject)).single;
        expect(await signedInAccount(created), account);
        await fixture.query(
          'INSERT INTO public.account_credential '
          '(id, account_id, type, identifier) '
          "VALUES ('Cconfirmother', @account, 'email_otp', "
          "'confirm-other@example.test')",
          {'account': account},
        );
        final sessions = await sessionIds();
        // The confirm route runs no confirmation check: this is the account
        // lookup of sign-in itself.
        gate.afterAccountRead(account, () => unlink(account, credential));

        final repeated = await page.createProfile();

        gate.expectFired();
        expect(repeated.statusCode, inInclusiveRange(300, 399));
        expect(
          Uri.parse(repeated.headers['location']!).queryParameters,
          containsPair('auth_error', 'telegram_failed'),
        );
        expectNoSessionCookie(repeated);
        expect(await sessionIds(), sessions);
      },
    );

    test('Google removal after account resolution refuses sign-in '
        'without starting a session', () async {
      const subject = 'google-unlink-before-id';
      final member = await addMember(subject, type: CredentialType.oidcGoogle);
      gate.afterAccountRead(
        member.account,
        () => unlink(member.account, member.providerCredential),
      );
      final login = await GoogleSignIn.begin(fixture);

      final callback = await login.complete(subject: subject);

      gate.expectFired();
      expect(callback.statusCode, 302);
      expect(callback.headers['location'], failedLanding('google'));
      expectNoSessionCookie(callback);
      expect(await sessionRows(fixture), isEmpty);
    });

    /// A member opens an invite while their Telegram sign-in is removed just
    /// after the callback decided that no confirmation is needed.
    Future<
      ({
        _Member member,
        String invite,
        int accountCountBeforeCallback,
        List<List<Object?>> rowsWithoutRemoved,
        TelegramSignIn login,
        Response callback,
      })
    >
    signInWithInviteWhileUnlinking(String subject) async {
      final member = await addMember(subject);
      final invite = await createInvite();
      final rows = await signUpRows(fixture);
      final accounts = await accountCount(fixture);
      gate.afterConfirmationCheck(
        subject,
        () => unlink(member.account, member.providerCredential),
      );
      final login = await TelegramSignIn.begin(
        fixture,
        returnTo: '/invite/$invite',
        invite: invite,
      );
      final callback = await login.complete(telegramPerson(subject));
      gate.expectFired();
      return (
        member: member,
        invite: invite,
        accountCountBeforeCallback: accounts,
        rowsWithoutRemoved: [
          for (final row in rows)
            if (row[1] != member.providerCredential) row,
        ],
        login: login,
        callback: callback,
      );
    }

    test('Telegram removal after the confirmation check shows the profile '
        'choices and leaves the invite unused', () async {
      final signIn = await signInWithInviteWhileUnlinking('tg-asks-invited');

      final page = await TelegramConfirmation.read(
        signIn.login.browser,
        signIn.callback,
      );

      page
        ..control(createProfileLabel)
        ..control(haveProfileLabel);
      expectNoSessionCookie(page.response);
      expect(await signUpRows(fixture), signIn.rowsWithoutRemoved);
      expect(await claimantOf(signIn.invite), isNull);
    });

    test('confirming after Telegram removal creates and signs in one '
        'new account that claims the invite', () async {
      const subject = 'tg-confirms-after-unlink';
      final signIn = await signInWithInviteWhileUnlinking(subject);
      final page = await TelegramConfirmation.read(
        signIn.login.browser,
        signIn.callback,
      );

      final confirmed = await page.createProfile();

      expect(
        await accountCount(fixture),
        signIn.accountCountBeforeCallback + 1,
      );
      final account = (await telegramCredentials(fixture, subject)).single.last;
      expect(account, isNot(signIn.member.account));
      expect(await claimantOf(signIn.invite), account);
      expect(await signedInAccount(confirmed), account);
    });

    // Without an invite the confirmation check reads no credential here, so
    // "after the check, before resolution" is just before the first lookup.
    test('Telegram removal before resolution without an invite shows the '
        'invite requirement and creates nothing', () async {
      const subject = 'tg-no-invite';
      final member = await addMember(subject);
      final rows = await signUpRows(fixture);
      gate.beforeCredentialRead(
        subject,
        () => unlink(member.account, member.providerCredential),
      );

      final callback = await signInWithTelegram(telegramPerson(subject));

      gate.expectFired();
      expect(callback.statusCode, 403);
      expect(callback.mimeType, 'text/html');
      expect(await callback.readAsString(), contains('personal invite link'));
      expectNoSessionCookie(callback);
      expect(confirmationCookies(callback), isEmpty);
      expect(await signUpRows(fixture), [
        for (final row in rows)
          if (row[1] != member.providerCredential) row,
      ]);
    });
  });

  group('A Telegram sign-in removed after the confirmation check, '
      'on an open server', () {
    setUpAll(() => start(needInvite: false));
    setUp(resetSignIns);

    test('asks before creating a profile and creates nothing', () async {
      const subject = 'tg-asks-open';
      final member = await addMember(subject);
      final rows = await signUpRows(fixture);
      gate.afterConfirmationCheck(
        subject,
        () => unlink(member.account, member.providerCredential),
      );
      final login = await TelegramSignIn.begin(fixture);

      final callback = await login.complete(telegramPerson(subject));

      gate.expectFired();
      final page = await TelegramConfirmation.read(login.browser, callback);
      page
        ..control(createProfileLabel)
        ..control(haveProfileLabel);
      expectNoSessionCookie(page.response);
      expect(await signUpRows(fixture), [
        for (final row in rows)
          if (row[1] != member.providerCredential) row,
      ]);
    });
  });
}

/// Runs an action once, inside the server's own request, right before or after
/// a chosen statement reaches Postgres.
final class _SqlGate extends QueryInterceptor {
  static final _sessionInsert = RegExp(
    r'INSERT\s+INTO\s+(public\.)?"?account_session\b',
    caseSensitive: false,
  );

  bool Function(String statement, List<Object?> args)? _matches;
  Future<void> Function()? _action;
  var _after = false;
  var _fired = false;

  // getByCredential reads the credential first, then loads its account.
  // The account row is available to sign-in; the next credential lookup
  // must see the committed removal (or the different owner).
  void afterAccountRead(String account, Future<void> Function() action) => _arm(
    (statement, args) =>
        statement.trimLeft().toUpperCase().startsWith('SELECT') &&
        statement.contains('"user"') &&
        args.contains(account),
    action,
    after: true,
  );

  /// The confirmation check is the callback's first credential lookup by
  /// subject; the account is resolved by a later one.
  void afterConfirmationCheck(
    String subject,
    Future<void> Function() action,
  ) => _arm(_readOf(subject), action, after: true);

  void beforeCredentialRead(String subject, Future<void> Function() action) =>
      _arm(_readOf(subject), action, after: false);

  void beforeSessionInsert(Future<void> Function() action) => _arm(
    (statement, _) => _sessionInsert.hasMatch(statement),
    action,
    after: false,
  );

  void disarm() {
    _matches = null;
    _action = null;
    _fired = false;
  }

  /// The action was reached and finished; a failed or blocked one does not
  /// count, or the server's own error page would pass for a refused sign-in.
  void expectFired() => expect(
    _fired,
    isTrue,
    reason: 'the removal committed inside the intended window',
  );

  bool Function(String, List<Object?>) _readOf(String subject) =>
      (statement, args) =>
          statement.trimLeft().toUpperCase().startsWith('SELECT') &&
          statement.contains('account_credential') &&
          args.contains(subject);

  void _arm(
    bool Function(String, List<Object?>) matches,
    Future<void> Function() action, {
    required bool after,
  }) {
    _matches = matches;
    _action = action;
    _after = after;
    _fired = false;
  }

  Future<T> _around<T>(
    String statement,
    List<Object?> args,
    Future<T> Function() run,
  ) async {
    final action = _action;
    if (action == null || !_matches!(statement, args)) return run();
    _action = null;
    final after = _after;
    Future<void> fire() async {
      await Zone.root.run(action).timeout(const Duration(seconds: 10));
      _fired = true;
    }

    if (!after) await fire();
    final result = await run();
    if (after) await fire();
    return result;
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => _around(statement, args, () => executor.runSelect(statement, args));

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => _around(statement, args, () => executor.runInsert(statement, args));

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => _around(statement, args, () => executor.runCustom(statement, args));
}
