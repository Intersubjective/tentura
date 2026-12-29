@Tags(['pg', 'repo-files'])
library;

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/env.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

Future<void> main() => McpPgFixture.register('inventory', (fixture) {
  // No test registrations or developer principal: hit the normal /mcp route.
  for (final grant in ['full', ...authorizeScopes]) {
    test(
      'inventory for $grant matches exactly what tools/list advertises',
      () async {
        final harness = fixture();
        final scopes = grant == 'full' ? authorizeScopes : [grant];
        final token = (await harness.issue(scopes: scopes)).access;
        final response = await listMcpTools(harness.probe, token);
        final advertised = listedMcpToolNames(response).cast<String>().toSet();
        expect(advertised, isNotEmpty, reason: grant);
        final rows = inventoryRows(readInventory());
        final recorded = <String>{
          for (final row in rows)
            if (names(row, 'visibleUnder').contains(grant))
              ...names(row, 'tools'),
        };
        expect(recorded, unorderedEquals(advertised), reason: grant);
      },
    );
  }

  test(
    'legacy aliases are exactly the names only legacy clients see, and each dispatches to its current tool',
    () async {
      final harness = fixture();
      final token = (await harness.issue(scopes: authorizeScopes)).access;
      Future<Map<String, Map<String, Object?>>> discover(
        String revision,
      ) async {
        final response = await listMcpTools(
          harness.probe,
          token,
          revision: revision,
        );
        final tools = (requireResult(response)['tools']! as List)
            .cast<Map<String, Object?>>();
        return {for (final tool in tools) tool['name']! as String: tool};
      }

      final legacy = await discover(legacyRevision);
      final current = await discover(currentRevision);
      final manifest = readInventory();
      expect(
        manifest['aliases'],
        isA<Map<String, Object?>>(),
        reason: 'Manifest records no alias map (an empty map if none)',
      );
      final aliases = (manifest['aliases']! as InventoryJson)
          .cast<String, String>();
      expect(
        aliases.keys.toSet(),
        equals(legacy.keys.toSet().difference(current.keys.toSet())),
        reason: 'Alias keys must be exactly the legacy-only tool names',
      );
      final inventoried = inventoryRows(
        manifest,
      ).expand((row) => names(row, 'tools')).toSet();
      for (final MapEntry(key: old, value: name) in aliases.entries) {
        expect(old, isNot(name));
        expect(current.keys, contains(name), reason: old);
        expect(inventoried, contains(name), reason: old);
        // Same contract as the tool it stands for.
        for (final schema in ['inputSchema', 'outputSchema']) {
          expect(
            legacy[old]![schema],
            equals(current[name]![schema]),
            reason: '$old $schema',
          );
        }
      }

      // Same call to both names must produce the same answer: the alias is
      // dispatched to the current handler, not to a look-alike.
      Future<Map<String, Object?>> call(
        String tool,
        Map<String, Object?> arguments,
      ) async => requireResult(
        await harness.probe.post(
          'tools/call',
          token: token,
          revision: legacyRevision,
          params: {'name': tool, 'arguments': arguments},
        ),
      );
      for (final MapEntry(key: old, value: name) in aliases.entries) {
        final probes = (manifest['aliasProbes'] as InventoryJson?)?[old];
        expect(
          probes,
          isA<List<Object?>>().having((l) => l, 'probes', isNotEmpty),
          reason: '$old needs realistic sample arguments in aliasProbes',
        );
        for (final arguments
            in (probes! as List).cast<Map<String, Object?>>()) {
          expect(
            await call(old, arguments),
            equals(await call(name, arguments)),
            reason: '$old $arguments',
          );
        }
      }
    },
  );

  test(
    'switch-dependent rows record each switch with its value in the checked environment',
    () async {
      final harness = fixture();
      final token = (await harness.issue(scopes: authorizeScopes)).access;
      final live = listedMcpToolNames(
        await listMcpTools(harness.probe, token),
      ).toSet();
      final env = getIt<Env>();
      // Every switch that changes which tools exist or what they are called,
      // with the value the server under test runs with.
      final runtime = <String, Object>{
        'AGENT_API_ENABLED': env.agentApiEnabled,
        'DEV_MCP_ENABLED': env.devMcpEnabled,
        'ENVIRONMENT': env.environment,
      };
      final config = File('lib/env.dart').readAsStringSync();
      final report = coverageArtifact('md');
      for (final key in runtime.keys) {
        expect(config, contains("'$key'"), reason: 'Unknown switch $key');
      }
      for (final row in inventoryRows(readInventory())) {
        final id = '${row['id']}';
        final tools = names(row, 'tools');
        final flags = row['flags'] as InventoryJson?;
        final required = tools.any(RegExp('^(mcp_)?dev_').hasMatch)
            // Developer tools exist only behind the dev switch and
            // environment (root_router registers them on its own route).
            ? {'DEV_MCP_ENABLED', 'ENVIRONMENT'}
            // Every production tool exists only behind the agent API switch.
            : {if (tools.isNotEmpty) 'AGENT_API_ENABLED'};
        if (required.isNotEmpty) {
          expect(flags, isNotNull, reason: '$id hides behind a switch');
          expect(flags!.keys, containsAll(required), reason: id);
        }
        for (final MapEntry(:key, :value) in (flags ?? const {}).entries) {
          expect(
            runtime,
            contains(key),
            reason: '$id: $key is not a switch that changes the tool list',
          );
          expect(value, runtime[key], reason: '$id: $key in this environment');
          expect(report, contains(key), reason: 'Undocumented switch $key');
        }
        if (tools.any(RegExp('^(mcp_)?dev_').hasMatch)) {
          expect(tools.where(live.contains), isEmpty, reason: id);
        }
        if (names(row, 'visibleUnder').contains('full')) {
          expect(tools.every(live.contains), isTrue, reason: id);
        }
      }
    },
  );

  test(
    'registry, shared-entry discovery and parity baselines pass unchanged',
    () async {
      // Discovery distinguishes shared cards and rejects retired taxonomy tools.
      // Pin the reviewed assertion as strictly as the original Git baseline.
      const discovery = 'test/agent/mcp/mcp_tools_list_pg_test.dart';
      expect(
        sha256.convert(File(discovery).readAsBytesSync()).toString(),
        '0f61ede3ef47afc911cf1e9543396fde807721cb5d2e062f483e1fc32ac23160',
      );
      const baselines = [
        'test/agent/mcp/mcp_tool_registry_test.dart',
        discovery,
        'test/agent/mcp/agent_parity_scaffold_pg_test.dart',
      ];
      expect(
        changedSinceBaseline([
          for (final file in baselines)
            if (file != discovery) 'packages/server/$file',
        ]),
        isEmpty,
      );
      // Through the cleanup wrapper as documented; a nested wrapper reuses
      // this run's lock instead of queueing behind it.
      final run = await Process.run(
        '$repoRoot/scripts/run_with_test_cleanup.sh',
        [
          '--',
          'dart',
          'test',
          ...baselines,
        ],
      ).timeout(const Duration(minutes: 9));
      expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
    },
    timeout: const Timeout(Duration(minutes: 10)),
    skip: shallowCiHistorySkip,
  );

  test(
    'audit rejects a manifest copy that omits an advertised tool by name',
    () async {
      final harness = fixture();
      final token = (await harness.issue(scopes: authorizeScopes)).access;
      final live = listedMcpToolNames(await listMcpTools(harness.probe, token));
      const omitted = 'tentura_guide';
      expect(live, contains(omitted));
      final manifest = readInventory();
      final rows = inventoryRows(manifest);
      expect(rows.expand((row) => names(row, 'tools')), contains(omitted));
      rows.removeWhere((row) => names(row, 'tools').contains(omitted));
      expectRejected(await checkCoverage(manifest: manifest), omitted);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'documented checkout audit succeeds with exact row totals and no unlisted operations, routes or tools',
    () async {
      // Needs no git history (the baseline is checked above), so it also
      // runs in a shallow CI checkout.
      final command = RegExp(
        r'`([^`\n]*check_mcp_coverage\.dart[^`\n]*)`|^\s*([^\n`]*check_mcp_coverage\.dart[^\n]*)$',
        multiLine: true,
      ).firstMatch(coverageArtifact('md'));
      expect(command, isNotNull, reason: 'No documented audit command');
      final documented = (command![1] ?? command[2]!).trim();
      expect(
        documented,
        matches(RegExp(r'^(\./)?scripts/run_with_test_cleanup\.sh\s+\S')),
        reason:
            'The documented command must be run from the repo root as '
            '"scripts/run_with_test_cleanup.sh <command>", got: $documented',
      );
      // Verbatim, from the repo root; the nested wrapper shares our lock.
      final result = await Process.run('bash', [
        '-c',
        documented,
      ], workingDirectory: repoRoot).timeout(const Duration(minutes: 4));
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final out = result.stdout as String;
      int summary(String label) {
        final lines = RegExp(
          '^${RegExp.escape(label)}: (\\d+)\$',
          multiLine: true,
        ).allMatches(out).toList();
        expect(
          lines,
          hasLength(1),
          reason: 'Expected one "$label: N" summary line in:\n$out',
        );
        return int.parse(lines.single[1]!);
      }

      final counts = statusCounts(inventoryRows(readInventory()));
      for (final MapEntry(:key, :value) in counts.entries) {
        expect(summary('status $key'), value, reason: key);
      }
      for (final kind in ['operations', 'routes', 'tools']) {
        expect(summary('unlisted $kind'), 0, reason: kind);
      }
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
});
