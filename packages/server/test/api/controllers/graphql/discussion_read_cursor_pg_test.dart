@Tags(['pg'])
library;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/session_database_di_harness.dart';

const _author = 'Ucursor000001';
const _helper = 'Ucursor000002';
const _room = 'Bcursor000001';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_DISCUSSION_READ_CURSOR_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_discussion_cursor',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);
  group('Discussion read acknowledgments and unread replies', () {
    late Connection writer;
    late final schema = graphqlSchema;
    setUpAll(() async {
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });
      final previousWarning =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      });
      await configureSessionDatabaseTestGraph(target.databaseEnv);
      writer = session.writer;
      await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key) VALUES
  ('$_author', 'Author', '$_author-key'), ('$_helper', 'Helper', '$_helper-key')
''');
      await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, kind, status, published_at)
VALUES ('$_room', '$_author', 'Moving day', '', 0, 0, now())
''');
      await writer.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access) VALUES
  ('$_room', '$_author', 0, 3), ('$_room', '$_helper', 2, 3)
''');
    });

    setUp(() async {
      await writer.execute(
        "DELETE FROM public.beacon_room_message WHERE beacon_id = '$_room'",
      );
      await writer.execute(
        "DELETE FROM public.beacon_room_seen WHERE beacon_id = '$_room'",
      );
    });

    Future<void> post(DateTime at) => writer.execute(
      Sql.named('''
INSERT INTO public.beacon_room_message (beacon_id, author_id, body, created_at)
VALUES ('$_room', '$_helper', 'Reply', CAST(@at AS timestamptz))
'''),
      parameters: {'at': at.toIso8601String()},
    );

    final reader = {kGlobalInputQueryJwt: const JwtEntity(sub: _author)};
    Future<Map<String, dynamic>> discussion() async {
      final response = await schema.parseAndExecute('''
query BeaconThreadsList {
  beaconThreads(beaconId: "$_room") {
    threadId lastSeenAt lastMessageAt messageCount unreadCount
  }
}
''', globalVariables: reader);
      return ((response! as Map)['beaconThreads'] as List)
          .cast<Map<String, dynamic>>()
          .singleWhere((row) => row['threadId'] == 'general');
    }

    for (final (scenario, seen, arrival) in const [
      ('after catching up', '02:57:47.339855', '02:58:00.369'),
      ('one microsecond later', '02:57:47.339855', '02:57:47.339856'),
      ('from an exact millisecond', '02:57:47.339', '02:57:47.339001'),
    ]) {
      test(
        'the read cursor stays fixed and only the new reply counts $scenario',
        () async {
          final boundary = DateTime.parse('2026-01-04T${seen}Z');
          final later = DateTime.parse('2026-01-04T${arrival}Z');
          await post(boundary.subtract(const Duration(microseconds: 1)));
          await post(boundary);
          final result = await schema.parseAndExecute('''
mutation MarkThreadSeen {
  MarkThreadSeen(beaconId: "$_room", threadId: "general", readThroughAt: "${boundary.toIso8601String()}") {
    seenAt
  }
}
''', globalVariables: reader);
          final confirmed = switch (result) {
            {'MarkThreadSeen': {'seenAt': final String at}} => DateTime.parse(
              at,
            ),
            _ => fail('Expected a MarkThreadSeen timestamp, got $result'),
          };
          expect(confirmed, boundary);
          final caughtUp = await discussion();
          expect(caughtUp['messageCount'], 2);
          expect(caughtUp['unreadCount'], 0);
          expect(DateTime.parse(caughtUp['lastSeenAt'] as String), confirmed);

          await post(later);
          final updated = await discussion();
          // A new reply must not move the reader's stored position. Compare
          // both GraphQL values with Postgres, not just with each other.
          final stored = await writer.execute('''
SELECT last_seen_at FROM public.beacon_room_seen
WHERE beacon_id = '$_room' AND user_id = '$_author' AND thread_item_id IS NULL
''');
          expect(
            stored.single.single,
            isA<DateTime>().having(
              (at) => at.toUtc(),
              'UTC timestamp',
              confirmed,
            ),
          );
          expect(updated['messageCount'], 3);
          expect(updated['unreadCount'], 1);
          expect(DateTime.parse(updated['lastMessageAt'] as String), later);
          expect(DateTime.parse(updated['lastSeenAt'] as String), confirmed);
        },
      );
    }
  }, skip: skip);
}
