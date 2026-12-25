@Tags(['pg'])
library;

import 'dart:async';
import 'dart:isolate';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:tentura_server/data/repository/notification_preference_repository.dart';
import 'package:tentura_server/domain/use_case/notification_preference_case.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/pg_wait.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_NOTIFICATION_PREFERENCE_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_notification_preference',
  );
  final skip = await pgSkipReason(target);

  group('Concurrent partial notification preference updates', () {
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

    for (final hasSavedPreferences in [true, false]) {
      test(
        hasSavedPreferences
            ? 'preserve both changes to saved preferences and keep other settings'
            : 'preserve both changes when saving preferences for the first time',
        () async {
          // Each test owns a different account in the suite database.
          final slot = hasSavedPreferences ? 1 : 2;
          final accountId = 'Unotifprefs$slot';
          await session.writer.execute(
            Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, 'Notification settings owner', @key)
'''),
            parameters: {
              'id': accountId,
              'key': pgTestPublicKey('notifPrefs', slot),
            },
          );
          if (hasSavedPreferences) {
            await preferences.update(
              accountId: accountId,
              quietHoursStartMinute: 1320,
              quietHoursEndMinute: 420,
              tzOffsetMinutes: 180,
              emailDigest: 'weekly',
            );
          }
          final before = await preferences.getForAccount(accountId);

          final writesBlocked = Completer<void>();
          await Future.wait<void>([
            // Separate isolates model different server workers, so an
            // in-memory mutex alone cannot hide a lost database update.
            writesBlocked.future.then(
              (_) => _patchInWorker(target, accountId, locale: 'ru'),
            ),
            writesBlocked.future.then(
              (_) => _patchInWorker(target, accountId, lockScreenSafe: true),
            ),
            gate
                .runTx((tx) async {
                  final pid =
                      (await tx.execute(
                            'SELECT pg_backend_pid()',
                          )).single.single!
                          as int;
                  // Plain reads can finish, but neither old full-row write can
                  // commit until both have read. A fix may instead block earlier
                  // or serialize through another backend in the wait chain.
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

          final saved = await preferences.getForAccount(accountId);
          expect(
            (saved.locale, saved.lockScreenSafe),
            ('ru', true),
            reason: 'One partial save must not overwrite the other',
          );
          expect(saved, before.copyWith(locale: 'ru', lockScreenSafe: true));
        },
        timeout: const Timeout(Duration(minutes: 2)),
      );
    }
  }, skip: skip);
}

Future<void> _patchInWorker(
  DisposablePgTarget target,
  String accountId, {
  String? locale,
  bool? lockScreenSafe,
}) => Isolate.run(() async {
  final db = openDisposablePgDatabase(target, waitDeadline: null);
  try {
    await NotificationPreferenceCase(
      NotificationPreferenceRepository(db),
    ).update(
      accountId: accountId,
      locale: locale,
      lockScreenSafe: lockScreenSafe,
    );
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
