/// Audits docs/plans/mcp-coverage.json against the checkout and the live
/// production `/mcp` tools/list.
///
/// Fails, naming each item, when a manifest row lacks a required field, a
/// client GraphQL operation, a root_router route or a developer tool has no
/// row, or tools/list under the full grant or any single scope differs from
/// the manifest. Prints one `label: N` summary line per count.
///
/// Usage (see docs/plans/mcp-coverage.md):
///   dart tool/check_mcp_coverage.dart [--static-only] [--manifest=<json>]
///       [--client-lib=<dir>] [--router=<dart file>]
///
/// `--static-only` skips the live tools/list probe, which needs Postgres.
library;

import 'dart:convert';
import 'dart:io';

import 'package:graphql_parser2/graphql_parser2.dart' as gql;

import 'package:tentura_server/api/controllers/agent_client_registration_controller.dart';
import 'package:tentura_server/api/controllers/oauth/oauth_authorize_page.dart';
import 'package:tentura_server/api/controllers/oauth/oauth_discovery_controller.dart';
import 'package:tentura_server/api/controllers/private_avatar_download_controller.dart';
import 'package:tentura_server/api/controllers/push_action_controller.dart';
import 'package:tentura_server/api/http/dev_login_path.dart';
import 'package:tentura_server/api/http/oauth_google_sign_in.dart';
import 'package:tentura_server/consts.dart';

import 'mcp_conformance/probe.dart';

const _statuses = ['full', 'partial', 'missing', 'excluded'];
const _surfaces = {'GraphQL', 'non-GQL', 'REST/media', 'MCP-only'};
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
  final server = File.fromUri(Platform.script).parent.parent;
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

  final live = args.contains('--static-only')
      ? null
      : await _liveToolsList(server);
  _Audit(
      jsonDecode(File(manifestPath).readAsStringSync()) as Map<String, Object?>,
      File(
        '${repo.path}/docs/plans/mcp-community-parity.md',
      ).readAsStringSync(),
    )
    ..checkRows()
    ..checkOperations(Directory(clientLib))
    ..checkRoutes(File(router).readAsStringSync())
    ..checkDeveloperTools(Directory('${server.path}/lib/api/controllers/mcp'))
    ..checkLiveTools(live)
    ..report();
}

final class _Audit {
  _Audit(this.manifest, String plan)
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
  final problems = <String>[];
  final unlisted = {'operations': 0, 'routes': 0, 'tools': 0};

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

  void report() {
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
    exitCode = problems.isEmpty ? 0 : 1;
  }
}

/// Runs the production tools/list probe against a disposable database.
Future<Map<String, Map<String, List<String>>>> _liveToolsList(
  Directory server,
) async {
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
    return {
      for (final MapEntry(:key, :value)
          in (jsonDecode(File(out).readAsStringSync()) as Map).entries)
        key as String: {
          for (final MapEntry(key: revision, value: names)
              in (value as Map).entries)
            revision as String: (names as List).cast<String>(),
        },
    };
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
    'oauthGoogleStartPath': oauthGoogleStartPath,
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
