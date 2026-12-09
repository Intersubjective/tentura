@Tags(['pg', 'multi-connection'])
library;

import 'dart:async';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/tentura_db.dart';
import 'package:tentura_server/domain/entity/email_auth_peek.dart';
import 'package:tentura_server/domain/port/email_auth_transaction_repository_port.dart';
import 'package:tentura_server/domain/use_case/email_auth_case.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';

import '../../agent/client/agent_client_pg_fixture.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_EMAIL_MAGIC_LINK_CONFIRMATION_TEST_DB',
    defaultNamePrefix: 'tentura_test_email_magic_link',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late final Connection writer;
  setUpAll(() async {
    writer = await setUpAgentClientDatabase(
      target,
      agentApiEnabled: false,
      maxConnectionCount: 4,
    );
  });

  test(
    'An ordinary magic link signs in only one concurrent confirmation',
    () async {
      const accountId = 'Uemailreturning';
      const email = 'returning@example.test';
      await writer.execute(
        Sql.named(
          'INSERT INTO public."user" (id, display_name, public_key) '
          "VALUES (@account, 'Returning member', @key)",
        ),
        parameters: {
          'account': accountId,
          'key': pgTestPublicKey('emailMagicLink', 1),
        },
      );
      await writer.execute(
        Sql.named(
          'INSERT INTO public.account_credential (id, account_id, type, identifier) '
          "VALUES ('Creturning', @account, 'email_otp', @email)",
        ),
        parameters: {'account': accountId, 'email': email},
      );

      final token = await getIt<EmailAuthTransactionRepositoryPort>().create(
        normalizedEmail: email,
        expiresIn: const Duration(minutes: 5),
        userAgentHash: EmailAuthCase.hashFingerprint('test browser'),
        ipHash: EmailAuthCase.hashFingerprint('test IP'),
      );
      Future<int> sessionCount() async {
        final result = await writer.execute(
          Sql.named(
            'SELECT count(*) FROM public.account_session WHERE account_id = @account',
          ),
          parameters: {'account': accountId},
        );
        return switch (result.single.single) {
          final int count => count,
          final value => throw StateError(
            'Expected a session count, got $value',
          ),
        };
      }

      final before = await sessionCount();
      final database = getIt<TenturaDb>();
      final auth = getIt<EmailAuthCase>();
      final bothConnected = Completer<void>();
      final backendPids = <int>[];

      Future<Object> confirm() => database.withConnectionScope(() async {
        final backend = await database
            .customSelect('SELECT pg_backend_pid() AS pid')
            .getSingle();
        backendPids.add(backend.read<int>('pid'));
        if (backendPids.length == 2) bothConnected.complete();
        await bothConnected.future.timeout(const Duration(seconds: 10));
        try {
          return await auth.confirm(token);
        } on EmailAuthTokenAlreadyUsedException catch (error) {
          return error;
        }
      });

      final outcomes = await Future.wait([confirm(), confirm()]);

      expect(backendPids.toSet(), hasLength(2));
      final successful = outcomes.whereType<EmailAuthLoginConfirmed>();
      expect(successful, hasLength(1));
      expect(
        outcomes.whereType<EmailAuthTokenAlreadyUsedException>(),
        hasLength(1),
      );
      final sessionToken = successful.single.sessionToken;
      expect(sessionToken, isNotEmpty);
      expect(
        await getIt<SessionCase>().resolveAccountId(sessionToken),
        accountId,
      );
      expect(await sessionCount(), before + 1);
    },
  );
}
