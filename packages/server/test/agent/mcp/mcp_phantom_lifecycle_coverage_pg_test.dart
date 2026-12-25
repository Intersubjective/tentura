@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart';
import 'mcp_phantom_lifecycle_tools.dart';

const _evidence = {
  'mcp_invitations_pg_test.dart': {
    'InvitationCreate': invitationCreate,
    'InvitationById': invitationGet,
    'InvitationTtl': invitationsList,
    'InvitationsFetchByUserId': invitationsList,
    'InvitationUpdate': invitationUpdate,
    'InvitationDeleteById': invitationDelete,
  },
  'mcp_phantom_invite_rotate_pg_test.dart': {
    'PhantomInviteRotate': inviteRotate,
    'InvitationAccept': invitationAccept,
  },
  'mcp_invite_seed_prompts_pg_test.dart': {
    'InvitePromptStates': promptStates,
    'InviteSeedPromptState': promptStates,
    'InviteSeedPromptSkip': promptSkip,
    'InviteSeedPromptAnswer': promptAnswer,
  },
  'mcp_phantom_link_pg_test.dart': {
    'PhantomLink': link,
    'JoinerReview': review,
    'JoinerReviewAcknowledge': acknowledge,
    'PhantomLinkProposalAnswer': answerProposal,
  },
  'mcp_phantom_unmerge_pg_test.dart': {'PhantomUnmerge': unmerge},
  'mcp_phantom_shared_entries_pg_test.dart': {
    'PhantomHide': hide,
    'PhantomHiddenEntries': hiddenEntries,
    'PhantomUnhide': unhide,
    'PhantomHintDismiss': hintDismiss,
    'PhantomRequestRemoval': requestRemoval,
    'PhantomAddToMyMap': addToMap,
    'PhantomInviteFromShared': inviteFromShared,
    'PhantomLinkProposalRemoveMe': removeMe,
  },
  'mcp_phantom_no_trust_pg_test.dart': {
    'PhantomTieCreate': tiesSet,
    'PhantomTieDelete': tiesSet,
    'PhantomUpdate': updatePerson,
    'PhantomDelete': removePerson,
  },
};

void main() => coverageTests();

void coverageTests({Map<String, Set<String>>? registered}) {
  // Defer this check until all registered suites have run, even if the
  // runner randomizes test order. Running the inventory alone remains valid.
  final citations = <String, Set<String>>{};
  if (registered != null) {
    tearDownAll(() {
      for (final entry in citations.entries) {
        expect(
          registered[entry.key],
          containsAll(entry.value),
          reason:
              '${entry.key} must successfully call the tools it is cited for, '
              'or be refused by one that needs another owner’s entry',
        );
      }
    });
  }
  test(
    'each invitation and placeholder action has runnable evidence or a documented exclusion and compatible live schemas',
    () async {
      final rows = inventoryRows(
        readInventory(),
      ).where((row) => row['owner'] == 'N02');
      final report = coverageArtifact('md');
      final lines = report.split('\n');
      final actions = {
        for (final suite in _evidence.entries)
          for (final entry in suite.value.entries)
            'gql.${entry.key}': (suite: suite.key, tool: entry.value),
      };
      expect(rows.map((row) => row['id']), containsAll(actions.keys));
      if (registered != null) {
        expect(
          registered.keys,
          containsAll([
            ..._evidence.keys,
            'mcp_phantom_lifecycle_denial_pg_test.dart',
          ]),
        );
      }
      final tools = <String>{};
      for (final row in rows) {
        final id = row['id']! as String;
        final status = row['status']! as String;
        expect(status, isIn(['full', 'excluded']), reason: id);
        expect(
          lines,
          contains(allOf(contains(id), contains(status))),
          reason: id,
        );
        if (status == 'excluded') {
          expect(
            row['exclusion'],
            isIn([
              'credentials',
              'sessions',
              'account deletion',
              'grant management',
              'complaints',
              'internal/dev',
              'dormant feature',
              'device-only',
            ]),
            reason: id,
          );
          expect(
            (row['exclusionReason'] as String?)?.trim(),
            isNotEmpty,
            reason: id,
          );
          continue;
        }
        final evidence = actions[id];
        final path = row['testPath'];
        expect(names(row, 'tools'), isNotEmpty, reason: id);
        tools.addAll(names(row, 'tools'));
        expect(evidence, isNotNull, reason: 'No suite registered for $id');
        final suite = evidence!.suite;
        expect(names(row, 'tools'), contains(evidence.tool), reason: id);
        (citations[suite] ??= <String>{}).addAll(names(row, 'tools'));
        expect(
          path,
          isIn([
            'packages/server/test/agent/parity/n02_pg_test.dart',
            'packages/server/test/agent/mcp/$suite',
          ]),
          reason: id,
        );
        expect(File('$repoRoot/$path').existsSync(), isTrue, reason: id);
      }
      expect(tools, isNotEmpty);
      expect(report, contains('n02_pg_test.dart'));
      expect(report, isNot(contains('exactly eleven entrypoints')));
      final snapshot =
          jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
              as InventoryJson;
      expect(
        (snapshot['tools']! as InventoryJson).keys,
        containsAll([invitesPrepare, removePerson, updatePerson, tiesSet]),
      );
      expectAccepted(await runChecker([]), 'live coverage');
      expectAccepted(
        await runChecker(['--check-schema-snapshot']),
        'legacy schemas',
      );
    },
    timeout: const Timeout(Duration(minutes: 7)),
  );
}
