@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../requests/mcp_fact_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart';
import 'mcp_transport_fixture.dart';

const _evidence = 'packages/server/test/agent/parity/f01_pg_test.dart';

Future<void> main() async {
  for (final entry in factActions.entries) {
    test(
      '${entry.key} records full coverage, read tools and executable evidence in both inventories',
      () {
        final inventory = readInventory();
        final row = rowById(inventory, entry.key);
        expect(row['status'], 'full');
        expect(row['testPath'], _evidence);
        expect(File('$repoRoot/$_evidence').existsSync(), isTrue);
        final report = coverageArtifact('md');
        expect(report, contains(_evidence));
        final name = entry.value;
        expect(names(row, 'tools'), contains(name));
        expect(
          actionDescriptors(inventory)[name],
          allOf(
            containsPair('kind', 'read'),
            containsPair('scopes', ['tentura.read']),
          ),
        );
        expect(
          report.split('\n'),
          contains(
            allOf(
              contains('`${entry.key}`'),
              contains('full'),
              contains(name),
            ),
          ),
        );
      },
    );
  }
  for (final language in ['en', 'ru']) {
    test(
      '$language Request guide documents fact reads and how to fetch fact attachments',
      () {
        final guide = File(
          'assets/agent_guide/$language/requests.md',
        ).readAsStringSync();
        for (final name in factTools) {
          expect(
            RegExp('\\b$name\\b').hasMatch(guide),
            isTrue,
            reason: 'Missing $name in $language',
          );
        }
        final sections = guide.split(RegExp('^#{1,4} ', multiLine: true));
        final fact = RegExp(
          language == 'en' ? r'\bfacts?\b' : 'факт',
          caseSensitive: false,
        );
        final attachment = RegExp(
          language == 'en'
              ? r'\b(attachments?|files?|images?)\b'
              : 'вложени|файл|изображени|прикрепл',
          caseSensitive: false,
        );
        final instruction = RegExp(
          language == 'en'
              ? r'\b(read|fetch|retrieve|download|pass|supply|call|use|get|open)\b'
              : 'чита|чтен|скача|получ|переда|укаж|использ|вызов|откр',
          caseSensitive: false,
        );
        expect(
          sections.any((section) {
            if (!fact.hasMatch(section)) return false;
            return section
                .split(RegExp(r'\n\s*\n'))
                .any(
                  (paragraph) =>
                      paragraph.contains(attachmentRead) &&
                      attachment.hasMatch(paragraph) &&
                      instruction.hasMatch(paragraph),
                );
          }),
          isTrue,
          reason:
              'Explain how to read a fact attachment with $attachmentRead in $language',
        );
      },
    );
  }

  await McpPgFixture.register('fact_discovery', (fixture) {
    test(
      'read-only discovery under tentura.read advertises all six fact tools as non-destructive',
      () async {
        final api = fixture();
        final token = (await api.issue(scopes: ['tentura.read'])).access;
        final tools = listedMcpTools(await listMcpTools(api.probe, token));
        for (final name in factTools) {
          final tool = tools.singleWhere(
            (t) => t['name'] == name,
            orElse: () => {},
          );
          expect(
            tool,
            containsPair(
              'annotations',
              allOf(
                containsPair('readOnlyHint', true),
                containsPair('destructiveHint', false),
              ),
            ),
            reason: name,
          );
        }
      },
    );
    test(
      'a discussion writer must acquire tentura.read before accessing any fact tool',
      () async {
        final api = fixture();
        final token = (await api.issue(scopes: ['discussions.write'])).access;
        for (final name in factTools) {
          final response = await callPeopleReadTool(
            api,
            token,
            name,
            factArgs(name, legacyCallRequest, 'F0a1b2c3d4e5f'),
          );
          expectMcpScopeDenial(response, 'tentura.read');
        }
      },
    );
    test(
      'legacy discovery adds fact schemas without revising any frozen input or output, including attachment reads',
      () async {
        final api = fixture();
        final token = (await api.issue(scopes: authorizeScopes)).access;
        final tools = listedMcpTools(await listMcpTools(api.probe, token));
        final live = {for (final tool in tools) tool['name']: tool};
        final snapshot =
            jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
                as JsonObject;
        final frozen = snapshot['tools']! as JsonObject;
        final prior = {
          for (final suffix in _legacyNames.trim().split(RegExp(r'\s+')))
            'tentura_$suffix': {
              for (final field in ['inputSchema', 'outputSchema'])
                field: (frozen['tentura_$suffix']! as JsonObject)[field],
            },
        };
        expect(
          sha256.convert(utf8.encode(jsonEncode(_sorted(prior)))).toString(),
          '40fac5d2f77f4dce37b853ee56837af21bd0ba52afabd6a89041eb3b0c2e3bf7',
          reason: 'A previously frozen input or output contract changed',
        );
        for (final entry in frozen.entries) {
          expect(live, contains(entry.key));
          for (final key in ['inputSchema', 'outputSchema']) {
            expect(
              live[entry.key]![key],
              (entry.value! as JsonObject)[key],
              reason: '${entry.key} $key',
            );
          }
        }
        expect(frozen.keys, containsAll(factTools));
      },
    );
  });

  test(
    'live MCP coverage audit accepts the documented fact actions and their parity tests',
    () async {
      expectAccepted(await checkCoverage(), 'Fact read coverage');
      expect(coverageArtifact('md'), contains(_evidence));
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}

Object? _sorted(Object? value) => switch (value) {
  final JsonObject map => {
    for (final key in map.keys.toList()..sort()) key: _sorted(map[key]),
  },
  final List<Object?> items => items.map(_sorted).toList(),
  _ => value,
};

// Pin only the existing public contracts. Future additions and example calls
// do not change this checksum, nor does reordering JSON object keys.
const _legacyNames = '''
attachment_read attention attention_ack author_invite_accept
author_invite_create author_invite_decline author_invite_revert_decline
author_invite_withdraw block candidate_assess cant_help
capability_set_viewer_visible commitment_release connect contact_delete
contacts_check contacts_list context_add context_delete contexts_list
coordination_response_set disconnect discussion_act discussion_attach
discussion_delete discussion_post discussion_read discussion_watermarks
field_acknowledge_new field_anchors field_anchors_apply field_anchors_reset
field_arrange field_favourite_restore field_get field_hidden_items field_hide
field_pin field_requests field_restore field_search field_snapshot_save
field_snapshots field_tag_magnet_remove field_tag_magnet_upsert
field_tag_magnets field_unhide field_unpin forward_mark_read forwarding_open
guide help_offers invitation_accept invitation_create invitation_delete
invitation_get invitation_update invitations_list invite_genealogy
invite_genealogy_children invite_prompt_states invite_seed_prompt_answer
invite_seed_prompt_skip invites_prepare joiner_review
joiner_review_acknowledge member_remove my_author_invites my_help_offer
network_changes network_statistics offer_accept offer_decline
offer_decline_remaining offer_help offer_role_label_set offer_withdraw
offered_forward_cancel offered_forward_confirm onboarding_resume overview
participant_room_access people_add people_context people_list
person_auto_tag_members person_auto_tag_pref_set person_auto_tags
person_explain_reachability person_field_items person_get person_mutual_trust
person_note_delete person_note_search person_photo_delete
person_private_labels person_private_labels_set person_relationships
person_remove person_tag_create person_tag_delete person_tag_evidence
person_tag_members_apply person_tag_memberships person_tag_restore
person_tag_suggestion_record person_tag_suggestion_state person_tag_update
person_tags_of person_update phantom_add_to_my_map phantom_hidden_entries
phantom_hide phantom_hint_dismiss phantom_invite_from_shared
phantom_invite_rotate phantom_link phantom_link_proposal_answer
phantom_link_proposal_remove_me phantom_request_removal phantom_unhide
phantom_unmerge post_attachment_add post_attachment_remove post_close
post_draft post_first_responses post_get post_leave post_list post_mute
post_publish post_recipients post_return post_shorten post_state post_unmute
profile_update questions_access questions_ban questions_unban request_archive
request_author_invites request_cancel request_close request_close_now
request_delete request_discard request_draft request_edit request_extend
request_forward_candidates request_forward_tree request_get
request_inbound_forwards request_media_set request_media_stage
request_member_webs request_offers request_participants
request_pending_forwards request_plan request_plan_ack request_plan_restore
request_plan_revision request_plan_revisions request_plan_save
request_plan_step_cant_make request_plan_step_done request_publish
request_reopen request_review request_review_act request_review_revoke
request_roster request_search request_share request_state request_status_set
request_unarchive request_update requests_list routing_mute_set routing_mutes
seed_routing_attestation share_cancel share_preapproval_revoke share_update
steward_promote tags_apply tags_list team_acquaintances ties_set unblock
''';
