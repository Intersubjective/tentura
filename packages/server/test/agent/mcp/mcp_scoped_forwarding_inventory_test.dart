@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' show max, min;

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../grants/agent_grants_pg_fixture.dart' show readScope;
import '../requests/mcp_forward_reads_fixture.dart'
    show forwardReads, inboundTool, treeTool;
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const _evidence = 'packages/server/test/agent/parity/r03_pg_test.dart';
const _required = {
  'gql.BeaconForwardGraph': treeTool,
  'gql.BeaconHelpOffererForwardPath': treeTool,
  'gql.ForwardInboundSources': inboundTool,
};

Future<void> main() async {
  test(
    'the published forwarding inventory accounts for every graph, route and inbound surface',
    () {
      final inventory = readInventory();
      final report = coverageArtifact('md');
      final descriptors = actionDescriptors(inventory);
      // Completed rows can drop the owner. Moving a row must not erase it.
      final ids = {
        ..._required.keys,
        'gql.BeaconInvolvementData',
        'gql.BeaconInvolvementsData',
        'gql.ForwardEdgesFetch',
        'gql.ForwardReasonsFetch',
        'gql.ProfileForwardedToUser',
        'screen.ForwardsGraphScreen',
        for (final row in inventoryRows(inventory))
          if (row['owner'] == 'R03') row['id']! as String,
      };
      for (final id in ids) {
        final row = rowById(inventory, id);
        final status = row['status'];
        expect(status, isIn(['full', 'partial', 'excluded']), reason: id);
        final lines = report
            .split('\n')
            .where((line) => line.contains('`$id` $status'));
        expect(lines, isNotEmpty, reason: 'Missing $id $status in the report');
        if (status == 'partial') {
          expect(
            row['owner'],
            isA<String>().having((text) => text.trim(), 'owner', isNotEmpty),
          );
          expect(
            row['gap'] ??
                row['remainingGap'] ??
                row['gapReason'] ??
                row['reviewedReason'],
            isA<String>().having(
              (text) => text.trim(),
              'remaining gap',
              isNotEmpty,
            ),
            reason: id,
          );
        } else if (status == 'excluded') {
          expect(
            row['exclusionReason'],
            isA<String>().having(
              (text) => text.trim(),
              'specific reason',
              isNotEmpty,
            ),
          );
        }
        if (_required[id] case final tool?) {
          expect(status, 'full');
          expect(names(row, 'tools'), contains(tool));
          expect(row['authorization'], contains(readScope));
          expect(names(row, 'visibleUnder'), containsAll(['full', readScope]));
          expect(row['testPath'], _evidence);
          expect(lines, contains(allOf(contains(tool), contains(readScope))));
          expect(descriptors, contains(tool));
          expect(descriptors[tool]!['kind'], 'read');
          expect(names(descriptors[tool]!, 'scopes'), [readScope]);
        }
      }
      expect(report, contains(_evidence));
      expect(File('$repoRoot/$_evidence').existsSync(), isTrue);
    },
  );

  for (final language in ['en', 'ru']) {
    test(
      '$language guide explains source selection, helper paths, visible dead ends and why omissions prove nothing',
      () {
        final pages = Directory('assets/agent_guide/$language')
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.md'));
        final text = pages
            .map((file) => file.readAsStringSync())
            .join('\n')
            .replaceAll(RegExp(r'\s+'), ' ');
        for (final word in [...forwardReads, 'helper_id', 'deadEnd']) {
          expect(text, contains(word));
        }
        // Check the explanation near these tools, not unrelated privacy advice.
        final english = language == 'en';
        for (final (label, topic) in [
          (
            inboundTool,
            english
                ? 'inbound|source|sent (?:it|the request) to you|forwarded to you'
                : 'входящ|источник|переслал',
          ),
          (
            'helper_id',
            english ? 'path|route|chain' : 'путь|пути|цепоч|маршрут',
          ),
          (
            'deadEnd',
            english ? 'visible|can see|shown' : 'видим|видно|видите|доступн',
          ),
          (
            'deadEnd',
            english ? 'offer|accepted|helper' : 'предлож|помощ|помог|принят',
          ),
        ]) {
          expect(
            text,
            matches(
              RegExp(
                '(?:$label.{0,400}(?:$topic)|(?:$topic).{0,400}$label)',
                caseSensitive: false,
              ),
            ),
            reason: label,
          );
        }
        final anonymous = RegExp(
          english ? 'anonymous|anonymized|masked' : 'аноним|обезлич',
          caseSensitive: false,
        );
        final warning = RegExp(
          english
              ? 'cannot|can.t|does not|do not|don.t|doesn.t|nothing|no evidence|no proof|never|not infer|not evidence'
              : 'нельзя|ничего|не (?:означа|доказ|говор|показыва|делай|следу|делат|позвол|подтвержд|значит|свидетельств)',
          caseSensitive: false,
        );
        final recipients = RegExp(
          english
              ? 'recipien|receiv|sent to|forwarded to|who else|got the request'
              : 'получ|кому|адресат',
          caseSensitive: false,
        );
        final omitted = RegExp(
          english
              ? 'missing|omitt|absen|unseen|hidden|not (?:shown|visible|listed)|invisible'
              : 'отсутств|пропущ|скрыт|не вид|нет в|невидим|не показан',
          caseSensitive: false,
        );
        expect(
          anonymous.allMatches(text).any((match) {
            final context = text.substring(
              max(0, match.start - 450),
              min(text.length, match.end + 450),
            );
            return warning.hasMatch(context) &&
                recipients.hasMatch(context) &&
                omitted.hasMatch(context);
          }),
          isTrue,
          reason:
              'Explain why anonymous or absent people do not disclose other recipients',
        );
      },
    );
  }

  test(
    'the snapshot includes both reads and passes the production coverage and schema audits',
    () async {
      for (final args in [
        <String>[],
        ['--check-schema-snapshot'],
      ]) {
        final result = await runChecker(args);
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
      }
      expect(
        _snapshot()['tools'],
        allOf(contains(treeTool), contains(inboundTool)),
      );
    },
    timeout: const Timeout(Duration(minutes: 7)),
  );

  await McpPgFixture.register('forward_schemas', (fixture) {
    test(
      'live discovery matches both new frozen schemas and all earlier input and output contracts',
      () async {
        final api = fixture();
        final snapshot = _snapshot();
        final frozen = snapshot['tools']! as InventoryJson;
        final token = await api.issue(scopes: authorizeScopes);
        final listed = listedMcpTools(
          await listMcpTools(
            api.probe,
            token.access,
            revision: snapshot['revision']! as String,
          ),
        );
        final live = {for (final entry in listed) entry['name']: entry};
        final old = _priorNames.trim().split(RegExp(r'\s+')).toSet();
        final earlier = <String, InventoryJson>{};
        for (final name in [...forwardReads, ...old]) {
          expect(live, contains(name));
          expect(frozen, contains(name));
          final expected = frozen[name]! as InventoryJson;
          final fields = <String, Object?>{};
          for (final key in ['inputSchema', 'outputSchema']) {
            expect(live[name]![key], isA<InventoryJson>());
            expect(live[name]![key], expected[key], reason: '$name $key');
            fields[key] = expected[key];
          }
          if (old.contains(name)) {
            earlier[name] = beforeBatonActions(name, fields);
          }
        }
        expect(
          sha256
              .convert(utf8.encode(jsonEncode(_canonical(earlier))))
              .toString(),
          _digest,
          reason: 'Refreshing the snapshot must not rewrite earlier schemas',
        );
      },
    );
  });
}

InventoryJson _snapshot() =>
    jsonDecode(File(legacySchemaSnapshot).readAsStringSync()) as InventoryJson;

Object? _canonical(Object? value) => switch (value) {
  final InventoryJson map => {
    for (final key in map.keys.toList()..sort()) key: _canonical(map[key]),
  },
  final List<Object?> items => items.map(_canonical).toList(),
  _ => value,
};

// Freeze just the pre-existing input/output pairs, not replay examples or future additions.
const _digest =
    '1fa50a474b4a98185da155aacd1bb0485d6f8d6a9630165a3cf2940394d4c7c7';
const _priorNames = '''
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
tentura_field_unpin tentura_guide tentura_help_offers tentura_invitation_accept
tentura_invitation_create tentura_invitation_delete tentura_invitation_get
tentura_invitation_update tentura_invitations_list tentura_invite_genealogy
tentura_invite_genealogy_children tentura_invite_prompt_states
tentura_invite_seed_prompt_answer tentura_invite_seed_prompt_skip
tentura_invites_prepare tentura_joiner_review tentura_joiner_review_acknowledge
tentura_member_remove tentura_my_author_invites tentura_my_help_offer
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
tentura_profile_update tentura_questions_access tentura_questions_ban
tentura_questions_unban tentura_request_author_invites tentura_request_close
tentura_request_discard tentura_request_draft tentura_request_forward_candidates
tentura_request_get tentura_request_member_webs tentura_request_offers
tentura_request_participants tentura_request_publish tentura_request_reopen
tentura_request_roster tentura_request_search tentura_request_share
tentura_request_state tentura_request_update tentura_requests_list
tentura_seed_routing_attestation tentura_share_cancel tentura_steward_promote
tentura_tags_apply tentura_tags_list tentura_team_acquaintances tentura_ties_set
tentura_unblock
''';
