@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../requests/mcp_fact_copy_save_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart';
import 'mcp_transport_fixture.dart';

const _evidence = 'packages/server/test/agent/parity/f03_pg_test.dart';
const _limitCode = 'saved_fact_limit_reached';
String _scope(String tool) =>
    tool == savedFacts ? 'tentura.read' : 'discussions.write';

Future<void> main() async {
  for (final MapEntry(key: id, value: tool) in copySaveActions.entries) {
    test(
      '$id has full scoped coverage, executable evidence and no remaining gap',
      () {
        final inventory = readInventory();
        final row = rowById(inventory, id);
        final scope = _scope(tool);
        expect(row['status'], 'full');
        expect(row['testPath'], _evidence);
        expect(File('$repoRoot/$_evidence').existsSync(), isTrue);
        expect(names(row, 'tools'), contains(tool));
        expect(row['authorization'], contains(scope));
        expect(names(row, 'visibleUnder'), containsAll(['full', scope]));
        final descriptor = actionDescriptors(inventory)[tool];
        expect(descriptor, containsPair('scopes', [scope]));
        final kind = switch (tool) {
          copyFact => 'outward',
          savedFacts => 'read',
          _ => 'private',
        };
        expect(descriptor, containsPair('kind', kind));
        if (tool == saveFact) {
          expect(documentedReasonCodes(inventory), contains(_limitCode));
          expect(descriptor, containsPair('reasonCodes', contains(_limitCode)));
        }
        final report = coverageArtifact('md');
        expect(report, contains(_evidence));
        expect(
          report.split('\n'),
          contains(
            allOf(contains('`$id` full'), contains(tool), contains(scope)),
          ),
        );
        final missing = report
            .split('## Missing work')
            .last
            .split('\n## ')
            .first;
        expect(missing, isNot(contains('`$id`')));
      },
    );
  }
  for (final language in ['en', 'ru']) {
    test(
      '$language Request guide explains private saves, unavailable pointers, duplicates and independent copies',
      () {
        final guide = File(
          'assets/agent_guide/$language/requests.md',
        ).readAsStringSync();
        for (final name in copySaveActions.values) {
          expect(guide, matches(RegExp('\\b$name\\b')), reason: name);
        }
        final english = language == 'en';
        final paragraphs = guide
            .replaceAll(RegExp('[`*"]'), '')
            .split(RegExp(r'\n\s*\n|\n(?=- )'))
            .map((p) => p.replaceAll(RegExp(r'\s+'), ' '));
        // Match the exact code and all parts of its explanation together.
        // Strip the code first: "saved" and "limit" in the name don't count.
        void explains(String code, List<String> claims) {
          final marker = RegExp('\\b$code\\b');
          expect(
            paragraphs
                .where((p) => p.contains(marker))
                .map(
                  (p) => p.replaceAll(marker, ''),
                ),
            contains(
              allOf([
                for (final claim in claims)
                  matches(RegExp(claim, caseSensitive: false)),
              ]),
            ),
            reason: 'Explain $code in one $language paragraph',
          );
        }

        explains(
          'alreadyThere',
          english
              ? [
                  'existing copy|same copy|copy already exists|already (?:a copy|copied)|previous copy',
                  'returns?|reuse|use (?:the )?(?:existing|same)|get (?:the )?(?:existing|same)',
                ]
              : [
                  r'(?:существующ|имеющ|прежн|ту же|уже создан)\S* копи|копи\S* уже (?:есть|существ|создан)|уже (?:есть копи|скопирован)',
                  'верн[её]|возвращ|используй|получите',
                ],
        );
        explains(
          _limitCode,
          english
              ? [
                  r'\bsaved (?:facts?|list|items?|entries|slots?)\b|\blist of saved\b',
                  r'\b(?:is |are )?(?:full|at capacity)\b|(?:reached|hit) (?:the )?(?:200[- ](?:fact )?)?(?:limit|cap|maximum)|(?:limit|cap|maximum) (?:of 200 )?(?:is )?reached|already (?:have |saved )?200\b',
                ]
              : [
                  r'сохран[её]нн\S* (?:факт|запис)|список сохран[её]нн|в сохран[её]нн',
                  r'заполнен|переполнен|(?:лимит|предел|максимум).{0,35}(?:достигнут|исчерпан)|(?:достиг|исчерп)\S* .{0,15}(?:лимит|предел|максимум)|уже (?:сохранено )?200',
                ],
        );
        explains(
          r'available\s*[:=]\s*false',
          english
              ? [
                  r'\b(?:saved|pointer|entry|row|factCardId)\b',
                  'unavailable|inaccessible|no longer (?:visible|readable|accessible)|cannot (?:read|see)|only (?:its |the )?(?:id|factCardId)',
                  '(?:no|without (?:a |the )?) ?reason|reason (?:is )?(?:not|hidden|withheld|omitted|unknown)|do not (?:infer|guess) why|does not (?:say|tell you|reveal) why',
                ]
              : [
                  'сохран[её]нн|указател|строк|запис|factCardId',
                  'недоступ|больше не вид|нет доступа|только (?:id|идентификатор|factCardId)',
                  r'без (?:указания |объяснения )?причин|причин\S* (?:не |скрыт)|не (?:указ|раскрыв|сообщ|показ|угадыв|делайте вывод)\S*.{0,25}причин',
                ],
        );
        // The origin and destination lookup tools also discuss copies.
        // Require the copy action itself, and a sentence about its snapshot.
        final copyAction = RegExp('\\b$copyFact\\b');
        final sentences = paragraphs
            .where((p) => p.contains(copyAction))
            .expand((p) => p.split(RegExp('[.!?]')));
        final snapshot = english
            ? [
                r'\b(?:copy|copies|snapshot|tentura_fact_copy)\b',
                r'\b(?:source|original)\b',
                r'(?:does not|do not|never|will not|won’t|won\x27t) (?:follow|track|update|change|sync|propagate|affect|alter|reflect|carry over)|(?:not|never) (?:updated|linked|synced|kept in sync|reflected|propagated|affected)|independent (?:of|from)',
              ]
            : [
                'копи|снимок|tentura_fact_copy',
                'источник|исходн|оригинал',
                r'не (?:след|синхрон|обновля|меня|влия|отража|перено|связан|изменя|затрагива|завис)|независим\S* от',
              ];
        expect(
          sentences,
          contains(
            allOf([
              for (final claim in snapshot)
                matches(RegExp(claim, caseSensitive: false)),
            ]),
          ),
          reason: 'Explain why changes to the source do not update a copy',
        );
      },
    );
  }

  await McpPgFixture.register('fact_transfer_schemas', (fixture) {
    for (final scope in ['tentura.read', 'discussions.write']) {
      test(
        '$scope exposes exactly the permitted copy and save tools as non-destructive',
        () async {
          final api = fixture();
          final token = (await api.issue(scopes: [scope])).access;
          final tools = listedMcpTools(await listMcpTools(api.probe, token));
          for (final name in copySaveActions.values) {
            final matches = tools.where((tool) => tool['name'] == name);
            if (_scope(name) != scope) {
              expect(matches, isEmpty, reason: name);
              if (name == savedFacts) {
                expectMcpScopeDenial(
                  await callPeopleReadTool(api, token, name),
                  'tentura.read',
                );
              }
              continue;
            }
            expect(matches, hasLength(1), reason: name);
            expect(matches.single['securitySchemes'], [
              containsPair('scopes', [scope]),
            ]);
            expect(
              matches.single['annotations'],
              allOf(
                containsPair('destructiveHint', false),
                containsPair('readOnlyHint', name == savedFacts),
              ),
            );
          }
        },
      );
    }
    test(
      'live tool schemas match the published snapshot without changing earlier inputs or outputs',
      () async {
        final api = fixture();
        final token = (await api.issue(scopes: authorizeScopes)).access;
        final tools = listedMcpTools(await listMcpTools(api.probe, token));
        final live = {for (final entry in tools) entry['name']: entry};
        final frozen =
            (jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
                    as JsonObject)['tools']!
                as JsonObject;
        final earlier = _priorNames
            .trim()
            .split(RegExp(r'\s+'))
            .map((n) => 'tentura_$n');
        final schemas = <String, JsonObject>{};
        for (final name in [...copySaveActions.values, ...earlier]) {
          expect(live, contains(name));
          expect(frozen, contains(name));
          final snapshot = frozen[name]! as JsonObject;
          schemas[name] = {};
          for (final field in ['inputSchema', 'outputSchema']) {
            expect(
              live[name]![field],
              isA<JsonObject>(),
              reason: '$name $field',
            );
            expect(live[name]![field], snapshot[field], reason: '$name $field');
            schemas[name]![field] = snapshot[field];
          }
        }
        final prior = {for (final name in earlier) name: schemas[name]};
        expect(
          sha256.convert(utf8.encode(jsonEncode(_canonical(prior)))).toString(),
          'a5a6211c1e1518bdd3f0236d9b35b3cdd86c6dbb0e70bd454ffdebd7e84d9b5a',
          reason: 'A prior public input or output changed',
        );
        for (final name in copySaveActions.values) {
          final input = schemas[name]!['inputSchema']! as JsonObject;
          final properties = input['properties']! as JsonObject;
          if (name == savedFacts) {
            expect(properties.keys, containsAll(['cursor', 'limit']));
            expect(
              properties['limit'],
              allOf(containsPair('minimum', 1), containsPair('maximum', 100)),
            );
          } else {
            expect(
              input['required'],
              unorderedEquals([
                'operation_id',
                'fact_id',
                if (name != unsaveFact) 'request_id',
              ]),
            );
            if (name == copyFact) expect(properties, contains('confirm'));
          }
        }
      },
    );
  });

  test(
    'the live coverage audit accepts full copy and saved Fact coverage',
    () async {
      expect(coverageArtifact('md'), contains(_evidence));
      expectAccepted(await checkCoverage(), 'Fact copy and save coverage');
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}

Object? _canonical(Object? value) => switch (value) {
  final JsonObject map => {
    for (final key in map.keys.toList()..sort()) key: _canonical(map[key]),
  },
  final List<Object?> items => items.map(_canonical).toList(),
  _ => value,
};

// Keep the compatibility check independent of future tool additions.
const _priorNames = '''
attachment_read attention attention_ack author_invite_accept
author_invite_create author_invite_decline author_invite_revert_decline
author_invite_withdraw block candidate_assess cant_help
capability_set_viewer_visible commitment_release connect contact_delete
contacts_check contacts_list context_add context_delete contexts_list
coordination_response_set disconnect discussion_act discussion_attach
discussion_delete discussion_post discussion_read discussion_watermarks
fact_attachment_add fact_copy_destinations fact_correct fact_get fact_origin
fact_pin fact_remove fact_restore fact_revisions fact_search
fact_set_visibility facts_list field_acknowledge_new field_anchors
field_anchors_apply field_anchors_reset field_arrange field_favourite_restore
field_get field_hidden_items field_hide field_pin field_requests field_restore
field_search field_snapshot_save field_snapshots field_tag_magnet_remove
field_tag_magnet_upsert field_tag_magnets field_unhide field_unpin
forward_mark_read forwarding_open guide help_offers invitation_accept
invitation_create invitation_delete invitation_get invitation_update
invitations_list invite_genealogy invite_genealogy_children
invite_prompt_states invite_seed_prompt_answer invite_seed_prompt_skip
invites_prepare joiner_review joiner_review_acknowledge member_remove
my_author_invites my_help_offer network_changes network_statistics
offer_accept offer_decline offer_decline_remaining offer_help
offer_role_label_set offer_withdraw offered_forward_cancel
offered_forward_confirm onboarding_resume overview participant_room_access
people_add people_context people_list person_auto_tag_members
person_auto_tag_pref_set person_auto_tags person_explain_reachability
person_field_items person_get person_mutual_trust person_note_delete
person_note_search person_photo_delete person_private_labels
person_private_labels_set person_relationships person_remove person_tag_create
person_tag_delete person_tag_evidence person_tag_members_apply
person_tag_memberships person_tag_restore person_tag_suggestion_record
person_tag_suggestion_state person_tag_update person_tags_of person_update
phantom_add_to_my_map phantom_hidden_entries phantom_hide phantom_hint_dismiss
phantom_invite_from_shared phantom_invite_rotate phantom_link
phantom_link_proposal_answer phantom_link_proposal_remove_me
phantom_request_removal phantom_unhide phantom_unmerge post_attachment_add
post_attachment_remove post_close post_draft post_first_responses post_get
post_leave post_list post_mute post_publish post_recipients post_return
post_shorten post_state post_unmute profile_update questions_access
questions_ban questions_unban request_archive request_author_invites
request_cancel request_close request_close_now request_delete request_discard
request_draft request_edit request_extend request_forward_candidates
request_forward_tree request_get request_inbound_forwards request_media_set
request_media_stage request_member_webs request_offers request_participants
request_pending_forwards request_plan request_plan_ack request_plan_restore
request_plan_revision request_plan_revisions request_plan_save
request_plan_step_cant_make request_plan_step_done request_publish
request_reopen request_review request_review_act request_review_revoke
request_roster request_search request_share request_state request_status_set
request_unarchive request_update requests_list routing_mute_set routing_mutes
seed_routing_attestation share_cancel share_preapproval_revoke share_update
steward_promote tags_apply tags_list team_acquaintances ties_set unblock
''';
