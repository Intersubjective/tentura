@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/database/migration/_migrations.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_FIELD_HIDDEN_EXPIRY_MIGRATION_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_field_hidden_expiry',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late Connection db;
  setUpAll(() async {
    final session = await setUpDisposablePgWriter(
      target: target,
      lastInclusiveVersion: '0445',
    );
    addTearDown(() => tearDownDisposablePgWriter(session: session));
    db = session.writer;
  });

  test(
    'Field hide terms upgrade drops only authored and participating Request hides and preserves permanent rows',
    () async {
      const author = 'Uhideauthor01';
      const steward = 'Uhidesteward1';
      const member = 'Uhidemember01';
      const pending = 'Uhidepending1';
      const viewer = 'Uhideviewer01';
      const former = 'Uhideformer01';
      const request = 'Bhidelegacy01';
      const post = 'Bhidelegacy02';
      for (final (i, id) in [
        author,
        steward,
        member,
        pending,
        viewer,
        former,
      ].indexed) {
        await db.execute(
          Sql.named('''
INSERT INTO public."user" (id, display_name, public_key) VALUES (@id, @id, @key)
'''),
          parameters: {
            'id': id,
            'key': pgTestPublicKey('legacy-field-hide', i + 1),
          },
        );
      }
      await db.execute('''
INSERT INTO public.vote_user (subject, object, amount) VALUES
  ('$viewer', '$author', 1), ('$author', '$viewer', 1),
  ('$pending', '$author', 1), ('$author', '$pending', 1),
  ('$former', '$author', 1), ('$author', '$former', 1)
''');
      await db.execute('''
INSERT INTO public.beacon (id, user_id, title, description, kind, status, is_discoverable, published_at, expires_at)
VALUES ('$request', '$author', 'Garden help', '', 0, 0, true, now(), NULL),
       ('$post', '$author', '', '', 1, 0, false, now(), now() + interval '72 hours')
''');
      await db.execute('''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES ('Mhidelegacy01', '$post', '$author', 'Garden news')
''');
      await db.execute(
        "UPDATE public.beacon SET post_root_message_id = 'Mhidelegacy01' WHERE id = '$post'",
      );
      await db.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access) VALUES
  ('$request', '$steward', 1, 0, 0), ('$request', '$member', 2, 0, 3),
  ('$request', '$former', 2, 0, 0), ('$post', '$member', 6, 0, 3)
''');
      await db.execute('''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, message, status)
VALUES ('$request', '$pending', 'I can help', 0)
''');
      const removed = [
        (author, 0, request),
        (steward, 0, request),
        (member, 0, request),
      ];
      const kept = [
        (pending, 0, request),
        (viewer, 0, request),
        (former, 0, request),
        (author, 1, post),
        (member, 1, post),
        (viewer, 2, author),
      ];
      final times = <(String, int, String), DateTime>{};
      for (final (index, key) in [...removed, ...kept].indexed) {
        final (user, kind, id) = key;
        final inserted = await db.execute(
          Sql.named('''
INSERT INTO public.field_hidden (viewer_id, target_kind, target_id, hidden_at)
VALUES (@viewer, @kind, @id, now() - interval '$index minutes') RETURNING hidden_at
'''),
          parameters: {'viewer': user, 'kind': kind, 'id': id},
        );
        times[key] = inserted.single.single! as DateTime;
      }

      await migrateDbSchema(db);
      final expiry = await db.execute('''
SELECT data_type, is_nullable FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'field_hidden' AND column_name = 'expires_at'
''');
      expect(
        expiry,
        hasLength(1),
        reason: 'Existing hides need a nullable server expiry',
      );
      expect(expiry.single.toList(), ['timestamp with time zone', 'YES']);
      final rows = await db.execute('''
SELECT viewer_id, target_kind, target_id, hidden_at, expires_at,
       public.field_item_hidden(viewer_id, target_kind, target_id)
FROM public.field_hidden
''');
      expect(
        rows.map((r) => r.toList()),
        unorderedEquals([
          for (final key in kept)
            [key.$1, key.$2, key.$3, times[key], null, true],
        ]),
      );
    },
  );
}
