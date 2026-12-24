@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../requests/mcp_forward_controls_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const _surfaces = {
  'gql.BeaconForwardMarkRead': markRead,
  'gql.BeaconForwardingOpen': openForwarding,
  'gql.ConfirmOfferedRequestForward': confirmOffer,
  'gql.ForwardCancel': 'tentura_share_cancel',
  'gql.ForwardPreapprovalRevoke': revokeApproval,
  'gql.ForwardRequestToPlaceholder': 'tentura_request_share',
  'gql.ForwardUpdate': updateShare,
  'gql.MyRoutingTags': routingRead,
  'gql.PhantomForwardCancel': dismissOffer,
  'gql.SetRoutingMute': setMute,
};
final _new = [...controls.keys, ...controlReads];

// Match the effect and its object in the same passage as the action. Remove
// wire names before matching so the tool list alone cannot supply either.
const _descriptions = {
  'en': {
    updateShare: [
      r'\b(edit|updat|revis|chang|correct|replac)',
      r'\b(note|reason|message)',
    ],
    pendingRead: [
      r'\b(list|show|view|read|return|inspect|check|see|fetch)',
      r'\b(pending|offered|placeholder|undelivered)',
    ],
    confirmOffer: [
      r'\b(confirm|deliver|send)',
      r'\b(offer|linked|saved|pending)',
    ],
    dismissOffer: [
      r'\b(dismiss|hid|snooz|remov|clear)',
      r'\b(prompt|reminder|activity|notification|alert)',
    ],
    revokeApproval: [
      r'\b(revok|revoc|withdraw|remov|cancel|rescind)',
      r'\b(pre[ -]?approv|automatic admission)',
    ],
    openForwarding: [
      r'\b(open|enabl|allow|turn on)',
      r'\b(forward|reshar|shar)',
    ],
    routingRead: [
      r'\b(list|show|view|read|return|inspect|check|see|fetch)',
      r'\b(mut(e|ing)|silenced|suppressed)',
    ],
    setMute: [
      r'\b(unmute|mute|silence|toggle|suppress|disable|enable)',
      r'\b(capabilit|slug|tag|routing|skill)',
    ],
    markRead: [
      r'\b(mark|stamp|record|acknowledg|set)',
      r'\b(read|seen|receipt)',
    ],
  },
  'ru': {
    updateShare: [
      'измен|обнов|прав|замен|редакт',
      'заметк|записк|комментари|сообщени|причин|текст|поясн',
    ],
    pendingRead: [
      'спис|покаж|показыв|смотр|возвращ|получ|проверь|провер|вывод',
      'ожида|отлож|предлож|достав|пересыл|заглуш',
    ],
    confirmOffer: [
      'подтверд|подтверж|достав|отправ',
      'предлож|связан|привязан|сохран|ожида|отлож',
    ],
    dismissOffer: [
      'скры|скро|убира|убер|отлож|закры|закро',
      'подсказ|напомин|активност|уведомлен|предлож|карточк',
    ],
    revokeApproval: [
      'отозв|отзыв|отзыва|отмен|сня|сним|убир',
      'одобр|автодопуск|предварительн|автоматическ',
    ],
    openForwarding: [
      'откр|разреш|включ|позвол',
      'пересы|перешл|делиться|распростран',
    ],
    routingRead: [
      'спис|покаж|показыв|смотр|возвращ|получ|проверь|провер|вывод',
      'заглуш|приглуш|отключ|выключ|без звук|скрыт',
    ],
    setMute: [
      'заглуш|приглуш|отключ|включ|выключ|верн|сним|убир',
      'навык|метк|маршрут|тег|тэг|подбор|компетенц|способност|умени',
    ],
    markRead: [
      'отмет|отмеч|помет|помеч|фиксир|установ',
      'прочт|прочита|просмотр|чтени',
    ],
  },
};

// A concrete gap identifies what is out of scope and how the surface is
// limited. A bare topic, status label or placeholder is not an explanation.
void _expectExplanation(Object? value, String id) {
  expect(value, isA<String>(), reason: '$id needs an explanation');
  final text = value! as String;
  expect(
    text,
    isNot(matches(RegExp(r'\b(TODO|TBD|FIXME)\b', caseSensitive: false))),
    reason: id,
  );
  expect(
    text,
    matches(
      RegExp(
        r'\b(no|not|only|except|without|outside|exclud\w*|unsupported|unavailable|cannot|limited|restricted|lack\w*|omit\w*|require\w*|instead|defer\w*|remain\w*|because|doesn.t|can.t)\b',
        caseSensitive: false,
      ),
    ),
    reason: '$id must explain the restriction or exclusion',
  );
  expect(
    text,
    matches(
      RegExp(
        r'\b(posts?|requests?|forward\w*|shar\w*|cancel\w*|inbound|placeholder\w*|phantom\w*|pending|deliver\w*|rout\w*|mut\w*|receipts?|approv\w*|preapprov\w*|offer\w*|recipient\w*|invit\w*|capabilit\w*|sender\w*|policy|edge\w*|screen\w*|notification\w*|UI)\b',
        caseSensitive: false,
      ),
    ),
    reason: '$id must identify the affected operation, target or surface',
  );
}

Future<void> main() async {
  test(
    'both inventories account for each manual forwarding surface and explain residual gaps',
    () {
      final inventory = readInventory();
      final rows = inventoryRows(inventory);
      final actions = actionDescriptors(inventory);
      final report = coverageArtifact('md');
      final ids = {
        ..._surfaces.keys,
        'screen.RoutingMuteScreen',
        for (final row in rows)
          if (row['owner'] == 'R04') row['id']! as String,
      };
      for (final id in ids) {
        final row = rowById(inventory, id);
        final status = row['status'];
        expect(status, isIn(['full', 'partial', 'excluded']), reason: id);
        expect(report, contains('`$id` $status'));
        if (status != 'full') {
          final reason = status == 'excluded'
              ? row['exclusionReason']
              : row['gap'];
          _expectExplanation(reason, id);
          final line = const LineSplitter()
              .convert(report)
              .singleWhere(
                (line) => line.contains('`$id` $status'),
              );
          _expectExplanation(line.split('`$id` $status').last, id);
        }
        if (_surfaces[id] case final tool?) {
          expect(names(row, 'tools'), contains(tool), reason: id);
        }
      }
      for (final tool in _new) {
        expect(actions, contains(tool));
        expect(report, contains(tool));
        final evidence = rows.where(
          (row) => names(row, 'tools').contains(tool),
        );
        expect(evidence, isNotEmpty, reason: tool);
        final scope = names(actions[tool]!, 'scopes').single;
        expect(scope, isIn(authorizeScopes));
        expect(
          evidence.any(
            (r) =>
                r['authorization'].toString().contains(scope) &&
                r['testPath'] != null &&
                File('$repoRoot/${r['testPath']}').existsSync(),
          ),
          isTrue,
          reason: tool,
        );
      }
    },
  );

  for (final language in ['ru', 'en']) {
    for (final tool in _new) {
      test('the $language guide explains what $tool does', () {
        final passages = Directory('assets/agent_guide/$language')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.md'))
            .expand((f) => f.readAsStringSync().split(RegExp(r'\n\s*\n')));
        final terms = _descriptions[language]![tool]!.map(
          (pattern) => RegExp(pattern, caseSensitive: false),
        );
        final name = RegExp('\\b$tool\\b');
        final descriptions = passages
            .where(name.hasMatch)
            .map(
              (passage) => passage.replaceAll(RegExp(r'\b\w+_\w+\b'), ''),
            );
        expect(
          descriptions.any(
            (text) => terms.every((term) => term.hasMatch(text)),
          ),
          isTrue,
          reason:
              'Describe the action and its target together with $tool in the $language guide',
        );
      });
    }
  }

  await McpPgFixture.register('control_schemas', (fixture) {
    test(
      'new schemas match production and all earlier input and output contracts remain frozen',
      () async {
        final snapshot =
            jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
                as InventoryJson;
        final frozen = snapshot['tools']! as InventoryJson;
        final token = await fixture().issue(scopes: authorizeScopes);
        final descriptors = listedMcpTools(
          await listMcpTools(
            fixture().probe,
            token.access,
            revision: snapshot['revision']! as String,
          ),
        );
        final live = {for (final entry in descriptors) entry['name']: entry};
        final old = _earlier.trim().split(RegExp(r'\s+')).toSet();
        final prior = <String, InventoryJson>{};
        for (final name in [...old, ..._new]) {
          expect(live.keys, contains(name));
          expect(frozen, contains(name));
          final contract = frozen[name]! as InventoryJson;
          final pair = <String, Object?>{};
          for (final key in ['inputSchema', 'outputSchema']) {
            expect(live[name]![key], isA<InventoryJson>());
            expect(live[name]![key], contract[key], reason: '$name $key');
            pair[key] = contract[key];
          }
          if (old.contains(name)) {
            prior[name] = beforeBatonActions(name, pair);
          }
        }
        expect(
          sha256.convert(utf8.encode(jsonEncode(_canonical(prior)))).toString(),
          _digest,
        );
        final actions = actionDescriptors(readInventory());
        for (final name in _new) {
          expect(live[name]!['scopes'], actions[name]!['scopes'], reason: name);
        }
      },
    );
  });
}

Object? _canonical(Object? value) => switch (value) {
  final InventoryJson map => {
    for (final key in map.keys.toList()..sort()) key: _canonical(map[key]),
  },
  final List<Object?> items => items.map(_canonical).toList(),
  _ => value,
};

// Pin only existing schema pairs. Adding unrelated tools or replay examples
// later should not require refreshing this baseline.
const _digest =
    '853106a0542408a6dd6794b9d3efc42cdf4f39b13fc58e4cd1d7275d4a517f36';
const _earlier = '''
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
tentura_invites_prepare tentura_joiner_review tentura_joiner_review_acknowledge
tentura_member_remove tentura_my_author_invites tentura_my_help_offer
tentura_network_changes tentura_network_statistics tentura_offer_accept
tentura_offer_decline tentura_offer_decline_remaining tentura_offer_help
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
tentura_request_draft tentura_request_forward_candidates
tentura_request_forward_tree tentura_request_get
tentura_request_inbound_forwards tentura_request_member_webs
tentura_request_offers tentura_request_participants tentura_request_publish
tentura_request_reopen tentura_request_roster tentura_request_search
tentura_request_share tentura_request_state tentura_request_update
tentura_requests_list tentura_seed_routing_attestation tentura_share_cancel
tentura_steward_promote tentura_tags_apply tentura_tags_list
tentura_team_acquaintances tentura_ties_set tentura_unblock
''';
