@Tags(['pg', 'multi-connection'])
library;

// Statements on one connection are separate steps of an interleaving.
// ignore_for_file: cascade_invocations

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/closure_reminder_repository.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/pg_wait.dart';

const _author = 'Uarchauthor1';
const _helper = 'Uarchhelper1';
const _other = 'Uarchhelper2';
const _request = 'Barchrace001';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_UNARCHIVE_RACE_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_unarchive_race',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late DisposablePgWriterSession session;
  late TenturaDb db;
  late Connection unarchiver;

  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    db = openDisposablePgDatabase(target);
    unarchiver = await Connection.open(
      target.databaseEnv.pgEndpoint,
      settings: target.databaseEnv.pgEndpointSettings,
    );
  });
  tearDownAll(() async {
    await unarchiver.close();
    await tearDownDisposablePgWriter(session: session, drift: db);
  });

  setUp(() async {
    final writer = session.writer;
    await writer.execute('TRUNCATE public."user" CASCADE');
    for (final (index, id) in [_author, _helper, _other].indexed) {
      await writer.execute(
        Sql.named(
          'INSERT INTO public."user" (id, display_name, public_key) '
          'VALUES (@id, @id, @key)',
        ),
        parameters: {'id': id, 'key': pgTestPublicKey('archrace', index + 1)},
      );
    }
    await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, published_at)
VALUES ('$_request', '$_author', 'Closed', '',
  ${BeaconStatus.open.smallintValue}, 0, now())
''');
    await writer.execute('''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, status)
VALUES ('$_request', '$_helper', 0), ('$_request', '$_other', 0)
''');
    await writer.execute('''
UPDATE public.beacon SET status = ${BeaconStatus.closed.smallintValue}
WHERE id = '$_request'
''');
    await writer.execute('''
UPDATE public.beacon SET status_changed_at = now() - interval '8 days'
WHERE id = '$_request'
''');
  });

  Future<int> sweep() => ClosureReminderRepository(db).archiveClosedUpTo(
    DateTime.timestamp().subtract(const Duration(days: 7)),
  );

  Future<Set<Object?>> archivedFor() async => {
    for (final row in await session.writer.execute(
      'SELECT user_id FROM public.beacon_archived '
      "WHERE beacon_id = '$_request'",
    ))
      row.single,
  };

  Future<bool> someoneWaitsOnALock() async =>
      (await session.writer.execute('''
SELECT count(*)::int FROM pg_stat_activity
WHERE datname = current_database() AND wait_event_type = 'Lock'
''')).single.single !=
      0;

  for (final (who, user) in [('the author', _author), ('a helper', _helper)]) {
    test(
      'a Request $who is taking out of Archived while the sweep runs stays '
      'out, and everyone else still gets it',
      () async {
        await session.writer.execute('''
INSERT INTO public.beacon_archived (user_id, beacon_id)
VALUES ('$user', '$_request')
''');

        await unarchiver.execute('BEGIN');
        var committed = false;
        var finished = false;
        var waited = false;
        Future<int>? running;
        try {
          await unarchiver.execute(
            'DELETE FROM public.beacon_archived '
            "WHERE user_id = '$user' AND beacon_id = '$_request'",
          );
          running = sweep().whenComplete(() => finished = true);
          running.ignore();
          // Let the sweep get as far as it can while the delete is open.
          final budget = Stopwatch()..start();
          while (!finished && !waited && budget.elapsed < kStableStateWait) {
            waited = await someoneWaitsOnALock();
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          await unarchiver.execute('COMMIT');
          committed = true;
        } finally {
          if (!committed) await unarchiver.execute('ROLLBACK');
        }
        await running.timeout(kCompletionWait);
        expect(
          waited || finished,
          isTrue,
          reason: 'the sweep ran while the delete was still open',
        );

        final others = {_author, _helper, _other}..remove(user);
        expect(await archivedFor(), others);

        await sweep();
        expect(await archivedFor(), others, reason: 'the next sweep');
      },
    );
  }
}
