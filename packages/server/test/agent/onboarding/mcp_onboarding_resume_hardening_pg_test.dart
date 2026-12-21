@Timeout(Duration(minutes: 4))
@Tags(['pg'])
library;

import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart' show Sql;
import 'package:test/test.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/disposable_pg_target.dart';
import '../evals/first_circle_test_support.dart';
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart' show JsonObject, jsonRows;
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';

const _resume = 'tentura_onboarding_resume';
const _scopes = [readScope, 'people.write', 'field.write', 'requests.write'];
const _fullTag = 'Repair cafe rota';

// The server reads this hook through the request context (test-only).
FutureOr<bool> Function(String step) _failAfter = (_) => false;

/// Edge cases of the onboarding resume tool that the main resume suite does
/// not reach: replaying a finished run, what the audit stores, a live link at
/// the daily cap, a Post body with trailing whitespace and a full tag.
Future<void> main() => registerGrantTests(
  'onboarding_resume_hardening',
  requestContext: {
    'tentura.test.onboardingFailAfter': (String step) => _failAfter(step),
  },
  (fixture) {
    group('Onboarding resume edge cases', () {
      late McpPgFixture api;
      late String token;
      late String grant;

      setUp(() async {
        _failAfter = (_) => false;
        api = fixture();
        final tokens = await api.issueGrant(scopes: _scopes);
        token = tokens.access;
        grant = await api.grantId(tokens);
        await ConfirmationPgFixture(
          api.oauth,
        ).setMode((id: grant, token: token), AgentConfirmMode.negativeOnly);
      });

      tearDown(() async {
        _failAfter = (_) => false;
        await api.oauth.query(
          'DELETE FROM public.beacon WHERE user_id = @owner',
          {'owner': grantOwner},
        );
        await api.oauth.query(
          'DELETE FROM public.person_tag WHERE owner_id = @owner',
          {'owner': grantOwner},
        );
        await api.oauth.query(
          'DELETE FROM public."user" WHERE id LIKE \'Uhardfull%\'',
        );
        await api.oauth.query(
          'DELETE FROM public."user" WHERE id = @owner',
          {'owner': grantOwner},
        );
      });

      JsonObject plan() => firstCircleResumeCalls(
        firstCircleTranscript('good_first_circle'),
      ).first;

      Future<http.Response> call(JsonObject args) => api.probe.post(
        'tools/call',
        token: token,
        revision: '2025-11-25',
        params: {'name': _resume, 'arguments': args},
      );

      Future<JsonObject> resume(JsonObject args) async {
        final response = await call(args);
        final result = requireResult(response);
        expect(result['isError'], isNot(true), reason: response.body);
        return result['structuredContent']! as JsonObject;
      }

      Future<JsonObject> outputSchema() async {
        final tools = listedMcpTools(await listMcpTools(api.probe, token));
        return tools.singleWhere(
              (tool) => tool['name'] == _resume,
            )['outputSchema']!
            as JsonObject;
      }

      List<Object?> findCodeSchemas(Object? node) => switch (node) {
        final Map<dynamic, dynamic> map => [
          if (map['properties'] case final Map<dynamic, dynamic> props
              when props.containsKey('code'))
            props['code'],
          for (final value in map.values) ...findCodeSchemas(value),
        ],
        final List<dynamic> list => [
          for (final value in list) ...findCodeSchemas(value),
        ],
        _ => const [],
      };

      Set<Object?> enumValues(Object? node) => switch (node) {
        final Map<dynamic, dynamic> map => {
          if (map['enum'] case final List<dynamic> values) ...values,
          if (map.containsKey('const')) map['const'],
          for (final value in map.values) ...enumValues(value),
        },
        final List<dynamic> list => {
          for (final value in list) ...enumValues(value),
        },
        _ => const {},
      };

      Map<String, JsonObject> byKey(JsonObject page) => {
        for (final item in jsonRows(page['items']))
          item['item_key']! as String: item,
      };

      Future<List<Object?>> column(String sql, [JsonObject? values]) async => [
        for (final row in await api.oauth.query(sql, {
          'owner': grantOwner,
          ...?values,
        }))
          row.first,
      ];

      Future<Map<String, int>> counts() async => {
        for (final (name, table, where) in const [
          ('phantoms', 'phantom', 'owner_id = @owner'),
          (
            'invitations',
            'invitation',
            'phantom_id IN (SELECT id FROM public.phantom '
                'WHERE owner_id = @owner)',
          ),
          ('notes', 'person_note', 'owner_id = @owner'),
          ('tags', 'person_tag', 'owner_id = @owner'),
          ('members', 'phantom_tag_member', 'owner_id = @owner'),
          ('posts', 'beacon', 'user_id = @owner AND kind = 1'),
        ])
          name:
              (await column(
                    'SELECT count(*)::int FROM public.$table WHERE $where',
                  )).single!
                  as int,
      };

      Future<int> budgetUnits() async =>
          (await api.oauth.query(
                'SELECT coalesce(sum(units), 0)::bigint '
                'FROM public.agent_budget_usage WHERE grant_id = @grant::uuid',
                {'grant': grant},
              )).single.first!
              as int;

      // A completed operation can have pending items. Verify the replay
      // starts from a done operation, not a released or expired lease.
      Future<int> completedFence(JsonObject args) async {
        final row = (await api.oauth.query(
          'SELECT state, fence FROM public.agent_operation '
          'WHERE grant_id = @grant::uuid AND tool = @tool AND operation_id = @op',
          {'grant': grant, 'tool': _resume, 'op': args['operation_id']},
        )).single;
        expect(row.first, 'done');
        return row.last! as int;
      }

      test(
        'replaying a completed operation returns the pending invitation without a stale fence',
        () async {
          final jwt = await api.humanJwt();
          Future<void> setBudget(int units) async {
            await api.expectMutationSuccess(
              jwt,
              updateGrant(
                grant,
                _scopes,
                version: await api.grantVersion(jwt, grant),
                budget: units,
              ),
              'agentGrantUpdate',
            );
          }

          await setBudget(1);
          final used = await resume({
            'operation_id': 'prepare-first',
            'run_key': 'first-link',
            'items': [
              {'item_key': 'host', 'name': 'Samira Okafor', 'invite': true},
            ],
          });
          expect(byKey(used)['host']!['link'], isNotEmpty);
          expect(await budgetUnits(), 1);
          const args = {
            'operation_id': 'prepare-at-cap',
            'run_key': 'at-cap',
            'items': [
              {'item_key': 'helper', 'name': 'Riley Novak', 'invite': true},
            ],
          };
          final first = byKey(await resume(args))['helper']!;
          expect(first['code'], 'rate_limited');
          expect(first['status'], 'pending');
          expect(first['person_id'], isNotEmpty);
          final fence = await completedFence(args);
          // Make a link possible again: only a fresh operation may create it.
          await setBudget(2);
          final before = await counts();
          final response = await call(args);
          final result = requireResult(response);
          final report = result['structuredContent']! as JsonObject;
          expect(report['code'], isNot('stale_fence'), reason: response.body);
          expect(result['isError'], isNot(true), reason: response.body);
          expect(await completedFence(args), fence);
          final replay = byKey(report)['helper']!;
          expect(replay['person_id'], first['person_id']);
          expect(replay['status'], 'pending');
          expect(replay['link'], isNull);
          expect(await counts(), before);
          expect(await budgetUnits(), 1);
          final fresh = await resume({...args, 'operation_id': 'after-cap'});
          expect(byKey(fresh)['helper']!['link'], isNotEmpty);
          expect(await budgetUnits(), 2);
        },
      );

      test(
        'replay leaves a deferred Field arrangement for a fresh operation',
        () async {
          const args = {
            'operation_id': 'arrange-group',
            'run_key': 'group',
            'arrange': true,
            'items': [
              {
                'item_key': 'helper',
                'name': 'Riley Novak',
                'tags': ['Helpers'],
              },
            ],
          };
          final first = byKey(await resume(args))['helper']!;
          expect(first['performed'], contains('arrange'));
          // Recreate the checkpoint left by a Field conflict: person and tags
          // committed, operation complete, no successful placement recorded.
          await api.oauth.writer.executeWithOwnerScopes(
            [grantOwner],
            Sql.named(
              'UPDATE public.agent_onboarding_item '
              'SET arranged = false, anchor_x = NULL, anchor_y = NULL '
              'WHERE owner_id = @owner AND person_id = @person',
            ),
            parameters: {'owner': grantOwner, 'person': first['person_id']},
          );
          Future<List<Object?>> history() => column(
            'SELECT id FROM public.constellation_layout_snapshot '
            'WHERE viewer_id = @owner ORDER BY id',
          );
          final before = await history();
          final fence = await completedFence(args);
          final replay = byKey(await resume(args))['helper']!;
          expect(await completedFence(args), fence);
          expect(
            await history(),
            before,
            reason: 'Replay must not change Field history',
          );
          expect(replay['performed'], isNot(contains('arrange')));
          expect(replay['status'], 'pending');
          final fresh = await resume({
            ...args,
            'operation_id': 'retry-arrange',
          });
          expect(byKey(fresh)['helper']!['performed'], contains('arrange'));
        },
      );

      test(
        'an oversized note append preserves the original and saves later notes',
        () async {
          final original = 'a' * 4000;
          final seed = await resume({
            'operation_id': 'original-note',
            'run_key': 'original',
            'items': [
              {'item_key': 'first', 'name': 'Riley Novak', 'note': original},
            ],
          });
          final id = byKey(seed)['first']!['person_id'];
          expect(id, isNotEmpty);
          Future<List<Object?>> notes() => column(
            'SELECT body FROM public.person_note WHERE owner_id = @owner',
          );
          expect(await notes(), [original]);
          final items = byKey(
            await resume({
              'operation_id': 'append-notes',
              'run_key': 'append',
              'items': [
                {'item_key': 'first', 'person_id': id, 'note': 'More'},
                {
                  'item_key': 'second',
                  'name': 'Samira Okafor',
                  'note': 'New note',
                },
              ],
            }),
          );
          // A size limit is a refusal, not an edit by the owner (conflict).
          expect(items['first']!['status'], 'pending');
          expect(items['first']!['code'], 'cap_reached');
          expect(items['first']!['performed'], isNot(contains('note')));
          expect(items['second']!['status'], 'done');
          expect(items['second']!['performed'], contains('note'));
          expect(await notes(), unorderedEquals([original, 'New note']));
        },
      );

      test(
        'a retry of a finished run with the same operation_id returns the full report and changes nothing',
        () async {
          final args = {...plan(), 'operation_id': 'finished-run-retry'};
          final first = await resume(args);
          final before = await counts();
          final firstItems = byKey(first);
          expect(firstItems, isNotEmpty);

          final retry = await resume(args);

          final schema = await outputSchema();
          final required = (schema['required']! as List).cast<String>();
          expect(required, containsAll(['run_key', 'items']));
          for (final field in required) {
            expect(retry, contains(field), reason: 'required: $field');
          }
          final itemSchema =
              ((schema['properties']! as JsonObject)['items']!
                      as JsonObject)['items']!
                  as JsonObject;
          for (final item in jsonRows(retry['items'])) {
            for (final field in (itemSchema['required']! as List)) {
              expect(item, contains(field), reason: '$field in $item');
            }
          }
          expect(retry['run_key'], plan()['run_key']);
          expect(retry['revision'], isA<String>());
          expect(
            retry['unchanged'],
            isA<int>().having((n) => n, 'n', greaterThanOrEqualTo(0)),
          );
          final replayed = byKey(retry);
          expect(replayed.keys, unorderedEquals(firstItems.keys));
          for (final MapEntry(:key, :value) in firstItems.entries) {
            expect(replayed[key]!['status'], value['status'], reason: key);
          }
          expect(await counts(), before);
        },
      );

      test(
        'the audit of a prepared personal link does not store the invitation code',
        () async {
          final report = await resume({
            ...plan(),
            'operation_id': 'audit-without-code',
          });

          // Whatever identifies the redeemable link (the invitation row id
          // and the last path segment of the returned link) must not be audited.
          final stored = (await column(
            'SELECT id FROM public.invitation WHERE phantom_id IN '
            '(SELECT id FROM public.phantom WHERE owner_id = @owner)',
          )).cast<String>();
          final linked = [
            for (final item in jsonRows(report['items']))
              if (item['link'] case final String link)
                Uri.parse(link).pathSegments.last,
          ];
          expect(stored, isNotEmpty);
          expect(linked, isNotEmpty);
          final audited = await api.oauth.query(
            'SELECT entity_kind, entity_id FROM public.agent_operation_effect '
            'WHERE grant_id = @grant::uuid AND operation_id = @op',
            {'grant': grant, 'op': 'audit-without-code'},
          );
          expect(
            [
              for (final row in audited)
                if (row.first == 'invitation') row.last,
            ],
            isNotEmpty,
            reason: 'the invitation effect row stays',
          );
          final forbidden = {...stored, ...linked};
          for (final row in audited) {
            expect(forbidden, isNot(contains(row.last)), reason: '$row');
          }
        },
      );

      test(
        'an existing live link is returned at the daily cap without using budget',
        () async {
          var fired = false;
          _failAfter = (step) {
            if (step != 'person' || fired) return false;
            return fired = true;
          };
          await call(plan());
          expect(fired, isTrue, reason: 'the run stopped after the people');
          _failAfter = (_) => false;

          final phantoms = (await column(
            'SELECT id FROM public.phantom WHERE owner_id = @owner',
          )).cast<String>();
          expect(phantoms, isNotEmpty);
          for (final id in phantoms) {
            await getIt<PhantomCase>().saveInvite(
              ownerId: grantOwner,
              id: id,
              rotate: false,
            );
          }
          await api.oauth.query(
            'UPDATE public.agent_grant '
            'SET policy = policy || \'{"daily_outward_budget":3}\'::jsonb '
            'WHERE id = @grant::uuid',
            {'grant': grant},
          );
          await api.oauth.query(
            'INSERT INTO public.agent_budget_usage (grant_id, utc_day, units) '
            "VALUES (@grant::uuid, (now() AT TIME ZONE 'UTC')::date, 3) "
            'ON CONFLICT (grant_id, utc_day) DO UPDATE SET units = 3',
            {'grant': grant},
          );
          final before = await budgetUnits();

          final report = await resume(plan());

          final wanted = {
            for (final item in plan()['items']! as List)
              if ((item! as JsonObject)['invite'] == true)
                (item as JsonObject)['item_key']! as String,
          };
          expect(wanted, isNotEmpty);
          for (final item in byKey(report).values) {
            expect(item['code'], isNot('rate_limited'), reason: '$item');
            if (wanted.contains(item['item_key'])) {
              expect(item['link'], isA<String>(), reason: '$item');
            }
          }
          expect(await budgetUnits(), before);
        },
      );

      test(
        'a Post body ending in a newline is not reported as an owner edit on resume',
        () async {
          final args = {
            ...plan(),
            'post': {'body': 'Hello circle\n'},
          };
          final first = await resume({...args, 'operation_id': 'post-first'});
          expect((first['post']! as JsonObject)['status'], 'draft');

          // A new operation_id with the same run_key is a real resume, not a
          // replay of the finished operation.
          final again = await resume({...args, 'operation_id': 'post-second'});

          final post = again['post']! as JsonObject;
          expect(post['status'], 'draft', reason: '$post');
          expect(post, isNot(contains('intervention')));
          expect(post, isNot(contains('reason')));
          expect(post.toString().toLowerCase(), isNot(contains('conflict')));
          expect(post.toString(), isNot(contains('postEdited')));
          expect(post.toString().toLowerCase(), isNot(contains('post_edited')));
          for (final item in jsonRows(again['items'])) {
            expect(item.toString(), isNot(contains('postEdited')));
            expect(item['intervention'], isNull, reason: '$item');
          }
        },
      );

      test(
        'a full tag refuses its people one by one while their other steps finish',
        () async {
          await api.oauth.query(
            'INSERT INTO public."user" (id, display_name, public_key) '
            "SELECT 'Uhardfull' || lpad(i::text, 6, '0'), 'bulk', "
            "'hardfull' || i::text FROM generate_series(1, 1000) AS s(i)",
          );
          await api.oauth.writer.executeWithOwnerScopes(
            [grantOwner],
            Sql.named(
              'INSERT INTO public.person_tag (id, owner_id, name, glyph, color, ord) '
              "VALUES ('hardfull-tag', @owner, @name, 'T', 0, 1)",
            ),
            parameters: {'owner': grantOwner, 'name': _fullTag},
          );
          await api.oauth.writer.executeWithOwnerScopes(
            [grantOwner],
            Sql.named(
              'INSERT INTO public.person_tag_member '
              '(tag_id, owner_id, person_id, source) '
              "SELECT 'hardfull-tag', @owner, 'Uhardfull' || "
              "lpad(i::text, 6, '0'), 0 FROM generate_series(1, 1000) AS s(i)",
            ),
            parameters: {'owner': grantOwner},
          );

          JsonObject person(String key, String name, {required bool tagged}) =>
              {
                'item_key': key,
                'name': name,
                'invite': true,
                'tags': [if (tagged) _fullTag],
                'note': 'Note for $name',
              };
          final report = await resume({
            'run_key': 'full-tag-run',
            'items': [
              person('ft-01', 'Riley Novak', tagged: true),
              person('ft-02', 'Samira Okafor', tagged: true),
              person('ft-03', 'Tomas Lindqvist', tagged: false),
            ],
          });

          final allowed = enumValues(
            findCodeSchemas(await outputSchema()),
          );
          expect(allowed, isNotEmpty, reason: 'the schema lists item codes');
          final items = byKey(report);
          for (final key in ['ft-01', 'ft-02']) {
            expect(allowed, contains(items[key]!['code']), reason: '$items');
            expect(items[key]!['performed'], isNot(contains('tags')));
          }
          expect(
            items['ft-03']!['status'],
            'done',
            reason: '${items['ft-03']}',
          );
          expect(items['ft-03'], isNot(contains('code')));
          expect(
            (await counts())['notes'],
            3,
            reason: 'every person still gets their note',
          );
          expect(
            (await column(
              'SELECT count(*)::int FROM public.person_tag_member '
              "WHERE tag_id = 'hardfull-tag' AND owner_id = @owner",
            )).single,
            1000,
          );
        },
      );
    });
  },
);
