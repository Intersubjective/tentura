@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../grants/agent_grants_pg_fixture.dart' show readScope;
import '../requests/mcp_delegated_coordination_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const _evidence = 'packages/server/test/agent/parity/r02_pg_test.dart';

Future<void> main() => McpPgFixture.register('delegation_inventory', (fixture) {
  for (final action in DelegatedAction.values) {
    final id = 'gql.${action.operation}';
    test(
      '$id has full published coverage, scopes, schemas and executable evidence',
      () {
        final inventory = readInventory();
        final row = rowById(inventory, id);
        expect(row['status'], 'full');
        expect(names(row, 'tools'), contains(action.tool));
        expect(row['authorization'], contains(action.scope));
        expect(names(row, 'visibleUnder'), contains('full'));
        expect(row['inputSchema'], contains(action.tool));
        expect(row['outputSchema'], contains(action.tool));
        expect(row['testPath'], _evidence);
        expect(File('$repoRoot/$_evidence').existsSync(), isTrue);
        final report = coverageArtifact('md');
        expect(
          report.split('\n'),
          contains(
            allOf(
              contains('`$id` full'),
              contains(action.tool),
              contains(action.scope),
            ),
          ),
        );
        expect(report, contains(_evidence));
        final descriptors = actionDescriptors(inventory);
        expect(descriptors, contains(action.tool));
        final descriptor = descriptors[action.tool]!;
        expect(names(descriptor, 'scopes'), [action.scope]);
        final read = action.scope == readScope;
        expect(
          descriptor['kind'],
          read
              ? 'read'
              : action.destructive
              ? 'destructive'
              : 'outward',
        );
        if (!read) {
          expect(
            names(descriptor, 'restrictions'),
            containsAll(['confirmation', 'outward_budget', 'replay']),
          );
        }
      },
    );
  }

  test(
    'full and read-only discovery match the frozen schemas without changing older calls',
    () async {
      final api = fixture();
      final snapshot =
          jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
              as InventoryJson;
      final frozen = snapshot['tools']! as InventoryJson;
      final revision = snapshot['revision']! as String;
      final full = await api.issue(scopes: authorizeScopes);
      final live = {
        for (final entry in listedMcpTools(
          await listMcpTools(api.probe, full.access, revision: revision),
        ))
          entry['name']: entry,
      };
      final additions = DelegatedAction.values.map((action) => action.tool);
      expect(live.keys, containsAll(additions));
      expect(frozen.keys, containsAll(additions));
      final old = _baseline.trim().split(RegExp(r'\s+'));
      expect(frozen.keys, containsAll(old));
      final schemas = <String, Object?>{};
      for (final name in [...old, ...additions]) {
        expect(live, contains(name));
        final expected = frozen[name]! as InventoryJson;
        final fields = <String, Object?>{};
        for (final key in ['inputSchema', 'outputSchema']) {
          expect(live[name]![key], expected[key], reason: '$name $key');
          fields[key] = expected[key];
        }
        if (old.contains(name)) {
          schemas[name] = beforeBatonActions(name, fields);
        }
      }
      expect(
        sha256.convert(utf8.encode(jsonEncode(_canonical(schemas)))).toString(),
        _baselineDigest,
        reason: 'Existing tool schemas changed together with their snapshot',
      );
      await api.oauth.query('DELETE FROM public.oauth_authorize_tx');
      final reduced = await api.issue(scopes: [readScope]);
      final readOnly = listedMcpToolNames(
        await listMcpTools(api.probe, reduced.access, revision: revision),
      );
      for (final action in DelegatedAction.values) {
        expect(
          readOnly.contains(action.tool),
          action.scope == readScope,
          reason: action.tool,
        );
      }
    },
  );

  for (final language in ['en', 'ru']) {
    test(
      '$language guide names all delegated actions and new refusal codes',
      () {
        final pages = Directory('assets/agent_guide/$language')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.md'));
        final text = pages.map((f) => f.readAsStringSync()).join('\n');
        final inventory = readInventory();
        final descriptors = actionDescriptors(inventory);
        final reasons = {'invite_unavailable', 'invite_not_pending'};
        for (final action in DelegatedAction.values) {
          expect(
            text,
            matches(RegExp('\\b${RegExp.escape(action.tool)}\\b')),
            reason: action.tool,
          );
          expect(descriptors, contains(action.tool));
          reasons.addAll(
            names(
              descriptors[action.tool]!,
              'reasonCodes',
            ).where((code) => !_priorCodes.contains(code)),
          );
        }
        expect(documentedReasonCodes(inventory), containsAll(reasons));
        for (final code in reasons) {
          expect(
            text,
            matches(RegExp('\\b${RegExp.escape(code)}\\b')),
            reason: code,
          );
        }
      },
    );
  }
});

Object? _canonical(Object? value) => switch (value) {
  final InventoryJson map => {
    for (final key in map.keys.toList()..sort()) key: _canonical(map[key]),
  },
  final List<Object?> items => items.map(_canonical).toList(),
  _ => value,
};

// Pin only the pre-existing names and input/output schemas. New tools and
// additional replay examples are free to extend the snapshot independently.
const _baselineDigest =
    '0b5225624eed221a589c72fd1dfac6d438c950c9c98b1bad1c50c5096e48c452';
const _baseline = '''
tentura_attachment_read tentura_attention tentura_attention_ack tentura_block
tentura_candidate_assess tentura_cant_help tentura_capability_set_viewer_visible
tentura_commitment_release tentura_connect tentura_contact_delete
tentura_contacts_check tentura_contacts_list tentura_context_add
tentura_context_delete tentura_contexts_list tentura_coordination_response_set
tentura_disconnect tentura_discussion_act tentura_discussion_attach
tentura_discussion_delete tentura_discussion_post tentura_discussion_read
tentura_discussion_watermarks tentura_field_acknowledge_new tentura_field_anchors
tentura_field_anchors_apply tentura_field_anchors_reset tentura_field_arrange
tentura_field_favourite_restore tentura_field_get tentura_field_hidden_items
tentura_field_hide tentura_field_pin tentura_field_requests tentura_field_restore
tentura_field_search tentura_field_snapshot_save tentura_field_snapshots
tentura_field_tag_magnet_remove tentura_field_tag_magnet_upsert
tentura_field_tag_magnets tentura_field_unhide tentura_field_unpin tentura_guide
tentura_help_offers tentura_invitation_accept tentura_invitation_create
tentura_invitation_delete tentura_invitation_get tentura_invitation_update
tentura_invitations_list tentura_invite_genealogy tentura_invite_genealogy_children
tentura_invite_prompt_states tentura_invite_seed_prompt_answer
tentura_invite_seed_prompt_skip tentura_invites_prepare tentura_joiner_review
tentura_joiner_review_acknowledge tentura_member_remove tentura_my_help_offer
tentura_network_changes tentura_network_statistics tentura_offer_accept
tentura_offer_decline tentura_offer_decline_remaining tentura_offer_help
tentura_offer_role_label_set tentura_offer_withdraw tentura_onboarding_resume
tentura_overview tentura_participant_room_access tentura_people_add
tentura_people_context tentura_people_list tentura_person_auto_tag_members
tentura_person_auto_tag_pref_set tentura_person_auto_tags
tentura_person_explain_reachability tentura_person_field_items tentura_person_get
tentura_person_mutual_trust tentura_person_note_delete tentura_person_note_search
tentura_person_photo_delete tentura_person_private_labels
tentura_person_private_labels_set tentura_person_relationships tentura_person_remove
tentura_person_tag_create tentura_person_tag_delete tentura_person_tag_evidence
tentura_person_tag_members_apply tentura_person_tag_memberships
tentura_person_tag_restore tentura_person_tag_suggestion_record
tentura_person_tag_suggestion_state tentura_person_tag_update tentura_person_tags_of
tentura_person_update tentura_phantom_add_to_my_map tentura_phantom_hidden_entries
tentura_phantom_hide tentura_phantom_hint_dismiss tentura_phantom_invite_from_shared
tentura_phantom_invite_rotate tentura_phantom_link
tentura_phantom_link_proposal_answer tentura_phantom_link_proposal_remove_me
tentura_phantom_request_removal tentura_phantom_unhide tentura_phantom_unmerge
tentura_post_attachment_add tentura_post_attachment_remove tentura_post_close
tentura_post_draft tentura_post_first_responses tentura_post_get tentura_post_leave
tentura_post_list tentura_post_mute tentura_post_publish tentura_post_recipients
tentura_post_return tentura_post_shorten tentura_post_state tentura_post_unmute
tentura_profile_update tentura_request_close tentura_request_discard
tentura_request_draft tentura_request_forward_candidates tentura_request_get
tentura_request_member_webs tentura_request_offers tentura_request_participants
tentura_request_publish tentura_request_reopen tentura_request_roster
tentura_request_search tentura_request_share tentura_request_state
tentura_request_update tentura_requests_list tentura_seed_routing_attestation
tentura_share_cancel tentura_tags_apply tentura_tags_list tentura_ties_set
tentura_unblock
''';
const _priorCodes = {
  'confirmation_required',
  'confirmation_refused',
  'operation_id_reused',
  'operation_in_progress',
  'rate_limited',
  'credential_conflict',
  'invalid_withdraw_reason',
  'stale_fence',
  'admission_not_allowed',
  'preapproval_not_allowed',
  'request_unavailable',
  'request_not_found',
  'draft_changed',
  'invalid_request',
  'invalid_request_title',
  'invalid_request_update',
  'discussion_unavailable',
  'invalid_discussion_action',
  'person_unavailable',
  'phantom_unavailable',
  'phantom_joining',
  'empty_profile_update',
  'invalid_display_name',
  'invalid_handle',
  'invalid_tie_endpoints',
  'tie_unavailable',
  'tie_exists',
  'conflict',
  'layout_write_failed',
  'not_on_field',
  'too_many_ids',
  'snapshot_not_found',
  'invalid_window_cursor',
  'invalid_receipt_id',
  'window_not_complete',
  'post_unavailable',
  'invalid_lifetime',
  'post_not_open',
  'lifetime_extension',
  'invalid_post',
  'invalid_recipients',
  'invalid_note',
  'recipients_unavailable',
  'cap_reached',
  'tag_limit_reached',
  'check_external_draft',
  'invalid_context',
  'not_found',
  'expired',
  'attachment_empty',
  'attachment_too_large',
  'attachment_limit_reached',
  'attachment_unavailable',
  'attachment_exists',
};
