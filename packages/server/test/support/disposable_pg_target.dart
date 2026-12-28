import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:injectable/injectable.dart' show Environment;
import 'package:migrant_db_postgresql/migrant_db_postgresql.dart';
import 'package:postgres/postgres.dart';
// The public test API exposes no suite tags; the harness needs them to tell an
// `mr` suite from a plain `pg` one.
// ignore: depend_on_referenced_packages
import 'package:test_api/src/backend/invoker.dart' show Invoker;

import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/database/tentura_db.dart';
import 'package:tentura_server/env.dart';

import 'drift_executor_wait_guard.dart';
import 'meritrank_lock_probe.dart';

/// Cross-process lock: concurrent `migrateDbSchema` / `run_migrations_once` on
/// the same disposable database raises [RaceCondition] from migrant (55P03 /
/// version skew). Serialize recreate → migrate and close → drop at the harness.
const _lifecycleAdvisoryLockKey = 'tentura_disposable_pg_lifecycle';

/// Application name for lifecycle-lock sessions in a spawned pg suite.
const pgLifecycleApplicationNameEnvVar =
    'TENTURA_TEST_PG_LIFECYCLE_APPLICATION_NAME';

/// Environment variable that forces every disposable-target Env to this many
/// pooled connections (and constellation DB admission slots), whatever
/// `POSTGRES_MAXCONN` says. CI sets it to 1 so a scope that re-enters its own
/// lease hangs or fails deterministically instead of using a spare connection.
const testPoolSizeEnvVar = 'TENTURA_TEST_PG_POOL_SIZE';

/// The pool size forced by [testPoolSizeEnvVar], or null when unset/invalid.
int? testPoolSizeOverride([Map<String, String>? environment]) {
  final size = int.tryParse(
    (environment ?? Platform.environment)[testPoolSizeEnvVar] ?? '',
  );
  return size == null || size < 1 ? null : size;
}

/// Name of the template database disposable targets are cloned from.
///
/// Keyed by a fingerprint of the migration registry, so adding a migration
/// yields a new template name rather than a stale template: the old one is
/// simply never asked for again.
///
/// Dropping a leftover template needs one extra step, because it is marked as a
/// template and refuses connections:
///
/// ```sql
/// UPDATE pg_database SET datistemplate = false WHERE datname = '<name>';
/// DROP DATABASE "<name>";
/// ```
final String templateDatabaseName =
    'tentura_test_tpl_${_registryFingerprint()}';

/// FNV-1a over the registry, hand-rolled because `String.hashCode` is not
/// guaranteed stable across processes and every test process must agree on the
/// template name.
String _registryFingerprint() {
  // Server-only test code; the JS-rounding advice does not apply.
  // ignore: avoid_js_rounded_ints
  var hash = 0xcbf29ce484222325;
  const prime = 0x100000001b3;
  const mask = 0xFFFFFFFFFFFFFFFF;
  for (final migration in migrationsForTesting) {
    for (final unit in [
      migration.version,
      '${migration.statements.length}',
      '${migration.statements.fold<int>(0, (a, s) => a + s.length)}',
    ]) {
      for (final byte in unit.codeUnits) {
        hash = (hash ^ byte) & mask;
        hash = (hash * prime) & mask;
      }
    }
  }
  return hash.toRadixString(16).padLeft(16, '0');
}

/// Database-local session defaults for every disposable database, both under
/// Dart's 30 s test timeout: a SQL-side wait or a transaction left open by a
/// stuck test ends in a Postgres error instead of a silent hang. Zero would mean
/// Postgres never gives up.
const disposablePgLockTimeoutSetting = '15s';
const disposablePgIdleInTransactionTimeoutSetting = '20s';

var _templateReady = false;

/// MeritRank suite lock sessions held by this suite, by database name.
final _meritRankSuiteLocks = <String, Connection>{};

/// Whether the code calling the harness runs under an `mr` tag.
///
/// The tags of the running test (or `setUpAll` / `tearDownAll`), which merge
/// in those of its groups and its suite, not only the suite's: a CI bundle
/// (scripts/gen_test_bundles.py) is one suite that imports many test files,
/// and it carries each file's `@Tags` on the file's `group`, so an `mr` file
/// inside a bundle has no `mr` on its suite.
bool _isMeritRankSuite() {
  final liveTest = Invoker.current?.liveTest;
  if (liveTest == null) return false;
  return liveTest.test.metadata.tags.contains('mr') ||
      liveTest.suite.metadata.tags.contains('mr');
}

/// `mr` suites share one MeritRank container, so they queue here — before
/// provisioning a database — and keep the lock until the database is dropped.
/// Plain `pg` suites never take it.
Future<void> _acquireMeritRankSuiteLock(DisposablePgTarget target) async {
  if (!_isMeritRankSuite() ||
      _meritRankSuiteLocks.containsKey(target.databaseName)) {
    return;
  }
  _meritRankSuiteLocks[target.databaseName] = await holdMeritRankSuiteLock(
    target,
  );
}

Future<void> _releaseMeritRankSuiteLock(DisposablePgTarget target) async {
  await _meritRankSuiteLocks.remove(target.databaseName)?.close();
}

/// Builds [templateDatabaseName] once per cluster, if it is not already there.
///
/// Must be called under the lifecycle lock: several test processes race here.
/// The template is left with `datallowconn = false`, both so nothing can hold a
/// session against it — `CREATE DATABASE … TEMPLATE` refuses while one does —
/// and so it cannot be mistaken for a disposable database.
Future<void> _ensureTemplateUnlocked(Env adminEnv, Env templateEnv) async {
  if (_templateReady) return;
  final admin = await Connection.open(
    adminEnv.pgEndpoint,
    settings: adminEnv.pgEndpointSettings,
  );
  try {
    final existing = await admin.execute(
      Sql.named('SELECT 1 FROM pg_database WHERE datname = @name'),
      parameters: {'name': templateDatabaseName},
    );
    if (existing.isNotEmpty) {
      _templateReady = true;
      return;
    }
    await admin.execute('CREATE DATABASE "$templateDatabaseName"');
  } finally {
    await admin.close();
  }

  final builder = await Connection.open(
    templateEnv.pgEndpoint,
    settings: templateEnv.pgEndpointSettings,
  );
  try {
    // Function bodies reference the pgmer2 extension's `mr_*` functions, which
    // the template deliberately does not install: `createPgmer2Extension` adds
    // it per clone, so the template stays the shape the default path expects.
    await builder.execute('SET check_function_bodies = false');
    await migrateDbSchema(builder);
  } finally {
    await builder.close();
  }

  final sealer = await Connection.open(
    adminEnv.pgEndpoint,
    settings: adminEnv.pgEndpointSettings,
  );
  try {
    await sealer.execute(
      Sql.named(
        'UPDATE pg_database SET datistemplate = true, datallowconn = false '
        'WHERE datname = @name',
      ),
      parameters: {'name': templateDatabaseName},
    );
  } finally {
    await sealer.close();
  }
  _templateReady = true;
}

/// Disposable Postgres target for tagged PG tests.
///
/// Resolves [databaseName] from [envVarName] when set; otherwise
/// `[defaultNamePrefix]_<pid>_<random>_<seq>`, trimming the prefix to fit
/// PostgreSQL's 63-character identifier limit.
final class DisposablePgTarget {
  const DisposablePgTarget({
    required this.adminEnv,
    required this.databaseEnv,
    required this.templateEnv,
    required this.databaseName,
    required this.envVarName,
  });

  factory DisposablePgTarget.fromNamedEnvironment({
    required String envVarName,
    required String defaultNamePrefix,
    String? databaseNameOverride,
    bool useDevBindings = false,
    Duration? semanticSearchTimeout,
    bool? fieldActivityEnabled,
  }) {
    final host = Platform.environment['POSTGRES_HOST'] ?? '127.0.0.1';
    final port =
        int.tryParse(Platform.environment['POSTGRES_PORT'] ?? '') ?? 5432;
    final username = Platform.environment['POSTGRES_USERNAME'] ?? 'postgres';
    final password = Platform.environment['POSTGRES_PASSWORD'] ?? 'password';
    final adminDatabase =
        Platform.environment['POSTGRES_ADMIN_DBNAME'] ?? 'postgres';
    final databaseName =
        databaseNameOverride ??
        Platform.environment[envVarName] ??
        _newDatabaseName(defaultNamePrefix);
    validateDisposableDatabaseName(databaseName, envVarName);

    final poolSize = testPoolSizeOverride();

    Env envFor(String database, {bool dev = false}) => Env(
      environment: dev ? Environment.dev : Environment.test,
      serverUri: dev ? Uri.parse('http://127.0.0.1:2080') : null,
      publicOrigin: dev ? 'http://127.0.0.1:2080' : null,
      publicKey: dev ? Env.kJwtPublicKey : null,
      privateKey: dev ? Env.kJwtPrivateKey : null,
      workersCount: dev ? 1 : null,
      pgHost: host,
      pgPort: port,
      pgDatabase: database,
      pgUsername: username,
      pgPassword: password,
      printEnv: false,
      isDebugModeOn: false,
      maxConnectionCount: poolSize,
      constellationDbMaxConcurrent: poolSize,
      semanticSearchTimeout: semanticSearchTimeout,
      fieldActivityEnabled: fieldActivityEnabled,
    );

    return DisposablePgTarget(
      adminEnv: envFor(adminDatabase),
      databaseEnv: envFor(databaseName, dev: useDevBindings),
      templateEnv: envFor(templateDatabaseName),
      databaseName: databaseName,
      envVarName: envVarName,
    );
  }

  final Env adminEnv;
  final Env databaseEnv;
  final Env templateEnv;
  final String databaseName;
  final String envVarName;

  static int _nameSeq = Random().nextInt(1 << 20);

  static String _newDatabaseName(String prefix) {
    final suffix = '${pid}_${Random().nextInt(1 << 30)}_${_nameSeq++}';
    final prefixLength = min(prefix.length, 63 - suffix.length - 1);
    return '${prefix.substring(0, prefixLength)}_$suffix';
  }

  static void validateDisposableDatabaseName(
    String databaseName,
    String envVarName,
  ) {
    if (!RegExp(r'^tentura_test_[a-z0-9_]+$').hasMatch(databaseName) ||
        databaseName.length > 63) {
      throw ArgumentError.value(
        databaseName,
        envVarName,
        'must match tentura_test_[a-z0-9_]+ and be at most 63 characters',
      );
    }
  }

  /// Recreates this database from the template, under the lifecycle lock.
  ///
  /// The entry point for tests that manage their own connection and call
  /// `migrateDbSchema` themselves: the clone already carries the head schema,
  /// so that call finds nothing pending and returns immediately.
  ///
  /// In an `mr`-tagged suite this first takes the MeritRank suite lock, held
  /// until [drop].
  Future<void> recreate() async {
    await _acquireMeritRankSuiteLock(this);
    try {
      await withDisposablePgLifecycleLock(adminEnv, () async {
        await _ensureTemplateUnlocked(adminEnv, templateEnv);
        await _recreateUnlocked(template: templateDatabaseName);
      });
    } on Object {
      await _releaseMeritRankSuiteLock(this);
      rethrow;
    }
  }

  /// Drops this database, under the lifecycle lock, then releases the
  /// MeritRank suite lock if this suite holds it.
  Future<void> drop() async {
    try {
      await withDisposablePgLifecycleLock(adminEnv, _dropUnlocked);
    } finally {
      await _releaseMeritRankSuiteLock(this);
    }
  }

  /// Recreates the test database and sets defaults before opening test sessions.
  ///
  /// Cloning the template avoids the cluster-wide schema migration lock.
  /// A database built without a template gets its timeouts after migration.
  Future<void> _recreateUnlocked({String? template}) async {
    final connection = await Connection.open(
      adminEnv.pgEndpoint,
      settings: adminEnv.pgEndpointSettings,
    );
    try {
      await connection.execute(
        'DROP DATABASE IF EXISTS "$databaseName" WITH (FORCE)',
      );
      final templateClause = template == null ? '' : ' TEMPLATE "$template"';
      await connection.execute(
        'CREATE DATABASE "$databaseName"$templateClause',
      );
      await connection.execute(
        'ALTER DATABASE "$databaseName" SET tentura.owner_scope_enforce = on',
      );
      if (template != null) {
        await _applySessionBackstops(connection);
      }
    } finally {
      await connection.close();
    }
  }

  /// Stores the session timeouts on this database, not on the cluster: the
  /// admin database and every other database keep the server defaults. Only
  /// sessions opened afterwards pick them up.
  Future<void> _applySessionBackstops(Connection admin) async {
    await admin.execute(
      'ALTER DATABASE "$databaseName" '
      "SET lock_timeout = '$disposablePgLockTimeoutSetting'",
    );
    await admin.execute(
      'ALTER DATABASE "$databaseName" SET idle_in_transaction_session_timeout '
      "= '$disposablePgIdleInTransactionTimeoutSetting'",
    );
  }

  Future<void> _dropUnlocked() async {
    final connection = await Connection.open(
      adminEnv.pgEndpoint,
      settings: adminEnv.pgEndpointSettings,
    );
    try {
      await connection.execute(
        'DROP DATABASE IF EXISTS "$databaseName" WITH (FORCE)',
      );
    } finally {
      await connection.close();
    }
  }
}

/// Writer connection plus metadata after a successful locked bootstrap.
final class DisposablePgWriterSession {
  DisposablePgWriterSession({
    required this.target,
    required this.writer,
  }) : setupComplete = true;

  final DisposablePgTarget target;
  final Connection writer;
  final bool setupComplete;
}

/// Environment variable that turns pg/Hasura test skips into failures.
const pgTestsRequiredEnvVar = 'TENTURA_PG_TESTS_REQUIRED';

/// True when `TENTURA_PG_TESTS_REQUIRED=1` (REQUIRED mode).
bool isPgTestsRequired([Map<String, String>? environment]) =>
    (environment ?? Platform.environment)[pgTestsRequiredEnvVar] == '1';

/// `null` when Postgres is reachable, otherwise a skip reason — or, in
/// REQUIRED mode, a [StateError] so the test run fails instead of skipping.
Future<String?> pgSkipReason(
  DisposablePgTarget target, {
  Map<String, String>? environment,
}) async {
  if (await canReachPostgresAdmin(target)) return null;
  if (isPgTestsRequired(environment)) {
    throw StateError(
      'Postgres required ($pgTestsRequiredEnvVar=1) but not reachable',
    );
  }
  return 'Postgres not reachable for ${target.envVarName}';
}

Future<bool> canReachPostgresAdmin(DisposablePgTarget target) async {
  try {
    final connection = await Connection.open(
      target.adminEnv.pgEndpoint,
      settings: target.adminEnv.pgEndpointSettings,
    ).timeout(const Duration(seconds: 2));
    await connection.close();
    return true;
  } on Object {
    return false;
  }
}

Future<T> withDisposablePgLifecycleLock<T>(
  Env adminEnv,
  Future<T> Function() action, {
  void Function(int)? onBackendReady,
  String? applicationName,
}) async {
  // tentura-8xf acceptance: the lock session must not inherit the postgres
  // default queryTimeout (5 minutes) from Env.pgEndpointSettings — under
  // parallel pg-shard contention a queued pg_advisory_lock wait was cancelled
  // server-side with a misleading SQLSTATE 57014 after exactly five minutes.
  final connection = await Connection.open(
    adminEnv.pgEndpoint,
    settings: ConnectionSettings(
      sslMode: adminEnv.pgEndpointSettings.sslMode,
      queryTimeout: const Duration(minutes: 15),
      applicationName:
          applicationName ??
          Platform.environment[pgLifecycleApplicationNameEnvVar],
    ),
  );
  try {
    if (onBackendReady != null) {
      final identity = await connection.execute('SELECT pg_backend_pid()');
      final backend = identity.single.single;
      if (backend is! int) {
        throw StateError('Postgres returned a non-integer backend PID');
      }
      onBackendReady(backend);
    }
    await connection.execute(
      Sql.named('SELECT pg_advisory_lock(hashtext(@key))'),
      parameters: {'key': _lifecycleAdvisoryLockKey},
    );
    return await action();
  } finally {
    await connection.execute(
      Sql.named('SELECT pg_advisory_unlock(hashtext(@key))'),
      parameters: {'key': _lifecycleAdvisoryLockKey},
    );
    await connection.close();
  }
}

/// Recreate, migrate, and prove `current_database()` under the lifecycle lock.
Future<DisposablePgWriterSession> setUpDisposablePgWriter({
  required DisposablePgTarget target,
  bool createPgmer2Extension = false,
  String? lastInclusiveVersion,
  void Function(int)? onProvisioningBackend,
}) async {
  Connection? writer;
  try {
    await _acquireMeritRankSuiteLock(target);
    await withDisposablePgLifecycleLock(target.adminEnv, () async {
      // A full-schema target is cloned from the prebuilt template; only a
      // partial one (`lastInclusiveVersion`) still has to run the registry,
      // since the template is at head by construction.
      if (lastInclusiveVersion == null) {
        await _ensureTemplateUnlocked(target.adminEnv, target.templateEnv);
        await target._recreateUnlocked(template: templateDatabaseName);
      } else {
        await target._recreateUnlocked();
      }
      writer = await Connection.open(
        target.databaseEnv.pgEndpoint,
        settings: target.databaseEnv.pgEndpointSettings,
      );
      await writer!.execute('SET check_function_bodies = false');
      if (createPgmer2Extension) {
        await writer!.execute('CREATE EXTENSION IF NOT EXISTS pgmer2');
      }
      if (lastInclusiveVersion != null) {
        await migrateDbSchemaThrough(writer!, lastInclusiveVersion);
        // After the schema build, whose advisory lock may queue for long.
        final admin = await Connection.open(
          target.adminEnv.pgEndpoint,
          settings: target.adminEnv.pgEndpointSettings,
        );
        try {
          await target._applySessionBackstops(admin);
        } finally {
          await admin.close();
        }
      }
      final current = await writer!.execute('SELECT current_database()');
      final name = current.first.first! as String;
      if (name != target.databaseName) {
        throw StateError(
          'Expected database ${target.databaseName}, connected to $name',
        );
      }
    }, onBackendReady: onProvisioningBackend);
    _stuckBackendMonitors[target.databaseName] = DbStuckBackendMonitor(target)
      ..start();
    return DisposablePgWriterSession(target: target, writer: writer!);
  } on Object catch (error, stackTrace) {
    if (writer != null) {
      await writer!.close();
    }
    await withDisposablePgLifecycleLock(target.adminEnv, () async {
      await target._dropUnlocked();
    });
    await _releaseMeritRankSuiteLock(target);
    final detail = error is RaceCondition
        ? '${error.message} (schema_version LOCK TABLE NOWAIT / version skew)'
        : error;
    Error.throwWithStackTrace(
      StateError(
        'Disposable PostgreSQL setup failed for ${target.databaseName} '
        '(${target.envVarName}): $detail',
      ),
      stackTrace,
    );
  }
}

/// Reports a backend stuck on a lock or in a transaction for the lifetime of the
/// suite's writer session, by database name.
final _stuckBackendMonitors = <String, DbStuckBackendMonitor>{};

/// A [TenturaDb] over [target] whose leased scopes fail with a
/// [DbWaitTimeoutException] instead of waiting forever on their own executor
/// lock. Pass a null [waitDeadline] for a database that must wait unbounded.
TenturaDb openDisposablePgDatabase(
  DisposablePgTarget target, {
  Duration? waitDeadline = defaultDbWaitDeadline,
}) => TenturaDb(
  target.databaseEnv,
  scopeInterceptor: waitDeadline == null
      ? null
      : () => DbWaitGuard.forTarget(target, deadline: waitDeadline),
);

/// Opens a second handle on the target's database whose pool holds
/// [connections] connections whatever [testPoolSizeEnvVar] says, for tests
/// that must really overlap two scopes (tag them `multi-connection`).
({TenturaDb db, Env env}) openMultiConnectionPgDatabase(
  DisposablePgTarget target, {
  int connections = 4,
}) {
  assert(connections > 1, 'a multi-connection handle needs more than one');
  final base = target.databaseEnv;
  final env = Env(
    environment: Environment.test,
    pgHost: base.pgHost,
    pgPort: base.pgPort,
    pgDatabase: base.pgDatabase,
    pgUsername: base.pgUsername,
    pgPassword: base.pgPassword,
    printEnv: false,
    isDebugModeOn: false,
    maxConnectionCount: connections,
    constellationDbMaxConcurrent: connections,
  );
  return (db: TenturaDb(env), env: env);
}

/// Closes `drift` then `session.writer`, then drops the database (locked).
/// No-op when `session.setupComplete` is false.
Future<void> tearDownDisposablePgWriter({
  required DisposablePgWriterSession session,
  TenturaDb? drift,
}) async {
  if (!session.setupComplete) {
    return;
  }
  _stuckBackendMonitors.remove(session.target.databaseName)?.stop();
  try {
    await withDisposablePgLifecycleLock(session.target.adminEnv, () async {
      if (drift != null) {
        await drift.close();
      }
      await session.writer.close();
      await session.target._dropUnlocked();
    });
  } finally {
    await _releaseMeritRankSuiteLock(session.target);
  }
}

/// Seeds raw SQL fixtures under a transaction-local owner scope.
Future<T> withPgOwnerScopes<T>(
  Connection connection,
  Iterable<String> ownerIds,
  Future<T> Function(TxSession) seed,
) => connection.runTx((tx) async {
  await tx.execute(
    Sql.named("SELECT set_config('tentura.owner_scopes', @owners, true)"),
    parameters: {'owners': jsonEncode(ownerIds.toList())},
  );
  return seed(tx);
});

extension PgOwnerScopeFixtureSql on Connection {
  Future<Result> executeWithOwnerScopes(
    Iterable<String> ownerIds,
    Object query, {
    Object? parameters,
  }) => withPgOwnerScopes(
    this,
    ownerIds,
    (tx) => tx.execute(query, parameters: parameters),
  );
}
