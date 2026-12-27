@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/attention_clear_repository.dart';
import 'package:tentura_server/data/repository/attention_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_repository.dart';
import 'package:tentura_server/domain/attention/attention_clear_models.dart';

import '../../support/contact_resolution_fixture.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';

/// `beacon_field_seen.opened_at`: when a person first opened a Request or
/// Post. Openings from before it was kept have no time, and never get one.
const _author = 'Uopenedauthor1';
const _reader = 'Uopenedreader1';
const _request = 'Bopenedreq0001';
const _post = 'Bopenedpost001';

Future<void> main() async {
  final migrationTarget = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_FIELD_OPENED_AT_MIGRATION_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_opened_at_mig',
  );
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_FIELD_OPENED_AT_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_opened_at',
  );
  final pgSkip =
      await pgSkipReason(migrationTarget) ?? await pgSkipReason(target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }

  group('upgrade from the previous schema version', () {
    late DisposablePgWriterSession session;

    setUpAll(() async {
      session = await setUpDisposablePgWriter(
        target: migrationTarget,
        lastInclusiveVersion: '0427',
      );
    });

    tearDownAll(() => tearDownDisposablePgWriter(session: session));

    test('an earlier opening is kept without a time', () async {
      final writer = session.writer;
      await _seed(writer);
      await writer.execute(
        'INSERT INTO public.beacon_field_seen (user_id, beacon_id) '
        "VALUES ('$_reader', '$_request')",
      );

      await migrateDbSchema(writer);

      await expectOpeningTimeKept(writer);
      expect(await _openings(writer), [(_reader, _request, null)]);
    });
  });

  group('the first opening', () {
    late DisposablePgWriterSession session;
    late Connection writer;
    late TenturaDb database;

    setUpAll(() async {
      session = await setUpDisposablePgWriter(target: target);
      writer = session.writer;
      database = openDisposablePgDatabase(target);
    });

    setUp(() => _seed(writer));

    tearDownAll(
      () => tearDownDisposablePgWriter(session: session, drift: database),
    );

    Future<DateTime> databaseTime() async =>
        (await writer.execute('SELECT clock_timestamp()')).single.single!
            as DateTime;

    // The first two routes are the callers of `recordUnseatedFieldOpenSql`
    // (field_open_sql.dart): the reader here has no room seat. The other two
    // hold the inserts of `recordPostFirstOpen` and `markBeaconRoomSeen`.
    var operations = 0;
    Future<void> openPage(String beacon) => AttentionAckRepository(
      database,
    ).markSeenForBeacon(accountId: _reader, beaconId: beacon);
    Future<void> clearAttention(String beacon) =>
        AttentionClearRepository(database).apply(
          accountId: _reader,
          operationId: 'opened-at-${operations++}',
          beaconId: beacon,
          kind: AttentionClearCaptureKind.requestOpen,
          outcomeGeneration: 0,
          decisionRevision: 0,
          receiptIds: const [],
        );
    Future<void> openPost(String beacon) async =>
        BeaconRoomRepository(database).recordPostFirstOpen(
          beaconId: beacon,
          userId: _reader,
          at: await databaseTime(),
        );
    Future<void> readRoom(String beacon) async =>
        BeaconRoomRepository(database).markBeaconRoomSeen(
          userId: _reader,
          beaconId: beacon,
          threadItemId: null,
          at: await databaseTime(),
        );

    for (final (beacon, label, routes) in [
      (
        _request,
        'Request',
        {
          'opening its page': openPage,
          'clearing its attention on opening': clearAttention,
          'reading its discussion': readRoom,
        },
      ),
      (
        _post,
        'Post',
        {
          'opening the Post itself': openPost,
          'reading its discussion': readRoom,
        },
      ),
    ]) {
      for (final MapEntry(key: route, value: open) in routes.entries) {
        test('of a $label by $route keeps its time, and no later opening '
            'moves it', () async {
          final before = await databaseTime();
          await open(beacon);
          final after = await databaseTime();

          await expectOpeningTimeKept(writer);
          final first = await _openings(writer);
          expect(first, hasLength(1));
          expect((first.single.$1, first.single.$2), (_reader, beacon));
          final openedAt = first.single.$3;
          expect(openedAt, isNotNull);
          expect(openedAt!.isBefore(before), isFalse);
          expect(openedAt.isAfter(after), isFalse);

          for (final MapEntry(key: again, value: reopen) in routes.entries) {
            await reopen(beacon);
            expect(await _openings(writer), first, reason: again);
          }
        });

        test(
          'of a $label at an unrecorded time gets no time by $route',
          () async {
            await seedOpening(
              writer,
              userId: _reader,
              beaconId: beacon,
              at: null,
            );

            await open(beacon);

            await expectOpeningTimeKept(writer);
            expect(await _openings(writer), [(_reader, beacon, null)]);
          },
        );
      }
    }
  });
}

Future<List<(String, String, DateTime?)>> _openings(Connection writer) async =>
    [
      for (final row in await writer.execute(
        'SELECT user_id, beacon_id, '
        "(to_jsonb(s)->>'opened_at')::timestamptz "
        'FROM public.beacon_field_seen s ORDER BY 1, 2',
      ))
        (row[0]! as String, row[1]! as String, row[2] as DateTime?),
    ];

/// A Request and a Post that reached the reader, who has no room seat.
Future<void> _seed(Connection writer) async {
  await writer.execute('TRUNCATE public.beacon, public."user" CASCADE');
  for (final (i, id) in [_author, _reader].indexed) {
    await writer.execute(
      Sql.named(
        'INSERT INTO public."user" (id, display_name, public_key) '
        'VALUES (@id, @id, @key)',
      ),
      parameters: {'id': id, 'key': pgTestPublicKey('openedat', i + 1)},
    );
  }
  await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, is_discoverable,
   published_at)
VALUES ('$_request', '$_author', 'Request', '', 0, 0, true, now()),
       ('$_post', '$_author', '', '', 0, 1, false, now())
''');
  await writer.execute('''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES ('$_request', '$_author', '$_reader'), ('$_post', '$_author', '$_reader')
''');
}
