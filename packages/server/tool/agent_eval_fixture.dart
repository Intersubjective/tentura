import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:postgres/postgres.dart';
import 'package:tentura_server/data/database/postgres_advisory_lock_sql.dart';
import 'package:tentura_server/domain/util/contact_match_key_ring.dart';
import 'package:tentura_server/env.dart';

const _owner = 'Ue7a100000001';
const _existing = 'Ue7a100000002';
const _existingEmail = 'seed_eval_existing@example.test';

/// Seeds the local fixture atomically. Stable IDs and an owner lock make a
/// retry safe, including when a previous run committed before reporting success.
Future<String> seedSuperconnector(Env databaseEnv) async {
  if (!const {'127.0.0.1', 'localhost', '::1'}.contains(databaseEnv.pgHost)) {
    throw ArgumentError('The superconnector fixture requires local Postgres.');
  }
  final configuredKeys = databaseEnv.contactMatchKeyRing;
  final keys = configuredKeys.newestVersion == null
      ? ContactMatchKeyRing.parse('1:tentura-local-eval-fixture')
      : configuredKeys;
  final contacts = [
    for (var index = 1; index <= 60; index++) _contact(keys, index),
  ];
  final contactSql = await File(
    '../../scripts/seed_society/superconnector_contacts.sql',
  ).readAsString();
  final connection = await Connection.open(
    databaseEnv.pgEndpoint,
    settings: databaseEnv.pgEndpointSettings,
  );
  try {
    await connection.runTx((tx) async {
      await tx.execute(
        Sql(lockAdvisoryScopeSql, types: [Type.text]),
        parameters: [ownerGraphScopeName(_owner)],
      );
      await tx.execute(
        Sql.named("SELECT set_config('tentura.owner_scopes', @owners, true)"),
        parameters: {
          'owners': jsonEncode([_owner]),
        },
      );
      await _seedUser(
        tx,
        keys,
        _owner,
        'Eval Superconnector',
        'seed_eval_owner@example.test',
      );
      await _seedUser(
        tx,
        keys,
        _existing,
        'Eval Existing Contact',
        _existingEmail,
      );
      await tx.execute(
        Sql.named(contactSql),
        parameters: {'contacts': jsonEncode(contacts), 'owner': _owner},
      );
    });
    return _owner;
  } finally {
    await connection.close();
  }
}

Map<String, Object> _contact(ContactMatchKeyRing keys, int index) {
  final email = switch (index) {
    1 || 2 => _existingEmail,
    3 => 'malformed-email',
    _ => 'seed_eval_contact_$index@example.test',
  };
  final hash = keys.hashNormalizedEmailForWrite(email);
  return {
    'id': 'PHe7a1${index.toRadixString(16).padLeft(8, '0')}',
    'name': 'Eval Contact $index',
    'email': email,
    'hash': hash.digest.toString(),
    'version': hash.version,
  };
}

Future<void> _seedUser(
  TxSession tx,
  ContactMatchKeyRing keys,
  String id,
  String name,
  String email,
) async {
  // Fixture-only public identifier. These accounts use local email login.
  final key = base64UrlEncode(sha256.convert(utf8.encode(email)).bytes);
  await tx.execute(
    Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @name, @key)
ON CONFLICT (id) DO NOTHING
'''),
    parameters: {'id': id, 'name': name, 'key': key},
  );
  final hash = keys.hashNormalizedEmailForWrite(email);
  await tx.execute(
    Sql.named('''
INSERT INTO public.account_verified_contact
  (id, account_id, kind, value, last_source, match_hmac, hmac_key_version)
VALUES (@id, @account, 'email', @email, 'email', decode(@hash, 'hex'), @version)
ON CONFLICT (id) DO NOTHING
'''),
    parameters: {
      'id': 'V${id.substring(1)}',
      'account': id,
      'email': email,
      'hash': hash.digest.toString(),
      'version': hash.version,
    },
  );
}
