@Tags(['pg', 'repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart';

// Each full action must cite the MCP suite that exercises that action,
// or the parity entrypoint that actually registers that suite. A GraphQL-only
// test, even one that exists and passes, is not MCP evidence.
const _suites = {
  'mcp_contacts_pg_test.dart': [
    'gql.ContactSet',
    'gql.ContactDelete',
    'gql.MyContacts',
  ],
  'mcp_person_notes_pg_test.dart': [
    'gql.PersonNote',
    'gql.PersonNoteDelete',
    'gql.PersonNoteSearch',
    'gql.PersonNoteUpsert',
  ],
  'mcp_private_avatars_pg_test.dart': [
    'gql.PersonPrivateAvatarDelete',
    'gql.PersonPrivateAvatarUpload',
    'route.get.api-v2-private-avatars',
  ],
  'mcp_capability_labels_pg_test.dart': [
    'gql.CapabilityPrivateLabelSet',
    'gql.MyPrivateLabelsForUser',
    'gql.PhantomCapabilityLabels',
    'gql.PhantomCapabilityLabelsSet',
  ],
  'mcp_person_tag_evidence_pg_test.dart': [
    'gql.CapabilityTagEvidence',
    'gql.PersonCapabilityCues',
    'gql.SubjectiveTags',
    'gql.TagExplanation',
  ],
  'mcp_contexts_pg_test.dart': [
    'gql.ContextAdd',
    'gql.ContextDelete',
    'gql.ContextFetch',
  ],
  'mcp_people_list_pg_test.dart': [
    'gql.FriendsFetch',
    'gql.PeopleListMetaFetch',
    'screen.FriendsScreen',
  ],
  'mcp_people_context_pg_test.dart': ['gql.UsersFetchByIds'],
  'mcp_capability_outward_pg_test.dart': [
    'gql.CapabilitySetViewerVisible',
    'gql.SeedRoutingAttestation',
  ],
};

void main() => coverageTests();

void coverageTests({Set<String>? registered}) {
  test(
    'personal knowledge actions have evidence, matching documentation and compatible live schemas',
    () async {
      final manifest = readInventory();
      final report = coverageArtifact('md');
      final rows = inventoryRows(
        manifest,
      ).where((row) => row['owner'] == 'N01');
      final ids = rows.map((row) => row['id']! as String).toSet();
      final evidence = {
        for (final suite in _suites.entries)
          for (final action in suite.value) action: suite.key,
      };
      expect(ids, containsAll(evidence.keys));
      if (registered != null) {
        expect(
          registered,
          containsAll([
            ..._suites.keys,
            'mcp_private_knowledge_side_effects_pg_test.dart',
          ]),
        );
      }
      final tools = <String>{};
      for (final id in ids) {
        final row = rowById(manifest, id);
        final status = row['status'];
        expect(status, isIn(['full', 'excluded']), reason: id);
        expect(report, contains('`$id` $status:'), reason: id);
        if (status == 'excluded') {
          expect(
            (row['exclusionReason'] as String?)?.trim(),
            isNotEmpty,
            reason: id,
          );
        } else {
          expect(names(row, 'tools'), isNotEmpty, reason: id);
          tools.addAll(names(row, 'tools'));
          final path = row['testPath'];
          final suite = evidence[id];
          expect(suite, isNotNull, reason: 'No parity suite for $id');
          expect(
            path,
            isIn([
              'packages/server/test/agent/mcp/$suite',
              'packages/server/test/agent/parity/n01_pg_test.dart',
            ]),
            reason: 'The testPath for $id must exercise it through MCP',
          );
          expect(
            File('$repoRoot/$path').existsSync(),
            isTrue,
            reason: '$id: $path',
          );
        }
      }
      expect(tools, isNotEmpty);
      for (final entry in const {
        'gql.CapabilityTagEvidence': 'tentura_person_tag_evidence',
        'gql.TagExplanation': 'tentura_person_tag_evidence',
        'gql.SubjectiveTags': 'tentura_person_get',
        'gql.PersonCapabilityCues': 'tentura_person_get',
        'gql.UsersFetchByIds': 'tentura_people_context',
        'gql.PeopleListMetaFetch': 'tentura_people_list',
        'gql.FriendsFetch': 'tentura_people_list',
        'screen.FriendsScreen': 'tentura_people_list',
      }.entries) {
        final row = rowById(manifest, entry.key);
        if (row['status'] == 'full') {
          expect(names(row, 'tools'), contains(entry.value), reason: entry.key);
        }
      }
      expectAccepted(await runChecker([]), 'live coverage');
      expectAccepted(
        await runChecker(['--check-schema-snapshot']),
        'legacy schemas',
      );
    },
    timeout: const Timeout(Duration(minutes: 7)),
  );
}
