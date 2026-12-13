import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:postgres/postgres.dart';
import 'package:tentura_server/data/database/postgres_advisory_lock_sql.dart';
import 'package:tentura_server/domain/util/contact_match_key_ring.dart';
import 'package:tentura_server/env.dart';

const _owner = 'Ue7a100000001';
const addFriendsOwner = 'Ue7a100000003';
const _existing = 'Ue7a100000002';
const _existingEmail = 'seed_eval_existing@example.test';

typedef EvalFriend = ({String name, String email});

final List<EvalFriend> addFriendsCandidates = _readAddFriendsCandidates();

List<EvalFriend> _readAddFriendsCandidates() {
  final Object? decoded = jsonDecode(
    File('tool/agent_eval_fixtures/add-60-friends.json').readAsStringSync(),
  );
  if (decoded is! List<Object?>) {
    throw const FormatException('Expected an array of eval candidates');
  }
  return List.unmodifiable(
    decoded.map(
      (row) => switch (row) {
        {'name': final String name, 'email': final String email} => (
          name: name,
          email: email,
        ),
        _ => throw const FormatException('Invalid eval candidate'),
      },
    ),
  );
}

/// Stable IDs and an owner lock make a seed retry safe after a commit.
Future<String> seedSuperconnector(Env databaseEnv) =>
    _seed(databaseEnv, owner: _owner, includeSavedContacts: true);

/// Starts with a separate owner so the saved-address-book fixture cannot
/// count as the result of an MCP import. Reseeding never deletes saved work.
Future<String> seedAddFriends(Env databaseEnv) =>
    _seed(databaseEnv, owner: addFriendsOwner, includeSavedContacts: false);

Future<String> _seed(
  Env databaseEnv, {
  required String owner,
  required bool includeSavedContacts,
}) async {
  if (!const {'127.0.0.1', 'localhost', '::1'}.contains(databaseEnv.pgHost)) {
    throw ArgumentError('The superconnector fixture requires local Postgres.');
  }
  final configuredKeys = databaseEnv.contactMatchKeyRing;
  final keys = configuredKeys.newestVersion == null
      ? ContactMatchKeyRing.parse('1:tentura-local-eval-fixture')
      : configuredKeys;
  final contactSql = includeSavedContacts
      ? await File(
          '../../scripts/seed_society/superconnector_contacts.sql',
        ).readAsString()
      : null;
  final connection = await Connection.open(
    databaseEnv.pgEndpoint,
    settings: databaseEnv.pgEndpointSettings,
  );
  try {
    await connection.runTx((tx) async {
      await tx.execute(
        Sql(lockAdvisoryScopeSql, types: [Type.text]),
        parameters: [ownerGraphScopeName(owner)],
      );
      await tx.execute(
        Sql.named("SELECT set_config('tentura.owner_scopes', @owners, true)"),
        parameters: {
          'owners': jsonEncode([owner]),
        },
      );
      await _seedUser(
        tx,
        keys,
        owner,
        includeSavedContacts ? 'Eval Superconnector' : 'Eval Friend Import',
        includeSavedContacts
            ? 'seed_eval_owner@example.test'
            : 'seed_eval_add_friends@example.test',
      );
      await _seedUser(
        tx,
        keys,
        _existing,
        'Eval Existing Contact',
        _existingEmail,
      );
      if (contactSql != null) {
        final contacts = [
          for (final (index, candidate) in addFriendsCandidates.indexed)
            _contact(keys, index + 1, candidate),
        ];
        await tx.execute(
          Sql.named(contactSql),
          parameters: {'contacts': jsonEncode(contacts), 'owner': owner},
        );
      }
    });
    return owner;
  } finally {
    await connection.close();
  }
}

Map<String, Object> _contact(
  ContactMatchKeyRing keys,
  int index,
  EvalFriend candidate,
) {
  final hash = keys.hashNormalizedEmailForWrite(candidate.email);
  return {
    'id': 'PHe7a1${index.toRadixString(16).padLeft(8, '0')}',
    'name': candidate.name,
    'email': candidate.email,
    'hash': hash.digest.toString(),
    'version': hash.version,
  };
}

Future<List<({String phantomId, String email})>> readAddFriendsPhantoms(
  Connection connection, {
  required String ownerId,
}) async => [
  for (final row in await connection.execute(
    Sql.named('''
SELECT p.id, c.value
FROM public.phantom AS p
JOIN public.phantom_contact_point AS c ON c.phantom_id = p.id
WHERE p.owner_id = @owner AND p.merged_user_id IS NULL
  AND c.kind = 'email' AND c.value IS NOT NULL
'''),
    parameters: {'owner': ownerId},
  ))
    if (row.toList() case [final String id, final String email])
      (phantomId: id, email: email),
];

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
