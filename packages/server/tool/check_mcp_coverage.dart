/// Audits docs/plans/mcp-coverage.json against the checkout and the live
/// production `/mcp` tools/list.
///
/// Fails, naming each item, when a manifest row lacks a required field or
/// evidence (an existing testPath or a reviewedReason), an exclusion has no
/// exclusionReason, a client GraphQL operation, a root_router route, a routed
/// screen, a device call site or a developer tool has no row, a machine-only
/// tool has no provenance and access-rules entry in the coverage report,
/// tools/list under the full grant or any single scope differs from the
/// manifest, an excluded row hides an advertised tool, or the legacy
/// tools/list differs from the frozen schema snapshot (a frozen tool may only
/// disappear through a reviewed `removals` entry), or a production tool has
/// no bounded action descriptor (`actions`: kind, scopes, restrictions and
/// reason codes from the closed `restrictions` and `reasonCodes` sets) that
/// agrees with its tools/list annotations and scopes. Prints one `label: N`
/// summary line per count.
///
/// Usage (see docs/plans/mcp-coverage.md):
///   dart tool/check_mcp_coverage.dart [--static-only] [--manifest=<json>]
///       [--client-lib=<dir>] [--router=<dart file>]
///       [--schema-snapshot=<json>] [--coverage-doc=<md>]
///       [--write-schema-snapshot | --check-schema-snapshot]
///
/// `--static-only` skips the live tools/list probe, which needs Postgres.
/// `--write-schema-snapshot` rewrites the schema snapshot from the live
/// legacy tools/list, keeping each tool's recorded legacyCalls.
/// `--check-schema-snapshot` fails if that refresh would change the working
/// copy, without writing the file or consulting Git.
library;

import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:graphql_parser2/graphql_parser2.dart' as gql;

import 'package:tentura_server/api/controllers/agent_client_registration_controller.dart';
import 'package:tentura_server/api/controllers/oauth/oauth_authorize_page.dart';
import 'package:tentura_server/api/controllers/oauth/oauth_discovery_controller.dart';
import 'package:tentura_server/api/controllers/private_avatar_download_controller.dart';
import 'package:tentura_server/api/controllers/push_action_controller.dart';
import 'package:tentura_server/api/http/dev_login_path.dart';
import 'package:tentura_server/consts.dart';

import 'mcp_conformance/probe.dart';

const _statuses = ['full', 'partial', 'missing', 'excluded'];
const _surfaces = {'GraphQL', 'non-GQL', 'REST/media', 'MCP-only'};
const _actionKinds = {'read', 'private', 'destructive', 'outward'};
const _exclusions = {
  'credentials',
  'sessions',
  'account deletion',
  'grant management',
  'complaints',
  'internal/dev',
  'dormant feature',
  'device-only',
};

Future<void> main(List<String> args) async {
  exitCode = await runCoverageAudit(
    args,
    server: File.fromUri(Platform.script).parent.parent,
    stdout: stdout,
    stderr: stderr,
  );
}

/// The CLI audit without process-global output or exit status. Static fixtures
/// can run it repeatedly without starting a new Dart VM for every mutation.
Future<int> runCoverageAudit(
  List<String> args, {
  required Directory server,
  required StringSink stdout,
  required StringSink stderr,
}) async {
  final repo = server.parent.parent;
  String option(String name, String fallback) =>
      args
          .where((a) => a.startsWith('--$name='))
          .map((a) => a.substring(name.length + 3))
          .lastOrNull ??
      fallback;
  final manifestPath = option(
    'manifest',
    '${repo.path}/docs/plans/mcp-coverage.json',
  );
  final clientLib = option('client-lib', '${repo.path}/packages/client/lib');
  final router = option('router', '${server.path}/lib/api/root_router.dart');
  final snapshotPath = option(
    'schema-snapshot',
    '${repo.path}/docs/plans/mcp-legacy-schemas.json',
  );
  final coverageDoc = option(
    'coverage-doc',
    '${repo.path}/docs/plans/mcp-coverage.md',
  );
  const writeFlag = '--write-schema-snapshot';
  const checkFlag = '--check-schema-snapshot';
  final refresh = args.contains(writeFlag);
  final check = args.contains(checkFlag);
  final staticOnly = args.contains('--static-only');
  if (check && refresh) {
    stderr.writeln('$checkFlag cannot be combined with $writeFlag');
    return 2;
  }
  if ((refresh || check) && staticOnly) {
    stderr.writeln('${check ? checkFlag : writeFlag} needs the live probe');
    return 2;
  }

  final live = staticOnly ? null : await _liveToolsList(server, stderr);
  final snapshotFile = File(snapshotPath);
  final audit =
      _Audit(
          jsonDecode(File(manifestPath).readAsStringSync())
              as Map<String, Object?>,
          File(
            '${repo.path}/docs/plans/mcp-community-parity.md',
          ).readAsStringSync(),
          repo,
        )
        ..checkRows()
        ..checkActions()
        ..checkOperations(Directory(clientLib))
        ..checkRoutes(File(router).readAsStringSync())
        ..checkDeveloperTools(
          Directory('${server.path}/lib/api/controllers/mcp'),
        )
        ..checkMachineOnlyDocs(File(coverageDoc).readAsStringSync())
        ..checkLiveTools(live?.listed)
        ..checkLiveActions(live?.advertised);
  final client = Directory(clientLib);
  final sources = _clientSources(client, repo).toList();
  audit
    ..checkScreens(sources)
    ..checkDeviceCalls(sources);
  final original = snapshotFile.existsSync()
      ? snapshotFile.readAsBytesSync()
      : null;
  var snapshot = original == null
      ? null
      : jsonDecode(utf8.decode(original)) as Map<String, Object?>;
  if (refresh || check) {
    final refreshed = audit.refreshedSnapshot(snapshot, live!.legacySchemas);
    final rendered =
        '${const JsonEncoder.withIndent('  ').convert(refreshed)}\n';
    if (refresh) {
      snapshotFile.writeAsStringSync(rendered);
      snapshot = refreshed;
    } else if (!const ListEquality<int>().equals(
      original,
      utf8.encode(rendered),
    )) {
      audit.problems.add(
        'schema snapshot drift at $snapshotPath; run $writeFlag',
      );
    }
  }
  audit.checkLegacySchemas(snapshot, snapshotPath, live?.legacySchemas);
  return audit.report(stdout, stderr);
}

final class _Audit {
  _Audit(this.manifest, String plan, this.repo)
    : rows = (manifest['rows']! as List).cast<Map<String, Object?>>(),
      owners = RegExp(r'^\|\s*([A-Z]\d\d)\s*\|', multiLine: true)
          .allMatches(
            plan.split('## Delivery order').last.split('\n## ').first,
          )
          .map((m) => m[1]!)
          .toSet();

  final Map<String, Object?> manifest;
  final List<Map<String, Object?>> rows;
  final Set<String> owners;
  final Directory repo;
  final problems = <String>[];
  final unlisted = {
    'operations': 0,
    'routes': 0,
    'tools': 0,
    'screens': 0,
    'device calls': 0,
  };

  void _unlisted(String kind, String item, String where) {
    unlisted[kind] = unlisted[kind]! + 1;
    problems.add(
      'unlisted ${kind.substring(0, kind.length - 1)} $item ($where)',
    );
  }

  String _label(Map<String, Object?> row) =>
      '${row['id'] ?? '"${row['action']}"'}';

  Set<String> _field(String surface, String key) => {
    for (final row in rows)
      if (row['surface'] == surface && row[key] is String) row[key]! as String,
  };

  Iterable<String> _tools(Map<String, Object?> row) =>
      row['tools'] is List ? (row['tools']! as List).whereType<String>() : [];

  void checkRows() {
    final ids = <Object?>{};
    for (final row in rows) {
      final label = _label(row);
      final status = row['status'];
      for (final field in [
        'id',
        'action',
        'surface',
        'status',
        'uiEntry',
        'transport',
        'liveHandler',
        'authorization',
        'inputSchema',
        'outputSchema',
        'testPath',
        if (row['surface'] == 'GraphQL') 'operation',
        if (row['surface'] == 'REST/media') 'route',
        if (status == 'excluded') 'exclusion',
        if (status == 'missing' || status == 'partial') 'owner',
      ]) {
        final value = row[field];
        if (value is! String || value.trim().isEmpty) {
          problems.add('row $label: missing $field');
        }
      }
      for (final field in ['tools', 'visibleUnder']) {
        if (row[field] is! List) problems.add('row $label: missing $field');
      }
      if (row['id'] != null && !ids.add(row['id'])) {
        problems.add('row $label: duplicate id');
      }
      if (row['surface'] case final String surface
          when !_surfaces.contains(surface)) {
        problems.add('row $label: unknown surface $surface');
      }
      if (status is String && !_statuses.contains(status)) {
        problems.add('row $label: unknown status $status');
      }
      if ((status == 'missing' || status == 'partial') &&
          row['owner'] is String &&
          !owners.contains(row['owner'])) {
        problems.add('row $label: owner ${row['owner']} is not a delivery ID');
      }
      if (status == 'excluded' &&
          row['exclusion'] is String &&
          !_exclusions.contains(row['exclusion'])) {
        problems.add('row $label: exclusion ${row['exclusion']} not allowed');
      }
      if (status == 'excluded' && !_hasText(row['exclusionReason'])) {
        problems.add('row $label: exclusion without an exclusionReason');
      }
      final testPath = row['testPath'];
      if (!(testPath is String &&
              testPath.trim().isNotEmpty &&
              File('${repo.path}/$testPath').existsSync()) &&
          !_hasText(row['reviewedReason'])) {
        problems.add('row $label: no evidence or reviewed reason');
      }
    }
  }

  Set<String> _closedSet(String key) {
    final values = manifest[key];
    if (values is! List || values.any((v) => v is! String)) {
      problems.add('manifest records no $key list');
      return {};
    }
    return values.cast<String>().toSet();
  }

  Map<String, Map<String, Object?>> get _actions => {
    if (manifest['actions'] case final Map<String, Object?> actions)
      for (final MapEntry(:key, :value) in actions.entries)
        key: value is Map<String, Object?> ? value : const {},
  };

  /// One bounded action descriptor per production tool (every tool a
  /// non-excluded row lists), drawn from the closed sets.
  void checkActions() {
    if (manifest['actions'] is! Map) {
      problems.add('manifest records no actions map');
    }
    final grants = _closedSet('grants');
    final codes = _closedSet('reasonCodes');
    final restrictions = _closedSet('restrictions');
    final production = {
      for (final row in rows)
        if (row['status'] != 'excluded') ..._tools(row),
    };
    final actions = _actions;
    for (final tool in production.difference(actions.keys.toSet())) {
      problems.add('production tool $tool has no action descriptor');
    }
    for (final MapEntry(key: tool, value: action) in actions.entries) {
      if (!production.contains(tool)) {
        problems.add('action $tool is not a production tool');
      }
      if (!_actionKinds.contains(action['kind'])) {
        problems.add('action $tool: unknown kind ${action['kind']}');
      }
      for (final (field, allowed) in [
        ('scopes', grants),
        ('restrictions', restrictions),
        ('reasonCodes', codes),
      ]) {
        final values = action[field];
        if (values is! List) {
          problems.add('action $tool: missing $field');
          continue;
        }
        for (final value in values.where((v) => !allowed.contains(v))) {
          problems.add('action $tool: undocumented $field entry $value');
        }
      }
    }
  }

  /// Each descriptor's kind follows the advertised annotations and its scopes
  /// are the advertised security scopes; null when the probe was skipped.
  void checkLiveActions(Map<String, Map<String, Object?>>? advertised) {
    if (advertised == null) return;
    final actions = _actions;
    for (final MapEntry(key: tool, value: listed) in advertised.entries) {
      final action = actions[tool];
      if (action == null) continue; // Reported by checkActions/checkLiveTools.
      final hints = listed['annotations'];
      bool hint(String name) => hints is Map && hints[name] == true;
      final kind = hint('readOnlyHint')
          ? 'read'
          : hint('destructiveHint')
          ? 'destructive'
          : hint('openWorldHint')
          ? 'outward'
          : 'private';
      if (action['kind'] != kind) {
        problems.add(
          'action $tool: kind ${action['kind']} but tools/list says $kind',
        );
      }
      final scopes = {...?(listed['scopes'] as List?)};
      final recorded = {...?(action['scopes'] as List?)};
      if (!const SetEquality<Object?>().equals(scopes, recorded)) {
        problems.add(
          'action $tool: scopes $recorded but tools/list says $scopes',
        );
      }
    }
  }

  /// Every machine-only tool (an MCP-only row that is not excluded) needs a
  /// paragraph in the coverage report that names it with its provenance and
  /// access rules.
  void checkMachineOnlyDocs(String report) {
    final paragraphs = report.split(RegExp(r'\n\s*\n'));
    for (final row in rows) {
      if (row['surface'] != 'MCP-only' || row['status'] == 'excluded') continue;
      for (final tool in _tools(row)) {
        final entry = paragraphs.where((p) => p.contains(tool)).join('\n');
        if (!RegExp('provenance', caseSensitive: false).hasMatch(entry) ||
            !RegExp('access', caseSensitive: false).hasMatch(entry)) {
          problems.add(
            'machine-only tool $tool (row ${_label(row)}) has no provenance '
            'and access-rules entry in the coverage report',
          );
        }
      }
    }
  }

  /// Each `@RoutePage` class needs its own non-GQL row.
  void checkScreens(List<(String, String)> sources) {
    final listed = _field('non-GQL', 'screen');
    for (final (path, source) in sources) {
      for (final m in _routePage.allMatches(source)) {
        if (!listed.contains(m[1])) _unlisted('screens', m[1]!, path);
      }
    }
  }

  /// Each device or local-storage call site needs its own non-GQL row.
  void checkDeviceCalls(List<(String, String)> sources) {
    final recorded = <String, int>{};
    for (final row in rows) {
      if (row['surface'] != 'non-GQL' ||
          row['deviceCall'] is! String ||
          row['uiEntry'] is! String) {
        continue;
      }
      final key =
          '${(row['uiEntry']! as String).split('#').first} ${row['deviceCall']}';
      recorded[key] = (recorded[key] ?? 0) + 1;
    }
    final sites = _deviceCallSites(sources);
    for (final MapEntry(:key, value: count) in sites.entries) {
      for (var i = recorded[key] ?? 0; i < count; i++) {
        unlisted['device calls'] = unlisted['device calls']! + 1;
        problems.add('unlisted device call $key');
      }
    }
    for (final MapEntry(:key, value: count) in recorded.entries) {
      if (count > (sites[key] ?? 0)) {
        problems.add('device call rows $key outnumber its call sites');
      }
    }
  }

  void checkOperations(Directory clientLib) {
    final listed = _field('GraphQL', 'operation');
    final files =
        clientLib
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.graphql'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final parser = gql.Parser(gql.scan(file.readAsStringSync()));
      final document = parser.parseDocument();
      if (parser.errors.isNotEmpty) {
        problems.add('unparsable ${file.path}: ${parser.errors.first.message}');
      }
      for (final operation
          in document.definitions.whereType<gql.OperationDefinitionContext>()) {
        final name = operation.name;
        if (name == null) {
          problems.add('anonymous operation in ${file.path}');
        } else if (!listed.contains(name)) {
          _unlisted('operations', name, file.path);
        }
      }
    }
  }

  void checkRoutes(String source) {
    final listed = _field('REST/media', 'route');
    for (final route in _registeredRoutes(source)) {
      if (!listed.contains(route)) _unlisted('routes', route, 'root_router');
    }
  }

  void checkDeveloperTools(Directory controllers) {
    final inventoried = {for (final row in rows) ..._tools(row)};
    for (final file in controllers.listSync().whereType<File>().where(
      (f) => RegExp(r'mcp_dev_\w+\.dart$').hasMatch(f.path),
    )) {
      for (final m in RegExp(
        r"'((?:mcp_)?dev_\w+)'\s*:",
      ).allMatches(file.readAsStringSync())) {
        if (!inventoried.contains(m[1])) {
          _unlisted('tools', m[1]!, 'developer registry');
        }
      }
    }
  }

  /// [live]: grant -> protocol revision -> advertised tool names; null when
  /// the probe was skipped.
  void checkLiveTools(Map<String, Map<String, List<String>>>? live) {
    if (live == null) return;
    final advertisedAnywhere = {
      for (final revisions in live.values) ...revisions[currentRevision]!,
    };
    for (final row in rows) {
      if (row['status'] != 'excluded') continue;
      for (final tool in _tools(row).where(advertisedAnywhere.contains)) {
        problems.add(
          'row ${_label(row)}: excluded but lists advertised tool $tool',
        );
      }
    }
    for (final MapEntry(key: grant, value: revisions) in live.entries) {
      final advertised = revisions[currentRevision]!.toSet();
      final recorded = {
        for (final row in rows)
          if (row['visibleUnder'] case final List<Object?> grants
              when grants.contains(grant))
            ..._tools(row),
      };
      for (final tool in advertised.difference(recorded)) {
        _unlisted('tools', tool, 'tools/list under $grant');
      }
      for (final tool in recorded.difference(advertised)) {
        problems.add('tool $tool is recorded under $grant but not advertised');
      }
    }
    final full = live['full']!;
    final legacyOnly = full[legacyRevision]!.toSet().difference(
      full[currentRevision]!.toSet(),
    );
    final aliases = (manifest['aliases'] as Map?)?.cast<String, Object?>();
    if (aliases == null) {
      problems.add('manifest records no aliases map');
    } else {
      for (final name in legacyOnly.difference(aliases.keys.toSet())) {
        problems.add('legacy tool name $name has no alias row');
      }
      for (final name in aliases.keys.toSet().difference(legacyOnly)) {
        problems.add('alias $name is not a legacy-only tool name');
      }
    }
  }

  /// Tools with a reviewed removal entry: `removals: [{tool, reviewedReason}]`.
  Set<String> _reviewedRemovals() {
    final removals = manifest['removals'];
    if (removals == null) return {};
    if (removals is! List) {
      problems.add('manifest removals is not a list');
      return {};
    }
    final reviewed = <String>{};
    for (final entry in removals) {
      final tool = entry is Map ? entry['tool'] : null;
      if (tool is! String || tool.trim().isEmpty) {
        problems.add('removal entry names no tool: $entry');
      } else if (!_hasText((entry as Map)['reviewedReason'])) {
        problems.add('removal of $tool: no reviewed reason');
      } else {
        reviewed.add(tool);
      }
    }
    return reviewed;
  }

  /// [frozen] with the live legacy schemas of every advertised tool, each
  /// keeping its recorded legacyCalls. A frozen tool that is no longer
  /// advertised stays (and fails the audit) unless a reviewed removal
  /// records it.
  Map<String, Object?> refreshedSnapshot(
    Map<String, Object?>? frozen,
    Map<String, Map<String, Object?>> live,
  ) {
    final tools = (frozen?['tools'] as Map?)?.cast<String, Object?>() ?? {};
    final removed = _reviewedRemovals();
    return {
      'revision': legacyRevision,
      'tools': {
        for (final name in {...tools.keys, ...live.keys}.sorted())
          if (live[name] case final schemas?)
            name: {
              'inputSchema': schemas['inputSchema'],
              'outputSchema': schemas['outputSchema'],
              'legacyCalls':
                  (tools[name] as Map?)?['legacyCalls'] ?? <Object?>[],
            }
          else if (!removed.contains(name))
            name: tools[name],
      },
    };
  }

  /// The frozen legacy schemas: each tool records its schemas and at least
  /// one legacy call, and (with [live]) equals the live legacy tools/list.
  void checkLegacySchemas(
    Map<String, Object?>? snapshot,
    String path,
    Map<String, Map<String, Object?>>? live,
  ) {
    final removed = _reviewedRemovals();
    final tools = snapshot?['tools'];
    if (snapshot?['revision'] != legacyRevision || tools is! Map) {
      problems.add('no frozen $legacyRevision schema snapshot at $path');
      return;
    }
    for (final MapEntry(key: name, value: entry) in tools.entries) {
      final frozen = entry is Map ? entry : const <String, Object?>{};
      for (final key in ['inputSchema', 'outputSchema']) {
        if (frozen[key] is! Map) {
          problems.add('frozen tool $name has no $key at $legacyRevision');
        }
      }
      final calls = frozen['legacyCalls'];
      if (calls is! List || calls.isEmpty || calls.any((c) => c is! Map)) {
        problems.add('frozen tool $name records no legacy call');
      }
      if (live == null) continue;
      final current = live[name];
      if (current == null) {
        if (!removed.contains(name)) {
          problems.add(
            'frozen tool $name is no longer advertised at $legacyRevision '
            'and has no reviewed removal',
          );
        }
        continue;
      }
      for (final key in ['inputSchema', 'outputSchema']) {
        if (!const DeepCollectionEquality().equals(frozen[key], current[key])) {
          problems.add(
            'tool $name: live $key differs from the frozen $legacyRevision '
            'schema',
          );
        }
      }
    }
    if (live == null) return;
    for (final name in live.keys.where((n) => !tools.containsKey(n))) {
      problems.add('tool $name at $legacyRevision has no frozen schema');
    }
  }

  int report(StringSink stdout, StringSink stderr) {
    stderr.writeAll(problems.map((p) => '$p\n'));
    stdout.writeln('rows: ${rows.length}');
    for (final status in _statuses) {
      final count = rows.where((row) => row['status'] == status).length;
      stdout.writeln('status $status: $count');
    }
    for (final MapEntry(:key, :value) in unlisted.entries) {
      stdout.writeln('unlisted $key: $value');
    }
    stdout.writeln('problems: ${problems.length}');
    return problems.isEmpty ? 0 : 1;
  }
}

/// What the production tools/list advertises: grant -> protocol revision ->
/// tool names, the full grant's legacy-revision schemas per tool, and its
/// current-revision annotations and security scopes per tool.
typedef _LiveTools = ({
  Map<String, Map<String, List<String>>> listed,
  Map<String, Map<String, Object?>> legacySchemas,
  Map<String, Map<String, Object?>> advertised,
});

/// Runs the production tools/list probe against a disposable database.
Future<_LiveTools> _liveToolsList(Directory server, StringSink stderr) async {
  final scratch = Directory.systemTemp.createTempSync('mcp-coverage-');
  try {
    final out = '${scratch.path}/tools.json';
    final run = await Process.run(
      Platform.resolvedExecutable,
      ['test', 'tool/mcp_coverage/live_tools_list.dart'],
      workingDirectory: server.path,
      environment: {'MCP_COVERAGE_TOOLS_OUT': out},
    );
    if (run.exitCode != 0 || !File(out).existsSync()) {
      stderr.writeln('${run.stdout}\n${run.stderr}');
      throw StateError('live tools/list probe failed (exit ${run.exitCode})');
    }
    final probed = jsonDecode(File(out).readAsStringSync()) as Map;
    return (
      listed: {
        for (final MapEntry(:key, :value) in (probed['listed'] as Map).entries)
          key as String: {
            for (final MapEntry(key: revision, value: names)
                in (value as Map).entries)
              revision as String: (names as List).cast<String>(),
          },
      },
      legacySchemas: {
        for (final MapEntry(:key, :value)
            in (probed['legacySchemas'] as Map).entries)
          key as String: (value as Map).cast<String, Object?>(),
      },
      advertised: {
        for (final MapEntry(:key, :value)
            in (probed['advertised'] as Map).entries)
          key as String: (value as Map).cast<String, Object?>(),
      },
    );
  } finally {
    scratch.deleteSync(recursive: true);
  }
}

/// `METHOD /path` for each non-GraphQL registration in a root_router source.
Set<String> _registeredRoutes(String source) {
  final paths = {
    'kPathFirebaseSwJs': kPathFirebaseSwJs,
    'kPathWebSocketEndpoint': kPathWebSocketEndpoint,
    'kPathRoomAttachmentDownload': kPathRoomAttachmentDownload,
    'kPathImageDownload': kPathImageDownload,
    'PrivateAvatarDownloadController.path':
        PrivateAvatarDownloadController.path,
    'PushActionController.path': PushActionController.path,
    'AgentClientRegistrationController.path':
        AgentClientRegistrationController.path,
    'oauthEmailStartPath': oauthEmailStartPath,
    'oauthEmailCodePath': oauthEmailCodePath,
    'oauthProfilePath': oauthProfilePath,
    'devLoginPath': devLoginPath,
    'protectedResource': OAuthDiscoveryController.protectedResourcePath,
    'OAuthDiscoveryController.authorizationServerPath':
        OAuthDiscoveryController.authorizationServerPath,
    'OAuthDiscoveryController.authorizePath':
        OAuthDiscoveryController.authorizePath,
    'OAuthDiscoveryController.tokenPath': OAuthDiscoveryController.tokenPath,
    'OAuthDiscoveryController.revokePath': OAuthDiscoveryController.revokePath,
    for (final m in RegExp(
      r"static const (\w+) = '(/[^']*)';",
    ).allMatches(source))
      m[1]!: m[2]!,
  };
  final routes = <String>{};
  for (final match in RegExp(
    r'\.\.(get|post|patch|put|delete|head|options)\(\s*([^,]+),',
  ).allMatches(source)) {
    final expression = match[2]!.trim();
    if (expression == 'kPathGraphQLEndpointV2') continue;
    final path =
        paths[expression] ??
        expression
            .replaceAll("'", '')
            .replaceAllMapped(
              RegExp(r'\$\{?([\w.]+)\}?'),
              (m) =>
                  paths[m[1]] ??
                  (throw FormatException('Unresolved route constant ${m[1]}')),
            );
    if (!path.startsWith('/')) {
      throw FormatException('Unresolved route expression $expression');
    }
    routes.add('${match[1]!.toUpperCase()} $path');
  }
  return routes;
}

bool _hasText(Object? value) => value is String && value.trim().isNotEmpty;

/// `(repo-relative path, source without comments)` of each hand-written
/// client Dart file under [clientLib].
Iterable<(String, String)> _clientSources(
  Directory clientLib,
  Directory repo,
) sync* {
  final files = clientLib.listSync(recursive: true).whereType<File>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    final path = file.path.startsWith('${repo.path}/')
        ? file.path.substring(repo.path.length + 1)
        : file.path;
    if (!path.endsWith('.dart') ||
        RegExp(r'\.(g|freezed|gr|config)\.dart$').hasMatch(path)) {
      continue;
    }
    yield (
      path,
      file
          .readAsStringSync()
          .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
          .replaceAll(RegExp(r'(?<![:\x27"])//[^\n]*'), ''),
    );
  }
}

/// A routed screen: a class annotated with `@RoutePage`.
final _routePage = RegExp(
  r'@RoutePage\b(?:\([^)]*\))?\s*(?:@\w+(?:\([^)]*\))?\s*)*'
  r'(?:final\s+|base\s+|sealed\s+|abstract\s+)*class\s+(\w+)',
);

const _helpers =
    'copyTextToClipboard|copyShareLink|shareLink|copyShareLinkWithOutcome|'
    'shareLinkWithOutcome|getStringFromClipboard|launchUri|launchUserLink';

// A file that declares one of the wrappers is the wrapper, not an action.
final _helperDeclaration = RegExp(
  '^\\s*(static\\s+)?(Future<[^>]*>|void|bool|String)\\s+($_helpers)\\(',
  multiLine: true,
);

// Each invocation is one device action: clipboard, share, URL launch and
// file/image pickers, through the platform API or the in-repo wrappers.
final _deviceInvocation = RegExp(
  '(?<![\\w\$])($_helpers)\\(|(Clipboard)\\.(?:set|get)Data\\('
  r'|(SharePlus)\.instance\.share\(|(FilePicker)\.(?:platform\.)?pick\w*\('
  r'|\.(pick(?:Image|MultiImage|Video|Media|MultipleMedia))\(',
);

// A local-storage store is one action per file that opens it.
final _storage = RegExp(
  r'\b(SharedPreferences(?:Async)?|FlutterSecureStorage)\b',
);

/// "path call" -> number of device call sites in that file.
Map<String, int> _deviceCallSites(List<(String, String)> sources) {
  final sites = <String, int>{};
  for (final (path, source) in sources) {
    if (_helperDeclaration.hasMatch(source)) continue;
    for (final m in _deviceInvocation.allMatches(source)) {
      final call = [
        for (var i = 1; i <= m.groupCount; i++) m[i],
      ].nonNulls.first;
      final key = '$path $call';
      sites[key] = (sites[key] ?? 0) + 1;
    }
    final store = _storage.firstMatch(source);
    if (store != null) {
      sites['$path ${store[1]!.replaceAll('Async', '')}'] = 1;
    }
  }
  return sites;
}
