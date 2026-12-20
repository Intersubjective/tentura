@Tags(['pg'])
library;

// B09 (organize the Field after inviting) regression entrypoint: overlapping
// tags and private notes for selected people, arrangement that keeps pins and
// later app edits, stale previews, the invitee's account taking over the
// phantom's organization, a restore that keeps later edits, and refusals.
// Every write goes through HTTP MCP; the app's GraphQL reads and mutations
// are the independent path.

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/people_tag_consts.dart';
import 'package:tentura_server/domain/entity/invite_acceptance.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../people/mcp_field_arrange_pg_test.dart' as field_arrange;
import '../people/mcp_field_pin_pg_test.dart' as field_pin;
import '../people/mcp_tags_apply_pg_test.dart' as tags_apply;

const _tagsApply = 'tentura_tags_apply';
const _personUpdate = 'tentura_person_update';
const _arrange = 'tentura_field_arrange';
const _restore = 'tentura_field_restore';
const _phantomNote = 'Carries the folding tables to every market day';
const _accountNote = 'Runs the market rota with me since spring';
// The evidence the assistant records for an account's membership: not the
// manual default, so a write path that drops it is visible. Phantoms take
// only manual memberships (PeopleTagsRepositoryPort.applyMembers).
const _source = kPersonTagSourceFromAutoTag;

// Phantom (not-yet-on-Tentura) person IDs carry the `PH` prefix the server
// mints in PhantomCase; the app's GraphQL arguments and tag stores split on it.
bool _isPhantom(String id) => id.startsWith('PH');

// The membership source the stored row must carry for [id]: the assistant's
// evidence for an account, the manual default for a phantom.
int _sourceFor(String id) => _isPhantom(id) ? kPersonTagSourceManual : _source;

typedef _Point = ({double x, double y});

Future<void> main() async {
  await tags_apply.main();
  await field_arrange.main();
  await field_pin.main();
  await registerGrantTests('organize_invited', (fixture) {
    group('Organizing invited people on the Field', () {
      late McpPgFixture api;
      late PeopleReadPgFixture people;
      late String jwt;
      late String token;
      late String grant;
      late String account;
      late String phantom;
      var ops = 0;
      // The suite database keeps the grant owner's rows between tests, so
      // each test names its own circles.
      var run = 0;

      // The stranger's people_context reads MeritRank scores, which the
      // disposable database only has as the shared fixture's stubs.
      setUpAll(() => PeopleReadPgFixture(fixture()).installForwardGraph());

      setUp(() async {
        api = fixture();
        run++;
        people = PeopleReadPgFixture(api);
        jwt = await api.humanJwt();
        final tokens = await api.issueGrant(
          scopes: [readScope, 'people.write', 'field.write'],
        );
        token = tokens.access;
        grant = await api.grantId(tokens);
        account = await api.createUser();
        await api.oauth.query(
          '''
INSERT INTO public.vote_user (subject, object, amount)
VALUES (@owner, @user, 1), (@user, @owner, 1)
''',
          {'owner': grantOwner, 'user': account},
        );
        // Added the way the app adds a person who is not on Tentura yet.
        phantom =
            (await api.graphqlSuccess(
                  jwt,
                  'mutation { phantomCreate(name: "Market helper") }',
                  'phantomCreate',
                ))!
                as String;
      });

      // MCP transport -------------------------------------------------------

      Future<http.Response> mcp(
        String tool,
        JsonObject arguments, {
        String? bearer,
      }) => api.probe.post(
        'tools/call',
        token: bearer ?? token,
        revision: '2025-11-25',
        params: {'name': tool, 'arguments': arguments},
      );

      Future<JsonObject> ok(
        String tool,
        JsonObject arguments, {
        String? bearer,
      }) async {
        final response = await mcp(tool, arguments, bearer: bearer);
        final result = requireResult(response);
        expect(result['isError'], isNot(true), reason: response.body);
        expect(
          result['structuredContent'],
          isA<JsonObject>(),
          reason: response.body,
        );
        return result['structuredContent']! as JsonObject;
      }

      Future<JsonObject> refused(
        String tool,
        JsonObject arguments, {
        Object? code,
      }) async {
        final response = await mcp(tool, arguments);
        final result = requireResult(response);
        expect(result['isError'], isTrue, reason: response.body);
        expect(
          result['structuredContent'],
          containsPair('code', code ?? isA<String>()),
          reason: response.body,
        );
        return result['structuredContent']! as JsonObject;
      }

      JsonObject member(String id, {String op = 'add'}) => {
        'personId': id,
        'op': op,
        'source': _sourceFor(id),
      };

      // Two overlapping circles: both selected people belong to both.
      Future<List<String>> organize({String operation = 'organize'}) async {
        final result = await ok(_tagsApply, {
          'operation_id': operation,
          'tags': [
            {
              'name': 'Market crew $run',
              'ops': [member(account), member(phantom)],
            },
            {
              'name': 'Neighbours $run',
              'ops': [member(account), member(phantom)],
            },
          ],
        });
        final ids = (result['tag_ids']! as List<Object?>).cast<String>();
        expect(ids, hasLength(2));
        return ids;
      }

      Future<JsonObject> note(
        String person,
        String text, {
        String? operation,
      }) => ok(_personUpdate, {
        'operation_id': operation ?? 'note-$person',
        'person_id': person,
        'note': text,
      });

      Future<Map<String, List<String>>> mcpTags() async => {
        for (final tag in jsonRows((await ok('tentura_tags_list', {}))['tags']))
          tag['id']! as String: (tag['memberIds']! as List<Object?>)
              .cast<String>(),
      };

      Future<List<JsonObject>> fieldNodes() async =>
          jsonRows((await ok('tentura_field_get', {'limit': 100}))['nodes']);

      Future<JsonObject> preview(
        List<String> tags, {
        String? scope,
      }) => ok(_arrange, {
        'groups': [
          for (final id in tags) {'tagId': id},
        ],
        'scope': ?scope,
      });

      Future<JsonObject> apply(JsonObject plan, String operation) =>
          ok(_arrange, {
            'operation_id': operation,
            'preview_token': plan['preview_token'],
          });

      // The app's GraphQL path ----------------------------------------------

      Future<Object?> gql(String document, String field) =>
          api.graphqlSuccess(jwt, document, field);

      Future<String> createPhantom(String name) async =>
          (await gql(
                'mutation { phantomCreate(name: ${jsonEncode(name)}) }',
                'phantomCreate',
              ))!
              as String;

      Future<Map<String, List<String>>> appMemberships() async => {
        for (final row in jsonRows(
          await gql(
            '{ personTagMemberships { tagId personIds } }',
            'personTagMemberships',
          ),
        ))
          row['tagId']! as String: (row['personIds']! as List<Object?>)
              .cast<String>(),
      };

      String subject(String id) =>
          _isPhantom(id) ? 'subjectPhantomId' : 'subjectUserId';

      Future<String?> appNote(String id) async {
        // The app reads the owner's note as sections, as the MCP read joins.
        final sections = jsonRows(
          await gql(
                '{ personNote(${subject(id)}: ${jsonEncode(id)}) { body } }',
                'personNote',
              ) ??
              const <Object?>[],
        );
        if (sections.isEmpty) return null;
        return sections.map((s) => s['body']! as String).join('\n\n');
      }

      Future<void> appEditNote(String id, String body) => gql(
        'mutation { personNoteUpsert(${subject(id)}: ${jsonEncode(id)}, '
            'body: ${jsonEncode(body)}) }',
        'personNoteUpsert',
      );

      Future<void> appTagOp(String tag, String id, String op) => gql(
        'mutation { personTagMembersApply(ops: [{tagId: ${jsonEncode(tag)}, '
            'personId: ${jsonEncode(id)}, op: "$op", source: 0}], '
            'clientOpId: "app-${ops++}") }',
        'personTagMembersApply',
      );

      Future<void> appPin(String id, _Point at) async {
        final kind = _isPhantom(id) ? 'PHANTOM' : 'PERSON';
        final result =
            (await gql(
                  '''
mutation {
  constellationAnchorsApply(ops: [{
    clientOpId: "app-pin-${ops++}", kind: UPSERT, targetKind: $kind,
    targetId: ${jsonEncode(id)},
    position: {xUnits: ${at.x}, yUnits: ${at.y}, coordinateSpaceVersion: 1}
  }]) { results { status reason } }
}
''',
                  'constellationAnchorsApply',
                ))!
                as JsonObject;
        expect(
          jsonRows(result['results']).single['status'],
          'OK',
          reason: '$result',
        );
      }

      // Stored state ----------------------------------------------------------

      Future<List<String>> rows(String sql, [JsonObject? parameters]) async => [
        for (final row in await api.oauth.query(sql, {
          // Bind only the names the statement uses.
          for (final MapEntry(:key, :value) in {
            'owner': grantOwner,
            'grant': grant,
            ...?parameters,
          }.entries)
            if (sql.contains('@$key')) key: value,
        }))
          row.single! as String,
      ];

      Future<Map<String, _Point>> anchors() async => {
        for (final row in await api.oauth.query(
          'SELECT target_id, x_units, y_units FROM public.constellation_anchor '
          'WHERE viewer_id = @owner AND tombstone_at IS NULL',
          {'owner': grantOwner},
        ))
          row[0]! as String: (x: row[1]! as double, y: row[2]! as double),
      };

      Future<List<String>> snapshots() => rows(
        'SELECT id FROM public.constellation_layout_snapshot '
        'WHERE viewer_id = @owner ORDER BY id',
      );

      Future<List<String>> memberRows() => rows('''
SELECT jsonb_build_array(tag_id, person_id, source)::text
FROM public.person_tag_member WHERE owner_id = @owner
UNION ALL
SELECT jsonb_build_array(tag_id, phantom_id, source)::text
FROM public.phantom_tag_member WHERE owner_id = @owner
ORDER BY 1
''');

      // Everything a refused or replayed call must leave alone, including the
      // operation log and the outward budget.
      Future<JsonObject> organization() async => {
        'tags': await rows(
          'SELECT to_jsonb(t)::text FROM public.person_tag t '
          'WHERE owner_id = @owner ORDER BY 1',
        ),
        'members': await memberRows(),
        'notes': await rows(
          'SELECT to_jsonb(n)::text FROM public.person_note n '
          'WHERE owner_id = @owner ORDER BY 1',
        ),
        'phantoms': await rows(
          'SELECT to_jsonb(p)::text FROM public.phantom p ORDER BY 1',
        ),
        'anchors': await rows(
          'SELECT to_jsonb(a)::text FROM public.constellation_anchor a '
          'WHERE viewer_id = @owner ORDER BY 1',
        ),
        'snapshots': await snapshots(),
        'operations': await rows(
          'SELECT to_jsonb(o)::text FROM public.agent_operation o '
          'WHERE grant_id = @grant::uuid ORDER BY 1',
        ),
        'budget': await rows(
          'SELECT to_jsonb(b)::text FROM public.agent_budget_usage b ORDER BY 1',
        ),
      };

      // The positions snapshot [id] recorded, as the restore reads them.
      Future<Map<String, _Point>> snapshotPositions(String id) async {
        final stored = await rows(
          'SELECT anchors::text FROM public.constellation_layout_snapshot '
          'WHERE viewer_id = @owner AND id = @id',
          {'id': id},
        );
        expect(stored, hasLength(1), reason: 'snapshot $id is stored');
        return {
          for (final anchor in jsonRows(jsonDecode(stored.single)))
            anchor['targetId']! as String: (
              x: (anchor['x']! as num).toDouble(),
              y: (anchor['y']! as num).toDouble(),
            ),
        };
      }

      String authoredText(Object? value) =>
          (value! as JsonObject)['text']! as String;

      test(
        'one call puts both selected people in two overlapping tags, read back alike by MCP and the app',
        () async {
          final tags = await organize();
          final expected = {
            for (final id in tags) id: unorderedEquals([account, phantom]),
          };
          final listed = await mcpTags();
          final app = await appMemberships();
          for (final id in tags) {
            expect(listed[id], expected[id], reason: 'MCP tag $id');
            expect(app[id], expected[id], reason: 'app tag $id');
          }
          expect(
            (await memberRows())
                .where((row) => tags.any(row.contains))
                .map(jsonDecode),
            unorderedEquals([
              for (final tag in tags)
                for (final person in [account, phantom])
                  [tag, person, _sourceFor(person)],
            ]),
          );
          // The supplied source is each membership's evidence, read back
          // with the members by MCP and by the app.
          final expectedMembers = unorderedEquals([
            for (final person in [account, phantom])
              {'personId': person, 'source': _sourceFor(person)},
          ]);
          final mcpMembers = {
            for (final tag in jsonRows(
              (await ok('tentura_tags_list', {}))['tags'],
            ))
              tag['id']: tag['members'],
          };
          final appMembers = {
            for (final row in jsonRows(
              await gql(
                '{ personTagMemberships { tagId members { personId source } } }',
                'personTagMemberships',
              ),
            ))
              row['tagId']: row['members'],
          };
          for (final id in tags) {
            expect(mcpMembers[id], expectedMembers, reason: 'MCP tag $id');
            expect(appMembers[id], expectedMembers, reason: 'app tag $id');
          }
          for (final person in [account, phantom]) {
            final read = await ok('tentura_person_get', {'person_id': person});
            expect(read['tagIds'], unorderedEquals(tags), reason: person);
          }
        },
      );

      test(
        'private notes on an invited phantom and an account reach only their owner',
        () async {
          final other = await api.createUser();
          await people.voteFor(other, account);
          await people.voteFor(account, other);
          final stranger = await people.token(other);
          // Everything a second principal can ask about the same people.
          Future<List<Object?>> strangerView() async => [
            for (final (tool, arguments) in [
              ('tentura_person_get', {'person_id': account}),
              ('tentura_person_get', {'person_id': phantom}),
              (
                'tentura_people_context',
                {
                  'person_ids': [account, phantom],
                },
              ),
            ])
              requireResult(await mcp(tool, arguments, bearer: stranger)),
          ];
          final unnoted = await strangerView();

          await note(phantom, _phantomNote);
          await note(account, _accountNote);
          for (final MapEntry(key: id, value: text) in {
            phantom: _phantomNote,
            account: _accountNote,
          }.entries) {
            final read = await ok('tentura_person_get', {'person_id': id});
            expect(authoredText(read['note']), text, reason: id);
            expect(await appNote(id), text, reason: id);
          }

          final noted = await strangerView();
          final body = jsonEncode(noted);
          expect(body, isNot(contains(_phantomNote)));
          expect(body, isNot(contains(_accountNote)));
          // No field, count or flag tells the stranger that notes now exist.
          expect(noted, unnoted);
        },
      );

      test(
        'replaying tags and notes by operation ID repeats the first result and keeps later app edits',
        () async {
          final tagsCall = {
            'operation_id': 'organize',
            'tags': [
              {
                'name': 'Market crew $run',
                'ops': [member(account), member(phantom)],
              },
              {
                'name': 'Neighbours $run',
                'ops': [member(account), member(phantom)],
              },
            ],
          };
          final first = await ok(_tagsApply, tagsCall);
          final tags = (first['tag_ids']! as List<Object?>).cast<String>();
          final noted = await note(
            phantom,
            _phantomNote,
            operation: 'note-once',
          );

          await appTagOp(tags.first, phantom, 'remove');
          await appEditNote(phantom, 'Edited in the app');
          final edited = await organization();

          expect(await ok(_tagsApply, tagsCall), first);
          expect(
            await note(phantom, _phantomNote, operation: 'note-once'),
            noted,
          );
          expect(await organization(), edited);
          expect((await appMemberships())[tags.first], [account]);
          expect(await appNote(phantom), 'Edited in the app');
          expect((await mcpTags())[tags.first], [account]);
        },
      );

      test(
        'arranging by tags with the default scope leaves a person pinned in the app exactly in place',
        () async {
          final tags = await organize();
          const pinned = (x: 7.5, y: -3.25);
          await appPin(account, pinned);
          final plan = await preview(tags);
          final summary = plan['summary']! as JsonObject;
          expect(summary['pinIdsThatWouldMove'], isNot(contains(account)));
          final planned = plan['positions']! as JsonObject;
          expect(
            planned[account],
            {'xUnits': pinned.x, 'yUnits': pinned.y},
            reason: 'The plan keeps the pinned person where the user put them',
          );
          final applied = await apply(plan, 'arrange');
          expect(applied['snapshot_id'], isA<String>());
          expect((await anchors())[account], pinned);
          expect((await anchors())[phantom], isNotNull);
          final node = (await fieldNodes()).singleWhere(
            (n) => n['id'] == account,
          );
          expect(node['xUnits'], pinned.x);
          expect(node['yUnits'], pinned.y);
          expect(node['pinned'], isTrue);
        },
      );

      test(
        'replaying an applied arrangement returns its snapshot without a second one and keeps later app moves',
        () async {
          final tags = await organize();
          final plan = await preview(tags);
          final first = await apply(plan, 'arrange');
          final saved = await snapshots();
          expect(saved, contains(first['snapshot_id']));
          const moved = (x: -12.0, y: 9.0);
          await appPin(phantom, moved);

          final replay = await apply(plan, 'arrange');
          expect(replay['snapshot_id'], first['snapshot_id']);
          expect(await snapshots(), saved);
          expect((await anchors())[phantom], moved);
        },
      );

      test(
        'a preview taken before an app move is refused as a conflict naming that node, then a fresh preview applies',
        () async {
          final tags = await organize();
          await appPin(account, (x: 3.0, y: 4.0));
          final stale = await preview(tags);
          const moved = (x: -6.0, y: 11.0);
          await appPin(account, moved);
          final before = await organization();

          final conflict = await refused(_arrange, {
            'operation_id': 'stale-arrange',
            'preview_token': stale['preview_token'],
          });
          expect(conflict['code'], 'conflict');
          expect(conflict['changedNodes'], contains(account));
          final after = await organization();
          expect(after['anchors'], before['anchors']);
          expect(after['snapshots'], before['snapshots']);

          final fresh = await apply(await preview(tags), 'fresh-arrange');
          expect(fresh['snapshot_id'], isA<String>());
          expect((await anchors())[account], moved);
          expect((await anchors())[phantom], isNotNull);
        },
      );

      test(
        'an invitee who accepts keeps the phantom’s tags, note and Field position under their account',
        () async {
          final tags = await organize();
          await note(phantom, _phantomNote);
          await apply(await preview(tags), 'arrange');
          final placed = (await anchors())[phantom];
          expect(placed, isNotNull);

          final code = await getIt<PhantomCase>().saveInvite(
            ownerId: grantOwner,
            id: phantom,
            rotate: false,
          );
          final joiner = await people.createUser('Invited market helper');
          expect(
            await getIt<InvitationCase>().accept(
              invitationId: code,
              userId: joiner,
            ),
            InviteAcceptance.accepted,
          );
          await getIt<PhantomMergeCase>().runDue(
            leaseOwner: 'invite-acceptance',
            clock: DateTime.timestamp,
          );

          final listed = await mcpTags();
          for (final id in tags) {
            expect(listed[id], unorderedEquals([account, joiner]), reason: id);
            expect(
              (await appMemberships())[id],
              unorderedEquals([account, joiner]),
            );
          }
          final read = await ok('tentura_person_get', {'person_id': joiner});
          expect(authoredText(read['note']), _phantomNote);
          expect(await appNote(joiner), _phantomNote);
          final nodes = await fieldNodes();
          expect(nodes.map((n) => n['id']), isNot(contains(phantom)));
          final node = nodes.singleWhere((n) => n['id'] == joiner);
          expect((x: node['xUnits'], y: node['yUnits']), placed);
          expect((await anchors())[joiner], placed);

          final organized = await memberRows();
          // The merged phantom is gone for its owner: naming it again is
          // refused the way any unavailable person is, and writes no row.
          await refused(_tagsApply, {
            'operation_id': 'retarget-old-phantom',
            'tags': [
              {
                'id': tags.first,
                'ops': [member(phantom)],
              },
            ],
          }, code: 'person_unavailable');
          expect(await memberRows(), organized);
          expect(
            (await mcpTags()).values.expand((ids) => ids),
            isNot(contains(phantom)),
          );
        },
      );

      test(
        'restoring the arrangement snapshot moves arranged people back and keeps later tags, notes and people',
        () async {
          final tags = await organize();
          await note(phantom, _phantomNote);
          const before = (x: -4.0, y: 6.0);
          await appPin(phantom, before);
          final applied = await apply(
            await preview(tags, scope: 'all'),
            'arrange',
          );
          final snapshot = applied['snapshot_id']! as String;
          final saved = await snapshotPositions(snapshot);
          expect(saved, contains(phantom), reason: 'S holds the arranged node');

          final later = await createPhantom('Joined the crew later');
          await appTagOp(tags.last, later, 'add');
          await appEditNote(phantom, 'Edited after arranging');
          // A later move is what the restore is for.
          await appPin(phantom, (x: 21.0, y: -17.0));

          final restored = await ok(_restore, {
            'operation_id': 'restore-arrangement',
            'snapshot_id': snapshot,
          });
          expect(restored['snapshot_id'], snapshot);
          final now = await anchors();
          for (final MapEntry(key: id, value: at) in saved.entries) {
            expect(now[id], at, reason: '$id is back at its position in S');
          }

          expect(
            (await mcpTags())[tags.last],
            unorderedEquals([account, phantom, later]),
          );
          expect(
            (await appMemberships())[tags.last],
            unorderedEquals([account, phantom, later]),
          );
          expect(await appNote(phantom), 'Edited after arranging');
          final read = await ok('tentura_person_get', {'person_id': phantom});
          expect(authoredText(read['note']), 'Edited after arranging');
          expect((await fieldNodes()).map((n) => n['id']), contains(later));
        },
      );

      test(
        'organizing never changes trust, MeritRank edges, Request admission or pending invitations',
        () async {
          final request = await people.createRequest(grantOwner, 'Market day');
          await getIt<PhantomCase>().saveInvite(
            ownerId: grantOwner,
            id: phantom,
            rotate: false,
          );
          // Trust and ties (vote_user, user_trust_edge, phantom_tie); the
          // rows MeritRank's edges are fed from by trigger (vote_user,
          // vote_beacon);
          // Request admission and participation (beacon_participant,
          // beacon_help_offer, beacon_forward_edge); pending invitations.
          const tables = [
            'vote_user',
            'user_trust_edge',
            'phantom_tie',
            'vote_beacon',
            'beacon_participant',
            'beacon_help_offer',
            'beacon_forward_edge',
            'invitation',
          ];
          for (final table in tables) {
            expect(
              await rows(
                "SELECT coalesce(to_regclass('public.$table')::text, '')",
              ),
              isNot(['']),
              reason: 'public.$table must exist for this snapshot',
            );
          }
          Future<JsonObject> relations() async => {
            for (final table in tables)
              table: await rows(
                'SELECT to_jsonb(t)::text FROM public.$table t ORDER BY 1',
              ),
          };
          final before = await relations();

          final tags = await organize();
          await organize();
          await note(phantom, _phantomNote);
          await note(account, _accountNote);
          final plan = await preview(tags, scope: 'all');
          final applied = await apply(plan, 'arrange');
          await apply(plan, 'arrange');
          await ok(_restore, {
            'operation_id': 'restore',
            'snapshot_id': applied['snapshot_id'],
          });

          expect(await relations(), before);
          final state = await ok('tentura_request_state', {
            'request_id': request,
          });
          expect(jsonEncode(state), isNot(contains(account)));
          expect(jsonEncode(state), isNot(contains(phantom)));
        },
      );

      group('refusals write nothing and log no operation', () {
        late String foreign;

        setUp(() async {
          final other = await api.createUser();
          foreign = await people.createPhantom(other, 'Someone else’s helper');
        });

        test(
          'another owner’s person is refused by tags, notes and arrangement',
          () async {
            final tags = await organize();
            final before = await organization();
            // The guide's code for a person who is not yours or not there.
            const unavailable = 'person_unavailable';
            await refused(_tagsApply, {
              'operation_id': 'foreign-tag',
              'tags': [
                {
                  'name': 'Borrowed $run',
                  'ops': [member(foreign)],
                },
              ],
            }, code: unavailable);
            await refused(_personUpdate, {
              'operation_id': 'foreign-note',
              'person_id': foreign,
              'note': 'Not mine to write',
            }, code: unavailable);
            final arrange = await refused(_arrange, {
              'groups': [
                {
                  'personIds': [foreign],
                },
                {'tagId': tags.first},
              ],
            });
            expect(arrange['code'], 'not_on_field');
            expect(arrange['rejectedIds'], [foreign]);
            expect(await organization(), before);
          },
        );

        test(
          'restoring a snapshot that belongs to another owner or does not exist is refused without moving anyone',
          () async {
            final tags = await organize();
            final applied = await apply(
              await preview(tags, scope: 'all'),
              'arrange',
            );
            final own = applied['snapshot_id']! as String;
            // A later app move that any accepted restore would undo.
            await appPin(phantom, (x: 15.0, y: -8.0));
            // Another owner's snapshot holding the same people's positions:
            // the substitution a restore must not honour.
            final other = await api.createUser();
            final foreignSnapshot = 'foreign-$own';
            await api.oauth.writer.runTx((tx) async {
              // Written in the other owner's scope, as their app would.
              await tx.execute(
                Sql.named(
                  "SELECT set_config('tentura.owner_scopes', @owners, true)",
                ),
                parameters: {
                  'owners': jsonEncode([other]),
                },
              );
              await tx.execute(
                Sql.named('''
INSERT INTO public.constellation_layout_snapshot
SELECT (jsonb_populate_record(
  NULL::public.constellation_layout_snapshot,
  to_jsonb(s) || jsonb_build_object(
    'id', @foreign::text, 'viewer_id', @other::text, 'client_op_id', NULL)
)).*
FROM public.constellation_layout_snapshot s
WHERE s.id = @own AND s.viewer_id = @owner
'''),
                parameters: {
                  'foreign': foreignSnapshot,
                  'other': other,
                  'own': own,
                  'owner': grantOwner,
                },
              );
            });
            expect(
              await rows(
                'SELECT id FROM public.constellation_layout_snapshot '
                'WHERE id = @foreign',
                {'foreign': foreignSnapshot},
              ),
              [foreignSnapshot],
              reason: 'the other owner holds the substituted snapshot',
            );
            final before = await organization();
            const missing = ['not_found', 'snapshot_not_found'];
            for (final (operation, snapshot) in [
              ('restore-foreign', foreignSnapshot),
              ('restore-missing', 'no-such-snapshot-$run'),
            ]) {
              await refused(_restore, {
                'operation_id': operation,
                'snapshot_id': snapshot,
              }, code: isIn(missing));
            }
            expect(await organization(), before);
          },
        );

        test(
          'a grant missing people.write or field.write gets the scope challenge for the tools that need it',
          () async {
            final tags = await organize();
            final readOnly = await api.issueGrant(scopes: [readScope]);
            // Each write scope alone still lacks the other one.
            final peopleOnly = await api.issueGrant(
              scopes: [readScope, 'people.write'],
            );
            final fieldOnly = await api.issueGrant(
              scopes: [readScope, 'field.write'],
            );
            final before = await organization();
            final tagCall = {
              'operation_id': 'scope-tag',
              'tags': [
                {
                  'id': tags.first,
                  'ops': [member(account, op: 'remove')],
                },
              ],
            };
            final noteCall = {
              'operation_id': 'scope-note',
              'person_id': phantom,
              'note': 'No scope',
            };
            final arrangeCall = {
              'groups': [
                {'tagId': tags.first},
              ],
            };
            for (final (bearer, tool, arguments, scope) in [
              (readOnly, _tagsApply, tagCall, 'people.write'),
              (readOnly, _personUpdate, noteCall, 'people.write'),
              (readOnly, _arrange, arrangeCall, 'field.write'),
              (fieldOnly, _tagsApply, tagCall, 'people.write'),
              (fieldOnly, _personUpdate, noteCall, 'people.write'),
              (peopleOnly, _arrange, arrangeCall, 'field.write'),
            ]) {
              requireInsufficientScope(
                await mcp(tool, arguments, bearer: bearer.access),
                scope,
              );
            }
            expect(await organization(), before);
          },
        );

        test('a revoked grant can no longer organize anyone', () async {
          final tags = await organize();
          final plan = await preview(tags);
          await api.expectMutationSuccess(
            jwt,
            revokeGrant(grant),
            'agentGrantRevoke',
          );
          final before = await organization();
          for (final (tool, arguments) in [
            (
              _tagsApply,
              {
                'operation_id': 'after-revoke',
                'tags': [
                  {
                    'id': tags.first,
                    'ops': [member(account, op: 'remove')],
                  },
                ],
              },
            ),
            (
              _personUpdate,
              {
                'operation_id': 'after-revoke',
                'person_id': phantom,
                'note': 'Too late',
              },
            ),
            (
              _arrange,
              {
                'operation_id': 'after-revoke',
                'preview_token': plan['preview_token'],
              },
            ),
            (
              _restore,
              {
                'operation_id': 'after-revoke',
                'snapshot_id': 'snapshot-after-revoke',
              },
            ),
          ]) {
            await api.probe.expectUnauthorized(await mcp(tool, arguments));
          }
          expect(await organization(), before);
        });
      });
    });
  });
}
