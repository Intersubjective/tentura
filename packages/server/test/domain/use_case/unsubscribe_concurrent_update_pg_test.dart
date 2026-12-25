@Tags(['pg'])
library;

import 'dart:async';
import 'dart:isolate';

import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:tentura_server/data/repository/notification_preference_repository.dart';
import 'package:tentura_server/domain/entity/digest_cadence.dart';
import 'package:tentura_server/domain/entity/notification_category.dart';
import 'package:tentura_server/domain/entity/notification_preferences_entity.dart';
import 'package:tentura_server/domain/unsubscribe/unsubscribe_token.dart';
import 'package:tentura_server/domain/use_case/notification_preference_case.dart';
import 'package:tentura_server/domain/use_case/unsubscribe_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/pg_wait.dart';

const _secret = 'test-secret';

/// One concurrent writer of an account's notification preferences.
typedef _Write =
    Future<void> Function(DisposablePgTarget target, String accountId);

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_UNSUBSCRIBE_CONCURRENCY_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_unsubscribe_concurrency',
  );
  final skip = await pgSkipReason(target);

  group('One-click unsubscribe racing another preference change', () {
    late DisposablePgWriterSession session;
    late Connection gate;
    late NotificationPreferenceCase preferences;
    setUpAll(() async {
      session = await setUpDisposablePgWriter(target: target);
      final db = openDisposablePgDatabase(target);
      addTearDown(
        () => tearDownDisposablePgWriter(session: session, drift: db),
      );
      gate = await Connection.open(
        target.databaseEnv.pgEndpoint,
        settings: target.databaseEnv.pgEndpointSettings,
      );
      addTearDown(gate.close);
      preferences = NotificationPreferenceCase(
        NotificationPreferenceRepository(db),
      );
    });

    final scenarios =
        <
          ({
            String name,
            bool hasSavedPreferences,
            _Write first,
            _Write second,
            NotificationPreferencesEntity Function(
              NotificationPreferencesEntity,
            )
            expected,
          })
        >[
          (
            name:
                'unsubscribing from all email keeps a concurrent settings '
                'save',
            hasSavedPreferences: true,
            first: _unsubscribe('all'),
            second: _saveSettings,
            expected: (before) => before.copyWith(
              emailCategories: const {},
              emailDigest: DigestCadence.off,
              statementReviewDigest: false,
              locale: 'ru',
              lockScreenSafe: true,
            ),
          ),
          (
            name:
                'unsubscribing from one category keeps a concurrent first '
                'settings save',
            hasSavedPreferences: false,
            first: _unsubscribe(NotificationCategory.asksOfMe.name),
            second: _saveSettings,
            expected: (before) => before.copyWith(
              emailCategories: {...before.emailCategories}
                ..remove(NotificationCategory.asksOfMe),
              locale: 'ru',
              lockScreenSafe: true,
            ),
          ),
          (
            name: 'two unsubscribe links used at once remove both categories',
            hasSavedPreferences: true,
            first: _unsubscribe(NotificationCategory.asksOfMe.name),
            second: _unsubscribe(NotificationCategory.coordination.name),
            expected: (before) => before.copyWith(
              emailCategories: {...before.emailCategories}
                ..remove(NotificationCategory.asksOfMe)
                ..remove(NotificationCategory.coordination),
            ),
          ),
        ];

    for (final (index, scenario) in scenarios.indexed) {
      test(
        scenario.name,
        () async {
          // Each test owns a different account in the suite database.
          final slot = index + 1;
          final accountId = 'Uunsubrace$slot';
          await session.writer.execute(
            Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, 'Unsubscribing reader', @key)
'''),
            parameters: {
              'id': accountId,
              'key': pgTestPublicKey('unsubRace', slot),
            },
          );
          if (scenario.hasSavedPreferences) {
            await preferences.update(
              accountId: accountId,
              quietHoursStartMinute: 1320,
              quietHoursEndMinute: 420,
              tzOffsetMinutes: 180,
              emailDigest: 'weekly',
              statementReviewDigest: true,
            );
          }
          final before = await preferences.getForAccount(accountId);

          final writesBlocked = Completer<void>();
          await Future.wait<void>([
            // Separate isolates model different server workers.
            writesBlocked.future.then(
              (_) => scenario.first(target, accountId),
            ),
            writesBlocked.future.then(
              (_) => scenario.second(target, accountId),
            ),
            gate
                .runTx((tx) async {
                  final pid =
                      (await tx.execute(
                            'SELECT pg_backend_pid()',
                          )).single.single!
                          as int;
                  // Plain reads can finish, but no write can commit until both
                  // writers are waiting.
                  await tx.execute(
                    'LOCK TABLE public.notification_preference IN EXCLUSIVE MODE',
                  );
                  writesBlocked.complete();
                  await _holdForOverlap(session.writer, pid);
                })
                .catchError((Object error, StackTrace stack) {
                  if (!writesBlocked.isCompleted) {
                    writesBlocked.completeError(error, stack);
                  }
                  Error.throwWithStackTrace(error, stack);
                }),
          ]).timeout(kStableStateWait + kCompletionWait);

          expect(
            await preferences.getForAccount(accountId),
            scenario.expected(before),
            reason: 'Neither concurrent change may overwrite the other',
          );
        },
        timeout: const Timeout(Duration(minutes: 2)),
      );
    }
  }, skip: skip);
}

_Write _unsubscribe(String scope) =>
    (target, accountId) => _unsubscribeInWorker(target, accountId, scope);

Future<void> _unsubscribeInWorker(
  DisposablePgTarget target,
  String accountId,
  String scope,
) => Isolate.run(() async {
  final db = openDisposablePgDatabase(target, waitDeadline: null);
  try {
    final applied =
        await UnsubscribeCase(
          NotificationPreferenceRepository(db),
          Env(
            environment: Environment.test,
            unsubscribeSigningSecret: _secret,
          ),
        ).apply(
          const UnsubscribeToken(
            _secret,
          ).sign(accountId: accountId, scope: scope),
        );
    if (applied != scope) {
      throw StateError('Unsubscribe link was rejected: $applied');
    }
  } finally {
    await db.close();
  }
});

Future<void> _saveSettings(DisposablePgTarget target, String accountId) =>
    Isolate.run(() async {
      final db = openDisposablePgDatabase(target, waitDeadline: null);
      try {
        await NotificationPreferenceCase(
          NotificationPreferenceRepository(db),
        ).update(accountId: accountId, locale: 'ru', lockScreenSafe: true);
      } finally {
        await db.close();
      }
    });

Future<void> _holdForOverlap(Connection observer, int gatePid) async {
  final clock = Stopwatch()..start();
  while (clock.elapsed < kStableStateWait) {
    final result = await observer.execute(
      Sql.named('''
WITH RECURSIVE blocked(pid) AS (
  SELECT @gate::int
  UNION
  SELECT activity.pid
  FROM pg_stat_activity activity
  JOIN blocked ON blocked.pid = ANY(pg_blocking_pids(activity.pid))
  WHERE activity.datname = current_database()
    AND activity.wait_event_type = 'Lock'
)
SELECT count(*) - 1 FROM blocked
'''),
      parameters: {'gate': gatePid},
      timeout: const Duration(seconds: 2),
    );
    if ((result.single.single! as int) >= 2) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  // Waiters coordinate the old race, not the assertion: a correct solution
  // can use retries instead of keeping both workers in Postgres lock waits.
}
