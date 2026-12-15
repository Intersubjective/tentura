import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import 'request_eval_seed_test_support.dart';

Future<void> expectEvalOwnerEmail(
  OAuthAuthorizeFixture db,
  String owner,
  Object? email,
) async {
  expect(email, isA<String>());
  final accounts = await db.query(
    '''
SELECT account_id FROM public.account_verified_contact
WHERE kind = 'email' AND value = @email
''',
    {'email': email},
  );
  expect(accounts.map((row) => row.single), [owner]);
}

Future<String> seededDiscussionRequest(
  OAuthAuthorizeFixture db,
  String owner,
  Object? title,
) async {
  final requests = await db.query(
    '''
SELECT id, title FROM public.beacon
WHERE user_id = @owner AND kind = 0 AND published_at IS NOT NULL
''',
    {'owner': owner},
  );
  expect(requests, hasLength(1));
  expect(requests.single[1], title);
  return requests.single[0]! as String;
}

Future<void> expectRepeatSeed(
  OAuthAuthorizeFixture db,
  DisposablePgTarget target,
  String scenario,
  String owner,
) async {
  Future<List<Object?>> snapshot() async => [
    await accountIds(db.writer),
    for (final (table, order) in [
      ('beacon_room_message', 'id'),
      ('person_note', 'owner_id, subject_user_id, subject_phantom_id'),
      ('phantom_contact_point', 'phantom_id, kind'),
    ])
      (await db.writer.execute(
        'SELECT * FROM public.$table ORDER BY $order',
      )).map((row) => row.toList()).toList(),
  ];
  final before = await snapshot();
  expect(await seedEvalOwner(target.databaseEnv, scenario), owner);
  expect(await snapshot(), before);
}

Future<List<String>> discussionMessageIds(
  OAuthAuthorizeFixture db,
  String request,
  String author,
  Object? body,
) async {
  final rows = await db.writer.execute(
    Sql.named('''
SELECT id FROM public.beacon_room_message
WHERE beacon_id = @request AND author_id = @author AND body = @body
  AND thread_item_id IS NULL
'''),
    parameters: {'request': request, 'author': author, 'body': body},
  );
  return [for (final row in rows) row.single! as String];
}
