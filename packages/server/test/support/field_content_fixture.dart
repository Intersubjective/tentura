import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';

T fieldValue<T extends Object>(Object? value) {
  if (value is T) return value;
  fail('Expected Field result of type $T, received ${value.runtimeType}');
}

/// The same population at the app and authenticated agent boundaries.
final class FieldContentFixture {
  FieldContentFixture(this.db, this.viewer);

  final Connection db;
  final String viewer;
  static final excerpt = 'Morning news '.padRight(140, 'x');
  static String lateRoot(String text) => '$excerpt $text';

  Future<String> request(
    String description, {
    String? author,
    String title = 'Weekend plan',
    bool discoverable = true,
    int status = 0,
    double? lat,
    double? long,
  }) async {
    final id = generateId('B');
    await db.execute(
      Sql.named('''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable, published_at, lat, long)
VALUES (@id, @author, @title, @description, 0, @status, @discoverable,
        CASE WHEN @status::smallint = 3 THEN NULL ELSE now() END, @lat, @long)
'''),
      parameters: {
        'id': id,
        'author': author ?? viewer,
        'title': title,
        'description': description,
        'discoverable': discoverable,
        'status': status,
        'lat': lat,
        'long': long,
      },
    );
    return id;
  }

  Future<String> post(String root, {String? author, bool admit = true}) async {
    final id = generateId('B');
    final params = {'id': id, 'author': author ?? viewer};
    await db.execute(
      Sql.named('''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable, published_at, expires_at)
VALUES (@id, @author, '', '', 1, 0, false, now() - interval '1 day', now() + interval '1 day')
'''),
      parameters: params,
    );
    await db.execute(
      Sql.named('''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES (@message, @id, @author, @body)
'''),
      parameters: {...params, 'message': 'M$id', 'body': root},
    );
    await db.execute(
      Sql.named('''
UPDATE public.beacon SET post_root_message_id = @message WHERE id = @id
'''),
      parameters: {'id': id, 'message': 'M$id'},
    );
    if (admit && author != null && author != viewer) {
      await db.execute(
        Sql.named('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
VALUES (@id, @viewer, 6, 0, 3)
'''),
        parameters: {'id': id, 'viewer': viewer},
      );
    }
    return id;
  }

  // Like m0213_request_only_sql_pg_test, exercise defensive reads of stored
  // shapes that today's composer cannot write. Only bypass the specific
  // Post constraint in a disposable DB, for this row, in one transaction.
  // Reinstall it before exposing the row, then validate after restoring it.
  Future<void> storedPost(
    String id, {
    int status = 0,
    String title = '',
  }) async {
    final update = Sql.named(
      'UPDATE public.beacon SET status = @status, title = @title WHERE id = @id',
    );
    final values = {'id': id, 'status': status, 'title': title};
    try {
      await db.execute(update, parameters: values);
      return;
    } on ServerException catch (error) {
      if (error.code != '23514' ||
          !error.toString().contains('beacon_post_shape_ck')) {
        rethrow;
      }
    }
    final constraint = fieldValue<String>(
      (await db.execute('''
SELECT pg_get_constraintdef(oid) FROM pg_constraint
WHERE conrelid='public.beacon'::regclass AND conname='beacon_post_shape_ck'
''')).single.single,
    );
    await db.runTx((tx) async {
      await tx.execute(
        'ALTER TABLE public.beacon DROP CONSTRAINT beacon_post_shape_ck',
      );
      await tx.execute(update, parameters: values);
      await tx.execute(
        'ALTER TABLE public.beacon ADD CONSTRAINT beacon_post_shape_ck $constraint NOT VALID',
      );
    });
    addTearDown(() async {
      await db.execute(
        update,
        parameters: {'id': id, 'status': 0, 'title': ''},
      );
      await db.execute(
        'ALTER TABLE public.beacon VALIDATE CONSTRAINT beacon_post_shape_ck',
      );
    });
  }

  /// Use the exact rehearsal counts with both eligible and deleted rows.
  Future<void> rehearsal(Map<String, int> counts, String marker) async {
    final users = counts['user']!;
    final items = counts['beacon']!;
    final messages = counts['beacon_room_message']!;
    await db.execute('''
INSERT INTO public."user" (id, display_name, public_key)
SELECT 'U'||i, 'Reader '||i, encode(md5(i::text)::bytea, 'base64') FROM generate_series(1,$users) i
''');
    await db.execute('''
INSERT INTO public.beacon (id,user_id,kind,title,description,status,is_discoverable,published_at,expires_at)
SELECT 'B'||i, 'U'||(1 + i % $users), i%2,
 CASE WHEN i%2=0 THEN '${marker}Title '||i ELSE '' END,
 CASE WHEN i%2=0 THEN '${marker}Description '||i ELSE '' END,
 0, i%2=0, now(), CASE WHEN i%2=1 THEN now()+interval '1 day' END
FROM generate_series(1,$items) i
''');
    await db.execute('''
INSERT INTO public.beacon_room_message (id,beacon_id,author_id,body)
SELECT 'M'||b.id,b.id,b.user_id,'${lateRoot('${marker}Root')}' FROM public.beacon b WHERE kind=1
''');
    await db.execute(
      "UPDATE public.beacon SET post_root_message_id='M'||id WHERE kind=1",
    );
    await db.execute('''
INSERT INTO public.beacon_room_message (beacon_id,author_id,body)
SELECT b.id,b.user_id,'${marker}Reply '||i
FROM generate_series(1,$messages - (SELECT count(*)::int FROM public.beacon_room_message)) i
JOIN public.beacon b ON b.id='B'||(1+i%$items)
''');
    for (final table in ['user', 'beacon', 'beacon_room_message']) {
      expect(
        (await db.execute(
          'SELECT count(*) FROM public."$table"',
        )).single.single,
        counts[table],
      );
    }
    // Preserve the exact rehearsal counts but include ineligible rows.
    // Posts are never discoverable: use the actual author read policy,
    // not Request discoverability, to decide whether a Post is readable.
    await db.execute(
      "UPDATE public.beacon SET status=2 WHERE id IN ('B1','B2')",
    );
  }

  /// Field search uses activity DESC, id ASC. Ask PostgreSQL for the tie
  /// order so the fixture uses the id column's collation, not Dart's.
  Future<List<String>> tieOrder(List<String> ids) async {
    final rows = await db.execute(
      Sql.named(
        'SELECT id FROM public.beacon WHERE id = ANY(@ids::text[]) ORDER BY id ASC',
      ),
      parameters: {'ids': ids},
    );
    expect(rows, hasLength(ids.length));
    return [for (final row in rows) fieldValue<String>(row.single)];
  }

  Future<void> activity(String id, int minutes) async {
    await db.execute(
      Sql.named('''
UPDATE public.beacon SET published_at = timestamptz '2026-01-01T00:00:00Z',
  last_activity_at = timestamptz '2026-02-01T00:00:00Z' + @n::int * interval '1 minute'
WHERE id = @id
'''),
      parameters: {'id': id, 'n': minutes},
    );
  }

  /// Check after each change, not only after the last block. The peer is
  /// mutually visible, and the blocked Post has an actual admission.
  Future<void> checkExclusions(
    String term,
    String peer,
    Future<void> Function(String) unchanged,
  ) async {
    await request(term, author: peer, discoverable: false);
    await unchanged('non-discoverable Request');
    await post(lateRoot(term), author: peer, admit: false);
    await unchanged('unadmitted Post');
    for (final (status, label) in [
      (3, 'draft'),
      (1, 'cancelled'),
      (2, 'deleted'),
    ]) {
      await request(term, status: status);
      await unchanged('$label Request');
    }
    await db.execute(
      Sql.named('''
INSERT INTO public.beacon (id,user_id,title,description,kind,status,is_discoverable,published_at)
VALUES (@id,@author,'',@body,1,3,false,NULL)
'''),
      parameters: {
        'id': generateId('B'),
        'author': viewer,
        'body': lateRoot(term),
      },
    );
    await unchanged('unpublished Post composer text');
    await storedPost(await post(lateRoot(term)), status: 1);
    await unchanged('cancelled Post');
    final removed = await post(lateRoot(term));
    await db.execute(
      "UPDATE public.beacon SET status = 2 WHERE id = '$removed'",
    );
    await unchanged('deleted Post');
    await request(term, author: peer);
    final admitted = await post(lateRoot(term), author: peer);
    expect(
      (await db.execute(
        "SELECT public.beacon_can_read_content('$admitted', '$viewer')",
      )).single.single,
      isTrue,
    );
    for (final (from, to) in [(viewer, peer), (peer, viewer)]) {
      await db.execute('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id) VALUES ('$from', '$to', '$from')
''');
      await unchanged(
        from == viewer ? 'viewer blocks author' : 'author blocks viewer',
      );
      await db.execute(
        "DELETE FROM public.user_block WHERE blocker_id = '$from' AND blocked_id = '$to'",
      );
    }
  }
}
