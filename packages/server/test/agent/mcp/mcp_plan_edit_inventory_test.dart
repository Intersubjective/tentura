@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../requests/mcp_plan_write_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart';
import 'mcp_plan_inventory_test.dart' show registerPlanCoverageAudit;
import 'mcp_transport_fixture.dart';

const _evidence = 'packages/server/test/agent/parity/l02_pg_test.dart';
const _refusals = [
  'invalid_plan',
  'step_unavailable',
  'plan_action_stale',
  'revision_not_found',
  'plan_not_editable',
  'assignee_unavailable',
];

Future<void> main() async {
  registerPlanCoverageAudit();
  for (final MapEntry(key: id, value: tool) in planWrites.entries) {
    test(
      '$id publishes its Plan action, write scope and executable evidence',
      () {
        final inventory = readInventory();
        final row = rowById(inventory, id);
        expect(row['status'], 'full');
        expect(names(row, 'tools'), contains(tool));
        expect(row['authorization'], contains('requests.write'));
        expect(row['testPath'], _evidence);
        expect(File('$repoRoot/$_evidence').existsSync(), isTrue);
        expect(
          actionDescriptors(inventory)[tool],
          containsPair('scopes', ['requests.write']),
        );
        final report = coverageArtifact('md');
        expect(
          report.split('\n'),
          contains(
            allOf(
              contains('`$id` full'),
              contains(tool),
              contains('requests.write'),
            ),
          ),
        );
        expect(report, contains(_evidence));
      },
    );
  }
  test(
    'push POST maps to done and acknowledgement',
    () {
      const post = 'route.post.api-v2-push-action';
      final inventory = readInventory();
      final action = rowById(inventory, post);
      expect(action['status'], 'full');
      expect(names(action, 'tools'), unorderedEquals([doneTool, ackTool]));
      final report = coverageArtifact('md');
      expect(
        report.split('\n'),
        contains(
          allOf(
            contains('`$post` full'),
            contains(doneTool),
            contains(ackTool),
          ),
        ),
      );
    },
  );
  test(
    'GET push actions are explicitly excluded because only POST executes them',
    () {
      const get = 'route.get.api-v2-push-action';
      final inventory = readInventory();
      final rejected = rowById(inventory, get);
      expect(rejected['status'], 'excluded');
      expect(
        rejected['exclusionReason'],
        matches(
          RegExp(
            '405|method not allowed|reject|post.only|not supported',
            caseSensitive: false,
          ),
        ),
      );
      final report = coverageArtifact('md');
      expect(
        report.split('\n'),
        contains(allOf(contains(get), contains('excluded'))),
      );
      expect(report, isNot(contains('`$get` missing')));
      expect(
        inventoryRows(
          inventory,
        ).where((r) => r['owner'] == 'L02' && r['status'] == 'missing'),
        isEmpty,
      );
    },
  );

  await McpPgFixture.register('plan writes publish compatible schemas', (
    fixture,
  ) {
    for (final MapEntry(key: id, value: tool) in planWrites.entries) {
      test(
        '$tool matches its frozen input and output schemas without changing earlier contracts',
        () async {
          final snapshot =
              jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
                  as InventoryJson;
          final frozen = snapshot['tools']! as InventoryJson;
          final token = await fixture().issue(scopes: authorizeScopes);
          final live = {
            for (final entry in listedMcpTools(
              await listMcpTools(
                fixture().probe,
                token.access,
                revision: snapshot['revision']! as String,
              ),
            ))
              entry['name']: entry,
          };
          final previous = _previous.trim().split(RegExp(r'\s+'));
          InventoryJson checkSchemas(String tool) {
            expect(live.keys, contains(tool));
            expect(frozen.keys, contains(tool));
            final expected = frozen[tool]! as InventoryJson;
            final fields = <String, Object?>{};
            for (final field in ['inputSchema', 'outputSchema']) {
              expect(expected[field], isA<InventoryJson>());
              expect(
                live[tool]![field],
                expected[field],
                reason: '$tool $field',
              );
              fields[field] = expected[field];
            }
            return fields;
          }

          final baseline = {
            for (final tool in previous)
              tool: beforeBatonActions(tool, checkSchemas(tool)),
          };
          expect(
            sha256
                .convert(utf8.encode(jsonEncode(_canonical(baseline))))
                .toString(),
            _digest,
            reason:
                'Existing tool schemas changed together with their snapshot',
          );
          final published = checkSchemas(tool);
          final row = rowById(readInventory(), id);
          for (final field in published.keys) {
            expect(
              row[field],
              allOf(
                contains(tool),
                contains(field),
                contains('mcp-legacy-schemas.json'),
              ),
            );
          }
          expect(live[tool]!['securitySchemes'], [
            containsPair('scopes', ['requests.write']),
          ]);
          expect(
            live[tool]!['annotations'],
            allOf(
              containsPair('readOnlyHint', false),
              containsPair('destructiveHint', tool == cantTool),
            ),
          );
        },
      );
    }
  });

  for (final language in ['en', 'ru']) {
    test(
      '$language Request guide documents Plan edits, refusals, conflict recovery and separate chat posting',
      () {
        final text = File(
          'assets/agent_guide/$language/requests.md',
        ).readAsStringSync();
        for (final name in [...planWrites.values, ..._refusals]) {
          expect(text, matches(RegExp('\\b$name\\b')), reason: name);
        }
        expect(documentedReasonCodes(readInventory()), containsAll(_refusals));
        final sections = text.toLowerCase().split(
          RegExp('^#{1,4} ', multiLine: true),
        );
        final en = language == 'en';
        expect(
          sections,
          contains(
            allOf(
              contains('conflict'),
              matches('base_revision_seq|revisionseq|revision|ревизи'),
              matches(
                en
                    ? 're-?read|read .{0,30}again|refetch|fetch .{0,30}again'
                    : 'перечит|заново прочит|обновит|снова прочит',
              ),
              matches(
                en
                    ? 're-?appl|apply .{0,30}again|redo'
                    : 'примен|внес|внос|повторите правк',
              ),
              matches(en ? 'save' : 'сохран'),
              matches(
                en
                    ? 'current|latest|fresh|new revision'
                    : 'текущ|последн|актуальн|свеж|новой ревиз',
              ),
            ),
          ),
        );
        expect(
          sections,
          contains(
            allOf(
              contains(cantTool),
              contains('chat'),
              contains('tentura_discussion_post'),
            ),
          ),
        );
      },
    );
  }
}

Object? _canonical(Object? value) => switch (value) {
  final InventoryJson map => {
    for (final key in map.keys.toList()..sort()) key: _canonical(map[key]),
  },
  final List<Object?> items => items.map(_canonical).toList(),
  _ => value,
};

// Pin only the existing schema pairs. Additional tools and replay examples
// may extend the snapshot independently of Plan writes.
const _digest =
    'f2266fc54397151a0d73a94cf348a99e70dfca9b433d28ebdd0e0a4971cadef2';
const _previous = '''
tentura_attachment_read tentura_attention tentura_attention_ack
tentura_author_invite_accept tentura_author_invite_create
tentura_author_invite_decline tentura_author_invite_revert_decline
tentura_author_invite_withdraw tentura_block tentura_candidate_assess
tentura_cant_help tentura_capability_set_viewer_visible
tentura_commitment_release tentura_connect tentura_contact_delete
tentura_contacts_check tentura_contacts_list tentura_context_add
tentura_context_delete tentura_contexts_list tentura_coordination_response_set
tentura_disconnect tentura_discussion_act tentura_discussion_attach
tentura_discussion_delete tentura_discussion_post tentura_discussion_read
tentura_discussion_watermarks tentura_field_acknowledge_new
tentura_field_anchors tentura_field_anchors_apply tentura_field_anchors_reset
tentura_field_arrange tentura_field_favourite_restore tentura_field_get
tentura_field_hidden_items tentura_field_hide tentura_field_pin
tentura_field_requests tentura_field_restore tentura_field_search
tentura_field_snapshot_save tentura_field_snapshots
tentura_field_tag_magnet_remove tentura_field_tag_magnet_upsert
tentura_field_tag_magnets tentura_field_unhide tentura_field_unpin
tentura_guide tentura_help_offers tentura_invitation_accept
tentura_invitation_create tentura_invitation_delete tentura_invitation_get
tentura_invitation_update tentura_invitations_list tentura_invite_genealogy
tentura_invite_genealogy_children tentura_invite_prompt_states
tentura_invite_seed_prompt_answer tentura_invite_seed_prompt_skip
tentura_invites_prepare tentura_joiner_review
tentura_joiner_review_acknowledge tentura_member_remove
tentura_my_author_invites tentura_my_help_offer tentura_network_changes
tentura_network_statistics tentura_offer_accept tentura_offer_decline
tentura_offer_decline_remaining tentura_offer_help
tentura_offer_role_label_set tentura_offer_withdraw tentura_onboarding_resume
tentura_overview tentura_participant_room_access tentura_people_add
tentura_people_context tentura_people_list tentura_person_auto_tag_members
tentura_person_auto_tag_pref_set tentura_person_auto_tags
tentura_person_explain_reachability tentura_person_field_items
tentura_person_get tentura_person_mutual_trust tentura_person_note_delete
tentura_person_note_search tentura_person_photo_delete
tentura_person_private_labels tentura_person_private_labels_set
tentura_person_relationships tentura_person_remove tentura_person_tag_create
tentura_person_tag_delete tentura_person_tag_evidence
tentura_person_tag_members_apply tentura_person_tag_memberships
tentura_person_tag_restore tentura_person_tag_suggestion_record
tentura_person_tag_suggestion_state tentura_person_tag_update
tentura_person_tags_of tentura_person_update tentura_phantom_add_to_my_map
tentura_phantom_hidden_entries tentura_phantom_hide
tentura_phantom_hint_dismiss tentura_phantom_invite_from_shared
tentura_phantom_invite_rotate tentura_phantom_link
tentura_phantom_link_proposal_answer tentura_phantom_link_proposal_remove_me
tentura_phantom_request_removal tentura_phantom_unhide tentura_phantom_unmerge
tentura_post_attachment_add tentura_post_attachment_remove tentura_post_close
tentura_post_draft tentura_post_first_responses tentura_post_get
tentura_post_leave tentura_post_list tentura_post_mute tentura_post_publish
tentura_post_recipients tentura_post_return tentura_post_shorten
tentura_post_state tentura_post_unmute tentura_profile_update
tentura_questions_access tentura_questions_ban tentura_questions_unban
tentura_request_author_invites tentura_request_close tentura_request_discard
tentura_request_draft tentura_request_forward_candidates tentura_request_get
tentura_request_member_webs tentura_request_offers
tentura_request_participants tentura_request_plan
tentura_request_plan_revision tentura_request_plan_revisions
tentura_request_publish tentura_request_reopen tentura_request_roster
tentura_request_search tentura_request_share tentura_request_state
tentura_request_update tentura_requests_list tentura_seed_routing_attestation
tentura_share_cancel tentura_steward_promote tentura_tags_apply
tentura_tags_list tentura_team_acquaintances tentura_ties_set tentura_unblock
''';
