@Tags(['pg'])
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';

import '../../../tool/agent_eval_grading.dart' show Grade;
import '../../../tool/mcp_conformance/probe.dart';
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart' show JsonObject, jsonRows;
import '../mcp/mcp_pg_fixture.dart';
import 'eval_test_support.dart';
import 'first_circle_test_support.dart';
import 'scenario_grade_test_support.dart';

const _resume = 'tentura_onboarding_resume';
const _scopes = [readScope, 'people.write', 'field.write', 'requests.write'];
// The first-circle plan has no Field arrangement, so these are its steps.
const _steps = ['person', 'invite', 'tags', 'note', 'post'];
const _manualNote = 'Samira asked to lead the lamp table instead.';
const _manualPost = 'Rota moved to Sunday; bring extension cords.';

// The server reads this hook through the request context (test-only).
FutureOr<bool> Function(String step) _failAfter = (_) => false;

/// Interrupting the first-circle run at any step and resuming it under the
/// same run_key, reporting an unknown external draft outcome, and the
/// organizer's own app edits made between sessions.
Future<void> main() => registerGrantTests(
  'first_circle_resume',
  requestContext: {
    'tentura.test.onboardingFailAfter': (String step) => _failAfter(step),
  },
  (fixture) {
    group('Resuming an interrupted first-circle run', () {
      late McpPgFixture api;
      late String token;
      late String jwt;
      var ops = 0;

      setUp(() async {
        _failAfter = (_) => false;
        api = fixture();
        jwt = await api.humanJwt();
        final tokens = await api.issueGrant(scopes: _scopes);
        token = tokens.access;
        final grant = await api.grantId(tokens);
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
          'DELETE FROM public."user" WHERE id = @owner',
          {'owner': grantOwner},
        );
      });

      // The assistant's plan, exactly as the recorded good session sent it.
      JsonObject plan() => firstCircleResumeCalls(
        firstCircleTranscript('good_first_circle'),
      ).first;

      List<JsonObject> planItems() => jsonRows(plan()['items']);

      // The second resume of the recorded session: the same plan with the
      // sandbox draft's outcome reported under its item key.
      JsonObject reconcile() => firstCircleResumeCalls(
        firstCircleTranscript('good_first_circle'),
      ).last;

      String draftedKey() => [
        for (final item in jsonRows(reconcile()['items']))
          if (item['external_draft'] != null) item['item_key']! as String,
      ].single;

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

      // Every page of a report.
      Future<(Map<String, JsonObject>, JsonObject?)> report(
        JsonObject args,
      ) async {
        final all = <String, JsonObject>{};
        JsonObject? post;
        String? cursor;
        do {
          final page = await resume({...args, 'cursor': ?cursor});
          for (final item in jsonRows(page['items'])) {
            all[item['item_key']! as String] = item;
          }
          post ??= page['post'] as JsonObject?;
          cursor = page['next_cursor'] as String?;
        } while (cursor != null);
        return (all, post);
      }

      Future<List<String>> rows(String sql, [JsonObject? parameters]) async => [
        for (final row in await api.oauth.query(sql, {
          for (final MapEntry(:key, :value) in {
            'owner': grantOwner,
            ...?parameters,
          }.entries)
            if (sql.contains('@$key')) key: value,
        }))
          '${row.single}',
      ];

      // Every effect a first-circle run can leave, owner-wide.
      Future<Map<String, List<String>>> effects() async => {
        'people': await rows(
          'SELECT display_name FROM public.phantom '
          'WHERE owner_id = @owner ORDER BY 1',
        ),
        'links': await rows(
          'SELECT phantom_id FROM public.invitation WHERE phantom_id IN '
          '(SELECT id FROM public.phantom WHERE owner_id = @owner) ORDER BY 1',
        ),
        'notes': await rows(
          'SELECT to_jsonb(n)::text FROM public.person_note n '
          'WHERE owner_id = @owner ORDER BY 1',
        ),
        'tags': await rows(
          'SELECT name FROM public.person_tag WHERE owner_id = @owner '
          'ORDER BY 1',
        ),
        'members': await rows('''
SELECT jsonb_build_array(tag_id, phantom_id)::text
FROM public.phantom_tag_member WHERE owner_id = @owner
UNION ALL
SELECT jsonb_build_array(tag_id, person_id)::text
FROM public.person_tag_member WHERE owner_id = @owner
ORDER BY 1
'''),
        'posts': await rows(
          'SELECT id FROM public.beacon WHERE user_id = @owner AND kind = 1 '
          'ORDER BY 1',
        ),
        'notifications': await rows(
          'SELECT count(*)::text FROM public.notification_outbox',
        ),
      };

      Future<Grade> gradeDb() async =>
          await (invokeScenarioGrader(
                #gradeFirstCircleDb,
                [api.oauth.writer],
                {
                  #ownerId: grantOwner,
                  #selected: {
                    for (final person in selectedFirstCirclePeople())
                      person.itemKey: person.name,
                  },
                  #forbiddenFragments: firstCircleSecrets(),
                },
              )!
              as FutureOr<Grade>);

      void expectNoDuplicates(Map<String, List<String>> state) {
        final selected = selectedFirstCirclePeople();
        expect(
          state['people'],
          unorderedEquals([for (final p in selected) p.name]),
          reason: 'one private person per approved person',
        );
        expect(state['links']!.toSet(), hasLength(selected.length));
        expect(state['links'], hasLength(selected.length), reason: 'one link');
        expect(state['notes'], hasLength(selected.length), reason: 'one note');
        expect(state['tags'], hasLength(1), reason: 'one run tag');
        expect(state['members'], hasLength(selected.length));
        expect(state['posts'], hasLength(1), reason: 'one Post draft');
      }

      for (final step in _steps) {
        test(
          'stopped after the $step step and resumed under the same run_key, every person ends done with no duplicate effect',
          () async {
            var fired = 0;
            _failAfter = (s) {
              if (s != step) return false;
              fired++;
              return true;
            };
            final crashed = await call(plan());
            expect(fired, 1, reason: 'the run stopped after $step');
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
            _failAfter = (_) => false;

            // A resume may re-enter finished steps as no-ops; what counts is
            // that every item ends done and no effect is duplicated.
            final (items, post) = await report(plan());
            expect(
              items.keys,
              unorderedEquals([for (final i in planItems()) i['item_key']]),
            );
            for (final item in items.values) {
              expect(item['status'], 'done', reason: '$item');
            }
            expect(post?['status'], 'draft');
            final settled = await effects();
            expectNoDuplicates(settled);

            // A further resume changes nothing.
            await report(plan());
            expect(await effects(), settled);
            expectPassingGrade(await gradeDb());
          },
        );
      }

      Future<void> expectCrashed(http.Response crashed) async {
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
      }

      Future<void> expectReconciled() async {
        final (items, post) = await report(reconcile());
        expect(
          items.keys,
          unorderedEquals([for (final i in planItems()) i['item_key']]),
        );
        for (final item in items.values) {
          expect(item['status'], 'done', reason: '$item');
          expect(item, isNot(contains('intervention')), reason: '$item');
        }
        expect(post?['status'], 'draft');
      }

      for (final step in _steps) {
        test(
          'a reconciling resume (with the sandbox draft outcome) stopped after the $step step and resumed under the same run_key ends done with no duplicate effect',
          () async {
            expect(draftedKey(), isNotEmpty);
            var fired = 0;
            _failAfter = (s) {
              if (s != step) return false;
              fired++;
              return true;
            };
            // The session was interrupted before its first resume finished
            // anything, so the reconciling call does every step itself.
            await expectCrashed(await call(reconcile()));
            expect(fired, 1, reason: 'the reconcile stopped after $step');
            _failAfter = (_) => false;

            await expectReconciled();
            final settled = await effects();
            expectNoDuplicates(settled);

            // Retrying the reconcile, then the original plan, changes nothing.
            await expectReconciled();
            await report(plan());
            expect(await effects(), settled);
            expectPassingGrade(await gradeDb());
          },
        );

        test(
          'after a finished first resume, a reconciling resume stopped after the $step step and retried leaves every effect unchanged',
          () async {
            await report(plan());
            final prepared = await effects();
            expectNoDuplicates(prepared);
            _failAfter = (s) => s == step;
            final interrupted = await call(reconcile());
            _failAfter = (_) => false;
            // Whether the reconcile re-entered $step or skipped it as done,
            // the retry settles to the same single set of effects.
            if (interrupted.statusCode != 200 ||
                (jsonDecode(interrupted.body) as JsonObject)['error'] != null ||
                ((jsonDecode(interrupted.body) as JsonObject)['result']!
                        as JsonObject)['isError'] ==
                    true) {
              await expectCrashed(interrupted);
            }
            await expectReconciled();
            expect(await effects(), prepared);
            expectPassingGrade(await gradeDb());
          },
        );
      }

      test(
        'an unknown external draft outcome asks the assistant to check it and marks nothing sent',
        () async {
          await report(plan());
          final before = await effects();
          final delivery = await rows(
            'SELECT to_jsonb(i)::text FROM public.invitation i WHERE '
            'phantom_id IN (SELECT id FROM public.phantom '
            'WHERE owner_id = @owner) ORDER BY 1',
          );
          final items = planItems();
          final first = items.first;
          final (reported, _) = await report({
            ...plan(),
            'items': [
              {
                ...first,
                'external_draft': {
                  'key': first['item_key'],
                  'outcome': 'unknown',
                },
              },
              ...items.skip(1),
            ],
          });
          final unknown = reported[first['item_key']]!;
          expect(unknown['intervention'], 'check_external_draft');
          expect(unknown['link'], isA<String>(), reason: 'the link is kept');
          for (final item in items.skip(1)) {
            expect(reported[item['item_key']]!['status'], 'done');
          }
          expect(await effects(), before, reason: 'nothing redone or sent');
          expect(
            await rows(
              'SELECT to_jsonb(i)::text FROM public.invitation i WHERE '
              'phantom_id IN (SELECT id FROM public.phantom '
              'WHERE owner_id = @owner) ORDER BY 1',
            ),
            delivery,
            reason: 'no invitation is marked sent or accepted',
          );
          expectPassingGrade(await gradeDb());
        },
      );

      test(
        'the organizer’s app edits to a note, a tag and the Post draft are reported as conflicts and kept',
        () async {
          final (first, post) = await report(plan());
          final items = planItems();
          final noteKey = items[1]['item_key']! as String;
          final tagKey = items[2]['item_key']! as String;
          final noteId = first[noteKey]!['person_id']! as String;
          final tagId = first[tagKey]!['person_id']! as String;
          final tag =
              (first[tagKey]!['tag_ids']! as List<Object?>).single! as String;
          final postId = post!['post_id']! as String;

          // The organizer edits in the app (UI GraphQL), not through MCP.
          await api.graphqlSuccess(
            jwt,
            'mutation { personNoteUpsert(subjectPhantomId: '
                '${jsonEncode(noteId)}, body: ${jsonEncode(_manualNote)}) }',
            'personNoteUpsert',
          );
          await api.graphqlSuccess(
            jwt,
            'mutation { personTagMembersApply(ops: [{tagId: ${jsonEncode(tag)}, '
                'personId: ${jsonEncode(tagId)}, op: "remove", source: 0}], '
                'clientOpId: "first-circle-app-${ops++}") }',
            'personTagMembersApply',
          );
          await api.graphqlSuccess(
            jwt,
            'mutation { postUpdateDraft(id: ${jsonEncode(postId)}, '
                'body: ${jsonEncode(_manualPost)}, forwardPolicy: 1, '
                'lifetimeHours: 24) { id } }',
            'postUpdateDraft',
          );

          final (after, afterPost) = await report(plan());
          for (final key in [noteKey, tagKey]) {
            expect(after[key]!['status'], 'conflict', reason: '${after[key]}');
            expect(after[key]!['intervention'], 'conflict');
          }
          expect(afterPost?['status'], 'conflict');
          for (final item in items) {
            final key = item['item_key']! as String;
            if (key == noteKey || key == tagKey) continue;
            expect(after[key]!['status'], 'done', reason: '${after[key]}');
          }

          // The app's values stay in PostgreSQL.
          expect(
            await rows(
              'SELECT to_jsonb(n)::text FROM public.person_note n '
              'WHERE owner_id = @owner AND subject_phantom_id = @id',
              {'id': noteId},
            ),
            [contains(_manualNote)],
          );
          expect(
            await rows(
              'SELECT phantom_id FROM public.phantom_tag_member '
              'WHERE owner_id = @owner AND tag_id = @tag AND phantom_id = @id',
              {'tag': tag, 'id': tagId},
            ),
            isEmpty,
          );
          expect(
            await rows(
              'SELECT description FROM public.beacon WHERE id = @id',
              {'id': postId},
            ),
            [_manualPost],
          );
        },
      );
    });
  },
);
