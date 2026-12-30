import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    show driftRuntimeOptions;
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/invite_acceptance.dart';
import 'package:tentura_server/domain/entity/post_publish_result.dart';
import 'package:tentura_server/domain/port/phantom_merge_wake_port.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';
import 'package:tentura_server/env.dart';

import 'pg_wait.dart';
import 'room_message_storage_fixture.dart';
import 'session_database_di_harness.dart';

/// Use the same application graph for publication and the personal-link lifecycle.
/// Leave accepted contacts queued so that joining is a stable observable state.
Future<void> configurePostContactGraph(
  Env base, {
  int maxConnectionCount = 1,
}) async {
  final warn = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  addTearDown(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = warn;
    getIt.skipDoubleRegistration = false;
    await getIt.reset();
  });
  getIt
    ..registerSingleton<RemoteStoragePort>(RoomMediaMemoryStorage())
    ..registerSingleton<PhantomMergeWakePort>(
      const PhantomMergeWakePort.disabled(),
    );
  await configureSessionDatabaseTestGraph(
    Env(
      environment: Environment.dev,
      serverUri: Uri.parse('http://127.0.0.1:2080'),
      publicOrigin: 'http://127.0.0.1:2080',
      publicKey: Env.kJwtPublicKey,
      privateKey: Env.kJwtPrivateKey,
      workersCount: 1,
      pgHost: base.pgHost,
      pgPort: base.pgPort,
      pgDatabase: base.pgDatabase,
      pgUsername: base.pgUsername,
      pgPassword: base.pgPassword,
      maxConnectionCount: maxConnectionCount,
      pgStatementTimeoutMs: 30000,
      printEnv: false,
      isDebugModeOn: false,
    ),
  );
}

/// Isolate the new domain contract here so the account-only API can still
/// compile and report a missing handover instead of failing to load the suite.
Map<String, String> handover(PostPublishResult result) {
  try {
    // ignore: avoid_dynamic_calls
    return (result as dynamic).phantomInviteCodes as Map<String, String>;
    // ignore: avoid_catching_errors
  } on NoSuchMethodError {
    fail(
      'PostPublishResult must return personal invitation codes by contact id',
    );
  }
}

final class PostContactPublication {
  const PostContactPublication(this.writer, this.author, this.post, this.body);

  final Connection writer;
  final String author;
  final String post;
  final String body;

  PostCase get posts => getIt<PostCase>();
  PhantomCase get people => getIt<PhantomCase>();
  InvitationCase get invitations => getIt<InvitationCase>();

  Future<String> contact(String name, {String? owner}) =>
      people.create(ownerId: owner ?? author, name: name);

  Future<String> invite(String id, {bool rotate = false}) =>
      people.saveInvite(ownerId: author, id: id, rotate: rotate);

  Future<void> accept(String code, String joiner) async {
    expect(
      await invitations.acceptAsExisting(code: code, userId: joiner),
      InviteAcceptance.accepted,
    );
    final job = await writer.execute(
      Sql.named('''
SELECT i.invited_id, j.state FROM public.invitation i
JOIN public.phantom_merge_job j ON j.invitation_id = i.id WHERE i.id = @code
'''),
      parameters: {'code': code},
    );
    expect(job.single.toList(), [joiner, 'queued']);
  }

  Future<PostPublishResult> publish({
    List<String> accounts = const [],
    List<String>? contacts,
    Map<String, String> notes = const {},
    BeaconForwardPolicyValue? policy,
    int? lifetimeHours,
  }) async {
    final Future<PostPublishResult> operation;
    try {
      operation =
          Function.apply(posts.publish, const [], {
                #authorId: author,
                #beaconId: post,
                #body: body,
                #mentionUserIds: const <String>[],
                #mentionOffsets: const <int>[],
                #mentionLengths: const <int>[],
                #recipientIds: accounts,
                if (contacts != null) #phantomRecipientIds: contacts,
                #notes: notes,
                #forwardPolicy: policy,
                #lifetimeHours: lifetimeHours,
              })
              as Future<PostPublishResult>;
      // ignore: avoid_catching_errors
    } on NoSuchMethodError {
      fail('PostCase.publish must accept contacts separately from account ids');
    }
    return operation.timeout(kCompletionWait);
  }

  Future<List<List<Object?>>> rows(String sql) async => [
    for (final row in await writer.execute(
      Sql.named(sql),
      parameters: {'post': post},
    ))
      row.toList(),
  ];

  Future<List<Object?>> savedAttachment() async => (await rows('''
SELECT file_url, file_name, mime, size_bytes FROM public.post_draft_attachment WHERE beacon_id = @post
''')).single;

  Future<void> expectRootAttachment(List<Object?> original) async {
    expect(
      await rows('''
SELECT a.file_url, a.file_name, a.mime, a.size_bytes
FROM public.beacon_room_message_attachment a JOIN public.beacon b ON b.post_root_message_id = a.message_id
WHERE b.id = @post
'''),
      [original],
    );
    expect(
      await rows(
        'SELECT id FROM public.post_draft_attachment WHERE beacon_id = @post',
      ),
      isEmpty,
    );
  }

  /// Full rows, including identities and timestamps. Include unrelated Request
  /// deliveries and all invitations: neither is scoped to the published Post.
  Future<Map<String, List<Map<String, Object?>>>> snapshot() async => {
    for (final table in const [
      'invitation',
      'phantom_pending_forward',
      'beacon_forward_edge',
      'beacon_participant',
      'beacon_room_message',
      'notification_outbox',
      'beacon_room_message_attachment',
      'post_draft_attachment',
    ])
      table: [
        for (final row in await writer.execute(
          'SELECT * FROM public.$table ORDER BY id',
        ))
          row.toColumnMap(),
      ],
    'publication': [
      for (final row in await writer.execute(
        Sql.named('''
SELECT status, post_root_message_id, published_at, expires_at FROM public.beacon WHERE id = @post
'''),
        parameters: {'post': post},
      ))
        row.toColumnMap(),
    ],
  };

  Future<void> expectDelivery({String? root, String? account}) async {
    expect(
      await rows('''
SELECT status, post_root_message_id FROM public.beacon WHERE id = @post
'''),
      [
        [0, root],
      ],
    );
    expect(
      await rows('''
SELECT id, author_id, body FROM public.beacon_room_message WHERE beacon_id = @post
'''),
      [
        if (root != null) [root, author, body],
      ],
    );
    expect(
      await rows('''
SELECT sender_id, recipient_id FROM public.beacon_forward_edge WHERE beacon_id = @post
'''),
      [
        if (account != null) [author, account],
      ],
    );
    expect(
      await rows('''
SELECT user_id, role, room_access FROM public.beacon_participant WHERE beacon_id = @post
'''),
      [
        if (account != null) [account, 6, 3],
      ],
    );
    expect(
      await rows('''
SELECT n.account_id, o.event_type FROM public.notification_outbox n
LEFT JOIN public.attention_occurrence o ON o.id = n.occurrence_id WHERE n.beacon_id = @post
'''),
      [
        if (account != null) [account, 'relayReceived'],
      ],
    );
  }

  Future<void> expectPublished(
    PostPublishResult result, {
    String? account,
    Map<String, String> pending = const {},
  }) async {
    expect(result.beaconId, post);
    expect(result.rootMessageId, isNotEmpty);
    await expectDelivery(root: result.rootMessageId, account: account);
    expect(
      await rows('''
SELECT phantom_id, sender_id, state, parent_forward_edge_id, note
FROM public.phantom_pending_forward WHERE beacon_id = @post
'''),
      unorderedEquals([
        for (final entry in pending.entries)
          [entry.key, author, 'pending', null, entry.value],
      ]),
    );
    final invites = await writer.execute('SELECT * FROM public.invitation');
    expect(
      invites.map((r) => r.toColumnMap()['phantom_id']),
      unorderedEquals(pending.keys),
    );
    final codes = <String, String>{};
    for (final row in invites) {
      final invite = row.toColumnMap();
      expect(invite['user_id'], author);
      expect(invite['invited_id'], isNull);
      expect(invite['id'], isNotEmpty);
      codes[invite['phantom_id']! as String] = invite['id']! as String;
    }
    expect(handover(result), codes);
  }
}
