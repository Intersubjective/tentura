@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../requests/mcp_request_lifecycle_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_ci_pg_test.dart' as parity;
import 'mcp_parity_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const _actions = {
  'BeaconAddImage': mediaTool,
  'BeaconArchive': archiveTool,
  'BeaconCancel': cancelTool,
  'BeaconClose': closeTool,
  'BeaconCloseNow': closeNowTool,
  'BeaconDeleteById': deleteTool,
  'BeaconExtendClosure': extendTool,
  'BeaconRemoveImage': mediaTool,
  'BeaconReopen': reopenTool,
  'BeaconSetMedia': mediaTool,
  'BeaconStageImage': stageTool,
  'BeaconUnarchive': unarchiveTool,
  'BeaconUpdate': editTool,
  'SetBeaconStatus': statusTool,
};
const _guide = {
  stageTool: ('stag|upload|attach', 'загруз|подготов|прикреп'),
  mediaTool: ('cover|photo|image', 'облож|фото|изображ'),
  editTool: ('edit|chang|updat', 'редакт|измен|обнов'),
  statusTool: ('status|help', 'статус|помощ'),
  archiveTool: ('archiv', 'архив'),
  unarchiveTool: ('archiv|restor', 'архив|верн|восстан'),
  cancelTool: ('cancel', 'отмен'),
  extendTool: ('extend|extension|days', 'продл|дней'),
  closeNowTool: ('close|final', 'закр|заверш|проверк'),
  deleteTool: ('delet|remov', 'удал'),
};

Future<void> main() async {
  test(
    'every Request media and lifecycle entry points to a live write and executable evidence',
    () async {
      // Reuse the production parity CI audit, not the unrelated tests that
      // deliberately mutate the manifest or rewrite the schema snapshot.
      await parity.expectCheckoutAudit();
      final inventory = readInventory();
      final report = coverageArtifact('md');
      final descriptors = actionDescriptors(inventory);
      for (final entry in _actions.entries) {
        final id = 'gql.${entry.key}';
        final tool = entry.value;
        final row = rowById(inventory, id);
        expect(row['status'], isIn(['full', 'partial']), reason: id);
        if (row['status'] == 'partial') {
          expect(
            row['reviewedReason'],
            isA<String>().having((v) => v.trim(), 'reason', isNotEmpty),
            reason: id,
          );
        }
        expect(names(row, 'tools'), contains(tool));
        expect(row['authorization'], contains('requests.write'));
        final evidence = row['testPath']! as String;
        expect(
          File('$repoRoot/$evidence').existsSync(),
          isTrue,
          reason: evidence,
        );
        expect(report, contains(evidence));
        expect(
          report.split('\n'),
          contains(
            allOf(
              contains('`$id` ${row['status']}'),
              contains(tool),
              contains('requests.write'),
            ),
          ),
        );
        if (lifecycleWrites.contains(tool)) {
          expect(descriptors[tool], containsPair('scopes', ['requests.write']));
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
  for (final lang in ['ru', 'en']) {
    test(
      '$lang guide explains each action alongside its callable tool name',
      () {
        final passages = File(
          'assets/agent_guide/$lang/requests.md',
        ).readAsStringSync().toLowerCase().split(RegExp(r'\n\s*\n'));
        expect(_guide.keys, unorderedEquals(lifecycleWrites));
        for (final entry in _guide.entries) {
          final mentions = passages.where(
            (p) => RegExp('\\b${entry.key}\\b').hasMatch(p),
          );
          expect(
            mentions.map((p) => p.replaceAll(RegExp(r'\b\w+_\w+\b'), '')),
            contains(matches(lang == 'en' ? entry.value.$1 : entry.value.$2)),
            reason: entry.key,
          );
        }
      },
    );
  }
  await McpPgFixture.register('lifecycle_schemas', (fixture) {
    test(
      'new writes match frozen schemas and recorded calls without revising any prior tool',
      () async {
        final snapshot =
            jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
                as InventoryJson;
        final frozen = snapshot['tools']! as InventoryJson;
        // CI seeds the original subjects and sends every recorded call to
        // production /mcp, including update, close and reopen.
        await parity.expectLegacyCalls(fixture());
        await fixture().oauth.reset();
        final grant = await fixture().issue(scopes: authorizeScopes);
        final live = {
          for (final tool in listedMcpTools(
            await listMcpTools(
              fixture().probe,
              grant.access,
              revision: snapshot['revision']! as String,
            ),
          ))
            tool['name']: tool,
        };
        final previous = _previous.trim().split(RegExp(r'\s+'));
        final prior = <String, InventoryJson>{};
        for (final name in [...previous, ...lifecycleWrites]) {
          expect(live.keys, contains(name));
          expect(frozen.keys, contains(name));
          final entry = frozen[name]! as InventoryJson;
          final schemas = <String, Object?>{};
          for (final key in ['inputSchema', 'outputSchema']) {
            expect(entry[key], isA<InventoryJson>());
            expect(live[name]![key], entry[key], reason: '$name $key');
            schemas[key] = entry[key];
          }
          if (lifecycleWrites.contains(name)) {
            expect(
              entry['legacyCalls'],
              isA<List<Object?>>().having(
                (calls) => calls,
                'examples',
                isNotEmpty,
              ),
            );
            expect(
              live[name]!['annotations'],
              allOf(
                containsPair('readOnlyHint', false),
                containsPair('destructiveHint', destructive.contains(name)),
              ),
            );
            expect(live[name]!['securitySchemes'], [
              containsPair('scopes', ['requests.write']),
            ]);
          } else {
            prior[name] = beforeBatonActions(name, schemas);
          }
        }
        expect(
          sha256.convert(utf8.encode(jsonEncode(_canonical(prior)))).toString(),
          _digest,
        );
      },
      timeout: const Timeout(Duration(minutes: 6)),
    );
  }, beforeStart: parity.installLegacyCallStorage);
}

Object? _canonical(Object? value) => switch (value) {
  final InventoryJson map => {
    for (final key in map.keys.toList()..sort()) key: _canonical(map[key]),
  },
  final List<Object?> items => items.map(_canonical).toList(),
  _ => value,
};

// Pin only earlier input/output pairs, independently of future additions.
const _digest =
    'f77b420ce46881e7b03f44fc794d9c5fc292a8c5805a7363ea4e55f0f716bdd0';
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
tentura_forward_mark_read tentura_forwarding_open tentura_guide
tentura_help_offers tentura_invitation_accept tentura_invitation_create
tentura_invitation_delete tentura_invitation_get tentura_invitation_update
tentura_invitations_list tentura_invite_genealogy
tentura_invite_genealogy_children tentura_invite_prompt_states
tentura_invite_seed_prompt_answer tentura_invite_seed_prompt_skip
tentura_invites_prepare tentura_joiner_review
tentura_joiner_review_acknowledge tentura_member_remove
tentura_my_author_invites tentura_my_help_offer tentura_network_changes
tentura_network_statistics tentura_offer_accept tentura_offer_decline
tentura_offer_decline_remaining tentura_offer_help
tentura_offer_role_label_set tentura_offer_withdraw
tentura_offered_forward_cancel tentura_offered_forward_confirm
tentura_onboarding_resume tentura_overview tentura_participant_room_access
tentura_people_add tentura_people_context tentura_people_list
tentura_person_auto_tag_members tentura_person_auto_tag_pref_set
tentura_person_auto_tags tentura_person_explain_reachability
tentura_person_field_items tentura_person_get tentura_person_mutual_trust
tentura_person_note_delete tentura_person_note_search
tentura_person_photo_delete tentura_person_private_labels
tentura_person_private_labels_set tentura_person_relationships
tentura_person_remove tentura_person_tag_create tentura_person_tag_delete
tentura_person_tag_evidence tentura_person_tag_members_apply
tentura_person_tag_memberships tentura_person_tag_restore
tentura_person_tag_suggestion_record tentura_person_tag_suggestion_state
tentura_person_tag_update tentura_person_tags_of tentura_person_update
tentura_phantom_add_to_my_map tentura_phantom_hidden_entries
tentura_phantom_hide tentura_phantom_hint_dismiss
tentura_phantom_invite_from_shared tentura_phantom_invite_rotate
tentura_phantom_link tentura_phantom_link_proposal_answer
tentura_phantom_link_proposal_remove_me tentura_phantom_request_removal
tentura_phantom_unhide tentura_phantom_unmerge tentura_post_attachment_add
tentura_post_attachment_remove tentura_post_close tentura_post_draft
tentura_post_first_responses tentura_post_get tentura_post_leave
tentura_post_list tentura_post_mute tentura_post_publish
tentura_post_recipients tentura_post_return tentura_post_shorten
tentura_post_state tentura_post_unmute tentura_profile_update
tentura_questions_access tentura_questions_ban tentura_questions_unban
tentura_request_author_invites tentura_request_close tentura_request_discard
tentura_request_draft tentura_request_forward_candidates
tentura_request_forward_tree tentura_request_get
tentura_request_inbound_forwards tentura_request_member_webs
tentura_request_offers tentura_request_participants
tentura_request_pending_forwards tentura_request_plan tentura_request_plan_ack
tentura_request_plan_restore tentura_request_plan_revision
tentura_request_plan_revisions tentura_request_plan_save
tentura_request_plan_step_cant_make tentura_request_plan_step_done
tentura_request_publish tentura_request_reopen tentura_request_roster
tentura_request_search tentura_request_share tentura_request_state
tentura_request_update tentura_requests_list tentura_routing_mute_set
tentura_routing_mutes tentura_seed_routing_attestation tentura_share_cancel
tentura_share_preapproval_revoke tentura_share_update tentura_steward_promote
tentura_tags_apply tentura_tags_list tentura_team_acquaintances
tentura_ties_set tentura_unblock
''';
