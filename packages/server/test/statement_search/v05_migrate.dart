// Offline companion to rehearsal.sh. No server, worker or outbound publisher.
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:tentura_server/data/database/field_content_backfill.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/env.dart';

Future<void> main(List<String> args) async {
  final [database, oid, stage] = args;
  if (!RegExp(r'^v05_[0-9a-f]{24}_(clean|upgrade)$').hasMatch(database)) {
    throw ArgumentError('Expected a V05 scratch database');
  }
  final config = Env(
    environment: 'test',
    pgHost: '127.0.0.1',
    pgPort: 5432,
    pgDatabase: database,
    pgUsername: 'postgres',
    pgPassword: Platform.environment['POSTGRES_PASSWORD'] ?? 'password',
    printEnv: false,
  );
  if (config.minClientVersion != Platform.environment['V05_FLOOR']) {
    throw StateError('Effective floor mismatch');
  }
  final db = await Connection.open(
    config.pgEndpoint,
    settings: config.pgEndpointSettings,
  );
  try {
    final identity = (await db.execute(
      'SELECT datname, oid::text FROM pg_database WHERE datname=current_database()',
    )).single;
    if (identity[0] != database || identity[1] != oid) {
      throw StateError('Unexpected database');
    }
    switch (stage) {
      case 'migrate':
        await db.execute('SET check_function_bodies = false');
        // Only m0427's retired server default may disappear. Compare all
        // remaining keys and values, not just the number of config rows.
        final populated = database.endsWith('_upgrade');
        final expected = populated
            ? await _trustConfig(db, before: true)
            : null;
        await migrateDbSchema(db);
        if (populated && expected != await _trustConfig(db, before: false)) {
          throw StateError('Trust configuration changed');
        }
      case 'backfill':
        await backfillFieldContent(db);
        if (await backfillFieldContent(db) != 0) {
          throw StateError('Field backfill did not converge');
        }
      default:
        throw ArgumentError('Unknown rehearsal stage');
    }
    final head = (await db.execute(
      'SELECT max(version) FROM schema_version',
    )).single.single;
    if (head != migrationsForTesting.last.version) {
      throw StateError('Schema version mismatch');
    }
    stdout.writeln('schema=$head floor=${config.minClientVersion}');
  } finally {
    await db.close();
  }
}

Future<String> _trustConfig(Connection db, {required bool before}) async {
  final filter = before ? "WHERE key <> 'noisy_wall_enabled'" : '';
  final row = await db.execute(
    "SELECT coalesce(jsonb_object_agg(key, value), '{}'::jsonb)::text "
    'FROM public.trust_config $filter',
  );
  return row.single.single! as String;
}
