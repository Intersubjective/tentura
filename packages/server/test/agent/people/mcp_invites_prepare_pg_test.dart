@Tags(['pg'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/invite_acceptance.dart';
import 'package:tentura_server/domain/port/phantom_merge_repository_port.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/phantom_invite_batch_locks.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';

const _tool = 'tentura_invites_prepare';
const _inviter = 'Sasha Green';

// Names and titles can be carried in MCP's untrusted-text envelope.
Object? _text(Object? value) => value is JsonObject ? value['text'] : value;

Uri _link(JsonObject row) {
  final value = row['link'];
  expect(value, isA<String>(), reason: '$row');
  final uri = Uri.parse(value! as String);
  expect(uri.path, matches(r'^/invite/[^/]+$'));
  return uri;
}

void _expectSkipped(JsonObject row, String reason) {
  expect(row['reason'] ?? row['status'], reason, reason: '$row');
  expect(row['link'], isNull);
}

Future<void> main() => McpPgFixture.register('invites_prepare', (fixture) {
  late McpPgFixture harness;
  late PeopleReadPgFixture people;
  late String owner;
  late String token;

  setUp(() async {
    harness = fixture();
    people = PeopleReadPgFixture(harness);
    owner = await people.createUser(_inviter);
  });

  Future<List<String>> contacts(int count) async => [
    for (var i = 0; i < count; i++)
      await people.createPhantom(owner, 'Contact $i'),
  ];

  Future<http.Response> call(
    List<String> ids, {
    String operation = 'prepare-links',
    String? request,
  }) => harness.probe.post(
    'tools/call',
    token: token,
    revision: '2025-11-25',
    params: {
      'name': _tool,
      'arguments': {
        'operation_id': operation,
        'person_ids': ids,
        'request_id': ?request,
      },
    },
  );

  Map<String, JsonObject> readBatch(http.Response response, List<String> ids) {
    final result = requireResult(response);
    expect(result['isError'], isNot(true), reason: response.body);
    final output = result['structuredContent']! as JsonObject;
    final rows = jsonRows(
      output['results'] ?? output['invites'] ?? output['rows'],
    );
    expect(rows.map((row) => row['person_id']), unorderedEquals(ids));
    return {for (final row in rows) row['person_id']! as String: row};
  }

  Future<Map<String, JsonObject>> prepare(
    List<String> ids, {
    String operation = 'prepare-links',
    String? request,
  }) async => readBatch(
    await call(ids, operation: operation, request: request),
    ids,
  );

  Future<List<String>> codes(String person) async => [
    for (final row in await harness.oauth.query(
      'SELECT id FROM public.invitation WHERE phantom_id = @person ORDER BY id',
      {'person': person},
    ))
      row.single! as String,
  ];

  Future<int> invitationCount() async =>
      (await harness.oauth.query(
            'SELECT count(*) FROM public.invitation WHERE user_id = @owner',
            {'owner': owner},
          )).single.single!
          as int;

  test('a read-only grant needs people.write and creates no invites', () async {
    token = await people.token(owner);
    final ids = await contacts(2);
    final before = await invitationCount();
    final response = await call(ids);
    expect(await invitationCount(), before);
    requireInsufficientScope(response, 'people.write');
  });

  group('Preparing invitation links through MCP', () {
    late String grant;

    setUp(() async {
      token = await people.token(owner, scopes: ['people.write']);
      // The OAuth fixture otherwise requires confirmation and caps usage at 37.
      final updated = await harness.oauth.query(
        '''
UPDATE public.agent_grant
SET policy = policy || '{"confirm_mode":"none","daily_outward_budget":200}'::jsonb
WHERE user_id = @owner RETURNING id::text
''',
        {'owner': owner},
      );
      grant = updated.single.single! as String;
    });

    Future<int> units() async =>
        (await harness.oauth.query(
              '''
SELECT coalesce(sum(units), 0)::bigint FROM public.agent_budget_usage
WHERE grant_id = @grant::uuid
''',
              {'grant': grant},
            )).single.single!
            as int;

    Future<String> saveInvite(String id) => getIt<PhantomCase>().saveInvite(
      ownerId: owner,
      id: id,
      rotate: false,
    );

    test(
      '50 distinct links cost 50 units and a fresh batch reuses them for free',
      () async {
        final ids = await contacts(50);
        final before = await units();
        final first = await prepare(ids);
        final links = first.map(
          (id, row) => MapEntry(id, _link(row).toString()),
        );
        expect(links.values.toSet(), hasLength(50));
        expect(await invitationCount(), 50);
        final live = await harness.oauth.query(
          '''
SELECT phantom_id, id FROM public.invitation
WHERE user_id = @owner AND invited_id IS NULL
''',
          {'owner': owner},
        );
        expect(live.map((row) => row.first), unorderedEquals(ids));
        for (final row in live) {
          expect(_link(first[row.first]!).path, '/invite/${row.last}');
        }
        final afterFirst = await units();
        expect(afterFirst - before, 50);

        // Not an operation replay: look up all 50 links again in a new order.
        final second = await prepare(
          ids.reversed.toList(),
          operation: 'reuse-links',
        );
        expect(
          second.map((id, row) => MapEntry(id, _link(row).toString())),
          links,
        );
        expect(await invitationCount(), 50);
        expect(await units() - afterFirst, 0);
      },
    );

    test(
      'the batch holds the owner scope and locks invitations in ID order across people',
      () async {
        final ids = await contacts(3);
        final existing = {for (final id in ids) id: await saveInvite(id)};
        final batch = await checkInviteBatchLocks(
          harness.oauth.writer,
          owner,
          prepare,
        );
        for (final id in ids) {
          expect(_link(batch[id]!).path, '/invite/${existing[id]}');
        }
      },
      timeout: const Timeout(Duration(seconds: 75)),
    );

    test(
      'two existing links stay unchanged and only three new ones cost units',
      () async {
        final ids = await contacts(5);
        final existing = {
          for (final id in [ids[1], ids[3]]) id: await saveInvite(id),
        };
        final before = await units();
        final rows = await prepare(ids);
        expect(await units() - before, 3);
        expect(await invitationCount(), 5);
        for (final id in ids) {
          final code = (await codes(id)).single;
          expect(_link(rows[id]!).path, '/invite/$code');
          if (existing.containsKey(id)) expect(code, existing[id]);
        }
      },
    );

    for (final explicitRequest in [false, true]) {
      test(
        explicitRequest
            ? 'an explicit Request queues its share for the unshared person, so both drafts carry its ID and title'
            : 'without a Request argument the second person’s pending share supplies the ID and title',
        () async {
          final ids = await contacts(2);
          final sharedId = explicitRequest ? ids.first : ids.last;
          final plainId = explicitRequest ? ids.last : ids.first;
          // Both people already have a link: only the pending share differs.
          final plainCode = await saveInvite(plainId);
          const title = 'Plant trees in the park';
          final request = await people.createRequest(owner, title);
          final code = await getIt<PhantomCase>().forwardRequest(
            ownerId: owner,
            phantomId: sharedId,
            beaconId: request,
            note: '',
          );
          final rows = explicitRequest
              ? await prepare(ids, request: request)
              : await prepare(ids);
          final shared = rows[sharedId]!;
          final plain = rows[plainId]!;
          expect(_link(shared).path, '/invite/$code');
          expect(_link(shared).queryParameters['r'], request);
          expect(_text(shared['request_title']), title);
          expect(_link(plain).path, '/invite/$plainCode');
          if (explicitRequest) {
            expect(_link(plain).queryParameters['r'], request);
            expect(_text(plain['request_title']), title);
            final queued = await harness.oauth.query(
              '''
SELECT 1 FROM public.phantom_pending_forward
WHERE sender_id = @owner AND phantom_id = @person
  AND beacon_id = @request AND state = 'pending'
''',
              {'owner': owner, 'person': plainId, 'request': request},
            );
            expect(queued, hasLength(1));
          } else {
            expect(_link(plain).queryParameters, isNot(contains('r')));
            expect(plain['request_title'], isNull);
          }
        },
      );
    }

    test(
      'each draft names the inviter and explains signup without sending anything',
      () async {
        Future<int> outbox() async =>
            (await harness.oauth.query(
                  'SELECT count(*) FROM public.notification_outbox',
                )).single.single!
                as int;

        final ids = await contacts(3);
        final before = await outbox();
        final rows = await prepare(ids);
        expect(await outbox(), before);
        for (final row in rows.values) {
          _link(row);
          expect(_text(row['inviter_name']), _inviter);
          final signup = _text(
            row['what_happens_on_signup'] ?? row['on_signup'] ?? row['signup'],
          );
          expect(
            signup,
            isA<String>().having((s) => s.trim(), 'signup text', isNotEmpty),
          );
        }
      },
    );

    test('a merged person is skipped without blocking the next link', () async {
      final ids = await contacts(2);
      final merged = await getIt<PhantomMergeCase>().merge(
        ownerId: owner,
        phantomId: ids.first,
        userId: await people.createUser('Linked account'),
        origin: PhantomMergeOrigin.manualLink.code,
      );
      expect(merged, isA<PhantomMerged>());
      final rows = await prepare(ids);
      _expectSkipped(rows[ids.first]!, 'merged');
      expect(await codes(ids.first), isEmpty);
      expect(
        _link(rows[ids.last]!).path,
        '/invite/${(await codes(ids.last)).single}',
      );
    });

    test(
      'a joining person keeps only the claimed invite while both neighbours get links',
      () async {
        final ids = await contacts(3);
        final joining = ids[1];
        final code = await saveInvite(joining);
        final account = await people.createUser('Joining account');
        expect(
          await getIt<InvitationCase>().acceptAsExisting(
            code: code,
            userId: account,
          ),
          InviteAcceptance.accepted,
        );
        final queued = await harness.oauth.query(
          '''
SELECT j.state FROM public.invitation i
JOIN public.phantom_merge_job j ON j.invitation_id = i.id
WHERE i.id = @code AND i.invited_id = @account
''',
          {'code': code, 'account': account},
        );
        expect(queued.single.single, 'queued');
        final rows = await prepare(ids);
        _expectSkipped(rows[joining]!, 'joining');
        expect(await codes(joining), [code]);
        for (final id in [ids.first, ids.last]) {
          expect(_link(rows[id]!).path, '/invite/${(await codes(id)).single}');
        }
      },
    );

    test(
      'another owner’s person is not found but owned people still get links',
      () async {
        final ids = await contacts(2);
        final other = await people.createUser('Another owner');
        final foreign = await people.createPhantom(other, 'Private contact');
        final rows = await prepare([ids.first, foreign, ids.last]);
        _expectSkipped(rows[foreign]!, 'not_found');
        expect(await codes(foreign), isEmpty);
        for (final id in ids) {
          expect(_link(rows[id]!).path, '/invite/${(await codes(id)).single}');
        }
      },
    );

    test('51 people are refused before any invitations are created', () async {
      final ids = await contacts(51);
      final before = await invitationCount();
      final response = await call(ids);
      expect(await invitationCount(), before);
      // Schema validation can reject the arguments before tool dispatch.
      // An unknown tool also uses -32602, so prove a valid call succeeds too.
      final envelope = jsonDecode(response.body) as JsonObject;
      if (envelope.containsKey('error')) {
        requireRpcError(response, -32602);
      } else {
        final result = requireResult(response);
        expect(result['isError'], isTrue, reason: response.body);
        expect(result['structuredContent'], containsPair('code', isNotEmpty));
      }
      final valid = await prepare([ids.first], operation: 'one-person');
      _link(valid[ids.first]!);
    });
  });
});
