import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/port/phantom_merge_repository_port.dart';
import 'package:tentura_server/utils/id.dart';

/// Serves a fresh migrated fixture until stdin closes.
Future<void> runCollisionFixture({required bool pauseBeforeSeed}) async {
  final database = generateId('tentura_test_lock_gate_');
  final environment = Platform.environment;
  final port = int.parse(environment['POSTGRES_PORT'] ?? '5432');
  Future<Connection> connect(String name) => Connection.open(
    Endpoint(
      host: environment['POSTGRES_HOST'] ?? '127.0.0.1',
      port: port,
      database: name,
      username: environment['POSTGRES_USERNAME'] ?? 'postgres',
      password: environment['POSTGRES_PASSWORD'] ?? 'password',
    ),
    settings: const ConnectionSettings(sslMode: SslMode.disable),
  );
  final admin = await connect(
    environment['POSTGRES_ADMIN_DBNAME'] ?? 'postgres',
  );
  final lines = StreamIterator(
    stdin.transform(utf8.decoder).transform(const LineSplitter()),
  );
  Future<void> reportDatabase() async {
    stdout.writeln(jsonEncode({'database': database}));
    await stdout.flush();
  }

  try {
    // Never replace an existing database, even if a generated name collides.
    await admin.execute('CREATE DATABASE "$database" TEMPLATE template0');
    try {
      final writer = await connect(database);
      try {
        await writer.execute('CREATE EXTENSION pgmer2');
        await migrateDbSchema(writer);
        await admin.execute(
          'ALTER DATABASE "$database" SET tentura.owner_scope_enforce = on',
        );
        await writer.execute('SET tentura.owner_scope_enforce = on');
        if (pauseBeforeSeed) {
          await reportDatabase();
          if (!await lines.moveNext() || lines.current != 'seed') {
            throw const FormatException(
              'Expected seed to resume fixture setup',
            );
          }
        }
        await _seed(writer);
      } finally {
        await writer.close();
      }
      await reportDatabase();
      while (await lines.moveNext()) {
        // Keep the database available until the caller closes stdin.
      }
    } finally {
      await admin.execute('DROP DATABASE "$database" WITH (FORCE)');
    }
  } finally {
    await admin.close();
    await lines.cancel();
  }
}

Future<void> _seed(Connection writer) => writer.runTx((tx) async {
  Future<Result> sql(String statement, Map<String, Object> values) =>
      tx.execute(Sql.named(statement), parameters: values);

  final owners = [
    for (final name in ['Avery', 'Blair', 'Casey'])
      (
        id: generateId('U'),
        name: name,
        phantoms: List.generate(10, (_) => generateId('PH')),
      ),
  ];
  await sql(
    "SELECT set_config('tentura.owner_scopes', @owners, true)",
    {
      'owners': jsonEncode([for (final owner in owners) owner.id]),
    },
  );
  for (final owner in owners) {
    await sql(
      '''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @name, @key)
''',
      {'id': owner.id, 'name': owner.name, 'key': owner.id.padRight(44, 'a')},
    );
    for (final (index, phantom) in owner.phantoms.indexed) {
      await sql(
        '''
INSERT INTO public.phantom (id, owner_id, display_name)
VALUES (@id, @owner, @name)
''',
        {
          'id': phantom,
          'owner': owner.id,
          'name': '${owner.name} contact ${index + 1}',
        },
      );
    }
  }

  final author = owners.first;
  final request = generateId('B');
  final post = generateId('B');
  for (final (id, kind, title) in [
    (request, BeaconKind.request, 'Shared Request'),
    (post, BeaconKind.post, ''),
  ]) {
    await sql(
      '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, forward_policy, is_discoverable, published_at)
VALUES (@id, @author, @title, '', @kind, @forward_policy, false, now())
''',
      {
        'id': id,
        'author': author.id,
        'title': title,
        'kind': kind.value,
        'forward_policy': BeaconForwardPolicyValue.open.value,
      },
    );
  }
  final root = generateId('M');
  await sql(
    '''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES (@root, @post, @author, 'A shared Post for the lock gate')
''',
    {'root': root, 'post': post, 'author': author.id},
  );
  await sql(
    'UPDATE public.beacon SET post_root_message_id = @root WHERE id = @post',
    {
      'root': root,
      'post': post,
    },
  );

  // Author-to-peer edges grant access and set the inbound contact deadlines.
  // Do not seed an outgoing Request edge from either peer before delivery.
  for (final recipient in owners.skip(1)) {
    final requestEdge = generateId('F');
    await sql(
      '''
INSERT INTO public.beacon_forward_edge (id, beacon_id, sender_id, recipient_id)
VALUES (@edge, @request, @author, @recipient), (@post_edge, @post, @author, @recipient)
''',
      {
        'edge': requestEdge,
        'post_edge': generateId('F'),
        'request': request,
        'post': post,
        'author': author.id,
        'recipient': recipient.id,
      },
    );
    final phantom = recipient.phantoms.first;
    await sql(
      '''
INSERT INTO public.phantom_pending_forward
  (id, phantom_id, sender_id, beacon_id, parent_forward_edge_id, note)
VALUES (@id, @phantom, @sender, @request, @parent, 'Pending Request forward')
''',
      {
        'id': generateId('PF'),
        'phantom': phantom,
        'sender': recipient.id,
        'request': request,
        'parent': requestEdge,
      },
    );
    await sql(
      '''
INSERT INTO public.invitation (id, user_id, phantom_id, addressee_name)
SELECT @invite, owner_id, id, display_name FROM public.phantom WHERE id = @phantom
''',
      {'invite': generateId('I'), 'phantom': phantom},
    );
  }

  final peer = owners[1];
  await sql(
    '''
INSERT INTO public.invitation (id, user_id, addressee_name)
VALUES (@outbound, @author, @peer_name), (@inbound, @peer, @author_name)
''',
    {
      'outbound': generateId('I'),
      'inbound': generateId('I'),
      'author': author.id,
      'peer': peer.id,
      'author_name': author.name,
      'peer_name': peer.name,
    },
  );
  final accepted = generateId('I');
  final joiner = owners.last;
  final mergeTarget = author.phantoms.first;
  await sql(
    '''
INSERT INTO public.invitation
  (id, user_id, invited_id, phantom_id, addressee_name, invite_origin, accepted_at)
VALUES (@id, @owner, @joiner, @phantom, @name, 'existing_account', now())
''',
    {
      'id': accepted,
      'owner': author.id,
      'joiner': joiner.id,
      'phantom': mergeTarget,
      'name': '${author.name} contact 1',
    },
  );
  await sql(
    '''
INSERT INTO public.phantom_merge_job (id, phantom_id, owner_id, user_id, origin, invitation_id)
VALUES (@id, @phantom, @owner, @joiner, @origin, @invite)
''',
    {
      'id': generateId('PM'),
      'phantom': mergeTarget,
      'owner': author.id,
      'joiner': joiner.id,
      'origin': PhantomMergeOrigin.inviteExisting.code,
      'invite': accepted,
    },
  );
});
