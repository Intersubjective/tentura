import 'package:postgres/postgres.dart';

import 'disposable_pg_target.dart';

/// Adds the 998 accounts that leave room for two other visible members.
Future<List<String>> seedTagFillerMembers(
  Connection writer, {
  required String owner,
  required String tag,
}) async {
  final filler = [
    for (var i = 1; i <= 998; i++) 'Ulnkfill${i.toString().padLeft(6, '0')}',
  ];
  await writer.execute(
    Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
SELECT id, 'Neighbour', 'pk-' || id FROM unnest(@ids::text[]) AS id
'''),
    parameters: {'ids': filler},
  );
  await writer.executeWithOwnerScopes(
    [owner],
    Sql.named('''
INSERT INTO public.person_tag_member (tag_id, owner_id, person_id, source)
SELECT @tag, @owner, id, 0 FROM unnest(@ids::text[]) AS id
'''),
    parameters: {'tag': tag, 'owner': owner, 'ids': filler},
  );
  return filler;
}

/// Seeds the default cap's worth of active entries alongside an existing merge.
Future<void> seedActiveEntriesAtCap(Connection writer, String owner) async {
  await writer.executeWithOwnerScopes(
    [owner],
    Sql.named('''
INSERT INTO public.phantom (id, owner_id, display_name)
SELECT 'PHc' || lpad(to_hex(n), 11, '0'), @owner, 'Existing contact'
FROM generate_series(1, 200) AS n
'''),
    parameters: {'owner': owner},
  );
}
