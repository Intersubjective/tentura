import 'package:postgres/postgres.dart';

import 'package:tentura_server/utils/id.dart';

import 'disposable_pg_target.dart';

const pendingPostBody = 'The greenhouse opens on Sunday at noon.';

/// Seed the state produced by sending a Post to a saved person. The Post
/// queueing endpoint is deliberately not involved in these Request tests.
Future<String> seedPendingPost(
  Connection writer, {
  required String owner,
  required Iterable<String> phantoms,
}) async {
  final post = generateId('B');
  final root = generateId('M');
  await withPgOwnerScopes(writer, [owner], (tx) async {
    await tx.execute(
      Sql.named('''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, forward_policy, is_discoverable, published_at)
VALUES (@post, @owner, '', '', 1, 0, 1, false, now())
'''),
      parameters: {'post': post, 'owner': owner},
    );
    await tx.execute(
      Sql.named('''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES (@root, @post, @owner, @body)
'''),
      parameters: {
        'root': root,
        'post': post,
        'owner': owner,
        'body': pendingPostBody,
      },
    );
    await tx.execute(
      Sql.named(
        'UPDATE public.beacon SET post_root_message_id = @root WHERE id = @post',
      ),
      parameters: {'root': root, 'post': post},
    );
    for (final phantom in phantoms) {
      await tx.execute(
        Sql.named('''
INSERT INTO public.phantom_pending_forward
  (id, phantom_id, sender_id, beacon_id, note, state, created_at)
VALUES (@id, @phantom, @owner, @post, '', 'pending', greatest(now(), (
  SELECT max(created_at) + interval '1 second'
  FROM public.phantom_pending_forward WHERE phantom_id = @phantom
)))
'''),
        parameters: {
          'id': generateId('PF'),
          'phantom': phantom,
          'owner': owner,
          'post': post,
        },
      );
    }
  });
  return post;
}

Future<List<Map<String, Object?>>> pendingForwardSnapshot(
  Connection writer,
  String owner,
) async => [
  for (final row in await writer.execute(
    Sql.named('''
SELECT * FROM public.phantom_pending_forward WHERE sender_id = @owner ORDER BY id
'''),
    parameters: {'owner': owner},
  ))
    row.toColumnMap(),
];
