@Tags(['pg', 'multi-connection'])
library;

import 'dart:async';
import 'dart:convert';

import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/main_db_pool.dart';
import 'package:tentura_server/data/database/tentura_db.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';

const _inviter = 'Ufaced0000001';
const _invitee = 'Ufaced0000002';
const _origin = 'http://127.0.0.1:2080';
const _slots = 2;

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_INVITE_ADMISSION_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_invite_admission',
  );
  final pgSkip = await pgSkipReason(target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }

  late final DisposablePgWriterSession session;
  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    addTearDown(() async {
      try {
        await getIt.reset();
      } finally {
        await tearDownDisposablePgWriter(session: session);
      }
    });
  });

  test(
    'invite and profile routes advise retry while database admission is saturated',
    () async {
      final databaseEnv = target.databaseEnv;
      await configureDependencies(
        Env(
          environment: Environment.dev,
          serverUri: Uri.parse(_origin),
          publicOrigin: _origin,
          publicKey: Env.kJwtPublicKey,
          privateKey: Env.kJwtPrivateKey,
          pgHost: databaseEnv.pgHost,
          pgPort: databaseEnv.pgPort,
          pgDatabase: databaseEnv.pgDatabase,
          pgUsername: databaseEnv.pgUsername,
          pgPassword: databaseEnv.pgPassword,
          maxConnectionCount: _slots,
          workersCount: 1,
          printEnv: false,
          isDebugModeOn: false,
          isNeedInvite: true,
          genealogyNodeKeySecret: 'test-genealogy-secret',
        ),
      );
      await getIt.allReady(ignorePendingAsyncCreation: true);
      for (final (index, id) in [_inviter, _invitee].indexed) {
        await session.writer.execute(
          Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @name, @key)
'''),
          parameters: {
            'id': id,
            'name': index == 0 ? 'Alice' : 'Bob',
            'key': pgTestPublicKey('inviteadmission', index + 1),
          },
        );
      }
      final invite = await getIt<InvitationCase>().create(
        userId: _inviter,
        addresseeName: 'Guest',
      );
      final token = getIt<AuthCase>().issueAccessToken(_invitee).rawToken;
      final api = (await getIt.getAsync<RootRouter>()).routeHandler();
      final previewPath = '/api/v2/invite/${invite.id}/preview';

      Future<Response> send(String method, String path) async => api(
        Request(
          method,
          Uri.parse('$_origin$path'),
          headers: {'authorization': 'Bearer $token'},
        ),
      );

      final mainPool = getIt<MainDbPool>();
      final admission = mainPool.admission;
      final release = Completer<void>();
      final entered = List.generate(
        admission.maxConcurrent,
        (_) => Completer<void>(),
      );
      // Hold admission permits without leasing connections, so the gate is
      // the only saturated resource in front of the live repositories.
      final holders = Future.wait([
        for (final ready in entered)
          admission.run(() {
            ready.complete();
            return release.future;
          }),
      ]);
      final responses = <String, (int, String?, String?)>{};
      try {
        await Future.any([
          Future.wait(entered.map((ready) => ready.future)),
          holders,
        ]).timeout(const Duration(seconds: 10));
        expect(admission.running, admission.maxConcurrent);
        final probe = await mainPool.pool.execute(
          'SELECT 1',
          timeout: const Duration(seconds: 2),
        );
        expect(
          probe.single.single,
          1,
          reason: 'PostgreSQL still has a free connection',
        );
        // Compare an ordinary scoped operation with the raw pool probe.
        // The same scope mechanism backs the route repositories.
        await expectLater(
          getIt<TenturaDb>()
              .customSelect('SELECT 1')
              .getSingle()
              .timeout(const Duration(seconds: 2)),
          throwsA(
            isA<ConstellationException>()
                .having(
                  (error) => error.code,
                  'admission code',
                  isA<ConstellationExceptionCodes>().having(
                    (code) => code.exceptionCode,
                    'exceptionCode',
                    ConstellationExceptionCode.retryLater,
                  ),
                )
                .having(
                  (error) => error.retryAfter,
                  'retryAfter',
                  const Duration(seconds: 2),
                ),
          ),
        );
        for (final (method, path) in [
          ('GET', previewPath),
          ('POST', previewPath),
          ('GET', '/api/v2/accounts/me/profile'),
          ('POST', '/api/v2/invite/${invite.id}/accept-as-existing'),
        ]) {
          final response = await send(
            method,
            path,
          ).timeout(const Duration(seconds: 5));
          responses['$method $path'] = (
            response.statusCode,
            response.headers['retry-after'],
            path == previewPath ? response.headers['cache-control'] : null,
          );
        }
      } finally {
        release.complete();
        await holders;
      }

      final recovered = await send('GET', previewPath);
      expect(recovered.statusCode, 200);
      expect(
        jsonDecode(await recovered.readAsString()),
        containsPair('codeStatus', 'available'),
      );
      expect(responses, {
        'GET $previewPath': (503, '2', 'no-store'),
        'POST $previewPath': (503, '2', 'no-store'),
        'GET /api/v2/accounts/me/profile': (503, '2', null),
        'POST /api/v2/invite/${invite.id}/accept-as-existing': (503, '2', null),
      });
    },
  );
}
