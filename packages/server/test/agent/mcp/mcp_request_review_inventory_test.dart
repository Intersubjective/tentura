@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../requests/mcp_request_review_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const _operations = {
  'ClosureState': reviewTool,
  'ClosureResultForViewer': reviewTool,
  'ClosureSaveOutcome': actTool,
  'ClosureSaveStory': actTool,
  'ClosureSaveAuthorSplit': actTool,
  'ClosureSaveAcknowledgements': actTool,
  'ClosureToggleSupport': actTool,
  'ClosureDone': actTool,
  'ClosureSkip': actTool,
  'ClosureSetMark': actTool,
  'RevokeAcknowledgement': revokeTool,
};
const _scopes = {
  reviewTool: 'tentura.read',
  actTool: 'requests.write',
  revokeTool: 'requests.write',
};

Future<void> main() async {
  test(
    'the coverage report gives a reproducible Request review check and agrees with each app operation',
    () {
      final inventory = readInventory();
      final descriptors = actionDescriptors(inventory);
      final section = coverageArtifact(
        'md',
      ).split(RegExp(r'^## R06\b', multiLine: true));
      expect(section, hasLength(2));
      final report = section.last.split(RegExp('^## ', multiLine: true)).first;
      expect(
        report,
        contains(
          'scripts/run_tests.sh server-files test/agent/parity/r06_pg_test.dart',
        ),
      );
      // A GraphQL result alone is not evidence that the helper saw a card.
      const browserTarget = 'integration_test/closure_episode_e2e_test.dart';
      expect(
        File('$repoRoot/packages/client/$browserTarget').existsSync(),
        isTrue,
      );
      expect(
        report,
        matches(
          RegExp(
            r'scripts/run_client_integration_web_local\.sh\s+'
            r'(?:--browser-dimension(?:=|\s+)\d+x\d+\s+)?'
            '${RegExp.escape(browserTarget)}',
          ),
        ),
        reason: 'Include the separate result-card browser run in the evidence',
      );
      for (final item in _operations.entries) {
        final id = 'gql.${item.key}';
        final tool = item.value;
        final scope = _scopes[tool]!;
        final row = rowById(inventory, id);
        expect(row['status'], isIn(['full', 'partial']), reason: id);
        expect(names(row, 'tools'), contains(tool));
        expect(row['authorization'], contains(scope));
        expect(descriptors[tool], containsPair('scopes', [scope]));
        final path = row['testPath']! as String;
        expect(path, endsWith('_test.dart'));
        expect(File('$repoRoot/$path').existsSync(), isTrue, reason: path);
        expect(
          report.split('\n'),
          contains(
            allOf(
              contains('`$id` ${row['status']}'),
              contains(tool),
              contains(scope),
              contains(path),
            ),
          ),
        );
      }
      for (final name in [
        'read',
        'author',
        'vote',
        'marks',
        'credit',
        'revoke',
        'denial',
        'replay',
        'joiner',
      ]) {
        expect(report, contains('mcp_request_review_${name}_pg_test.dart'));
      }
      expect(report, contains('mcp_request_review_inventory_test.dart'));
    },
  );
  for (final lang in ['en', 'ru']) {
    test(
      '$lang Request guide explains each review decision and prohibits guessing the user’s judgement',
      () {
        final guide = File(
          'assets/agent_guide/$lang/requests.md',
        ).readAsStringSync().toLowerCase();
        final passages = guide
            .split(RegExp('^#{1,6} ', multiLine: true))
            .where((part) => part.contains(reviewTool))
            .join('\n');
        for (final name in _scopes.keys) {
          expect(passages, matches(RegExp('\\b$name\\b')));
        }
        // A tool list is not an explanation. Require an action token and
        // its effect together, in a paragraph about the corresponding tool.
        for (final (action, en, ru) in const [
          ('outcome', 'notdone|cantjudge|judg|completed', 'оцен|выполн|судить'),
          (
            'story',
            'closing|summary|what happened|how it went|body|narrative',
            'истори|рассказ|как прош|итог|текст',
          ),
          ('split', 'shares?|percent|pct|%', 'дол|распредел|процент|%'),
          (
            'support',
            'draft|colleague|peer|choose|select',
            'поддерж|черновик|коллег|выбр',
          ),
          (
            'done',
            'commit|submit|count|finali[sz]',
            'учт|засчит|отправ|зафикс|подтверд',
          ),
          (
            'skip',
            'without support|no support|without (?:a )?(?:choice|vote)|empty (?:vote|ballot)',
            'без поддерж|не поддерж|без выбор|пустой голос',
          ),
          (
            'mark',
            'bookmark|private|only (?:you|the user)',
            'заклад|личн|приват|только вам',
          ),
          (
            'acknowledge',
            'tags?|credit|contribution|skills?',
            'вклад|тег|навык',
          ),
          (
            'revoke',
            'withdraw|retract|remove|undo|revok',
            'отзыв|отозв|отмен|отзыва|убра',
          ),
        ]) {
          final revoke = action == 'revoke';
          final tool = revoke ? revokeTool : actTool;
          final token = RegExp('\\b${revoke ? tool : action}\\b');
          final descriptions = passages
              .split(RegExp(r'\n\s*\n'))
              .where((p) => p.contains(RegExp('\\b$tool\\b')))
              .expand((p) => p.split(RegExp('[.!?;]')))
              .where(token.hasMatch)
              .map((text) => text.replaceAll(RegExp(r'tentura_\w+'), ''));
          expect(
            descriptions,
            contains(matches(lang == 'en' ? en : ru)),
            reason: '$tool must explain $action in $lang',
          );
        }
        expect(
          passages,
          matches(
            lang == 'en'
                ? "(?:never|do not|don't|must not|cannot)[^.!?]{0,100}(?:infer|guess|assume|invent|decide|fill in)[^.!?]{0,150}(?:judg|outcome|decision|vote|review|credit|user)"
                : '(?:не |нельзя|запрещ)[^.!?]{0,100}(?:вывод|угады|додумы|реша|придумы|предполаг|домыс|припис|подстав)[^.!?]{0,150}(?:оцен|сужд|решен|голос|итог|пользовател|человек)',
          ),
        );
      },
    );
  }
  await McpPgFixture.register('review_schemas', (fixture) {
    test(
      'discovery advertises review scope and safety hints, preserving every earlier input and output schema',
      () async {
        final snapshot =
            jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
                as InventoryJson;
        final frozen = snapshot['tools']! as InventoryJson;
        final api = fixture();
        final grant = await api.issue(scopes: authorizeScopes);
        final tools = listedMcpTools(
          await listMcpTools(
            api.probe,
            grant.access,
            revision: snapshot['revision']! as String,
          ),
        );
        final live = {for (final tool in tools) tool['name']: tool};
        final prior = <String, InventoryJson>{};
        for (final name in [
          ..._scopes.keys,
          ..._previous.trim().split(RegExp(r'\s+')),
        ]) {
          expect(live.keys, contains(name));
          expect(frozen.keys, contains(name));
          final schema = frozen[name]! as InventoryJson;
          final tool = live[name]!;
          final pair = <String, Object?>{};
          for (final key in ['inputSchema', 'outputSchema']) {
            expect(schema[key], isA<InventoryJson>());
            expect(tool[key], schema[key], reason: '$name $key');
            pair[key] = schema[key];
          }
          if (_scopes.containsKey(name)) {
            expect(
              tool['annotations'],
              allOf(
                containsPair('readOnlyHint', name == reviewTool),
                containsPair('destructiveHint', name == revokeTool),
              ),
            );
            expect(tool['securitySchemes'], [
              containsPair('scopes', [_scopes[name]]),
            ]);
            expect(schema['legacyCalls'], isNotEmpty);
          } else {
            prior[name] = beforeBatonActions(name, pair);
          }
        }
        expect(
          sha256.convert(utf8.encode(jsonEncode(_canonical(prior)))).toString(),
          _digest,
        );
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

// Pin only the pre-review tools so later additive registrations remain legal.
const _digest =
    'bbefa65f1a6a1457b664280f29c05cab5594af89dc2c16b0e2f1016b341551cf';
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
tentura_request_archive tentura_request_author_invites tentura_request_cancel
tentura_request_close tentura_request_close_now tentura_request_delete
tentura_request_discard tentura_request_draft tentura_request_edit
tentura_request_extend tentura_request_forward_candidates
tentura_request_forward_tree tentura_request_get
tentura_request_inbound_forwards tentura_request_media_set
tentura_request_media_stage tentura_request_member_webs tentura_request_offers
tentura_request_participants tentura_request_pending_forwards
tentura_request_plan tentura_request_plan_ack tentura_request_plan_restore
tentura_request_plan_revision tentura_request_plan_revisions
tentura_request_plan_save tentura_request_plan_step_cant_make
tentura_request_plan_step_done tentura_request_publish tentura_request_reopen
tentura_request_roster tentura_request_search tentura_request_share
tentura_request_state tentura_request_status_set tentura_request_unarchive
tentura_request_update tentura_requests_list tentura_routing_mute_set
tentura_routing_mutes tentura_seed_routing_attestation tentura_share_cancel
tentura_share_preapproval_revoke tentura_share_update tentura_steward_promote
tentura_tags_apply tentura_tags_list tentura_team_acquaintances
tentura_ties_set tentura_unblock
''';
