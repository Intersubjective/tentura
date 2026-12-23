@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../requests/mcp_fact_write_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart';
import 'mcp_transport_fixture.dart';

const _evidence = 'packages/server/test/agent/parity/f02_pg_test.dart';
const _codes = [
  'conflict',
  'already_pinned',
  'fact_removed',
  'revision_not_found',
  'fact_not_editable',
];
const _quote = ['quoted_fact_id', 'quoted_fact_revision_seq'];

Future<void> main() async {
  for (final MapEntry(key: id, value: tool) in factWrites.entries) {
    test(
      '$id publishes its full discussion write contract and executable evidence',
      () {
        final inventory = readInventory();
        final row = rowById(inventory, id);
        expect(row['status'], 'full');
        expect(names(row, 'tools'), contains(tool));
        expect(row['testPath'], _evidence);
        expect(File('$repoRoot/$_evidence').existsSync(), isTrue);
        expect(row['authorization'], contains('discussions.write'));
        expect(
          actionDescriptors(inventory)[tool],
          containsPair('scopes', ['discussions.write']),
        );
        final report = coverageArtifact('md');
        expect(report, contains(_evidence));
        expect(
          report.split('\n'),
          contains(
            allOf(
              contains('`$id` full'),
              contains(tool),
              contains('discussions.write'),
            ),
          ),
        );
      },
    );
  }
  for (final language in ['en', 'ru']) {
    test(
      '$language Request guide explains Fact maintenance, exact quotes and rereading after conflicts',
      () {
        final guide = File(
          'assets/agent_guide/$language/requests.md',
        ).readAsStringSync();
        for (final word in [
          ...factWrites.values,
          discussionPost,
          ..._quote,
          ..._codes,
        ]) {
          expect(guide, matches(RegExp('\\b$word\\b')), reason: word);
        }
        expect(documentedReasonCodes(readInventory()), containsAll(_codes));
        final reread = RegExp(
          language == 'en'
              ? 're-?read|read (?:it |the fact )?again|re-?fetch|refresh|fetch (?:the )?(?:latest|current)|reload'
              : 'перечит|повторно (прочит|запрос|получ)|снова (прочит|запрос|получ)|обновите|заново (прочит|запрос|получ)',
          caseSensitive: false,
        );
        expect(
          guide.split(RegExp('^#{1,4} ', multiLine: true)),
          contains(
            allOf(
              contains('conflict'),
              contains(RegExp('tentura_fact_(correct|restore|get)')),
              matches(reread),
            ),
          ),
        );
      },
    );
  }

  await McpPgFixture.register('fact_write_schemas', (fixture) {
    test(
      'a discussion-only writer discovers all Fact writes and only removal is destructive',
      () async {
        final api = fixture();
        final token = (await api.issue(scopes: ['discussions.write'])).access;
        final listed = listedMcpTools(await listMcpTools(api.probe, token));
        for (final tool in factWrites.values) {
          final entry = listed.singleWhere(
            (t) => t['name'] == tool,
            orElse: () => {},
          );
          expect(entry['securitySchemes'], [
            containsPair('scopes', ['discussions.write']),
          ], reason: tool);
          expect(
            entry['annotations'],
            allOf(
              containsPair('readOnlyHint', false),
              containsPair('destructiveHint', tool == removeFact),
            ),
            reason: tool,
          );
        }
      },
    );
    test(
      'published schemas match discovery and the two optional quote fields are the only legacy schema change',
      () async {
        final api = fixture();
        final token = (await api.issue(scopes: authorizeScopes)).access;
        final entries = listedMcpTools(await listMcpTools(api.probe, token));
        final live = {for (final entry in entries) entry['name']: entry};
        final frozen =
            (jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
                    as JsonObject)['tools']!
                as JsonObject;
        final prior = _priorNames
            .trim()
            .split(RegExp(r'\s+'))
            .map((name) => 'tentura_$name');
        final schemas = <String, JsonObject>{};
        for (final name in [...prior, ...factWrites.values]) {
          expect(frozen, contains(name));
          expect(live, contains(name));
          final snapshot = frozen[name]! as JsonObject;
          schemas[name] = {
            for (final field in ['inputSchema', 'outputSchema'])
              field: snapshot[field],
          };
          for (final field in schemas[name]!.keys) {
            expect(
              live[name]![field],
              isA<JsonObject>(),
              reason: '$name $field',
            );
            expect(live[name]![field], snapshot[field], reason: '$name $field');
          }
        }
        for (final name in factWrites.values) {
          final input = schemas[name]!['inputSchema']! as JsonObject;
          final properties = input['properties']! as JsonObject;
          expect(
            properties.keys,
            containsAll([
              'confirm',
              'operation_id',
              'request_id',
              ...actionFields(name, 'card').keys,
              if (name == pinFact) 'source_message_id',
              if (name == correctFact) 'attachment_ids',
            ]),
            reason: name,
          );
        }
        final post = schemas[discussionPost]!['inputSchema']! as JsonObject;
        final properties = post['properties']! as JsonObject;
        // Remove only the two extensions from the in-memory copy. Even a
        // change to the required fields or the post output must fail the digest.
        expect(properties.remove(_quote.first), containsPair('type', 'string'));
        expect(properties.remove(_quote.last), containsPair('type', 'integer'));
        final original = {for (final name in prior) name: schemas[name]};
        expect(
          sha256
              .convert(utf8.encode(jsonEncode(_canonical(original))))
              .toString(),
          '3df390969a9bb6e45fe90e6435e1359a448a2b6aa4fe682c21ce8c6ebf679e60',
          reason: 'Existing public input or output changed',
        );
      },
    );
  });

  test(
    'the live coverage audit accepts the published Fact write inventory',
    () async {
      expect(coverageArtifact('md'), contains(_evidence));
      expectAccepted(await checkCoverage(), 'Fact write coverage');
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

// Freeze only the prior surface, not future tools or example payloads.
const _priorNames = '''
attachment_read attention attention_ack author_invite_accept
author_invite_create author_invite_decline author_invite_revert_decline
author_invite_withdraw block candidate_assess cant_help
capability_set_viewer_visible commitment_release connect contact_delete
contacts_check contacts_list context_add context_delete contexts_list
coordination_response_set disconnect discussion_act discussion_attach
discussion_delete discussion_post discussion_read discussion_watermarks
fact_copy_destinations fact_get fact_origin fact_revisions fact_search
facts_list field_acknowledge_new field_anchors field_anchors_apply
field_anchors_reset field_arrange field_favourite_restore field_get
field_hidden_items field_hide field_pin field_requests field_restore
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
person_private_labels_set person_relationships person_remove
person_tag_create person_tag_delete person_tag_evidence
person_tag_members_apply person_tag_memberships person_tag_restore
person_tag_suggestion_record person_tag_suggestion_state person_tag_update
person_tags_of person_update phantom_add_to_my_map phantom_hidden_entries
phantom_hide phantom_hint_dismiss phantom_invite_from_shared
phantom_invite_rotate phantom_link phantom_link_proposal_answer
phantom_link_proposal_remove_me phantom_request_removal phantom_unhide
phantom_unmerge post_attachment_add post_attachment_remove post_close
post_draft post_first_responses post_get post_leave post_list post_mute
post_publish post_recipients post_return post_shorten post_state post_unmute
profile_update questions_access questions_ban questions_unban
request_archive request_author_invites request_cancel request_close
request_close_now request_delete request_discard request_draft request_edit
request_extend request_forward_candidates request_forward_tree request_get
request_inbound_forwards request_media_set request_media_stage
request_member_webs request_offers request_participants
request_pending_forwards request_plan request_plan_ack request_plan_restore
request_plan_revision request_plan_revisions request_plan_save
request_plan_step_cant_make request_plan_step_done request_publish
request_reopen request_review request_review_act request_review_revoke
request_roster request_search request_share request_state request_status_set
request_unarchive request_update requests_list routing_mute_set
routing_mutes seed_routing_attestation share_cancel share_preapproval_revoke
share_update steward_promote tags_apply tags_list team_acquaintances
ties_set unblock
''';
