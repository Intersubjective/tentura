import 'package:postgres/postgres.dart';

/// A small set of rows that belong to one viewer inside a large table of rows
/// that do not, for tests of how much work a read does per viewer.
const vrViewer = 'Uvrowsviewer1';
const vrAuthor = 'Uvrowsauthor1';
const vrHelper = 'Uvrowshelper1';
const vrStranger = 'Uvrowsstrang1';
const vrOtherHelper = 'Uvrowshelper2';

const vrOwnPost = 'Bvrowsownpost';
const vrAdmittedPost = 'Bvrowsadmpost';

Future<void> seedViewerRowsUsers(Connection writer) async {
  for (final id in [
    vrViewer,
    vrAuthor,
    vrHelper,
    vrStranger,
    vrOtherHelper,
  ]) {
    await writer.execute(
      'INSERT INTO public."user" (id, display_name, public_key) '
      "VALUES ('$id', '$id', 'pk-$id')",
    );
  }
}

/// One open Post the viewer authored and one they were admitted to.
Future<void> seedViewerPosts(Connection writer) async {
  await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, published_at, expires_at,
   is_discoverable)
VALUES
  ('$vrOwnPost', '$vrViewer', '', '', 1, 0, now(), now() + interval '1 day',
   false),
  ('$vrAdmittedPost', '$vrAuthor', '', '', 1, 0, now(),
   now() + interval '1 day', false)
''');
  await writer.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES ('$vrAdmittedPost', '$vrViewer', 6, 3)
''');
}

/// [count] open Posts of another author. The viewer was never admitted to
/// them, except that every tenth one still carries the row of a former member.
Future<void> seedUnrelatedPosts(
  Connection writer, {
  required String idPrefix,
  int count = 1500,
}) async {
  await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, published_at, expires_at,
   is_discoverable)
SELECT '$idPrefix' || lpad(n::text, 5, '0'), '$vrStranger', '', '', 1, 0,
       now(), now() + interval '1 day', false
FROM generate_series(1, $count) n
''');
  await writer.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
SELECT '$idPrefix' || lpad(n::text, 5, '0'), '$vrViewer', 6,
       CASE WHEN n % 20 = 0 THEN 5 ELSE 0 END
FROM generate_series(1, $count, 10) n
''');
  await writer.execute('ANALYZE');
}

/// [count] live published Requests the viewer authored, all with the same
/// single helper.
Future<void> seedViewerSharedRequests(
  Connection writer, {
  int count = 10,
}) async {
  await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, published_at)
SELECT 'Bvrowsshare' || lpad(n::text, 2, '0'), '$vrViewer', 'Shared', 'd', 0,
       now()
FROM generate_series(1, $count) n
''');
  await writer.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role)
SELECT 'Bvrowsshare' || lpad(n::text, 2, '0'), '$vrHelper', 1
FROM generate_series(1, $count) n
''');
  await writer.execute('ANALYZE');
}

/// [count] live Requests between other people, each with a helper and a
/// steward.
Future<void> seedUnrelatedRequests(
  Connection writer, {
  required String idPrefix,
  int count = 500,
}) async {
  await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, published_at)
SELECT '$idPrefix' || lpad(n::text, 5, '0'), '$vrStranger', 'Unrelated', 'd',
       0, now()
FROM generate_series(1, $count) n
''');
  await writer.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role)
SELECT '$idPrefix' || lpad(n::text, 5, '0'), '$vrOtherHelper', 1
FROM generate_series(1, $count) n
''');
  await writer.execute('''
INSERT INTO public.beacon_steward (beacon_id, user_id)
SELECT '$idPrefix' || lpad(n::text, 5, '0'), '$vrAuthor'
FROM generate_series(1, $count) n
''');
  await writer.execute('ANALYZE');
}
