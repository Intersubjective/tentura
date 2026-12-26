import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:tentura_server/env.dart';

import 'disposable_pg_target.dart'
    show isPgTestsRequired, pgTestsRequiredEnvVar;

/// Disposable Hasura engine for PG tests — never mutates the long-running
/// compose instance on :8080.
final class IsolatedHasuraSession {
  IsolatedHasuraSession._({
    required this.baseUrl,
    required this.adminSecret,
    required this.containerName,
    required this.port,
    required _PortClaim portClaim,
  }) : _portClaim = portClaim;

  final String baseUrl;
  final String adminSecret;
  final String containerName;
  final int port;
  final _PortClaim _portClaim;

  static Future<bool> isDockerAvailable({bool requiredForPg = true}) async {
    try {
      final result = await Process.run('docker', ['info']);
      if (result.exitCode == 0) return true;
    } on Object catch (_) {}
    if (requiredForPg && isPgTestsRequired()) {
      throw StateError(
        'Docker required ($pgTestsRequiredEnvVar=1) but not available',
      );
    }
    return false;
  }

  /// `skip:` value for a test or group that starts an isolated Hasura: a
  /// visible reason where Docker is unreachable, null wherever the Hasura reads
  /// can run. Where the reads are required (`TENTURA_PG_TESTS_REQUIRED=1`, as
  /// on the CI pg shards) a missing Docker throws instead.
  static Future<String?> skipReasonWithoutDocker() async =>
      await isDockerAvailable()
      ? null
      : 'Docker not available: the isolated Hasura reads of this test need it';

  /// [skipReasonWithoutDocker] for a suite that is cited as evidence. A CI job
  /// without Docker still runs its other tests, with [evidence] reported as not
  /// run; a local run must never claim complete evidence without Hasura, so it
  /// throws.
  static Future<String?> evidenceSkipReason(String evidence) async {
    final noHasura = await skipReasonWithoutDocker();
    if (noHasura == null) return null;
    final reason = 'NOT RUN: $evidence: $noHasura';
    if (Platform.environment['CI'] != 'true') throw StateError(reason);
    stderr.writeln(reason);
    return reason;
  }

  static Future<IsolatedHasuraSession> start({
    required Env databaseEnv,
    required String jwtPublicPem,
    String adminSecret = 'password',
  }) async {
    if (!await isDockerAvailable()) {
      throw StateError('Docker is required for isolated Hasura tests');
    }

    final portClaim = await _claimFreePort();
    try {
      return await _start(
        databaseEnv: databaseEnv,
        jwtPublicPem: jwtPublicPem,
        adminSecret: adminSecret,
        portClaim: portClaim,
      );
    } on Object {
      await portClaim.release();
      rethrow;
    }
  }

  static Future<IsolatedHasuraSession> _start({
    required Env databaseEnv,
    required String jwtPublicPem,
    required String adminSecret,
    required _PortClaim portClaim,
  }) async {
    final port = portClaim.port;
    final containerName =
        'tentura_test_hasura_${pid}_${DateTime.timestamp().microsecondsSinceEpoch}';
    final databaseUrl = _postgresDatabaseUrl(databaseEnv);
    final jwtSecret = jsonEncode({
      'type': 'Ed25519',
      'key': jwtPublicPem,
      'claims_map': {
        'x-hasura-allowed-roles': ['user', 'admin'],
        'x-hasura-default-role': 'user',
        'x-hasura-user-id': {'path': r'$.sub'},
      },
    });

    final run = await Process.run('docker', [
      'run',
      '-d',
      '--rm',
      '--name',
      containerName,
      '--network',
      'host',
      '-e',
      'HASURA_GRAPHQL_SERVER_PORT=$port',
      '-e',
      'HASURA_GRAPHQL_DATABASE_URL=$databaseUrl',
      '-e',
      'HASURA_GRAPHQL_ADMIN_SECRET=$adminSecret',
      '-e',
      'HASURA_GRAPHQL_JWT_SECRET=$jwtSecret',
      '-e',
      'HASURA_GRAPHQL_ENABLE_TELEMETRY=false',
      '-e',
      'HASURA_GRAPHQL_DEV_MODE=true',
      '-e',
      'HASURA_GRAPHQL_ENABLE_CONSOLE=false',
      'hasura/graphql-engine:v2.51.11',
    ]);
    if (run.exitCode != 0) {
      throw StateError(
        'Failed to start isolated Hasura container '
        '(exit ${run.exitCode})',
      );
    }

    final session = IsolatedHasuraSession._(
      baseUrl: 'http://127.0.0.1:$port',
      adminSecret: adminSecret,
      containerName: containerName,
      port: port,
      portClaim: portClaim,
    );
    final healthy = await session._waitForHealthy();
    if (!healthy) {
      await session.stop();
      throw StateError('Isolated Hasura on port $port did not become healthy');
    }
    return session;
  }

  Future<void> applyRepoMetadata() async {
    final metadataFile = File(
      '${Directory.current.path}/../../hasura/metadata.json',
    );
    final metadata =
        jsonDecode(metadataFile.readAsStringSync()) as Map<String, dynamic>;
    // The Tentura API remote schema has no server behind it in an isolated
    // session, so it could only ever be reported as inconsistent.
    final applied = Map<String, dynamic>.of(
      metadata['metadata'] as Map<String, dynamic>,
    )..remove('remote_schemas');
    await _postMetadata(
      'replace_metadata',
      args: {
        'allow_inconsistent_metadata': true,
        'metadata': applied,
      },
    );
  }

  /// Throws [StateError] listing the inconsistent objects when Hasura reports
  /// `is_consistent != true`. [applyRepoMetadata] tolerates inconsistent
  /// metadata, so this is what notices a silently dropped permission.
  Future<void> assertMetadataConsistent() async {
    final body = await _postMetadata('get_inconsistent_metadata');
    if (body['is_consistent'] == true) return;
    final objects = (body['inconsistent_objects'] as List<dynamic>?) ?? [];
    final lines = [
      for (final object in objects)
        if (object is Map<String, dynamic>)
          '- ${object['type']}: ${object['reason']} (${jsonEncode(object['definition'])})',
    ];
    throw StateError(
      'Hasura metadata is inconsistent:\n${lines.join('\n')}',
    );
  }

  Future<void> stop() async {
    await Process.run('docker', ['rm', '-f', containerName]);
    await _portClaim.release();
  }

  Future<bool> _waitForHealthy() async {
    for (var attempt = 0; attempt < 60; attempt++) {
      try {
        final response = await http
            .get(Uri.parse('$baseUrl/healthz'))
            .timeout(const Duration(seconds: 1));
        if (response.statusCode == 200) {
          return true;
        }
      } on Object catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return false;
  }

  Future<Map<String, dynamic>> _postMetadata(
    String type, {
    Map<String, dynamic> args = const {},
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/v1/metadata'),
      headers: {
        'Content-Type': 'application/json',
        'X-Hasura-Admin-Secret': adminSecret,
      },
      body: jsonEncode({'type': type, 'args': args}),
    );
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode != 200 || body['error'] != null) {
      throw StateError(
        'Hasura metadata $type failed (HTTP ${response.statusCode})',
      );
    }
    return body;
  }

  /// Bind-and-release probing is racy: concurrent starts (this process or
  /// other `dart test` processes) pick the same port before their containers
  /// bind it, and the losers' health probes are answered by the winner's
  /// Hasura. Each port is therefore claimed with a cross-process file lock
  /// held until the session stops (the OS drops it if the process dies).
  ///
  /// tentura-j0q: the lock directory must be shared by every process on the
  /// host, so it is not derived from `TMPDIR` (nested landing runs set a
  /// private `TMPDIR`, which would give them a separate lock namespace and
  /// reopen the cross-process port race).
  ///
  /// File locks never conflict inside one OS process, and `dart test` runs
  /// every test file as an isolate of the *same* runner process, so a static
  /// in-memory set would be isolate-local and blind to sibling test files.
  /// Within the process a port is therefore first claimed by exclusively
  /// creating a `<port>.<pid>.claim` marker (atomic across isolates), before
  /// the lock file is even opened — closing any fd of a locked file drops the
  /// process's lock on it. A marker left by a dead process only skips a port.
  static Future<_PortClaim> _claimFreePort() async {
    final tmpRoot = Platform.isWindows ? Directory.systemTemp.path : '/tmp';
    final lockDir = Directory('$tmpRoot/tentura_hasura_ports')
      ..createSync(recursive: true);
    for (var port = 18080; port < 18280; port++) {
      final marker = File('${lockDir.path}/$port.$pid.claim');
      try {
        await marker.create(exclusive: true);
      } on Object catch (_) {
        continue;
      }
      RandomAccessFile? lock;
      try {
        lock = await File('${lockDir.path}/$port.lock').open(
          mode: FileMode.append,
        );
        await lock.lock();
        final socket = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          port,
        );
        await socket.close();
        return _PortClaim(port, lock, marker);
      } on Object catch (_) {
        try {
          await lock?.close();
        } on Object catch (_) {}
        await _deleteQuietly(marker);
      }
    }
    throw StateError('No free localhost port for isolated Hasura');
  }

  static String _postgresDatabaseUrl(Env env) => Uri(
    scheme: 'postgres',
    userInfo: '${env.pgUsername}:${env.pgPassword}',
    host: env.pgHost,
    port: env.pgPort,
    path: env.pgDatabase,
  ).toString();
}

final class _PortClaim {
  _PortClaim(this.port, this._lock, this._marker);

  final int port;
  final RandomAccessFile _lock;
  final File _marker;
  var _released = false;

  Future<void> release() async {
    if (_released) {
      return;
    }
    _released = true;
    try {
      await _lock.close();
    } on Object catch (_) {}
    await _deleteQuietly(_marker);
  }
}

Future<void> _deleteQuietly(File file) async {
  try {
    await file.delete();
  } on Object catch (_) {}
}
