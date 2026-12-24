@Tags(['pg'])
library;

import 'dart:convert';

import 'package:drift/drift.dart' show DatabaseConnectionUser;
import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/dev_puppet_repository_port.dart';
import 'package:tentura_server/domain/use_case/user_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart' show requireJsonMap;
import '../mcp/mcp_people_read_pg_fixture.dart' show overviewTool;
import 'dev_login_test_support.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';
import 'dev_user_tools_test_support.dart';

const _eraseTool = 'dev_user_erase';

Future<void> main() => DevPuppetPgFixture.register('user_erase', (fixture) {
  late DevMcpRouterFixture router;
  setUpAll(() async {
    router = await DevMcpRouterFixture.start();
  });

  test('erasing a puppet does not undo its daily creation charge', () async {
    final db = fixture();
    final repository = getIt<DevPuppetRepositoryPort<DatabaseConnectionUser>>();
    final initial = await repository.countCreatedToday();
    final puppet = await createDevUser(router, 'creation-charge', 'erased');
    final charged = await repository.countCreatedToday();
    expect(charged, initial + 1);

    await _erase(router, puppet);

    expect(await _userCount(db, puppet), 0);
    expect(await db.puppetRows(puppet), isEmpty);
    expect(await repository.countCreatedToday(), charged);
  });

  test(
    'erasure echoes the puppet ID, removes the account and scrubs its Request',
    () async {
      final db = fixture();
      final puppet = await createDevUser(router, 'account-erasure', 'author');
      final request = await _seedRequest(db, puppet);
      expect(await _userCount(db, puppet), 1);
      expect(await _requestState(db, request), [
        [puppet, BeaconStatus.open.smallintValue, _title, _description],
      ]);

      await _erase(router, puppet);

      expect(await _userCount(db, puppet), 0);
      expect(await _requestState(db, request), [
        [
          null,
          BeaconStatus.deleted.smallintValue,
          'Deleted request',
          'This request was deleted.',
        ],
      ]);
    },
  );

  test(
    'Profile reports an erased puppet as missing, just like an erased ordinary account',
    () async {
      final users = getIt<UserCase>();
      final puppet = await createDevUser(
        router,
        'profile-erasure',
        'participant',
      );
      expect((await users.getProfile(id: puppet)).id, puppet);

      await _erase(router, puppet);

      await expectLater(
        users.getProfile(id: puppet),
        throwsA(isA<IdNotFoundException>()),
      );

      final ordinary = await fixture().createUser();
      expect((await users.getProfile(id: ordinary)).id, ordinary);
      expect(await users.deleteById(id: ordinary), isTrue);
      await expectLater(
        users.getProfile(id: ordinary),
        throwsA(isA<IdNotFoundException>()),
      );
    },
  );

  test(
    'Forward loses incoming and onward edges for the erased participant only',
    () async {
      final db = fixture();
      const run = 'forward-erasure';
      final author = await createDevUser(router, run, 'author');
      final intermediary = await createDevUser(router, run, 'intermediary');
      final recipient = await createDevUser(router, run, 'recipient');
      final request = await _seedRequest(db, author);
      final incoming = generateId('F');
      final onward = generateId('F');
      final direct = generateId('F');
      await db.query(
        '''
INSERT INTO public.beacon_forward_edge
  (id, beacon_id, sender_id, recipient_id, parent_edge_id)
VALUES (@incoming, @request, @author, @intermediary, NULL),
       (@direct, @request, @author, @recipient, NULL)
''',
        {
          'incoming': incoming,
          'direct': direct,
          'request': request,
          'author': author,
          'intermediary': intermediary,
          'recipient': recipient,
        },
      );
      await db.query(
        '''
INSERT INTO public.beacon_forward_edge
  (id, beacon_id, sender_id, recipient_id, parent_edge_id)
VALUES (@onward, @request, @intermediary, @recipient, @incoming)
''',
        {
          'onward': onward,
          'request': request,
          'intermediary': intermediary,
          'recipient': recipient,
          'incoming': incoming,
        },
      );
      Future<List<List<Object?>>> participantEdges() async => (await db.query(
        '''
SELECT id, sender_id, recipient_id FROM public.beacon_forward_edge
WHERE sender_id = @participant OR recipient_id = @participant
''',
        {'participant': intermediary},
      )).map((row) => row.toList()).toList();
      expect(
        await participantEdges(),
        unorderedEquals([
          [incoming, author, intermediary],
          [onward, intermediary, recipient],
        ]),
      );
      final requestBefore = await _requestState(db, request);
      expect(requestBefore, hasLength(1));

      await _erase(router, intermediary);

      expect(await participantEdges(), isEmpty);
      expect(await _requestState(db, request), requestBefore);
      expect(
        await db.query(
          '''
SELECT id, sender_id, recipient_id FROM public.beacon_forward_edge
WHERE beacon_id = @request
''',
          {'request': request},
        ),
        [
          [direct, author, recipient],
        ],
      );
    },
  );

  test(
    'an erased puppet cannot be listed, signed in or used as an actor',
    () async {
      const run = 'access-erasure';
      final puppet = await createDevUser(router, run, 'participant');
      expect(await _listedUsers(router, run), [puppet]);
      await issueDevLogin(router, puppet);
      final overview = await router.call(overviewTool, {'act_as': puppet});
      expect(devToolOutput(overview)['profile'], containsPair('id', puppet));

      await _erase(router, puppet);

      expect(await _listedUsers(router, run), isEmpty);
      _expectRpcError(
        await requestDevLogin(router, puppet),
        'Unknown dev puppet',
      );
      _expectRpcError(
        await router.call(overviewTool, {'act_as': puppet}),
        'Unknown dev puppet',
      );
    },
  );

  test(
    'an ordinary account is refused without changing its row or Profile',
    () async {
      final db = fixture();
      final ordinary = await db.createUser();
      final users = getIt<UserCase>();
      final profile = await users.getProfile(id: ordinary);
      final before = await _accountRows(db);
      expect(await _userCount(db, ordinary), 1);

      final response = await _requestErase(router, ordinary);

      expect(await _accountRows(db), before);
      expect(await users.getProfile(id: ordinary), profile);
      _expectRpcError(response, 'Unknown dev puppet');
    },
  );

  test('an unknown ID is refused without deleting any accounts', () async {
    final db = fixture();
    final survivor = await createDevUser(router, 'unknown-target', 'survivor');
    final missing = generateId('U');
    expect(await _userCount(db, survivor), 1);
    expect(await _userCount(db, missing), 0);
    final before = await _accountRows(db);

    final response = await _requestErase(router, missing);

    expect(await _accountRows(db), before);
    _expectRpcError(response, 'Unknown dev puppet');
  });

  test(
    'a second erase is refused without changing the surviving accounts',
    () async {
      final db = fixture();
      const run = 'repeat-erasure';
      final puppet = await createDevUser(router, run, 'target');
      final survivor = await createDevUser(router, run, 'survivor');
      await _erase(router, puppet);
      expect(await _userCount(db, puppet), 0);
      expect(await _userCount(db, survivor), 1);
      final before = await _accountRows(db);

      final response = await _requestErase(router, puppet);

      expect(await _accountRows(db), before);
      expect(await _listedUsers(router, run), [survivor]);
      _expectRpcError(response, 'Unknown dev puppet');
    },
  );

  test(
    'erasure preserves ordinary accounts and leaves puppets in both runs usable',
    () async {
      final db = fixture();
      const run = 'preserve-peers';
      const otherRun = 'preserve-other-run';
      final target = await createDevUser(router, run, 'target');
      final sibling = await createDevUser(router, run, 'sibling');
      final outsideRun = await createDevUser(router, otherRun, 'target');
      final ordinary = await db.createUser();
      final users = getIt<UserCase>();
      final profile = await users.getProfile(id: ordinary);
      expect(
        await _listedUsers(router, run),
        unorderedEquals([target, sibling]),
      );
      expect(await _listedUsers(router, otherRun), [outsideRun]);

      await _erase(router, target);

      expect(await _listedUsers(router, run), [sibling]);
      expect(await _listedUsers(router, otherRun), [outsideRun]);
      for (final user in [sibling, outsideRun, ordinary]) {
        expect(await _userCount(db, user), 1, reason: user);
      }
      expect(await users.getProfile(id: ordinary), profile);
      await issueDevLogin(router, sibling);
      await issueDevLogin(router, outsideRun);
    },
  );

  for (final (label, arguments)
      in <(String, Map<String, Object?> Function(String))>[
        ('an extra argument', (id) => {'user_id': id, 'extra': true}),
        ('a missing user ID', (_) => {}),
        ('a non-string user ID', (_) => {'user_id': 123}),
        ('an empty user ID', (_) => {'user_id': ''}),
        ('a whitespace-only user ID', (_) => {'user_id': ' \t\n'}),
        ('a user ID containing NUL', (id) => {'user_id': '$id\u0000'}),
      ]) {
    test('rejects $label without erasing any account', () async {
      final db = fixture();
      const run = 'invalid-erasure';
      final puppet = await createDevUser(router, run, 'target');
      expect(await _userCount(db, puppet), 1);
      final before = await _accountRows(db);

      final response = await router.call(_eraseTool, arguments(puppet));

      _expectRpcError(response, 'Invalid params');
      expect(await _accountRows(db), before);
      expect(await _listedUsers(router, run), [puppet]);
      // An absent tool also returns Invalid params on this endpoint. Prove the
      // refusal was specific to the malformed call by correcting its arguments.
      await _erase(router, puppet);
      expect(await _userCount(db, puppet), 0);
    });
  }
});

Future<http.Response> _requestErase(DevMcpRouterFixture router, String user) =>
    router.call(_eraseTool, {'user_id': user});

Future<void> _erase(DevMcpRouterFixture router, String user) async {
  expect(devToolOutput(await _requestErase(router, user)), {'user_id': user});
}

void _expectRpcError(http.Response response, String message) {
  requireRpcError(response, -32602);
  final envelope = requireJsonMap(jsonDecode(response.body));
  expect(
    requireJsonMap(envelope['error'])['message'],
    message,
    reason: response.body,
  );
}

Future<int> _userCount(DevPuppetPgFixture db, String user) async =>
    (await db.query('SELECT count(*) FROM public."user" WHERE id = @user', {
          'user': user,
        })).single.single!
        as int;

Future<List<Object?>> _accountRows(DevPuppetPgFixture db) async => [
  for (final row in await db.query(
    'SELECT to_jsonb(u)::text FROM public."user" u ORDER BY id',
  ))
    row.single,
];

Future<List<String>> _listedUsers(
  DevMcpRouterFixture router,
  String run,
) async {
  final output = devToolOutput(
    await router.call(devUsersListTool, {'run_id': run}),
  );
  return [
    for (final user in output['users']! as List<Object?>)
      devUserId(requireJsonMap(user)),
  ];
}

const _title = 'Garden cleanup';
const _description = 'Bring gloves to the community garden.';

Future<String> _seedRequest(DevPuppetPgFixture db, String author) async {
  final id = generateId('B');
  await db.query(
    '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, published_at, end_at)
VALUES (@id, @author, @title, @description, 0, @status, now(), now() + interval '7 days')
''',
    {
      'id': id,
      'author': author,
      'title': _title,
      'description': _description,
      'status': BeaconStatus.open.smallintValue,
    },
  );
  return id;
}

Future<List<List<Object?>>> _requestState(
  DevPuppetPgFixture db,
  String id,
) async => (await db.query(
  'SELECT user_id, status, title, description FROM public.beacon WHERE id = @id',
  {'id': id},
)).map((row) => row.toList()).toList();
