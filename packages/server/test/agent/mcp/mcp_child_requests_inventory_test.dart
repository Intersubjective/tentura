@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../requests/mcp_child_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_ci_pg_test.dart' as parity;
import 'mcp_parity_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const _actions = {
  'gql.BeaconChildCreate': createChildTool,
  'gql.BeaconChildPreview': childPreviewTool,
  'gql.BeaconChildren': descendantsTool,
  'gql.BeaconHierarchyCapabilities': capabilitiesTool,
  'gql.BeaconParentReference': parentTool,
};

/// How the suites refer to each tool, besides its literal name.
const _constants = {
  createChildTool: 'createChildTool',
  childPreviewTool: 'childPreviewTool',
  descendantsTool: 'descendantsTool',
  capabilitiesTool: 'capabilitiesTool',
  parentTool: 'parentTool',
};

/// Whether the suite in [file], or a suite it runs, calls [tool] in a test.
/// Merely mentioning the name in a string or an expectation does not count.
/// Shared fixtures and inventory tests name every tool, so they prove nothing.
bool _calls(File file, String tool) {
  if (file.path.endsWith('_inventory_test.dart')) return false;
  final source = file.readAsStringSync();
  final directive = RegExp(r"^import\s+'([^']+)'[^;]*;", multiLine: true);
  final body = source.replaceAll(directive, '').replaceAll(RegExp('//.*'), '');
  final name = '(?:[\'"]$tool[\'"]|${_constants[tool]}\\b)';
  final request = [
    '\\.(?:call|read|hierarchy|expectUnavailableLikeUnknown)\\(\\s*$name',
    if (tool == createChildTool) r'\.(?:createDraft|draftUnder)\(',
  ].join('|');
  if (RegExp(r'\btest\(').hasMatch(body) && RegExp(request).hasMatch(body)) {
    return true;
  }
  return directive
      .allMatches(source)
      .map((m) => m[1]!)
      .where((uri) => !uri.contains(':') && uri.endsWith('_test.dart'))
      .any((uri) => _calls(File.fromUri(file.uri.resolve(uri)), tool));
}

String _scope(String tool) =>
    tool == createChildTool ? 'requests.write' : 'tentura.read';

Future<void> main() async {
  for (final MapEntry(key: id, value: tool) in _actions.entries) {
    test(
      'inventory row $id names its tool, scope and a test that calls the tool',
      () {
        final inventory = readInventory();
        final row = rowById(inventory, id);
        expect(
          row['status'],
          tool == createChildTool ? isIn(['partial', 'full']) : equals('full'),
        );
        expect(names(row, 'tools'), contains(tool));
        expect(row['authorization'], contains(_scope(tool)));
        expect(
          actionDescriptors(inventory)[tool],
          containsPair('scopes', [_scope(tool)]),
        );
        final path = row['testPath']! as String;
        expect(path, endsWith('_test.dart'));
        final evidence = File('$repoRoot/$path');
        expect(evidence.existsSync(), isTrue, reason: path);
        expect(
          _calls(evidence, tool),
          isTrue,
          reason: '$path has no test that calls $tool',
        );
      },
    );
  }
  test(
    'the documented coverage audit accepts the inventory with every child Request action covered',
    () async {
      await parity.expectCheckoutAudit();
      final inventory = readInventory();
      expect(
        [
          for (final id in _actions.keys)
            if (rowById(inventory, id)['status'] == 'missing') id,
        ],
        isEmpty,
      );
      final report = coverageArtifact('md').split('\n');
      for (final MapEntry(key: id, value: tool) in _actions.entries) {
        expect(
          report,
          contains(
            allOf(
              contains('`$id` ${rowById(inventory, id)['status']}'),
              contains(tool),
              contains(_scope(tool)),
            ),
          ),
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
  test(
    'the coverage report gives the reproducible child Request regression command',
    () {
      expect(
        coverageArtifact('md'),
        contains(
          'scripts/run_tests.sh server-files test/agent/parity/h01_pg_test.dart',
        ),
      );
    },
  );
  for (final lang in ['ru', 'en']) {
    test(
      '$lang Requests guide explains how to create and navigate child Requests',
      () {
        final guide = File(
          'assets/agent_guide/$lang/requests.md',
        ).readAsStringSync();
        final sections = guide.split(RegExp('^#{1,4} ', multiLine: true));
        for (final tool in _actions.values) {
          final passage = sections
              .where(
                (s) => RegExp('\\b$tool\\b').hasMatch(s),
              )
              .map((s) => s.replaceAll(RegExp(r'tentura_\w+'), ''));
          expect(passage, isNotEmpty, reason: tool);
          expect(
            passage,
            contains(
              matches(
                RegExp(
                  lang == 'ru'
                      ? 'дочерн|родител|подзапрос|вложенн|дочк'
                      : r'\b(child|parent|subrequest|descendant|nested)',
                  caseSensitive: false,
                ),
              ),
            ),
            reason: tool,
          );
        }
      },
    );
  }
  await McpPgFixture.register('child_tools', (fixture) {
    for (final scope in ['tentura.read', 'requests.write']) {
      test(
        'tools/list advertises just the child actions granted by $scope',
        () async {
          final api = fixture();
          final token = (await api.issue(scopes: [scope])).access;
          final live = listedMcpTools(await listMcpTools(api.probe, token));
          final actions = {
            for (final entry in live)
              if (_actions.containsValue(entry['name'])) entry['name']: entry,
          };
          expect(
            actions.keys,
            unorderedEquals(
              _actions.values.where((tool) => _scope(tool) == scope),
            ),
          );
          for (final entry in actions.values) {
            expect(entry['securitySchemes'], [
              containsPair('scopes', [scope]),
            ]);
            expect(
              entry['annotations'],
              containsPair('readOnlyHint', scope == 'tentura.read'),
            );
          }
        },
      );
    }
    test(
      'new and previously frozen schemas match discovery and recorded calls still dispatch',
      () async {
        final snapshot =
            jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
                as InventoryJson;
        final frozen = snapshot['tools']! as InventoryJson;
        expect(frozen.keys, containsAll(_actions.values));
        final api = fixture();
        final grant = await api.issue(scopes: authorizeScopes);
        final live = {
          for (final tool in listedMcpTools(
            await listMcpTools(
              api.probe,
              grant.access,
              revision: snapshot['revision']! as String,
            ),
          ))
            tool['name']: tool,
        };
        expect(live.keys, unorderedEquals(frozen.keys));
        for (final name in frozen.keys) {
          final entry = frozen[name]! as InventoryJson;
          for (final key in ['inputSchema', 'outputSchema']) {
            expect(entry[key], isA<InventoryJson>(), reason: '$name $key');
            expect(live[name]![key], entry[key], reason: '$name $key');
          }
          expect(entry['legacyCalls'], isNotEmpty, reason: name);
        }
        // A live/snapshot equality check alone would miss a simultaneous
        // removal or rewrite on both sides. Ignore future tool additions.
        final prior = {
          for (final name in _previous.trim().split(RegExp(r'\s+')))
            name: frozen[name],
        };
        expect(
          sha256.convert(utf8.encode(jsonEncode(_canonical(prior)))).toString(),
          _digest,
          reason: 'Existing schemas or recorded legacy calls changed',
        );
        await api.oauth.reset();
        await parity.expectLegacyCalls(api);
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

// Schema pairs and legacyCalls before the child Request actions were added.
const _digest =
    '10cacefbeeebcc087711279cedc10d3af08d2a89ecd4ece3046d755fbaf1660e';
const _previous = '''
tentura_attachment_read tentura_attention tentura_attention_ack
tentura_author_invite_accept tentura_author_invite_create
tentura_author_invite_decline tentura_author_invite_revert_decline
tentura_author_invite_withdraw tentura_block tentura_candidate_assess
tentura_cant_help tentura_capability_set_viewer_visible tentura_commitment_release
tentura_connect tentura_contact_delete tentura_contacts_check tentura_contacts_list
tentura_context_add tentura_context_delete tentura_contexts_list
tentura_coordination_response_set tentura_disconnect tentura_discussion_act
tentura_discussion_attach tentura_discussion_delete tentura_discussion_post
tentura_discussion_read tentura_discussion_watermarks tentura_field_acknowledge_new
tentura_field_anchors tentura_field_anchors_apply tentura_field_anchors_reset
tentura_field_arrange tentura_field_favourite_restore tentura_field_get
tentura_field_hidden_items tentura_field_hide tentura_field_pin
tentura_field_requests tentura_field_restore tentura_field_search
tentura_field_snapshot_save tentura_field_snapshots tentura_field_tag_magnet_remove
tentura_field_tag_magnet_upsert tentura_field_tag_magnets tentura_field_unhide
tentura_field_unpin tentura_forward_mark_read tentura_forwarding_open tentura_guide
tentura_help_offers tentura_invitation_accept tentura_invitation_create
tentura_invitation_delete tentura_invitation_get tentura_invitation_update
tentura_invitations_list tentura_invite_genealogy tentura_invite_genealogy_children
tentura_invite_prompt_states tentura_invite_seed_prompt_answer
tentura_invite_seed_prompt_skip tentura_invites_prepare tentura_joiner_review
tentura_joiner_review_acknowledge tentura_member_remove tentura_my_author_invites
tentura_my_help_offer tentura_network_changes tentura_network_statistics
tentura_offer_accept tentura_offer_decline tentura_offer_decline_remaining
tentura_offer_help tentura_offer_role_label_set tentura_offer_withdraw
tentura_offered_forward_cancel tentura_offered_forward_confirm
tentura_onboarding_resume tentura_overview tentura_participant_room_access
tentura_people_add tentura_people_context tentura_people_list
tentura_person_auto_tag_members tentura_person_auto_tag_pref_set
tentura_person_auto_tags tentura_person_explain_reachability
tentura_person_field_items tentura_person_get tentura_person_mutual_trust
tentura_person_note_delete tentura_person_note_search tentura_person_photo_delete
tentura_person_private_labels tentura_person_private_labels_set
tentura_person_relationships tentura_person_remove tentura_person_tag_create
tentura_person_tag_delete tentura_person_tag_evidence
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
tentura_profile_update tentura_questions_access tentura_questions_ban
tentura_questions_unban tentura_request_archive tentura_request_author_invites
tentura_request_cancel tentura_request_close tentura_request_close_now
tentura_request_delete tentura_request_discard tentura_request_draft
tentura_request_edit tentura_request_extend tentura_request_forward_candidates
tentura_request_forward_tree tentura_request_get tentura_request_inbound_forwards
tentura_request_media_set tentura_request_media_stage tentura_request_member_webs
tentura_request_offers tentura_request_participants tentura_request_pending_forwards
tentura_request_plan tentura_request_plan_ack tentura_request_plan_restore
tentura_request_plan_revision tentura_request_plan_revisions
tentura_request_plan_save tentura_request_plan_step_cant_make
tentura_request_plan_step_done tentura_request_publish tentura_request_reopen
tentura_request_review tentura_request_review_act tentura_request_review_revoke
tentura_request_roster tentura_request_search tentura_request_share
tentura_request_state tentura_request_status_set tentura_request_unarchive
tentura_request_update tentura_requests_list tentura_routing_mute_set
tentura_routing_mutes tentura_seed_routing_attestation tentura_share_cancel
tentura_share_preapproval_revoke tentura_share_update tentura_steward_promote
tentura_tags_apply tentura_tags_list tentura_team_acquaintances tentura_ties_set
tentura_unblock
''';
