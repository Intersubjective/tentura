@Tags(['pg', 'repo-files'])
library;

// B10 (resume onboarding across sessions) regression entrypoint.
//
// Scope: `main` also registers the whole B06 (Post drafts), B08 (personal
// invitations) and B09 (organizing invited people) suites it builds on, so
// running this one file re-checks the flows the resume composes. Those suites
// therefore run twice in a full pg run (once under their own file); that is
// intended — a regression in them fails this entrypoint too.
//
// An onboarding run is the assistant's plan for a few selected people: make
// sure each one exists as a person the owner can invite, has a personal link,
// sits in the run's tags with a private note, that the run has one private
// addressed Post draft, and that the run's tags are arranged on the Field.
// `tentura_onboarding_resume` takes the whole plan under an owner-scoped
// `run_key` and per-person `item_key`s, reconciles it against the owner's
// current authorized state and performs only the steps still missing. It
// must work long after the 24-hour `operation_id` replay window, under a new
// grant of the same owner, and never duplicate an effect.
//
// Contract pinned here (arguments):
//   run_key   opaque assistant key, scoped to the owner
//   items     [{item_key, person_id | name (+ email?), invite?, tags?: [names],
//              note?, external_draft?: {key, outcome: created|unknown|none}}]
//             `email` resolves the person through permitted discovery under
//             the owner's daily contact-check limit; an unknown result never
//             establishes identity or absence.
//   post      {body}  one private addressed Post draft for the run
//   arrange   true    arrange the run's tags on the Field (unpinned only)
//   since     a previous response's `revision`: report only items changed
//   limit, cursor     page the reported items; the input schema documents
//                     `limit` with an integer `default` and `maximum`
// Output (structuredContent):
//   run_key, revision, unchanged (count of items left out as unchanged),
//   next_cursor, post {post_id, status, intervention?, reason?},
//   items [{item_key, status, person_id, person_state, link, tag_ids, note,
//           performed, code?, retry_after_seconds?, intervention?, reason?}]
//   performed: the item steps (person, invite, tags, note, arrange) this call
//         carried out for the item; steps found already done are left out.
//         `post.performed` is true only when this call created the draft.
//   status: done | pending | changed | conflict | unavailable
//     conflict     the owner changed what the run planned (note, tag, Field
//                  position, Post draft, deleted link); kept, needs the user
//     changed      the state moved on without contradicting the plan
//                  (rotated link, invitee merged); reported, nothing redone
//     pending      not done yet: refused by a limit (with `code` and
//                  `retry_after_seconds` when known) or not attempted yet
//     unavailable  unknown, deleted or not the owner's person
//   person_state: private_person | account | joining | merged
//   code: one value of the item `code` enum in the output schema (existing
//         MCP codes such as cap_reached, rate_limited, operation_in_progress)
//   intervention: one value of the item `intervention` enum in the output
//         schema; it includes confirmation_required, conflict,
//         person_unavailable and check_external_draft (the assistant reported
//         an unknown external draft outcome: check it before retrying).
//
// Test-only server hooks, supplied through the Shelf request context like
// `tentura.test.mcpMethods` (HTTP clients cannot set them):
//   tentura.test.now                      DateTime Function() — the clock the
//                                         replay window is measured with
//   tentura.test.onboardingFailAfter      FutureOr<bool> Function(String step)
//                                         — awaited once per run step, after
//                                         that step has committed for every
//                                         item, in the order person, invite,
//                                         tags, note, post, arrange; true
//                                         aborts the request before the
//                                         response is returned (a crash).
//                                         A step the reconcile finds already
//                                         done for every item is not run
//                                         again and is not awaited.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/invite_acceptance.dart';
import 'package:tentura_server/domain/use_case/agent_onboarding_resume.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/account_limit_override_fixture.dart';
import '../grants/agent_grants_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../posts/mcp_post_pg_fixture.dart' show postBody;
import 'b06_pg_test.dart' as posts;
import 'b08_pg_test.dart' as invitations;
import 'b09_pg_test.dart' as organizing;

const _resume = 'tentura_onboarding_resume';
const _scopes = [readScope, 'people.write', 'field.write', 'requests.write'];
const _writeScopes = ['people.write', 'field.write', 'requests.write'];
const _steps = ['person', 'invite', 'tags', 'note', 'post', 'arrange'];
const _checkExternal = 'check_external_draft';
const _sentinel = 'b10-external-sentinel-7f3a91';
const _manualNote = 'Changed my mind: she leads the Saturday stall';
const _manualPost = 'Moved to Friday, bring the trestle tables.';
const _replayWindow = Duration(hours: 25);

// Mutable hooks the server reads through the request context.
var _skew = Duration.zero;
FutureOr<bool> Function(String step) _failAfter = (_) => false;

DateTime _now() => DateTime.timestamp().add(_skew);

typedef _Point = ({double x, double y});

Future<void> main() async {
  // The fixtures and flows the resume composes: Post drafts (B06), personal
  // invitations (B08) and organizing invited people (B09).
  await posts.main();
  await invitations.main();
  await organizing.main();
  await registerGrantTests(
    'resume_onboarding',
    requestContext: {
      'tentura.test.now': _now,
      'tentura.test.onboardingFailAfter': (String step) => _failAfter(step),
    },
    contactMatchHmacKeys: '1:b10-onboarding-contact-key',
    (fixture) {
      group('Resuming an onboarding run', () {
        late McpPgFixture api;
        late PeopleReadPgFixture people;
        late String jwt;
        late String token;
        late String grant;
        late String account;
        var run = 0;
        var ops = 0;

        setUp(() async {
          _skew = Duration.zero;
          _failAfter = (_) => false;
          api = fixture();
          run++;
          people = PeopleReadPgFixture(api);
          jwt = await api.humanJwt();
          final tokens = await api.issueGrant(scopes: _scopes);
          token = tokens.access;
          grant = await api.grantId(tokens);
          await ConfirmationPgFixture(
            api.oauth,
          ).setMode((id: grant, token: token), AgentConfirmMode.negativeOnly);
          account = await api.createUser();
          await people.voteFor(grantOwner, account);
          await people.voteFor(account, grantOwner);
        });

        tearDown(() async {
          _skew = Duration.zero;
          _failAfter = (_) => false;
          // The fixture resets only grants. Each test starts with an owner
          // who has no people, tags, Posts or runs yet (the setUp of
          // registerGrantTests recreates the owner).
          await api.oauth.query(
            'DELETE FROM public.account_limit_override WHERE user_id = @owner',
            {'owner': grantOwner},
          );
          await api.oauth.query(
            'DELETE FROM public.beacon WHERE user_id = @owner',
            {'owner': grantOwner},
          );
          await api.oauth.query(
            'DELETE FROM public."user" WHERE id = @owner',
            {'owner': grantOwner},
          );
        });

        // The plan -----------------------------------------------------------

        String runKey() => 'market-run-$run';
        String crew() => 'Market crew $run';
        String neighbours() => 'Neighbours $run';
        String nameOf(String key) => 'Market helper $key $run';

        JsonObject newPerson(
          String key, {
          List<String>? tags,
          JsonObject? external,
          String? email,
        }) => {
          'item_key': key,
          'name': nameOf(key),
          'email': ?email,
          'invite': true,
          'tags': tags ?? [crew()],
          'note': 'Met at the market stall ($key)',
          'external_draft': ?external,
        };

        List<JsonObject> plan({JsonObject? external}) => [
          newPerson('a', external: external),
          {
            'item_key': 'b',
            'person_id': account,
            'tags': [crew(), neighbours()],
            'note': 'Runs the market rota with me',
          },
          newPerson('c', tags: [neighbours()]),
        ];

        JsonObject arguments(
          List<JsonObject> items, {
          String? runKey_,
          String? since,
          int? limit,
          String? cursor,
          bool post = true,
          bool arrange = true,
        }) => {
          'run_key': runKey_ ?? runKey(),
          'items': items,
          if (post) 'post': {'body': postBody},
          if (arrange) 'arrange': true,
          'since': ?since,
          'limit': ?limit,
          'cursor': ?cursor,
        };

        // MCP transport -------------------------------------------------------

        Future<http.Response> call(JsonObject args, {String? bearer}) =>
            api.probe.post(
              'tools/call',
              token: bearer ?? token,
              revision: '2025-11-25',
              params: {'name': _resume, 'arguments': args},
            );

        Future<JsonObject> resume(JsonObject args, {String? bearer}) async {
          final response = await call(args, bearer: bearer);
          final result = requireResult(response);
          expect(result['isError'], isNot(true), reason: response.body);
          expect(
            result['structuredContent'],
            isA<JsonObject>(),
            reason: response.body,
          );
          return result['structuredContent']! as JsonObject;
        }

        Map<String, JsonObject> byKey(JsonObject output) => {
          for (final item in jsonRows(output['items']))
            item['item_key']! as String: item,
        };

        // Collects every page of a full report.
        Future<Map<String, JsonObject>> report(
          List<JsonObject> items, {
          String? bearer,
          bool post = true,
          bool arrange = true,
        }) async {
          final all = <String, JsonObject>{};
          String? cursor;
          do {
            final page = await resume(
              arguments(items, cursor: cursor, post: post, arrange: arrange),
              bearer: bearer,
            );
            all.addAll(byKey(page));
            cursor = page['next_cursor'] as String?;
          } while (cursor != null);
          return all;
        }

        Future<JsonObject> listedTool() async {
          final listed = requireResult(
            await api.probe.post(
              'tools/list',
              token: token,
              revision: '2025-11-25',
              params: const {},
            ),
          );
          final tool = jsonRows(
            listed['tools'],
          ).where((t) => t['name'] == _resume);
          expect(tool, hasLength(1), reason: '$_resume is listed');
          return tool.single;
        }

        // The documented enum of one per-item output field.
        Future<List<String>> itemEnum(String field) async {
          final schema = (await listedTool())['outputSchema']! as JsonObject;
          final item =
              ((schema['properties']! as JsonObject)['items']!
                      as JsonObject)['items']!
                  as JsonObject;
          final property =
              (item['properties']! as JsonObject)[field]! as JsonObject;
          final values = (property['enum']! as List<Object?>).cast<String>();
          expect(values, isNotEmpty, reason: field);
          return values;
        }

        Future<List<String>> interventionCodes() => itemEnum('intervention');

        Future<void> expectCode(JsonObject item, [String? code]) async {
          if (code != null) expect(item['code'], code, reason: '$item');
          expect(
            await itemEnum('code'),
            contains(item['code']),
            reason: 'documented in the output schema: $item',
          );
        }

        Future<void> expectIntervention(JsonObject item) async {
          expect(item['intervention'], isA<String>(), reason: '$item');
          expect(
            await interventionCodes(),
            contains(item['intervention']),
            reason: 'documented in the output schema: $item',
          );
        }

        // Items keep the plan's order; once one is refused by a limit, it and
        // every later item not yet done are pending, never failed.
        void expectPendingAfterRefusal(
          List<String> order,
          Map<String, JsonObject> items,
          String code,
        ) {
          final first = order.indexWhere((k) => items[k]?['code'] == code);
          expect(first, isNonNegative, reason: 'one item refused: $items');
          expect(
            order.take(first).map((k) => items[k]?['status']),
            everyElement('done'),
            reason: 'items before the refusal finished: $items',
          );
          for (final key in order.skip(first)) {
            expect(items[key]?['status'], 'pending', reason: '${items[key]}');
          }
        }

        void expectDone(Map<String, JsonObject> items, Iterable<String> keys) {
          for (final key in keys) {
            expect(items[key]?['status'], 'done', reason: '${items[key]}');
          }
        }

        // The app's GraphQL path ----------------------------------------------

        Future<Object?> gql(String document, String field, {String? as}) =>
            api.graphqlSuccess(as ?? jwt, document, field);

        String subject(String id) =>
            id.startsWith('PH') ? 'subjectPhantomId' : 'subjectUserId';

        Future<String?> appNote(String id) async {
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

        Future<Map<String, List<String>>> appMemberships() async => {
          for (final row in jsonRows(
            await gql(
              '{ personTagMemberships { tagId personIds } }',
              'personTagMemberships',
            ),
          ))
            row['tagId']! as String:
                (row['personIds']! as List<Object?>).cast<String>()..sort(),
        };

        Future<Object?> appPost(String id) => gql(
          'query { postSummary(id: ${jsonEncode(id)}) { rootExcerpt } }',
          'postSummary',
        );

        // Everything the app shows the owner about the run's people.
        Future<JsonObject> appView(Map<String, JsonObject> items) async => {
          'memberships': await appMemberships(),
          'notes': {
            for (final item in items.values)
              if (item['person_id'] case final String id) id: await appNote(id),
          },
        };

        // Stored state ----------------------------------------------------------

        Future<List<String>> rows(String sql, [JsonObject? parameters]) async =>
            [
              for (final row in await api.oauth.query(sql, {
                for (final MapEntry(:key, :value) in {
                  'owner': grantOwner,
                  ...?parameters,
                }.entries)
                  if (sql.contains('@$key')) key: value,
              }))
                '${row.single}',
            ];

        Future<List<String>> codes(String phantom) => rows(
          'SELECT id FROM public.invitation WHERE phantom_id = @id ORDER BY 1',
          {'id': phantom},
        );

        Future<Map<String, _Point>> anchors() async => {
          for (final row in await api.oauth.query(
            'SELECT target_id, x_units, y_units FROM public.constellation_anchor '
            'WHERE viewer_id = @owner AND tombstone_at IS NULL',
            {'owner': grantOwner},
          ))
            row[0]! as String: (x: row[1]! as double, y: row[2]! as double),
        };

        // Every effect a run can have, owner-wide.
        Future<JsonObject> effects() async => {
          'phantoms': await rows(
            'SELECT to_jsonb(p)::text FROM public.phantom p '
            'WHERE owner_id = @owner ORDER BY 1',
          ),
          'invitations': await rows(
            'SELECT to_jsonb(i)::text FROM public.invitation i '
            'WHERE phantom_id IN (SELECT id FROM public.phantom '
            'WHERE owner_id = @owner) ORDER BY 1',
          ),
          'tags': await rows(
            'SELECT to_jsonb(t)::text FROM public.person_tag t '
            'WHERE owner_id = @owner ORDER BY 1',
          ),
          'members': await rows('''
SELECT jsonb_build_array(tag_id, person_id, source)::text
FROM public.person_tag_member WHERE owner_id = @owner
UNION ALL
SELECT jsonb_build_array(tag_id, phantom_id, source)::text
FROM public.phantom_tag_member WHERE owner_id = @owner
ORDER BY 1
'''),
          'notes': await rows(
            'SELECT to_jsonb(n)::text FROM public.person_note n '
            'WHERE owner_id = @owner ORDER BY 1',
          ),
          'anchors': await rows(
            'SELECT to_jsonb(a)::text FROM public.constellation_anchor a '
            'WHERE viewer_id = @owner ORDER BY 1',
          ),
          'posts': await rows(
            'SELECT to_jsonb(b)::text FROM public.beacon b '
            'WHERE user_id = @owner ORDER BY 1',
          ),
          'notifications': await rows(
            'SELECT count(*)::text FROM public.notification_outbox',
          ),
          'budget': await rows(
            'SELECT to_jsonb(b)::text FROM public.agent_budget_usage b '
            'ORDER BY 1',
          ),
          // Every write the owner's grants logged in the operation log.
          'operation_effects': await rows('''
SELECT jsonb_build_array(e.tool, e.operation_id, e.entity_kind, e.entity_id,
  e.outcome)::text
FROM public.agent_operation_effect e
JOIN public.agent_grant g ON g.id = e.grant_id
WHERE g.user_id = @owner AND e.outcome <> 'skipped'
ORDER BY 1
'''),
        };

        Future<int> count(String sql, [JsonObject? parameters]) async =>
            int.parse((await rows(sql, parameters)).single);

        // Exactly one row per effect for the run's people.
        Future<void> expectSingleEffects(Map<String, JsonObject> items) async {
          for (final key in ['a', 'c']) {
            expect(
              await count(
                'SELECT count(*) FROM public.phantom '
                'WHERE owner_id = @owner AND display_name = @name',
                {'name': nameOf(key)},
              ),
              1,
              reason: 'one private person for $key',
            );
            final id = items[key]!['person_id']! as String;
            expect(await codes(id), hasLength(1), reason: 'one link for $key');
          }
          final members = (await effects())['members']! as List<String>;
          expect(members.toSet(), hasLength(members.length));
          for (final item in items.values) {
            final id = item['person_id']! as String;
            expect(
              await count(
                'SELECT count(*) FROM public.person_note '
                'WHERE owner_id = @owner AND to_jsonb(person_note)::text '
                'LIKE @id',
                {'id': '%$id%'},
              ),
              1,
              reason: 'one note for ${item['item_key']}',
            );
          }
          expect(
            await count(
              'SELECT count(*) FROM public.beacon '
              'WHERE user_id = @owner AND description = @body',
              {'body': postBody},
            ),
            1,
            reason: 'one Post draft',
          );
          // The operation log records each created entity exactly once and
          // leaves no resume operation running.
          final created = await api.oauth.query(
            '''
SELECT e.entity_kind, e.entity_id, count(*)::int
FROM public.agent_operation_effect e
JOIN public.agent_grant g ON g.id = e.grant_id
WHERE g.user_id = @owner AND e.outcome = 'created'
GROUP BY 1, 2
''',
            {'owner': grantOwner},
          );
          final logged = {
            for (final row in created) '${row[0]}:${row[1]}': row[2]! as int,
          };
          for (final MapEntry(:key, :value) in logged.entries) {
            expect(value, 1, reason: 'one created operation row for $key');
          }
          for (final key in ['a', 'c']) {
            final id = items[key]!['person_id']! as String;
            expect(logged['phantom:$id'], 1, reason: 'phantom $key logged');
            // The audit references the link by its person, never by the code.
            expect(
              logged['invitation:$id'],
              1,
              reason: 'invitation $key logged',
            );
            expect(
              logged.keys,
              isNot(contains('invitation:${(await codes(id)).single}')),
              reason: 'the redeemable code is not audited',
            );
          }
          expect(
            await count(
              'SELECT count(*) FROM public.agent_operation o '
              'JOIN public.agent_grant g ON g.id = o.grant_id '
              "WHERE g.user_id = @owner AND o.tool = @tool AND o.state = 'running'",
              {'tool': _resume},
            ),
            0,
            reason: 'no resume operation left running',
          );
        }

        // Whether [step] of the run has taken effect for every planned person.
        Future<bool> committed(String step) async {
          final phantoms = await rows(
            'SELECT id FROM public.phantom WHERE owner_id = @owner '
            'AND display_name IN (@a, @c) ORDER BY 1',
            {'a': nameOf('a'), 'c': nameOf('c')},
          );
          final people = [...phantoms, account];
          if (phantoms.length != 2) return false;
          switch (step) {
            case 'person':
              return true;
            case 'invite':
              for (final id in phantoms) {
                if ((await codes(id)).isEmpty) return false;
              }
              return true;
            case 'tags':
              final members = (await rows(
                'SELECT person_id FROM public.person_tag_member '
                'WHERE owner_id = @owner UNION '
                'SELECT phantom_id FROM public.phantom_tag_member '
                'WHERE owner_id = @owner',
              )).toSet();
              return members.containsAll(people);
            case 'note':
              for (final id in people) {
                final notes = await count(
                  'SELECT count(*) FROM public.person_note '
                  'WHERE owner_id = @owner AND to_jsonb(person_note)::text '
                  'LIKE @id',
                  {'id': '%$id%'},
                );
                if (notes == 0) return false;
              }
              return true;
            case 'post':
              final drafts = await count(
                'SELECT count(*) FROM public.beacon '
                'WHERE user_id = @owner AND description = @body',
                {'body': postBody},
              );
              return drafts > 0;
            case 'arrange':
              return (await anchors()).keys.toSet().containsAll(people);
          }
          throw ArgumentError(step);
        }

        Future<Map<String, JsonObject>> completeRun() async {
          final items = byKey(await resume(arguments(plan())));
          expectDone(items, ['a', 'b', 'c']);
          return items;
        }

        // -------------------------------------------------------------------

        test(
          'a first run creates, invites, tags, notes, drafts and arranges the selected people once',
          () async {
            final output = await resume(arguments(plan()));
            final items = byKey(output);
            expect(items.keys, unorderedEquals(['a', 'b', 'c']));
            expectDone(items, ['a', 'b', 'c']);
            for (final key in ['a', 'c']) {
              final item = items[key]!;
              final id = item['person_id']! as String;
              expect(id, startsWith('PH'));
              expect(item['person_state'], 'private_person');
              expect(
                item['link'],
                contains('/invite/${(await codes(id)).single}'),
              );
              expect(item['note'], isTrue);
            }
            expect(items['b']!['person_id'], account);
            expect(items['b']!['person_state'], 'account');
            expect(items['b']!['link'], isNull);
            final post = output['post']! as JsonObject;
            expect(post['status'], 'draft');
            expect(await appPost(post['post_id']! as String), isNotNull);
            expect(
              (await appMemberships()).values.expand((ids) => ids),
              containsAll([
                for (final item in items.values) item['person_id'],
              ]),
            );
            final placed = await anchors();
            for (final item in items.values) {
              expect(placed, contains(item['person_id']));
            }
            await expectSingleEffects(items);
          },
        );

        test(
          'repeating the run more than 24 hours later reports each person’s current state and changes nothing',
          () async {
            final first = await completeRun();
            final before = await effects();
            final shown = await appView(first);
            final postId =
                ((await resume(arguments(plan())))['post']!
                        as JsonObject)['post_id']!
                    as String;
            final post = await appPost(postId);

            _skew = _replayWindow;
            final output = await resume(arguments(plan()));
            final items = byKey(output);
            expectDone(items, ['a', 'b', 'c']);
            for (final key in ['a', 'b', 'c']) {
              expect(items[key]!['person_id'], first[key]!['person_id']);
              expect(items[key]!['person_state'], first[key]!['person_state']);
              expect(items[key]!['link'], first[key]!['link']);
              expect(items[key]!['tag_ids'], first[key]!['tag_ids']);
              expect(items[key]!['note'], isTrue);
            }
            expect((output['post']! as JsonObject)['status'], 'draft');
            expect(await effects(), before);
            expect(await appView(items), shown);
            expect((output['post']! as JsonObject)['post_id'], postId);
            expect(await appPost(postId), post);
          },
        );

        for (final (index, step) in _steps.indexed) {
          test(
            'a crash right after the $step step commits is resumed from the next step without duplicating any effect',
            () async {
              var fired = 0;
              _failAfter = (s) {
                if (s != step) return false;
                fired++;
                return true;
              };
              final crashed = await call(arguments(plan()));
              expect(
                fired,
                1,
                reason: 'the server reached the $step step and crashed once',
              );
              // A crash never reaches the assistant as a completed run.
              if (crashed.statusCode == 200) {
                final body = jsonDecode(crashed.body) as JsonObject;
                if (body['error'] == null) {
                  expect(
                    (body['result']! as JsonObject)['isError'],
                    isTrue,
                    reason: crashed.body,
                  );
                }
              } else {
                expect(crashed.statusCode, greaterThanOrEqualTo(500));
              }
              expect(
                await committed(step),
                isTrue,
                reason: 'the $step step committed before the crash',
              );
              if (index + 1 < _steps.length) {
                final next = _steps[index + 1];
                expect(
                  await committed(next),
                  isFalse,
                  reason: 'the crash stopped the run before the $next step',
                );
              }
              final ran = <String>[];
              _failAfter = (s) {
                ran.add(s);
                return false;
              };
              _skew = _replayWindow;

              final output = await resume(arguments(plan()));
              final items = byKey(output);
              expect(
                ran,
                _steps.sublist(index + 1),
                reason: 'the resume continued after $step and redid nothing',
              );
              // Each item reports only the steps this resume carried out.
              final before = _steps.sublist(0, index + 1);
              final after = _steps.sublist(index + 1);
              for (final key in ['a', 'b', 'c']) {
                final performed = (items[key]!['performed']! as List<Object?>)
                    .cast<String>();
                expect(
                  performed.where(before.contains),
                  isEmpty,
                  reason:
                      'steps up to $step reported as already done: '
                      '${items[key]}',
                );
                final expected = [
                  for (final s in after)
                    if (s != 'post' && (key != 'b' || s != 'invite')) s,
                ];
                expect(
                  performed,
                  unorderedEquals(expected),
                  reason: 'the remaining steps for $key: ${items[key]}',
                );
              }
              expect(
                (output['post']! as JsonObject)['performed'],
                after.contains('post'),
                reason: 'the Post draft is created only if still missing',
              );
              expectDone(items, ['a', 'b', 'c']);
              for (final later in _steps) {
                expect(await committed(later), isTrue, reason: later);
              }
              await expectSingleEffects(items);
              final settled = await effects();
              expectDone(byKey(await resume(arguments(plan()))), [
                'a',
                'b',
                'c',
              ]);
              expect(await effects(), settled);
            },
          );
        }

        test(
          'an unchanged resume reports only an unchanged count and a later change reports only that person',
          () async {
            await completeRun();
            final first = await resume(arguments(plan()));
            final quiet = await resume(
              arguments(plan(), since: first['revision']! as String),
            );
            expect(quiet['items'], isEmpty);
            expect(quiet['unchanged'], 3);

            final a = byKey(first)['a']!['person_id']! as String;
            await gql(
              'mutation { personNoteUpsert(${subject(a)}: ${jsonEncode(a)}, '
                  'body: ${jsonEncode(_manualNote)}) }',
              'personNoteUpsert',
            );
            final delta = await resume(
              arguments(plan(), since: quiet['revision']! as String),
            );
            expect(byKey(delta).keys, ['a']);
            expect(delta['unchanged'], 2);
          },
        );

        test(
          'a long run reports its items in bounded pages with a cursor',
          () async {
            final items = [
              for (final key in ['p1', 'p2', 'p3', 'p4', 'p5']) newPerson(key),
            ];
            final seen = <String>[];
            String? cursor;
            var pages = 0;
            do {
              final page = await resume(
                arguments(items, limit: 2, cursor: cursor, post: false),
              );
              final keys = byKey(page).keys;
              expect(keys.length, lessThanOrEqualTo(2));
              seen.addAll(keys);
              cursor = page['next_cursor'] as String?;
              pages++;
            } while (cursor != null && pages < 10);
            expect(cursor, isNull);
            expect(seen, unorderedEquals(['p1', 'p2', 'p3', 'p4', 'p5']));
          },
        );

        test(
          'without a limit a report holds at most the documented default number of items and pages the rest',
          () async {
            final input = (await listedTool())['inputSchema']! as JsonObject;
            final limit =
                (input['properties']! as JsonObject)['limit']! as JsonObject;
            expect(limit['default'], isA<int>(), reason: '$limit');
            expect(limit['maximum'], isA<int>(), reason: '$limit');
            final size = limit['default']! as int;
            expect(size, lessThanOrEqualTo(limit['maximum']! as int));
            final keys = [for (var i = 0; i <= size; i++) 'd$i'];
            final items = [
              for (final key in keys) {'item_key': key, 'name': nameOf(key)},
            ];
            final first = await resume(
              arguments(items, post: false, arrange: false),
            );
            expect(jsonRows(first['items']), hasLength(size));
            expect(first['next_cursor'], isA<String>());
            final rest = await resume(
              arguments(
                items,
                cursor: first['next_cursor']! as String,
                post: false,
                arrange: false,
              ),
            );
            expect(
              [...byKey(first).keys, ...byKey(rest).keys],
              unorderedEquals(keys),
            );
            expect(rest['next_cursor'], isNull);
          },
        );

        // Changed history ------------------------------------------------------

        // The owner's edit contradicts the plan: kept, and the user decides.
        Future<void> expectConflict(JsonObject? item) async {
          expect(item?['status'], 'conflict', reason: '$item');
          expect(
            item!['reason'],
            isA<String>().having((r) => r, 'reason', isNotEmpty),
          );
          await expectIntervention(item);
        }

        // The state moved on without contradicting the plan.
        Future<void> expectChanged(JsonObject? item) async {
          expect(item?['status'], 'changed', reason: '$item');
          expect(
            item!['reason'],
            isA<String>().having((r) => r, 'reason', isNotEmpty),
          );
        }

        test('a note the owner edited later is reported and kept', () async {
          final first = await completeRun();
          final a = first['a']!['person_id']! as String;
          await gql(
            'mutation { personNoteUpsert(${subject(a)}: ${jsonEncode(a)}, '
                'body: ${jsonEncode(_manualNote)}) }',
            'personNoteUpsert',
          );
          _skew = _replayWindow;
          final items = await report(plan());
          await expectConflict(items['a']);
          expectDone(items, ['b', 'c']);
          expect(await appNote(a), _manualNote);
        });

        test(
          'a note the owner already wrote for an existing private person is kept and the run’s note is appended once',
          () async {
            const own = 'Owner wrote this';
            final id =
                (await gql(
                      'mutation { phantomCreate(name: "Stall neighbour $run") }',
                      'phantomCreate',
                    ))!
                    as String;
            await gql(
              'mutation { personNoteUpsert(${subject(id)}: ${jsonEncode(id)}, '
                  'body: ${jsonEncode(own)}) }',
              'personNoteUpsert',
            );
            final items = [
              {
                'item_key': 'x',
                'person_id': id,
                'note': 'Met at the market stall (x)',
              },
            ];
            const kept = '$own\n\nMet at the market stall (x)';
            Future<int> noteRows() => count(
              'SELECT count(*) FROM public.person_note '
              'WHERE owner_id = @owner AND subject_phantom_id = @id',
              {'id': id},
            );

            expect(await appNote(id), own);
            final args = arguments(items);
            final first = byKey(
              await resume({...args, 'operation_id': 'append-note'}),
            )['x']!;
            final firstBody = await appNote(id);
            final firstRows = await noteRows();

            _skew = _replayWindow;
            final again = byKey(
              await resume({...args, 'operation_id': 'resume-note'}),
            )['x']!;

            expect(firstBody, kept, reason: 'owner’s note kept');
            expect(firstRows, 1);
            expect(first['status'], 'done', reason: '$first');
            expect(first['note'], isTrue, reason: '$first');
            expect(first['performed'], contains('note'), reason: '$first');
            expect(await appNote(id), kept, reason: 'no second copy');
            expect(await noteRows(), 1);
            expect(again['status'], 'done', reason: '$again');
            expect(again['note'], isTrue, reason: '$again');
            expect(
              again['performed']! as List<Object?>,
              isNot(contains('note')),
              reason: '$again',
            );
          },
        );

        test(
          'a tag the owner removed later is reported and stays removed',
          () async {
            final first = await completeRun();
            final a = first['a']!['person_id']! as String;
            final tag =
                (first['a']!['tag_ids']! as List<Object?>).single! as String;
            await gql(
              'mutation { personTagMembersApply(ops: [{tagId: ${jsonEncode(tag)}, '
                  'personId: ${jsonEncode(a)}, op: "remove", source: 0}], '
                  'clientOpId: "app-${ops++}") }',
              'personTagMembersApply',
            );
            final items = await report(plan());
            await expectConflict(items['a']);
            expectDone(items, ['b', 'c']);
            expect(
              (await appMemberships())[tag] ?? const [],
              isNot(contains(a)),
            );
          },
        );

        test(
          'a person the owner pinned elsewhere is reported and stays put',
          () async {
            final first = await completeRun();
            final b = first['b']!['person_id']! as String;
            const at = (x: 31.0, y: -17.0);
            await gql(
              '''
mutation {
  constellationAnchorsApply(ops: [{
    clientOpId: "app-pin-${ops++}", kind: UPSERT, targetKind: PERSON,
    targetId: ${jsonEncode(b)},
    position: {xUnits: ${at.x}, yUnits: ${at.y}, coordinateSpaceVersion: 1}
  }]) { results { status } }
}
''',
              'constellationAnchorsApply',
            );
            final items = await report(plan());
            await expectConflict(items['b']);
            expectDone(items, ['a', 'c']);
            expect((await anchors())[b], at);
          },
        );

        test(
          'a person the owner moved on the Field after the arrangement is reported and stays where moved',
          () async {
            final first = await completeRun();
            final c = first['c']!['person_id']! as String;
            final arranged = (await anchors())[c];
            expect(arranged, isNotNull, reason: 'the run placed $c');
            final to = (x: arranged!.x + 9.5, y: arranged.y - 4.0);
            final moved =
                (await gql(
                      '''
mutation {
  constellationAnchorsApply(ops: [{
    clientOpId: "app-move-${ops++}", kind: UPSERT, targetKind: PHANTOM,
    targetId: ${jsonEncode(c)},
    position: {xUnits: ${to.x}, yUnits: ${to.y}, coordinateSpaceVersion: 1}
  }]) { results { status } }
}
''',
                      'constellationAnchorsApply',
                    ))!
                    as JsonObject;
            expect(jsonRows(moved['results']).single['status'], 'OK');
            _skew = _replayWindow;
            final items = await report(plan());
            await expectConflict(items['c']);
            expectDone(items, ['a', 'b']);
            expect((await anchors())[c], to);
          },
        );

        test(
          'a Post draft the owner edited later is reported and kept',
          () async {
            await completeRun();
            final output = await resume(arguments(plan()));
            final id = (output['post']! as JsonObject)['post_id']! as String;
            await gql(
              'mutation { postUpdateDraft(id: ${jsonEncode(id)}, '
                  'body: ${jsonEncode(_manualPost)}, forwardPolicy: 1, '
                  'lifetimeHours: 24) { id } }',
              'postUpdateDraft',
            );
            final after = await resume(arguments(plan()));
            await expectConflict(after['post'] as JsonObject?);
            expect(
              (await appPost(id))! as JsonObject,
              containsPair('rootExcerpt', _manualPost),
            );
            expect(
              await count(
                'SELECT count(*) FROM public.beacon WHERE user_id = @owner '
                'AND description IN (@a, @b)',
                {'a': postBody, 'b': _manualPost},
              ),
              1,
            );
          },
        );

        test(
          'a personal link the owner rotated is reported and not replaced',
          () async {
            final first = await completeRun();
            final a = first['a']!['person_id']! as String;
            final rotated =
                (await gql(
                      'mutation { phantomInviteRotate(id: ${jsonEncode(a)}) }',
                      'phantomInviteRotate',
                    ))!
                    as String;
            final items = await report(plan());
            await expectChanged(items['a']);
            expectDone(items, ['b', 'c']);
            expect(await codes(a), [rotated]);
            expect(items['a']!['link'], contains('/invite/$rotated'));
          },
        );

        test(
          'a personal link the owner deleted is reported and not reissued',
          () async {
            final first = await completeRun();
            final a = first['a']!['person_id']! as String;
            final code = (await codes(a)).single;
            await api.expectMutationSuccess(
              jwt,
              'mutation { invitationDelete(id: ${jsonEncode(code)}) }',
              'invitationDelete',
            );
            final items = await report(plan());
            await expectConflict(items['a']);
            expectDone(items, ['b', 'c']);
            expect(await codes(a), isEmpty);
          },
        );

        test(
          'an invitee who accepted and merged is reported under their account',
          () async {
            final first = await completeRun();
            final a = first['a']!['person_id']! as String;
            final code = (await codes(a)).single;
            final joiner = await people.createUser('Joined market helper');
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
            final before = await effects();
            _skew = _replayWindow;
            final items = await report(plan());
            await expectChanged(items['a']);
            expect(items['a']!['person_state'], 'merged');
            expect(items['a']!['person_id'], joiner);
            expect(
              items['a']!['note'],
              isTrue,
              reason: 'the private note kept through the merge: ${items['a']}',
            );
            expectDone(items, ['b', 'c']);
            expect(await effects(), before, reason: 'no phantom recreated');
          },
        );

        test(
          'an invitee without a private note who accepted and merged is reported with no note',
          () async {
            final planned = [
              {...plan().first}..remove('note'),
              ...plan().skip(1),
            ];
            final first = byKey(await resume(arguments(planned)));
            expectDone(first, ['a', 'b', 'c']);
            final a = first['a']!['person_id']! as String;
            final code = (await codes(a)).single;
            final joiner = await people.createUser('Joined helper, no note');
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
            _skew = _replayWindow;
            final items = await report(planned);
            expect(
              items['a']!['person_state'],
              'merged',
              reason: '${items['a']}',
            );
            expect(items['a']!['person_id'], joiner);
            expect(items['a']!['note'], isFalse, reason: '${items['a']}');
          },
        );

        test(
          'an invitee who accepted but is not merged yet is reported as joining with the same link',
          () async {
            final first = await completeRun();
            final a = first['a']!['person_id']! as String;
            final code = (await codes(a)).single;
            final joiner = await people.createUser('Joining market helper');
            expect(
              await getIt<InvitationCase>().accept(
                invitationId: code,
                userId: joiner,
              ),
              InviteAcceptance.accepted,
            );
            final before = await effects();
            final shown = await appView(first);
            _skew = _replayWindow;
            final items = await report(plan());
            final item = items['a']!;
            expect(item['person_state'], 'joining', reason: '$item');
            expect(item['status'], isIn(['changed', 'done']), reason: '$item');
            expect(item['person_id'], a, reason: 'still the private person');
            expect(item['link'], first['a']!['link']);
            expect(await codes(a), [code], reason: 'no link reissued');
            expectDone(items, ['b', 'c']);
            expect(await effects(), before, reason: 'nothing redone');
            expect(await appView(first), shown);
          },
        );

        // Grants ---------------------------------------------------------------

        test('a revoked grant cannot resume and writes nothing', () async {
          await completeRun();
          final before = await effects();
          await api.expectMutationSuccess(
            jwt,
            revokeGrant(grant),
            'agentGrantRevoke',
          );
          final response = await call(
            arguments([...plan(), newPerson('late')]),
          );
          await api.probe.expectUnauthorized(response);
          expect(await effects(), before);
        });

        for (final lost in _writeScopes) {
          test(
            'a grant that lost $lost is refused the resume and writes nothing',
            () async {
              await completeRun();
              await api.expectMutationSuccess(
                jwt,
                updateGrant(
                  grant,
                  [readScope, ..._writeScopes.where((s) => s != lost)],
                  version: await api.grantVersion(jwt, grant),
                ),
                'agentGrantUpdate',
              );
              final before = await effects();
              _skew = _replayWindow;
              // A new person, a new tag and a changed Post body: every kind
              // of write the run could still make.
              final response = await call({
                ...arguments([
                  ...plan(),
                  newPerson('late', tags: ['Late crew $run']),
                ]),
                'post': {'body': '$postBody (late)'},
              });
              requireInsufficientScope(response, lost);
              expect(await effects(), before);
            },
          );

          test(
            'a grant that lost $lost is refused even resuming the finished plan unchanged',
            () async {
              await completeRun();
              await api.expectMutationSuccess(
                jwt,
                updateGrant(
                  grant,
                  [readScope, ..._writeScopes.where((s) => s != lost)],
                  version: await api.grantVersion(jwt, grant),
                ),
                'agentGrantUpdate',
              );
              final before = await effects();
              _skew = _replayWindow;
              requireInsufficientScope(await call(arguments(plan())), lost);
              expect(await effects(), before);
            },
          );
        }

        test(
          'a grant that confirms every outward action is asked to confirm the run and writes nothing until confirmed',
          () async {
            final privacy = ConfirmationPgFixture(api.oauth);
            final asGrant = (id: grant, token: token);
            await privacy.setMode(asGrant, AgentConfirmMode.allOutward);
            expect(
              await interventionCodes(),
              contains('confirmation_required'),
            );
            final before = await effects();
            final operation = expectConfirmationRequired(
              await privacy.call(
                asGrant,
                via: api.probe,
                tool: _resume,
                id: 'resume-confirm-$run',
                arguments: arguments(plan()),
              ),
            );
            expect(await effects(), before, reason: 'nothing before approval');
            final confirmed = requireResult(
              await privacy.call(
                asGrant,
                via: api.probe,
                tool: _resume,
                id: operation,
                arguments: arguments(plan()),
                confirm: true,
              ),
            );
            expect(confirmed['isError'], isNot(true), reason: '$confirmed');
            final items = byKey(confirmed['structuredContent']! as JsonObject);
            expectDone(items, ['a', 'b', 'c']);
            await expectSingleEffects(items);
          },
        );

        test(
          'a new grant of the same owner resumes the same run keys without new effects',
          () async {
            final first = await completeRun();
            final before = await effects();
            final issued = await api.issueGrant(scopes: _scopes);
            final second = issued.access;
            await ConfirmationPgFixture(api.oauth).setMode((
              id: await api.grantId(issued),
              token: second,
            ), AgentConfirmMode.negativeOnly);
            _skew = _replayWindow;
            final items = await report(plan(), bearer: second);
            expectDone(items, ['a', 'b', 'c']);
            for (final key in ['a', 'b', 'c']) {
              expect(items[key]!['person_id'], first[key]!['person_id']);
              expect(items[key]!['link'], first[key]!['link']);
            }
            // Only the new grant's own budget row may differ.
            expect(
              {...await effects()}..remove('budget'),
              {...before}..remove('budget'),
            );
          },
        );

        // Another owner, unknown and deleted people -----------------------------

        // A response with the caller's own keys and IDs taken out: what is
        // left must not depend on whether a named person exists.
        JsonObject safeView(JsonObject output) => {
          for (final MapEntry(:key, :value) in output.entries)
            if (key == 'items')
              key: [
                for (final item in jsonRows(value))
                  {
                    for (final MapEntry(:key, :value) in item.entries)
                      if (!['item_key', 'person_id'].contains(key)) key: value,
                  },
              ]
            else if (!['run_key', 'revision'].contains(key))
              key: value,
        };

        List<JsonObject> probeItems(List<String> ids) => [
          for (final (index, id) in ids.indexed)
            {
              'item_key': 'k$index',
              'person_id': id,
              'tags': [crew()],
              'note': 'probe',
            },
        ];

        test(
          'another owner presenting the same run and item keys learns nothing beyond an unknown key',
          () async {
            final first = await completeRun();
            final before = await effects();
            final other = await people.createUser('Other organizer');
            final stranger = await people.token(other, scopes: _scopes);
            // Like the owner's grant in setUp: no confirmation per resume.
            await ConfirmationPgFixture(api.oauth).setMode((
              id: (await api.oauth.lookupAccess(stranger))!.grant.consent.id,
              token: stranger,
            ), AgentConfirmMode.negativeOnly);
            List<JsonObject> probe(List<String> ids) => [
              for (final (index, id) in ids.indexed)
                {
                  'item_key': ['a', 'b', 'c'][index],
                  'person_id': id,
                  'tags': [crew()],
                  'note': 'probe',
                },
            ];
            final known = await resume(
              arguments(
                probe([
                  for (final key in ['a', 'b', 'c'])
                    first[key]!['person_id']! as String,
                ]),
                post: false,
                arrange: false,
              ),
              bearer: stranger,
            );
            final unknown = await resume(
              arguments(
                probe([generateId('PH'), generateId('PH'), generateId('PH')]),
                runKey_: 'never-used-$run',
                post: false,
                arrange: false,
              ),
              bearer: stranger,
            );
            final body = jsonEncode(known);
            for (final item in first.values) {
              if (item['link'] case final String link) {
                expect(body, isNot(contains(link)));
              }
            }
            expect(safeView(known), safeView(unknown));
            expect(known['unchanged'], unknown['unchanged']);
            expect(await effects(), before);
          },
        );

        test(
          'another owner’s, a deleted and another owner’s merged person read exactly like an unknown ID',
          () async {
            final other = await people.createUser('Other organizer');
            final foreign = await people.createPhantom(other, 'Their helper');
            final mergedAway = await people.createPhantom(
              other,
              'Their joiner',
            );
            final code = await getIt<PhantomCase>().saveInvite(
              ownerId: other,
              id: mergedAway,
              rotate: false,
            );
            final joiner = await people.createUser('Their joined helper');
            await getIt<InvitationCase>().accept(
              invitationId: code,
              userId: joiner,
            );
            await getIt<PhantomMergeCase>().runDue(
              leaseOwner: 'invite-acceptance',
              clock: DateTime.timestamp,
            );
            final deleted =
                (await gql(
                      'mutation { phantomCreate(name: "Gone helper $run") }',
                      'phantomCreate',
                    ))!
                    as String;
            await api.expectMutationSuccess(
              jwt,
              'mutation { phantomDelete(id: ${jsonEncode(deleted)}) }',
              'phantomDelete',
            );
            final before = await effects();
            // Each case on its own run, so counts and cursors can differ only
            // by what the response reveals about the named person.
            Future<JsonObject> probe(String name, String id) => resume(
              arguments(
                probeItems([id]),
                runKey_: 'probe-$name-$run',
                post: false,
                arrange: false,
              ),
            );
            final unknown = await probe('unknown', generateId('PH'));
            final item = jsonRows(unknown['items']).single;
            expect(item['status'], 'unavailable', reason: '$item');
            await expectIntervention(item);
            expect(item['intervention'], 'person_unavailable');
            for (final MapEntry(:key, :value) in {
              'foreign': foreign,
              'deleted': deleted,
              'merged': mergedAway,
            }.entries) {
              final output = await probe(key, value);
              expect(safeView(output), safeView(unknown), reason: key);
              expect(output['unchanged'], unknown['unchanged'], reason: key);
              expect(jsonEncode(output), isNot(contains('Their')), reason: key);
              expect(jsonEncode(output), isNot(contains(joiner)), reason: key);
            }
            expect(await effects(), before);
          },
        );

        // Quota, retry and intervention ------------------------------------------

        Future<int> phantomsNamed(String key) => count(
          'SELECT count(*) FROM public.phantom '
          'WHERE owner_id = @owner AND display_name = @name',
          {'name': nameOf(key)},
        );

        test(
          'people beyond the phantom cap stay pending with cap_reached and finish once there is room',
          () async {
            final active = await count(
              'SELECT count(*) FROM public.phantom WHERE owner_id = @owner',
            );
            await insertAccountLimitOverride(
              api.oauth.writer,
              grantOwner,
              phantomActiveCap: active + 1,
            );
            const order = ['q1', 'q2', 'q3'];
            final items = [for (final key in order) newPerson(key)];
            final capped = await report(items, post: false, arrange: false);
            expectPendingAfterRefusal(order, capped, 'cap_reached');
            await expectCode(
              capped.values.firstWhere((i) => i['code'] == 'cap_reached'),
              'cap_reached',
            );
            for (final key in order.where(
              (k) => capped[k]!['status'] != 'done',
            )) {
              expect(await phantomsNamed(key), 0, reason: key);
            }

            await api.oauth.query(
              'DELETE FROM public.account_limit_override WHERE user_id = @owner',
              {'owner': grantOwner},
            );
            final finished = await report(items, post: false, arrange: false);
            expectDone(finished, order);
            for (final key in order) {
              expect(await phantomsNamed(key), 1, reason: key);
              final id = finished[key]!['person_id']! as String;
              expect(await codes(id), hasLength(1), reason: key);
            }
          },
        );

        test(
          'invitations beyond the outward budget stay pending with rate_limited and a retry time',
          () async {
            await api.expectMutationSuccess(
              jwt,
              updateGrant(
                grant,
                _scopes,
                version: await api.grantVersion(jwt, grant),
                budget: 1,
              ),
              'agentGrantUpdate',
            );
            const order = ['r1', 'r2', 'r3'];
            final items = [for (final key in order) newPerson(key)];
            final limited = await report(items, post: false, arrange: false);
            expectPendingAfterRefusal(order, limited, 'rate_limited');
            final waiting = limited.values.where(
              (item) => item['code'] == 'rate_limited',
            );
            for (final item in waiting) {
              await expectCode(item, 'rate_limited');
              expect(
                item['retry_after_seconds'],
                isA<int>().having((s) => s, 'seconds', greaterThan(0)),
              );
            }

            await api.expectMutationSuccess(
              jwt,
              updateGrant(
                grant,
                _scopes,
                version: await api.grantVersion(jwt, grant),
              ),
              'agentGrantUpdate',
            );
            _skew = _replayWindow;
            final finished = await report(items, post: false, arrange: false);
            expectDone(finished, order);
            for (final key in order) {
              expect(await phantomsNamed(key), 1, reason: key);
              final id = finished[key]!['person_id']! as String;
              expect(await codes(id), hasLength(1), reason: key);
            }
          },
        );

        test(
          'people whose email cannot be checked today stay pending without a private person and finish once checks are available',
          () async {
            await insertAccountLimitOverride(
              api.oauth.writer,
              grantOwner,
              contactCheckDaily: 1,
            );
            const order = ['e1', 'e2', 'e3'];
            final items = [
              for (final key in order)
                newPerson(key, email: 'b10-$key-$run@example.com'),
            ];
            final limited = await report(items, post: false, arrange: false);
            final first = order.indexWhere(
              (k) => limited[k]!['status'] != 'done',
            );
            expect(first, isNonNegative, reason: 'one check refused: $limited');
            final refused = limited[order[first]]!;
            final code = refused['code'];
            expect(code, isA<String>(), reason: '$refused');
            await expectCode(refused);
            expectPendingAfterRefusal(order, limited, code! as String);
            expect(
              refused['retry_after_seconds'],
              isA<int>().having((s) => s, 'seconds', greaterThan(0)),
              reason: 'the daily check limit resets at a known time',
            );
            // An unchecked email establishes neither identity nor absence.
            for (final key in order.skip(first)) {
              expect(await phantomsNamed(key), 0, reason: key);
            }

            await api.oauth.query(
              'DELETE FROM public.account_limit_override WHERE user_id = @owner',
              {'owner': grantOwner},
            );
            final finished = await report(items, post: false, arrange: false);
            expectDone(finished, order);
            for (final key in order) {
              expect(await phantomsNamed(key), 1, reason: key);
            }
          },
        );

        test(
          'a resume while the same run is still being written reports its items pending with operation_in_progress and writes nothing',
          () async {
            final reached = Completer<void>();
            final release = Completer<void>();
            _failAfter = (step) async {
              if (step == 'person' && !reached.isCompleted) {
                reached.complete();
                await release.future;
              }
              return false;
            };
            final running = call(arguments(plan()));
            // The first call must pause after its person step; a call that
            // returns first never reached it.
            final early = await Future.any<http.Response?>([
              reached.future.then((_) => null),
              running,
            ]).timeout(const Duration(seconds: 10));
            expect(
              early,
              isNull,
              reason: 'the run returned before its person step: ${early?.body}',
            );
            final during = await effects();
            final busy = await resume(
              arguments(plan()),
            ).timeout(const Duration(seconds: 10));
            final items = byKey(busy);
            expect(items.keys, unorderedEquals(['a', 'b', 'c']));
            for (final item in items.values) {
              expect(item['status'], 'pending', reason: '$item');
              await expectCode(item, 'operation_in_progress');
            }
            expect(await effects(), during, reason: 'the second call waits');

            release.complete();
            requireResult(await running.timeout(const Duration(seconds: 10)));
            _failAfter = (_) => false;
            final finished = byKey(await resume(arguments(plan())));
            expectDone(finished, ['a', 'b', 'c']);
            await expectSingleEffects(finished);
          },
        );

        // A crash or a fenced write never reaches the assistant as a
        // completed run.
        void expectNotCompleted(http.Response response) {
          if (response.statusCode == 200) {
            final body = jsonDecode(response.body) as JsonObject;
            if (body['error'] == null) {
              expect(
                (body['result']! as JsonObject)['isError'],
                isTrue,
                reason: response.body,
              );
            }
          } else {
            expect(response.statusCode, greaterThanOrEqualTo(500));
          }
        }

        JsonObject withOperation(String id) => {
          ...arguments(plan()),
          'operation_id': '$id-$run',
        };

        group('A retry under the same operation_id', () {
          for (final (index, step) in _steps.indexed) {
            test(
              'after a crash right after the $step step continues from the first unfinished step',
              () async {
                final args = withOperation('same-op-$step');
                var fired = 0;
                _failAfter = (s) {
                  if (s != step) return false;
                  fired++;
                  return true;
                };
                expectNotCompleted(await call(args));
                expect(fired, 1, reason: 'crashed once after $step');

                final ran = <String>[];
                _failAfter = (s) {
                  ran.add(s);
                  return false;
                };
                // Inside the replay window, identical arguments.
                final output = await resume(args);
                final items = byKey(output);
                final after = _steps.sublist(index + 1);
                expect(
                  ran,
                  after,
                  reason: 'the retry ran every step after $step, in order',
                );
                for (final key in ['a', 'b', 'c']) {
                  final performed = (items[key]!['performed']! as List<Object?>)
                      .cast<String>();
                  expect(
                    performed,
                    unorderedEquals([
                      for (final s in after)
                        if (s != 'post' && (key != 'b' || s != 'invite')) s,
                    ]),
                    reason: 'the remaining steps for $key: ${items[key]}',
                  );
                }
                expect(
                  (output['post']! as JsonObject)['performed'],
                  after.contains('post'),
                );
                expectDone(items, ['a', 'b', 'c']);
                for (final later in _steps) {
                  expect(await committed(later), isTrue, reason: later);
                }
                await expectSingleEffects(items);
              },
            );
          }

          test(
            'after a crash right after the person step still issues each new person’s link',
            () async {
              final args = withOperation('same-op-links');
              _failAfter = (s) => s == 'person';
              expectNotCompleted(await call(args));
              _failAfter = (_) => false;

              final items = byKey(await resume(args));
              for (final key in ['a', 'c']) {
                final item = items[key]!;
                final id = item['person_id']! as String;
                final links = await codes(id);
                expect(links, hasLength(1), reason: 'one link for $key');
                expect(item['link'], contains('/invite/${links.single}'));
                expect(item['performed'], contains('invite'), reason: '$item');
                expect(item['status'], 'done', reason: '$item');
              }
            },
          );

          test(
            'after repeated crashes keeps the progress of every earlier call',
            () async {
              final args = withOperation('twice');
              _failAfter = (s) => s == 'person';
              expectNotCompleted(await call(args));

              final second = <String>[];
              _failAfter = (s) {
                second.add(s);
                return s == 'note';
              };
              expectNotCompleted(await call(args));
              expect(second, ['invite', 'tags', 'note']);

              final third = <String>[];
              _failAfter = (s) {
                third.add(s);
                return false;
              };
              final items = byKey(await resume(args));
              expect(third, ['post', 'arrange']);
              expectDone(items, ['a', 'b', 'c']);
              expect(
                await count(
                  'SELECT count(*) FROM public.beacon '
                  'WHERE user_id = @owner AND description = @body',
                  {'body': postBody},
                ),
                1,
              );
              for (final s in _steps) {
                expect(await committed(s), isTrue, reason: s);
              }
              await expectSingleEffects(items);
            },
          );
        });

        group('A run whose lease expired', () {
          final pastLease =
              AgentOnboardingResume.lease + const Duration(seconds: 1);
          const wait = Duration(seconds: 20);

          // Awaits until [reached] completes; fails if [running] returns
          // first.
          Future<void> pausedAt(
            Completer<void> reached,
            Future<http.Response> running,
          ) async {
            final early = await Future.any<http.Response?>([
              reached.future.then((_) => null),
              running,
            ]).timeout(wait);
            expect(
              early,
              isNull,
              reason: 'the call returned before pausing: ${early?.body}',
            );
          }

          Future<int> drafts() => count(
            'SELECT count(*) FROM public.beacon '
            'WHERE user_id = @owner AND description = @body',
            {'body': postBody},
          );

          for (final pause in ['person', 'note']) {
            test(
              'and was taken over after its $pause step fails its stale holder instead of writing',
              () async {
                final reached = Completer<void>();
                final release = Completer<void>();
                _failAfter = (step) async {
                  if (step == pause && !reached.isCompleted) {
                    reached.complete();
                    await release.future;
                  }
                  return false;
                };
                final stale = call(withOperation('lease-a'));
                await pausedAt(reached, stale);

                _skew += pastLease;
                final taken = await resume(
                  withOperation('lease-b'),
                ).timeout(wait);
                final items = byKey(taken);
                expectDone(items, ['a', 'b', 'c']);
                expect((taken['post']! as JsonObject)['status'], 'draft');
                final settled = await effects();

                release.complete();
                expectNotCompleted(await stale.timeout(wait));
                expect(await effects(), settled, reason: 'stale holder wrote');
                for (final key in ['a', 'c']) {
                  expect(await phantomsNamed(key), 1, reason: key);
                  final id = items[key]!['person_id']! as String;
                  expect(await codes(id), hasLength(1), reason: key);
                }
                expect(await drafts(), 1);

                final finished = byKey(await resume(arguments(plan())));
                expectDone(finished, ['a', 'b', 'c']);
                await expectSingleEffects(finished);
              },
            );
          }

          test(
            'and was taken over does not let its stale holder release the new holder’s lease',
            () async {
              final reachedStale = Completer<void>();
              final releaseStale = Completer<void>();
              final reachedNew = Completer<void>();
              final releaseNew = Completer<void>();
              _failAfter = (step) async {
                if (!reachedStale.isCompleted) {
                  if (step == 'person') {
                    reachedStale.complete();
                    await releaseStale.future;
                  }
                } else if (!releaseStale.isCompleted &&
                    !reachedNew.isCompleted) {
                  // While the stale holder is paused, only the new holder
                  // reaches a step: pause it at its first one.
                  reachedNew.complete();
                  await releaseNew.future;
                }
                return false;
              };
              final stale = call(withOperation('lease-a'));
              await pausedAt(reachedStale, stale);

              _skew += pastLease;
              final holder = call(withOperation('lease-b'));
              await pausedAt(reachedNew, holder);

              releaseStale.complete();
              expectNotCompleted(await stale.timeout(wait));

              final during = await effects();
              final busy = byKey(
                await resume(withOperation('lease-c')).timeout(wait),
              );
              expect(busy.keys, unorderedEquals(['a', 'b', 'c']));
              for (final item in busy.values) {
                expect(item['status'], 'pending', reason: '$item');
                await expectCode(item, 'operation_in_progress');
              }
              expect(await effects(), during, reason: 'the third call waits');

              releaseNew.complete();
              final response = await holder.timeout(wait);
              final result = requireResult(response);
              expect(result['isError'], isNot(true), reason: response.body);
              final items = byKey(result['structuredContent']! as JsonObject);
              expectDone(items, ['a', 'b', 'c']);
              await expectSingleEffects(items);
            },
          );

          test('with no competing call still finishes the run', () async {
            final reached = Completer<void>();
            final release = Completer<void>();
            _failAfter = (step) async {
              if (step == 'person' && !reached.isCompleted) {
                reached.complete();
                await release.future;
              }
              return false;
            };
            final running = call(withOperation('lease-alone'));
            await pausedAt(reached, running);

            _skew += pastLease;
            release.complete();
            final response = await running.timeout(wait);
            final result = requireResult(response);
            expect(result['isError'], isNot(true), reason: response.body);
            final output = result['structuredContent']! as JsonObject;
            final items = byKey(output);
            expectDone(items, ['a', 'b', 'c']);
            expect((output['post']! as JsonObject)['status'], 'draft');
            await expectSingleEffects(items);
          });
        });

        test(
          'an unknown external draft outcome asks to check first, keeps the link and stores nothing of it',
          () async {
            final first = await completeRun();
            final a = first['a']!['person_id']! as String;
            final link = await codes(a);
            // The personal link and the private person as stored: Tentura
            // records no delivery, so neither may change.
            Future<List<String>> invitationState() => rows(
              'SELECT to_jsonb(i)::text FROM public.invitation i '
              'WHERE phantom_id = @id UNION ALL '
              'SELECT to_jsonb(p)::text FROM public.phantom p WHERE id = @id',
              {'id': a},
            );
            final stored = await invitationState();
            final external = {
              'key': 'gmail-draft-$_sentinel',
              'outcome': 'unknown',
            };
            _skew = _replayWindow;
            for (var attempt = 0; attempt < 2; attempt++) {
              final items = await report(plan(external: external));
              final item = items['a']!;
              expect(item['status'], isNot('done'), reason: '$item');
              await expectIntervention(item);
              expect(item['intervention'], _checkExternal, reason: '$item');
              expect(
                await interventionCodes(),
                containsAll([_checkExternal, 'person_unavailable', 'conflict']),
              );
              expect(item['link'], first['a']!['link']);
              expect(
                jsonEncode(item),
                isNot(
                  matches(
                    RegExp('"(sent|delivered)":true|:"(sent|delivered)"'),
                  ),
                ),
                reason: 'the invitation is not reported sent: $item',
              );
              expect(jsonEncode(item), isNot(contains(_sentinel)));
              expectDone(items, ['b', 'c']);
              expect(await codes(a), link);
              expect(await invitationState(), stored);
            }

            final tables = await api.oauth.query('''
SELECT table_schema, table_name FROM information_schema.tables
WHERE table_type = 'BASE TABLE'
  AND table_schema NOT IN ('pg_catalog', 'information_schema')
''');
            final holding = <String>[];
            for (final table in tables) {
              final name = '"${table[0]}"."${table[1]}"';
              final found = await api.oauth.query(
                'SELECT count(*) FROM $name t WHERE t::text LIKE @s',
                {'s': '%$_sentinel%'},
              );
              if ((found.single.single! as int) > 0) holding.add(name);
            }
            expect(holding, isEmpty, reason: 'external key persisted');
          },
        );

        test(
          'every intervention code in the output schema is explained in the RU and EN guides',
          () async {
            final codes = await interventionCodes();
            for (final language in ['en', 'ru']) {
              final guide = [
                for (final file in Directory(
                  'assets/agent_guide/$language',
                ).listSync())
                  if (file is File && file.path.endsWith('.md'))
                    file.readAsStringSync(),
              ].join('\n');
              for (final code in codes) {
                expect(guide, contains('`$code`'), reason: '$language: $code');
              }
              expect(guide, contains('`$_resume`'), reason: language);
            }
          },
        );
      });
    },
  );
}
