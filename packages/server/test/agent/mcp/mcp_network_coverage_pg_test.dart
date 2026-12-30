@Tags(['pg', 'mr', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import 'mcp_coverage_fixture.dart';
import 'mcp_network_fixture.dart';
import 'mcp_parity_fixture.dart';
import 'mcp_pg_fixture.dart' show expectMcpUnauthenticated;
import 'mcp_transport_fixture.dart';

const _actions = {
  'gql.BeaconMemberWebs': memberWebs,
  'gql.ConstellationMutualTrustFetch': mutualTrust,
  'gql.ConstellationTrustChainFetch': relationships,
  'gql.ConstellationViewerRelations': relationships,
  'gql.InviteGenealogy': genealogy,
  'gql.InviteGenealogyBetween': genealogy,
  'gql.InviteGenealogyChildCounts': children,
  'gql.InviteGenealogyChildren': children,
  'gql.MutualFriendsFetch': relationships,
};

Future<void> main() => coverageTests();

Future<void> coverageTests({Map<String, Set<String>>? registered}) async {
  final actor = LifecycleActors();
  await networkTests('network_access', actor, (viewer) {
    test(
      'only full and tentura.read grants discover every network tool as read-only',
      () async {
        final me = viewer();
        final listings = <String, List<JsonObject>>{};
        for (final grant in ['full', ...authorizeScopes]) {
          final token = grant == 'full'
              ? me.token
              : (await KnowledgeViewer.create(
                  me.mcp,
                  me.id,
                  scopes: [grant],
                )).token;
          final tools = listedMcpTools(await listMcpTools(me.mcp.probe, token));
          listings[grant] = tools
              .where((t) => networkReads.contains(t['name']))
              .toList();
        }
        for (final MapEntry(key: grant, value: network) in listings.entries) {
          expect(
            network.map((t) => t['name']),
            unorderedEquals(
              grant == 'full' || grant == 'tentura.read'
                  ? networkReads
                  : <String>[],
            ),
            reason: grant,
          );
          for (final tool in network) {
            expect(
              tool['annotations'],
              containsPair('readOnlyHint', true),
              reason: '${tool['name']} under $grant',
            );
          }
        }
      },
    );
    test('revocation refuses each previously successful network read', () async {
      final me = viewer();
      final peer = await me.mutual('Other');
      final request = await me.people.createRequest(me.id, 'Private work');
      final calls = <String, JsonObject>{
        statistics: {},
        genealogy: {},
        children: {},
        relationships: {'person_id': peer},
        mutualTrust: {'person_id': peer},
        memberWebs: {'request_id': request},
        changes: {'since': '2024-01-01T00:00:00Z'},
      };
      for (final call in calls.entries) {
        expect(await me.network(call.key, call.value), isNotEmpty);
      }
      await me.mcp.oauth.query(
        'UPDATE public.agent_grant SET revoked_at=clock_timestamp() WHERE id=@id::uuid',
        {'id': me.grant},
      );
      for (final call in calls.entries) {
        expectMcpUnauthenticated(await me.networkCall(call.key, call.value));
      }
    });
  });
  test(
    'each network action cites successful HTTP evidence or a specific reviewed exclusion',
    () async {
      expectAccepted(await runChecker([]), 'network inventory');
      final rows = inventoryRows(
        readInventory(),
      ).where((r) => r['owner'] == 'N04');
      expect(
        rows.map((r) => r['id']),
        containsAll([
          ..._actions.keys,
          'gql.GraphEdgesBetween',
          'gql.GraphFetch',
          'gql.GraphFetchWithExclude',
          'gql.RatingFetch',
          'screen.GraphScreen',
          'screen.InviteGenealogyScreen',
          'screen.RatingScreen',
        ]),
      );
      final report = coverageArtifact('md');
      final covered = <String>{};
      for (final row in rows) {
        final id = row['id']! as String;
        final status = row['status'];
        expect(status, isIn(['full', 'excluded']), reason: id);
        expect(report, contains('- `$id` $status:'), reason: id);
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
            allOf(isNotNull, isNotEmpty, isNot(row['exclusion'])),
            reason: id,
          );
          continue;
        }
        final tools = names(row, 'tools');
        expect(tools, isNotEmpty, reason: id);
        if (_actions[id] case final String tool) {
          expect(tools, contains(tool), reason: id);
        }
        covered.addAll(tools);
        final path = row['testPath']! as String;
        expect(File('$repoRoot/$path').existsSync(), isTrue, reason: id);
        if (registered != null) {
          final evidence = {
            ...registered,
            'packages/server/test/agent/mcp/mcp_network_coverage_pg_test.dart':
                actor.successful,
          };
          final calls =
              path == 'packages/server/test/agent/parity/n04_pg_test.dart'
              ? evidence.values.expand((s) => s)
              : evidence[path];
          expect(calls, containsAll(tools), reason: '$id: $path');
        }
      }
      expect(covered, containsAll(networkReads));
      expect(report, contains('test/agent/parity/n04_pg_test.dart'));
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
  test(
    'network tools preserve legacy calls and schemas including the optional Fact quote fields',
    () async {
      // Last revision of the published plan before the network reads, with both
      // delivery lanes merged. Never compare to HEAD: on a committed branch that
      // compares the file to itself.
      const base = 'e6b6980dd57cec5c16df0a6a8d144482d98ce0b1';
      final original = await Process.run('git', [
        'show',
        '$base:docs/plans/mcp-legacy-schemas.json',
      ], workingDirectory: repoRoot);
      expect(original.exitCode, 0, reason: '${original.stderr}');
      final before = jsonDecode(original.stdout as String) as JsonObject;
      final after =
          jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
              as JsonObject;
      final oldTools = before['tools']! as JsonObject;
      final tools = beforeTaxonomyRetirement(after['tools']! as JsonObject);
      // Only new tools and the explicitly checked Baton additions may differ.
      // The pinned revision predates Fact quotes. Extend the expected input
      // only; required fields, outputs and every legacy call stay frozen.
      if (oldTools['tentura_discussion_post'] case {
        'inputSchema': {'properties': final JsonObject properties},
      }) {
        properties['quoted_fact_id'] = {'type': 'string'};
        properties['quoted_fact_revision_seq'] = {
          'type': 'integer',
          'minimum': 1,
        };
      }
      for (final entry in oldTools.entries) {
        expect(
          beforeBatonActions(entry.key, tools[entry.key]),
          entry.value,
          reason: entry.key,
        );
      }
      expect({...after, 'tools': oldTools}, before);
      expect(
        tools.keys.where((name) => !oldTools.containsKey(name)),
        containsAll(networkReads),
      );
    },
    // Depth-one CI lacks the baseline object. The live checker below still
    // verifies every published schema against tools/list in that checkout.
    skip: shallowCiHistorySkip,
  );
  test(
    'the published network schemas agree with live discovery and the parity audit',
    () async {
      expectAccepted(
        await runChecker(['--check-schema-snapshot']),
        'production network schemas',
      );
      final snapshot =
          jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
              as JsonObject;
      expect(
        (snapshot['tools']! as JsonObject).keys,
        containsAll(networkReads),
      );
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
