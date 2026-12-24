@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/domain/use_case/user_block_case.dart';
import 'package:tentura_server/utils/id.dart';

import 'mcp_parity_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const _tool = 'tentura_request_search';

// Persisted beacon.status values (tentura_root BeaconStatus).
const _open = 0;
const _deleted = 2;
const _draft = 3;
const _closed = 6;

Future<void> main() => McpPgFixture.register('request_search', (fixture) {
  group('Request search', () {
    late McpPgFixture harness;
    late PeopleReadPgFixture data;
    late String viewer;
    late String otherAuthor;
    late String stranger;
    late String token;

    setUp(() async {
      harness = fixture();
      data = PeopleReadPgFixture(harness);
      viewer = await data.createUser('Garden volunteer');
      otherAuthor = await data.createUser('Neighbourhood organizer');
      stranger = await data.createUser('Unrelated organizer');
      token = await data.token(viewer);
    });

    Future<http.Response> call(JsonObject args) =>
        callPeopleReadTool(harness, token, _tool, args);

    Future<JsonObject> search(JsonObject args) async =>
        readToolOutput(await call(args));

    Future<List<JsonObject>> items(JsonObject args) async =>
        jsonRows((await search(args))['items']);

    Future<List<Object?>> ids(JsonObject args) async =>
        (await items(args)).map((row) => row['id']).toList();

    // Pages through every result with [limit] per page and returns the ids
    // in the order they were listed.
    Future<List<Object?>> allIds(JsonObject args, {int limit = 1}) async {
      final seen = <Object?>[];
      String? cursor;
      for (var page = 0; page < 20; page++) {
        final output = await search({
          ...args,
          'limit': limit,
          'cursor': ?cursor,
        });
        expect(output.keys, unorderedEquals(['items', 'nextCursor']));
        seen.addAll(jsonRows(output['items']).map((row) => row['id']));
        cursor = output['nextCursor'] as String?;
        if (cursor == null) return seen;
      }
      fail('Search never returned a null nextCursor');
    }

    Future<String> request(
      String author,
      String title, {
      String description = '',
      int status = _open,
      bool published = true,
      String? parent,
    }) async {
      final id = generateId('B');
      await harness.oauth.query(
        '''
INSERT INTO public.beacon (id, user_id, title, description, kind, status,
  is_discoverable, published_at, parent_beacon_id)
VALUES (@id, @author, @title, @description, 0, @status, false,
  CASE WHEN @published THEN now() ELSE NULL END, @parent)
''',
        {
          'parent': parent,
          'id': id,
          'author': author,
          'title': title,
          'description': description,
          'status': status,
          'published': published,
        },
      );
      return id;
    }

    Future<void> admit(String id, {String? member}) => harness.oauth.query(
      '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES (@id, @viewer, @role, @access)
''',
      {
        'id': id,
        'viewer': member ?? viewer,
        'role': BeaconParticipantRoleBits.helper,
        'access': RoomAccessBits.admitted,
      },
    );

    Future<void> forward(String id, {String? sender}) => harness.oauth.query(
      '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES (@id, @sender, @viewer)
''',
      {'id': id, 'sender': sender ?? otherAuthor, 'viewer': viewer},
    );

    // The status name tentura_request_state reports for [id] to the viewer.
    Future<Object?> stateStatus(String id) async => readToolOutput(
      await callPeopleReadTool(harness, token, 'tentura_request_state', {
        'request_id': id,
      }),
    )['status'];

    // tentura_request_get refuses [id] exactly as it refuses a Request that
    // does not exist: the existing not-found/forbidden contract.
    Future<void> expectGetDenied(String id) async {
      Future<http.Response> get(String requestId) => callPeopleReadTool(
        harness,
        token,
        'tentura_request_get',
        {'request_id': requestId},
      );
      final denied = await get(id);
      final missing = await get(const Uuid().v4());
      expect(_unavailable(denied), _unavailable(missing));
    }

    group('discovery', () {
      test('tools/list offers the search with its filters and page', () async {
        final tools = listedMcpTools(await listMcpTools(harness.probe, token));
        final tool = tools.where((entry) => entry['name'] == _tool);
        expect(tool, hasLength(1), reason: 'tools/list must offer $_tool');
        final input = tool.single['inputSchema']! as JsonObject;
        expect(
          (input['properties']! as JsonObject).keys,
          containsAll(['query', 'status', 'relation', 'limit', 'cursor']),
        );
        final output = tool.single['outputSchema']! as JsonObject;
        expect(output['required'], containsAll(['items', 'nextCursor']));
      });

      test(
        'the existing Request reads keep their live names and schemas',
        () async {
          final live = {
            for (final entry in listedMcpTools(
              await listMcpTools(harness.probe, token),
            ))
              entry['name']: entry,
          };
          final frozen =
              (jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
                      as JsonObject)['tools']!
                  as JsonObject;
          for (final name in [
            'tentura_requests_list',
            'tentura_request_get',
            'tentura_request_state',
          ]) {
            expect(live, contains(name), reason: 'tools/list lost $name');
            final snapshot = frozen[name]! as JsonObject;
            expect(
              live[name]!['inputSchema'],
              snapshot['inputSchema'],
              reason: name,
            );
            expect(
              live[name]!['outputSchema'],
              snapshot['outputSchema'],
              reason: name,
            );
          }
          expect(
            ((live['tentura_requests_list']!['inputSchema']!
                        as JsonObject)['properties']!
                    as JsonObject)
                .keys,
            unorderedEquals(['cursor', 'limit']),
          );
          // The list still answers the same page shape after search exists.
          await request(viewer, 'Garden cleanup');
          final page = readToolOutput(
            await callPeopleReadTool(harness, token, 'tentura_requests_list', {
              'limit': 1,
            }),
          );
          expect(page.keys, unorderedEquals(['items', 'nextCursor']));
        },
      );
    });

    group('content', () {
      test('matches title or description, ignoring case', () async {
        final byTitle = await request(viewer, 'Garden cleanup');
        final byDescription = await request(
          viewer,
          'Bike repair',
          description: 'Fix bikes for the community garden helpers',
        );
        await request(
          viewer,
          'Library books',
          description: 'Deliver books to the reading room',
        );

        final rows = await items({'query': 'GARDEN'});

        expect(
          rows.map((row) => row['id']),
          unorderedEquals([byTitle, byDescription]),
        );
        for (final row in rows) {
          expect(row.keys, containsAll(['id', 'title', 'status', 'relation']));
          expect(row['status'], 'open');
          expect(row['relation'], 'author');
        }
        expect(
          rows.firstWhere((row) => row['id'] == byTitle)['title'],
          readText('Garden cleanup', by: 'self'),
        );
      });

      test('folds ё to е like the other searches', () async {
        final tree = await request(viewer, 'Украсить елка во дворе');

        expect(await ids({'query': 'ёлка'}), [tree]);
      });

      test('uses only the first six words of a long query', () async {
        final id = await request(
          viewer,
          'plant fresh trees along river bank',
        );

        expect(
          await ids({
            'query': 'plant fresh trees along river bank tomorrow',
          }),
          [id],
        );
      });
    });

    group('state filter', () {
      test('returns only Requests in the requested status', () async {
        final open = await request(viewer, 'Harvest apples');
        final closed = await request(
          viewer,
          'Harvest pears',
          status: _closed,
        );

        // The filter values are the names tentura_request_state reports.
        final closedName = await stateStatus(closed);
        final openName = await stateStatus(open);
        expect(closedName, BeaconStatus.closed.name);
        expect(openName, BeaconStatus.open.name);

        final closedRows = await items({
          'query': 'harvest',
          'status': closedName,
        });
        expect(closedRows.map((row) => row['id']), [closed]);
        expect(closedRows.single['status'], closedName);
        final openRows = await items({'query': 'harvest', 'status': openName});
        expect(openRows.map((row) => row['id']), [open]);
        expect(openRows.single['status'], openName);
      });
    });

    group('relationship filter', () {
      late String authored;
      late String joined;
      late String forwarded;

      setUp(() async {
        authored = await request(viewer, 'Paint the fence blue');
        joined = await request(otherAuthor, 'Paint the fence white');
        await admit(joined);
        forwarded = await request(otherAuthor, 'Paint the fence green');
        await forward(forwarded);
      });

      for (final (relation, expected) in [
        ('author', () => authored),
        ('helper', () => joined),
        ('forwarded', () => forwarded),
      ]) {
        test('relation $relation returns only that Request', () async {
          final rows = await items({'query': 'fence', 'relation': relation});

          expect(rows.map((row) => row['id']), [expected()]);
          expect(rows.single['relation'], relation);
        });
      }

      test('without a relation each Request comes back once', () async {
        final rows = await items({'query': 'fence'});

        expect(
          rows.map((row) => row['id']),
          unorderedEquals([authored, joined, forwarded]),
        );
        expect(
          {for (final row in rows) row['id']: row['relation']},
          {authored: 'author', joined: 'helper', forwarded: 'forwarded'},
        );
      });
    });

    group('own drafts', () {
      test('my draft is found as author with draft status; another user’s '
          'same-title draft never is', () async {
        const title = 'Organize the toy swap';
        final mine = await request(
          viewer,
          title,
          status: _draft,
          published: false,
        );
        final theirs = await request(
          otherAuthor,
          title,
          status: _draft,
          published: false,
        );
        // Even an edge to me must not surface someone else's unpublished draft.
        await forward(theirs);

        final rows = await items({'query': 'toy swap'});
        expect(rows.map((row) => row['id']), [mine]);
        expect(rows.single['relation'], 'author');
        expect(rows.single['status'], 'draft');
        // tentura_request_state refuses drafts, so tie the name to the
        // BeaconStatus enum whose names it reports for every other status.
        expect(rows.single['status'], BeaconStatus.draft.name);

        for (final filters in <JsonObject>[
          {'status': 'draft'},
          {'relation': 'author'},
          {'relation': 'helper'},
          {'relation': 'forwarded'},
          {'status': 'draft', 'relation': 'forwarded'},
          {'status': 'open'},
        ]) {
          expect(
            await ids({'query': 'toy swap', ...filters}),
            isNot(contains(theirs)),
            reason: '$filters',
          );
        }
      });
    });

    group('hidden hits', () {
      test('a Request I still relate to is absent once the content policy '
          'denies it', () async {
        // A third person forwarded it to me; the author then blocks me. The
        // forward edge from the third person stays, but beacon_can_read_content
        // denies the read (block_hides), so search must not surface it.
        final visible = await request(viewer, 'Repaint the playground');
        final blockedOut = await request(
          otherAuthor,
          'Repaint the playground fence',
        );
        await forward(blockedOut, sender: stranger);
        expect(await ids({'query': 'playground'}), contains(blockedOut));

        await getIt<UserBlockCase>().block(
          blockerId: otherAuthor,
          blockedId: viewer,
          cascadeMode: 0,
        );
        final edges = await harness.oauth.query(
          'SELECT 1 FROM public.beacon_forward_edge '
          'WHERE beacon_id = @id AND recipient_id = @viewer '
          'AND cancelled_at IS NULL',
          {'id': blockedOut, 'viewer': viewer},
        );
        expect(edges, isNotEmpty, reason: 'The third-party edge must remain');

        expect(await ids({'query': 'playground'}), [visible]);
        expect(
          await ids({'query': 'playground', 'relation': 'forwarded'}),
          isEmpty,
        );
        await expectGetDenied(blockedOut);
      });

      // A Request has no merged state: beacon.status (tentura_root
      // BeaconStatus) has no merge value and the beacon row has no merge
      // column. beacon_can_read_content hides deleted Requests (status 2) and
      // other users' drafts (status 3), so those are the hidden states pinned
      // here. "Merged" exists only for phantom people (phantom.merged_at).
      test('unshared and deleted matches are absent', () async {
        final visible = await request(viewer, 'Sew market bags');
        await request(stranger, 'Sew market bags for the fair');
        await request(viewer, 'Sew market aprons', status: _deleted);

        expect(await ids({'query': 'market'}), [visible]);
      });

      test(
        'a query matching only hidden Requests looks like no match',
        () async {
          await request(stranger, 'Secret quilting circle');
          final deleted = await request(
            otherAuthor,
            'Quilting circle archive',
            status: _deleted,
          );
          await forward(deleted);

          final hiddenOnly = await call({'query': 'quilting'});
          final nothing = await call({'query': 'zeppelin'});

          expect(readToolOutput(hiddenOnly), {
            'items': <Object?>[],
            'nextCursor': null,
          });
          expect(readToolOutput(nothing), readToolOutput(hiddenOnly));
          // The parsed result, including its text content and any error or
          // message fields, must not tell them apart.
          expect(_resultOf(hiddenOnly), _resultOf(nothing));
          expect(hiddenOnly.statusCode, nothing.statusCode);
          expect(hiddenOnly.body.toLowerCase(), isNot(contains('quilting')));
        },
      );
    });

    group('counts', () {
      test('paging yields only the visible matches and no totals', () async {
        final visible = [
          await request(viewer, 'Compost workshop one'),
          await request(viewer, 'Compost workshop two'),
          await request(otherAuthor, 'Compost workshop three'),
        ];
        await forward(visible.last);
        await request(stranger, 'Compost workshop four');
        await request(stranger, 'Compost workshop five');

        final seen = await allIds({'query': 'compost'});

        expect(seen, unorderedEquals(visible));
        expect(seen.toSet(), hasLength(3));

        // A rejected page over the same matches says nothing about them: its
        // error equals the one for a query that matches nothing.
        final withHidden = await call({'query': 'compost', 'limit': 101});
        final noMatch = await call({'query': 'zeppeli', 'limit': 101});
        _expectInvalidParams(withHidden);
        expect(_errorOf(withHidden), _errorOf(noMatch));
        expect(withHidden.body.toLowerCase(), isNot(contains('compost')));
      });
    });

    group('same titles', () {
      test('identical titles stay distinct and attributed', () async {
        const title = 'Weekly meetup';
        final mine = await request(viewer, title);
        final sent = await request(otherAuthor, title);
        await forward(sent);
        await request(stranger, title);

        final rows = await items({'query': title});

        expect(rows.map((row) => row['id']), unorderedEquals([mine, sent]));
        final byId = {for (final row in rows) row['id']: row};
        expect(
          byId[mine]!['title'],
          readText(title, by: 'self', author: 'Garden volunteer'),
        );
        expect(
          byId[sent]!['title'],
          readText(title, by: 'other', author: 'Neighbourhood organizer'),
        );
      });
    });

    group('pagination', () {
      test('a cursor continues without repeating items', () async {
        final all = [
          await request(viewer, 'Repair bench north'),
          await request(viewer, 'Repair bench south'),
          await request(viewer, 'Repair bench east'),
        ];

        final first = await search({'query': 'bench', 'limit': 2});
        final firstIds = jsonRows(first['items']).map((row) => row['id']);
        expect(firstIds, hasLength(2));
        expect(first['nextCursor'], allOf(isA<String>(), isNotEmpty));

        final last = await search({
          'query': 'bench',
          'limit': 2,
          'cursor': first['nextCursor'],
        });
        final lastIds = jsonRows(last['items']).map((row) => row['id']);
        expect(lastIds, hasLength(1));
        expect(last['nextCursor'], isNull);
        expect([...firstIds, ...lastIds], unorderedEquals(all));
      });

      for (final (label, args) in <(String, JsonObject)>[
        ('a page limit of 101', {'query': 'bench', 'limit': 101}),
        ('a malformed cursor', {'query': 'bench', 'cursor': 'not-a-cursor'}),
      ]) {
        test('rejects $label like the Request list does', () async {
          await request(viewer, 'Repair bench north');
          final response = await call(args);

          _expectInvalidParams(response);
          final listed = await callPeopleReadTool(
            harness,
            token,
            'tentura_requests_list',
            {...args}..remove('query'),
          );
          expect(
            (jsonDecode(response.body) as JsonObject)['error'],
            (jsonDecode(listed.body) as JsonObject)['error'],
          );
        });
      }
    });

    group('late access loss', () {
      test('a cancelled share drops the Request from the next page and from '
          'fresh searches', () async {
        final shared = [
          await request(otherAuthor, 'Choir rehearsal alto'),
          await request(otherAuthor, 'Choir rehearsal tenor'),
        ];
        for (final id in shared) {
          await forward(id);
        }
        expect(await ids({'query': 'choir'}), unorderedEquals(shared));

        final first = await search({'query': 'choir', 'limit': 1});
        final listed = jsonRows(first['items']).single['id'];
        final unlisted = shared.firstWhere((id) => id != listed);
        expect(
          await getIt<ForwardCase>().cancelRequestShare(
            beaconId: unlisted,
            senderId: otherAuthor,
            recipientId: viewer,
          ),
          isTrue,
        );

        final second = await search({
          'query': 'choir',
          'limit': 1,
          'cursor': first['nextCursor'],
        });
        expect(
          jsonRows(second['items']).map((row) => row['id']),
          isNot(contains(unlisted)),
        );
        expect(await ids({'query': 'choir'}), [listed]);
        await expectGetDenied(unlisted);
      });

      test('a removed helper no longer finds the Request', () async {
        final joined = [
          await request(otherAuthor, 'Orchard pruning east'),
          await request(otherAuthor, 'Orchard pruning west'),
        ];
        // Admission through the app path: the author shares it, I offer
        // help, the author accepts, and the share is withdrawn so admission
        // is my only relation to the Request.
        for (final id in joined) {
          await forward(id);
          await getIt<HelpOfferCase>().offerHelp(
            beaconId: id,
            userId: viewer,
            message: 'I can bring ladders.',
          );
          await getIt<CoordinationCase>().acceptHelpOffer(
            beaconId: id,
            offerUserId: viewer,
            actorUserId: otherAuthor,
          );
          // Setup only, not the loss under test: ForwardCase._cancelForward
          // refuses to cancel a share once its recipient has an active help
          // offer (hasActiveHelpOffer), so no domain path can retire this
          // edge after admission. The edge is retired directly so admission
          // is my only relation; the late loss below goes through the domain
          // path CoordinationCase.removeFromRoom.
          await harness.oauth.query(
            'UPDATE public.beacon_forward_edge SET cancelled_at = now() '
            'WHERE beacon_id = @id AND recipient_id = @viewer',
            {'id': id, 'viewer': viewer},
          );
        }
        expect(
          await ids({'query': 'orchard', 'relation': 'helper'}),
          unorderedEquals(joined),
        );

        final first = await search({'query': 'orchard', 'limit': 1});
        final listed = jsonRows(first['items']).single['id'];
        final unlisted = joined.firstWhere((id) => id != listed);
        await getIt<CoordinationCase>().removeFromRoom(
          beaconId: unlisted,
          offerUserId: viewer,
          actorUserId: otherAuthor,
          reason: 'The pruning crew is full.',
        );

        final second = await search({
          'query': 'orchard',
          'limit': 1,
          'cursor': first['nextCursor'],
        });
        expect(
          jsonRows(second['items']).map((row) => row['id']),
          isNot(contains(unlisted)),
        );
        expect(await ids({'query': 'orchard'}), [listed]);
        await expectGetDenied(unlisted);
      });
    });

    group('bounded query', () {
      test('rejects a query longer than 100 characters', () async {
        await request(viewer, 'Garden cleanup');

        _expectInvalidParams(await call({'query': 'g' * 101}));
      });

      test('a blank query with a status filter lists that status', () async {
        final open = await request(viewer, 'Garden cleanup');
        await request(viewer, 'Bike repair', status: _closed);
        await request(stranger, 'Unshared open errand');
        final openName = await stateStatus(open);

        final rows = await items({'query': '   ', 'status': openName});
        expect(rows.map((row) => row['id']), [open]);
        expect(rows.single['status'], openName);
      });

      test(
        'a blank query with a relation filter lists that relation',
        () async {
          await request(viewer, 'Garden cleanup');
          final forwarded = await request(otherAuthor, 'Bike repair');
          await forward(forwarded);
          await request(stranger, 'Unshared open errand');

          final rows = await items({'query': '   ', 'relation': 'forwarded'});
          expect(rows.map((row) => row['id']), [forwarded]);
          expect(rows.single['relation'], 'forwarded');
        },
      );

      for (final (label, args) in <(String, JsonObject)>[
        ('a blank query without filters', {'query': '   '}),
        ('no query and no filters', <String, Object?>{}),
      ]) {
        test('rejects $label', () async {
          await request(viewer, 'Garden cleanup');

          _expectInvalidParams(await call(args));
        });
      }
    });

    // Every Request the viewer can open by ID must also be findable by its
    // title, whatever grants the read access (m0319 beacon_can_read_content).
    group('every readable Request is findable', () {
      // The viewer opens [id] with tentura_request_get, as a precondition:
      // search must not be stricter than reading by ID.
      Future<void> expectReadableById(String id) async {
        final response = await callPeopleReadTool(
          harness,
          token,
          'tentura_request_get',
          {'request_id': id},
        );
        expect(_errorOf(response), isNull, reason: response.body);
        expect(_resultOf(response), isNotNull, reason: response.body);
      }

      Future<void> expectFound(String id, String query) async {
        await expectReadableById(id);
        expect(await ids({'query': query}), [id]);
        expect(await allIds({'query': query}), [id]);
      }

      test('a steward finds the Request they steward by title', () async {
        final stewarded = await request(otherAuthor, 'Mend the orchard gate');
        await request(stranger, 'Mend the orchard wall');
        await harness.oauth.query(
          'INSERT INTO public.beacon_steward (beacon_id, user_id) '
          'VALUES (@id, @viewer)',
          {'id': stewarded, 'viewer': viewer},
        );

        await expectFound(stewarded, 'orchard');
      });

      test(
        'a pending helper offer makes the Request findable by title',
        () async {
          final offered = await request(otherAuthor, 'Sort the seed library');
          await request(stranger, 'Sort the seed bank');
          // The offer goes through the app path; the share that let the
          // viewer see the Request is then retired directly (no domain path
          // cancels a share once its recipient has an active offer), so the
          // pending offer is the viewer's only relation.
          await forward(offered);
          await getIt<HelpOfferCase>().offerHelp(
            beaconId: offered,
            userId: viewer,
            message: 'I can label packets.',
          );
          await harness.oauth.query(
            'UPDATE public.beacon_forward_edge SET cancelled_at = now() '
            'WHERE beacon_id = @id AND recipient_id = @viewer',
            {'id': offered, 'viewer': viewer},
          );

          await expectFound(offered, 'seed');
        },
      );

      test(
        'a child Request readable through its parent is findable by title',
        () async {
          final parent = await request(otherAuthor, 'Community allotment');
          await admit(parent);
          final child = await request(
            otherAuthor,
            'Water the pumpkin beds',
            parent: parent,
          );
          await request(stranger, 'Water the pumpkin patch');

          await expectFound(child, 'pumpkin');
        },
      );
    });
  });
});

void _expectInvalidParams(http.Response response) {
  expectMcpError(response, -32602);
  expect(
    (jsonDecode(response.body) as JsonObject)['error'],
    containsPair('message', 'Invalid params'),
  );
}

/// The not-found/forbidden refusal tentura_request_get gives a Request the
/// caller cannot read: JSON-RPC -32602 "Invalid params", never a result.
Object? _unavailable(http.Response response) {
  expectMcpError(response, -32602);
  final error = (jsonDecode(response.body) as JsonObject)['error'];
  expect(error, containsPair('message', 'Invalid params'));
  return error;
}

Object? _errorOf(http.Response response) =>
    (jsonDecode(response.body) as JsonObject)['error'];

Object? _resultOf(http.Response response) =>
    (jsonDecode(response.body) as JsonObject)['result'];
