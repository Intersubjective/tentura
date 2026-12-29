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
import '../../support/post_pending_forward_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import '../requests/mcp_request_draft_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';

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

    // Issues a token for [scopes] and lifts confirmation on its grant. The
    // OAuth fixture otherwise requires confirmation and caps usage at 37.
    Future<void> authorize(List<String> scopes) async {
      token = await people.token(owner, scopes: scopes);
      // The grant behind this exact token, not merely the owner's newest one.
      final active = await harness.oauth.lookupAccess(token);
      expect(active, isNotNull, reason: 'The fixture must issue a live token');
      grant = active!.grant.consent.id;
      final updated = await harness.oauth.query(
        '''
UPDATE public.agent_grant
SET policy = policy || '{"confirm_mode":"none","daily_outward_budget":200}'::jsonb
WHERE id = @grant::uuid RETURNING id::text
''',
        {'grant': grant},
      );
      expect(updated, hasLength(1));
    }

    setUp(() => authorize(['people.write']));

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

    group('Posts pending for saved people', () {
      test(
        'MCP prepares a Request link for a mixed contact and a plain link for a Post-only contact',
        () async {
          final ids = await contacts(2);
          final [mixed, postOnly] = ids;
          const title = 'Plant trees in the park';
          final request = await people.createRequest(owner, title);
          final mixedCode = await getIt<PhantomCase>().forwardRequest(
            ownerId: owner,
            phantomId: mixed,
            beaconId: request,
            note: '',
          );
          final plainCode = await saveInvite(postOnly);
          final post = await seedPendingPost(
            harness.oauth.writer,
            owner: owner,
            phantoms: ids,
          );

          final reply = await call(ids);
          final rows = readBatch(reply, ids);
          final shared = rows[mixed]!;
          final plain = rows[postOnly]!;
          expect(_link(shared).path, '/invite/$mixedCode');
          expect(_link(shared).queryParameters['r'], request);
          expect(shared['request_title'], containsPair('text', title));
          expect(_link(plain).path, '/invite/$plainCode');
          expect(_link(plain).queryParameters, isNot(contains('r')));
          expect(plain, isNot(contains('request_title')));
          expect(
            plain['what_happens_on_signup'],
            'Your saved person is linked to their new Tentura account.',
          );
          expect(
            reply.body,
            isNot(anyOf(contains(post), contains(pendingPostBody))),
          );
        },
      );
    });

    for (final explicitRequest in [false, true]) {
      test(
        explicitRequest
            ? 'an explicit Request queues its share for the unshared person, so both drafts carry its ID and title'
            : 'without a Request argument the second person’s pending share supplies the ID and title',
        () async {
          // Naming a Request queues a share, so it also needs requests.write.
          if (explicitRequest) {
            await authorize(['people.write', 'requests.write']);
          }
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

    group('naming a Request', () {
      Future<int> pending(String person, String request) async =>
          (await harness.oauth.query(
                '''
SELECT count(*) FROM public.phantom_pending_forward
WHERE sender_id = @owner AND phantom_id = @person
  AND beacon_id = @request AND state = 'pending'
''',
                {'owner': owner, 'person': person, 'request': request},
              )).single.single!
              as int;

      Future<int> anyForward(String request) async =>
          (await harness.oauth.query(
                '''
SELECT count(*) FROM public.phantom_pending_forward
WHERE sender_id = @owner AND beacon_id = @request
''',
                {'owner': owner, 'request': request},
              )).single.single!
              as int;

      int performed(http.Response response) {
        final result = requireResult(response);
        expect(result['isError'], isNot(true), reason: response.body);
        final output = result['structuredContent']! as JsonObject;
        return output['performed_count']! as int;
      }

      test(
        'people.write alone cannot share a Request: it is refused for requests.write and queues nothing',
        () async {
          final ids = await contacts(2);
          final request = await people.createRequest(owner, 'Fix the fence');
          final before = await invitationCount();
          final response = await call(ids, request: request);
          requireInsufficientScope(response, 'requests.write');
          expect(await invitationCount(), before);
          expect(await anyForward(request), 0);
        },
      );

      test(
        'people.write alone still prepares plain links when no Request is named',
        () async {
          final ids = await contacts(2);
          final rows = await prepare(ids, operation: 'plain-links');
          for (final id in ids) {
            final link = _link(rows[id]!);
            expect(link.path, '/invite/${(await codes(id)).single}');
            expect(link.queryParameters, isNot(contains('r')));
          }
        },
      );

      group('with requests.write', () {
        late List<String> ids;
        late Map<String, String> existing;
        late String request;

        setUp(() async {
          await authorize(['people.write', 'requests.write']);
          ids = await contacts(2);
          // Both people already have a live link, so only the share is new.
          existing = {for (final id in ids) id: await saveInvite(id)};
          request = await people.createRequest(owner, 'Plant trees');
        });

        group('Posts pending for saved people', () {
          test(
            'MCP refuses an explicit Post without charging or minting a contact invite',
            () async {
              final person = (await contacts(1)).single;
              final writer = harness.oauth.writer;
              final post = await seedPendingPost(
                writer,
                owner: owner,
                phantoms: [person],
              );
              final invites = await invitationCount();
              final forwards = await pendingForwardSnapshot(writer, owner);
              final usage = await units();
              final reply = await call([person], request: post);
              final result = requireResult(reply);
              expect(result['isError'], isTrue, reason: reply.body);
              expect(toolErrorDetails(result)['code'], 'request_unavailable');
              expect(reply.body, isNot(contains(pendingPostBody)));
              expect(await codes(person), isEmpty);
              expect(await invitationCount(), invites);
              expect(await pendingForwardSnapshot(writer, owner), forwards);
              expect(await units(), usage);
            },
          );
        });

        Future<http.Response> shareToBoth(String operation) async {
          final before = await units();
          final response = await call(
            ids,
            operation: operation,
            request: request,
          );
          expect(performed(response), 2, reason: 'two new shares were queued');
          expect(await units() - before, 2);
          for (final id in ids) {
            expect(await pending(id, request), 1);
          }
          return response;
        }

        test(
          'sharing a Request with two people who already have links costs one unit per new share',
          () => shareToBoth('share-both'),
        );

        test(
          'a person who already has the Request pending is not charged again or shared twice',
          () async {
            final shared = ids.first;
            final fresh = ids.last;
            await getIt<PhantomCase>().forwardRequest(
              ownerId: owner,
              phantomId: shared,
              beaconId: request,
              note: '',
            );
            final before = await units();
            final response = await call(
              ids,
              operation: 'share-one',
              request: request,
            );
            expect(performed(response), 1);
            expect(await units() - before, 1);
            expect(await pending(shared, request), 1);
            expect(await pending(fresh, request), 1);
          },
        );

        test(
          'sharing the same Request again in a new operation queues nothing and costs nothing',
          () async {
            await shareToBoth('share-both');
            final before = await units();
            final response = await call(
              ids,
              operation: 'share-again',
              request: request,
            );
            expect(performed(response), 0);
            expect(await units() - before, 0);
            for (final id in ids) {
              expect(await pending(id, request), 1);
            }
          },
        );

        test(
          'replaying the share operation returns the first outcome without charging again',
          () async {
            final first = readBatch(await shareToBoth('share-both'), ids);
            final before = await units();
            final replay = await call(
              ids,
              operation: 'share-both',
              request: request,
            );
            expect(performed(replay), 2);
            final rows = readBatch(replay, ids);
            for (final id in ids) {
              expect(_link(rows[id]!), _link(first[id]!));
            }
            expect(await units() - before, 0);
            for (final id in ids) {
              expect(await pending(id, request), 1);
            }
          },
        );

        test(
          'new Request shares beyond the daily outward budget are refused and nothing is queued',
          () async {
            await harness.oauth.query(
              '''
UPDATE public.agent_grant
SET policy = jsonb_set(policy, '{daily_outward_budget}', '1'::jsonb)
WHERE id = @grant::uuid
''',
              {'grant': grant},
            );
            final before = await units();
            final response = await call(
              ids,
              operation: 'over-budget',
              request: request,
            );
            final result = requireResult(response);
            expect(result['isError'], isTrue, reason: response.body);
            final refusal = toolErrorDetails(result);
            expect(refusal['code'], 'rate_limited', reason: response.body);
            expect(await units() - before, 0);
            expect(await anyForward(request), 0);
            for (final id in ids) {
              expect(await codes(id), [existing[id]]);
            }
          },
        );

        test(
          'naming the owner’s unpublished draft queues no share and costs nothing',
          () async {
            // Saved through tentura_request_draft, as the assistant would.
            final draft = await saveDraft(
              RequestPgFixture(
                ConfirmationPgFixture(harness.oauth),
                (id: grant, token: token),
                owner,
              ),
              'save-draft',
              fullDraft(title: 'Draft plan'),
            );
            final stored = await harness.oauth.query(
              'SELECT user_id, published_at FROM public.beacon WHERE id = @id',
              {'id': draft},
            );
            expect(stored.single.toColumnMap(), {
              'user_id': owner,
              'published_at': null,
            });
            final before = await units();
            final response = await call(
              ids,
              operation: 'share-draft',
              request: draft,
            );
            expect(performed(response), 0);
            final rows = readBatch(response, ids);
            for (final id in ids) {
              expect(_link(rows[id]!).path, '/invite/${existing[id]}');
              expect(_link(rows[id]!).queryParameters, isNot(contains('r')));
            }
            expect(await units() - before, 0);
            expect(await anyForward(draft), 0);
          },
        );
      });
    });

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
        expect(toolErrorDetails(result), containsPair('code', isNotEmpty));
      }
      final valid = await prepare([ids.first], operation: 'one-person');
      _link(valid[ids.first]!);
    });
  });
});
