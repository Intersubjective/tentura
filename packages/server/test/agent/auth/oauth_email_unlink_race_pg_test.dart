@Tags(['pg', 'multi-connection'])
library;

import 'dart:async';

import 'package:drift/drift.dart' show QueryExecutor, QueryInterceptor;
import 'package:shelf/shelf.dart' show Response;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/app/modules.dart' show disposeAuthDatabase;
import 'package:tentura_server/data/database/main_db_pool.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/domain/use_case/email_auth_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/user_erasure_test_stack.dart'
    show buildDefaultUserRepository;
import 'oauth_email_test_support.dart';

/// The e-mail credential of the fixture's member that gets removed. The member
/// keeps a second address, so removing this one is allowed.
const _removedCredential = 'Creturning';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_EMAIL_UNLINK_RACE_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_email_unlink_race',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthEmailFixture fixture;
  final gate = _SqlGate();
  // A separate connection pool: the sign-in being raced holds its own.
  late TenturaDb removalDb;

  setUpAll(() async {
    fixture = await OAuthEmailFixture.start(
      target,
      registerOverrides: () {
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
      },
    );
    removalDb = TenturaDb(getIt<Env>());
    addTearDown(() => removalDb.close());
  });

  setUp(() async {
    gate.disarm();
    await fixture.reset();
    await fixture.oauth.query(
      'INSERT INTO public.account_credential '
      '(id, account_id, type, identifier) '
      "VALUES (@id, @account, 'email_otp', @email) "
      'ON CONFLICT DO NOTHING',
      {
        'id': _removedCredential,
        'account': emailAccount,
        'email': registeredEmail,
      },
    );
  });

  /// The member removes this e-mail sign-in, and it commits, after sign-in has
  /// found the account and before it looks the credential up again.
  void removeAfterAccountResolution() => gate.afterAccountRead(
    emailAccount,
    () => buildDefaultUserRepository(removalDb).removeCredential(
      accountId: emailAccount,
      credentialId: _removedCredential,
    ),
  );

  Future<void> expectNoSessionSaved() async {
    expect(await fixture.accountsForEmail(registeredEmail), isEmpty);
    expect(await fixture.sessionCount(), 0);
  }

  group('An e-mail sign-in removed while that sign-in is in progress', () {
    test('is refused when confirming the magic link', () async {
      final browser = EmailBrowser(fixture.oauth);
      await browser.startOrdinaryEmail(registeredEmail);
      final confirmation = await browser.openMagicLink(
        fixture.mail.single.magicLink,
      );
      removeAfterAccountResolution();

      final response = await browser.submit(confirmation);

      gate.expectFired();
      expectNoSessionCookie(response);
      await expectNoSessionSaved();
    });

    test('is refused when entering the emailed code', () async {
      final login = await fixture.openLogin('unlink-during-code');
      final form = await login.startEmail(registeredEmail);
      removeAfterAccountResolution();

      // This route may refuse with a page or let the error reach the HTTP
      // server, which answers 500. Neither one signs the person in.
      Response? response;
      try {
        response = await form.enter(fixture.mail.single.code);
      } on Exception catch (_) {}

      gate.expectFired();
      if (response != null) expectNoSessionCookie(response);
      await expectNoSessionSaved();
    });

    test('is refused on QA immediate sign-in', () async {
      removeAfterAccountResolution();

      await expectLater(
        getIt<EmailAuthCase>().qaTestLogin(normalizedEmail: registeredEmail),
        throwsA(anything),
      );

      gate.expectFired();
      await expectNoSessionSaved();
    });
  });
}

/// Runs an action once, inside the server's own request, right after it reads
/// a chosen account.
final class _SqlGate extends QueryInterceptor {
  String? _account;
  Future<void> Function()? _action;
  var _fired = false;

  // getByCredential reads the credential first, then loads its account.
  void afterAccountRead(String account, Future<void> Function() action) {
    _account = account;
    _action = action;
    _fired = false;
  }

  void disarm() {
    _account = null;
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

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final result = await executor.runSelect(statement, args);
    final action = _action;
    if (action != null &&
        statement.contains('"user"') &&
        args.contains(_account)) {
      _action = null;
      await Zone.root.run(action).timeout(const Duration(seconds: 10));
      _fired = true;
    }
    return result;
  }
}
