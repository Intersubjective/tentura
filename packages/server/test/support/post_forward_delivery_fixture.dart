import 'dart:async';

import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/invite_acceptance.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/phantom_merge_repository_port.dart';
import 'package:tentura_server/domain/port/phantom_pending_forward_repository_port.dart';
import 'package:tentura_server/domain/port/phantom_repository_port.dart';
import 'package:tentura_server/domain/port/post_lock_port.dart';
import 'package:tentura_server/domain/port/user_block_repository_port.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/phantom_forward_delivery_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';
import 'package:tentura_server/utils/id.dart';

import 'disposable_pg_target.dart';
import 'owner_graph_contention.dart';
import 'pg_test_public_keys.dart';
import 'pg_wait.dart';
import 'post_contact_publication.dart';

const author = 'Uf05700000001';
const joiner = 'Uf05700000002';
const peer = 'Uf05700000003';
const previous = 'Uf05700000004';
const postBody = 'The greenhouse is open on Sunday.';
const postNote = 'Come see the new greenhouse.';
const notAllowed = 'forward_no_longer_allowed';

typedef DeliveryRow = Map<String, Object?>;
typedef PendingPost = ({String post, String contact, String invite});

// Select just the deferred availability cases in files with older tests.
const deferredPostAvailability = 'Deferred Post availability';

enum PostUnavailable { expired, closed }

Matcher fields(DeliveryRow expected) => allOf([
  for (final entry in expected.entries) containsPair(entry.key, entry.value),
]);

Future<void> postDeliveryGroup(
  String name,
  String database,
  void Function(PostDeliveryFixture) tests,
) async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_${database.toUpperCase()}_TEST_DB',
    defaultNamePrefix: 'tentura_test_$database',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);
  group(name, () {
    final fixture = PostDeliveryFixture();
    setUpAll(() async {
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      await enforceOwnerScope(session);
      await configurePostContactGraph(
        target.databaseEnv,
        maxConnectionCount: 4,
      );
      fixture.writer = session.writer;
    });
    setUp(fixture.reset);
    tests(fixture);
  }, skip: skip);
}

final class PostDeliveryFixture {
  late final Connection writer;

  Future<Result> sql(String query, [DeliveryRow args = const {}]) =>
      writer.execute(Sql.named(query), parameters: args);

  Future<List<DeliveryRow>> rows(String query, DeliveryRow args) async => [
    for (final row in await sql(query, args)) row.toColumnMap(),
  ];

  Future<void> reset() async {
    await sql('TRUNCATE public."user", public.attention_occurrence CASCADE');
    for (final (index, id) in [author, joiner, peer, previous].indexed) {
      await sql(
        '''
INSERT INTO public."user" (id, display_name, public_key) VALUES (@id, @id, @key)
''',
        {'id': id, 'key': pgTestPublicKey('postDelivery', index + 1)},
      );
    }
  }

  Future<void> connect(String user) => sql(
    '''
INSERT INTO public.vote_user (subject, object, amount)
VALUES (@author, @user, 1), (@user, @author, 1)
''',
    {'author': author, 'user': user},
  );

  Future<String> createContact([String name = 'Avery']) =>
      getIt<PhantomCase>().create(ownerId: author, name: name);

  Future<PendingPost> publish({
    String? contact,
    int? lifetimeHours,
    bool photoOnly = false,
    BeaconForwardPolicyValue policy = BeaconForwardPolicyValue.open,
  }) async {
    final person = contact ?? await createContact();
    final post = await publishPost(
      author,
      contact: person,
      lifetimeHours: lifetimeHours,
      photoOnly: photoOnly,
      policy: policy,
    );
    expect(
      await pending(post.post),
      fields({
        'state': 'pending',
        'sender_id': author,
        'phantom_id': person,
        'note': postNote,
      }),
    );
    return (post: post.post, contact: person, invite: post.codes[person]!);
  }

  Future<({String post, Map<String, String> codes})> publishPost(
    String owner, {
    String? contact,
    int? lifetimeHours,
    bool photoOnly = false,
    BeaconForwardPolicyValue policy = BeaconForwardPolicyValue.open,
  }) async {
    final id =
        (await sql(
              '''
INSERT INTO public.beacon
  (user_id, title, description, status, kind, forward_policy, is_discoverable)
VALUES (@owner, '', '', 3, 1, 1, false) RETURNING id
''',
              {'owner': owner},
            )).single.single!
            as String;
    if (photoOnly) {
      final upload = await sql(
        'INSERT INTO public.image (author_id) VALUES (@owner) RETURNING id::text',
        {'owner': owner},
      );
      // A completed photo upload, before publication moves it to the root.
      await sql(
        '''
INSERT INTO public.post_draft_attachment (id, beacon_id, kind, image_id)
VALUES (@attachment, @post, 1, @image::uuid)
''',
        {
          'attachment': generateId('A'),
          'post': id,
          'image': upload.single.single,
        },
      );
    }
    final published = await getIt<PostCase>().publish(
      authorId: owner,
      beaconId: id,
      body: photoOnly ? '' : postBody,
      mentionUserIds: const [],
      mentionOffsets: const [],
      mentionLengths: const [],
      recipientIds: const [],
      phantomRecipientIds: [if (contact != null) contact],
      notes: {if (contact != null) contact: postNote},
      forwardPolicy: policy,
      lifetimeHours: lifetimeHours,
    );
    expect(
      (await sql(
        '''
SELECT status, forward_policy, post_root_message_id, expires_at > now()
FROM public.beacon WHERE id = @post
''',
        {'post': id},
      )).single.toList(),
      [0, policy.value, published.rootMessageId, true],
    );
    return (post: id, codes: published.phantomInviteCodes);
  }

  Future<DeliveryRow> lifecycle(String post) async => (await rows(
    '''
SELECT status, published_at, expires_at, post_root_message_id
FROM public.beacon WHERE id = @post
''',
    {'post': post},
  )).single;

  // Fast-forward by moving both endpoints equally, preserving the lifetime
  // stamped by publish (or shorten). The close worker does not run here.
  Future<DeliveryRow> moveDeadline(String post, {required int minutes}) async =>
      (await rows(
        '''
UPDATE public.beacon
SET published_at = now() + @minutes::int * interval '1 minute' - (expires_at - published_at),
    expires_at = now() + @minutes::int * interval '1 minute'
WHERE id = @post
RETURNING status, published_at, expires_at, now() AS check_instant
''',
        {'post': post, 'minutes': minutes},
      )).single;

  Future<void> makeUnavailable(String post, PostUnavailable cause) async {
    switch (cause) {
      case PostUnavailable.expired:
        await moveDeadline(post, minutes: -1);
        expect(await lifecycle(post), containsPair('status', 0));
      case PostUnavailable.closed:
        await getIt<PostCase>().close(userId: author, beaconId: post);
        expect(await lifecycle(post), containsPair('status', 6));
    }
  }

  Future<String> queueRequest(PendingPost share) async {
    final request =
        (await sql(
              '''
INSERT INTO public.beacon
  (user_id, title, description, status, kind, is_discoverable, published_at)
VALUES (@author, 'Help with the garden', 'Saturday morning', 0, 0, false, now())
RETURNING id
''',
              {'author': author},
            )).single.single!
            as String;
    final code = await getIt<PhantomCase>().forwardRequest(
      ownerId: author,
      phantomId: share.contact,
      beaconId: request,
      note: postNote,
    );
    expect(code, share.invite);
    expect(await pending(request), containsPair('state', 'pending'));
    return request;
  }

  Future<String> linkManually(PendingPost share) async {
    await connect(joiner);
    final merges = getIt<PhantomMergeCase>();
    expect(
      await merges.link(
        ownerId: author,
        phantomId: share.contact,
        userId: joiner,
      ),
      isTrue,
    );
    final proposal = (await merges.pendingLinkProposalIds(joiner)).single;
    expect(
      await merges.answerLinkProposal(
        id: proposal,
        userId: joiner,
        confirm: true,
      ),
      isTrue,
    );
    return (await sql(
          'SELECT current_merge_id FROM public.phantom WHERE id = @contact',
          {'contact': share.contact},
        )).single.single!
        as String;
  }

  Future<void> expectUnavailable(
    String post,
    String recipient, {
    String? mergeId,
  }) async {
    expect(
      await pending(post),
      fields({
        'state': 'lapsed',
        'lapse_reason': notAllowed,
        'forward_edge_id': null,
        'resolved_at': isA<DateTime>(),
        'merge_id': ?mergeId,
        if (mergeId != null) 'recipient_id': recipient,
      }),
    );
    await expectExcluded(post, recipient);
    expect(await lapseCards(author), isEmpty);
    await expectLater(
      readPostRoot(post, recipient),
      throwsA(isA<UnauthorizedException>()),
    );
  }

  Future<DeliveryRow?> readPostRoot(String post, String user) async =>
      getIt<BeaconRoomCase>().roomMessageTarget(
        beaconId: post,
        messageId: (await lifecycle(post))['post_root_message_id']! as String,
        userId: user,
      );

  Future<void> direct(
    String post,
    String recipient, {
    String sender = author,
    String note = postNote,
  }) async {
    final result = await getIt<ForwardCase>().forward(
      senderId: sender,
      beaconId: post,
      recipientIds: [recipient],
      sharedNote: note,
    );
    expect(result.deliveredRecipientIds, [recipient]);
  }

  Future<void> accept(PendingPost share, {String recipient = joiner}) async {
    expect(
      await getIt<InvitationCase>().acceptAsExisting(
        code: share.invite,
        userId: recipient,
      ),
      InviteAcceptance.accepted,
    );
  }

  Future<String> merge(
    PendingPost share, {
    String recipient = joiner,
    PhantomMergeCase? worker,
  }) async {
    await (worker ?? getIt<PhantomMergeCase>()).runDue(
      leaseOwner: 'post-delivery-worker',
      clock: DateTime.timestamp,
    );
    final job = (await rows(
      '''
SELECT j.state, j.last_error, p.merged_user_id, p.current_merge_id, m.undone_at
FROM public.phantom_merge_job j JOIN public.phantom p ON p.id = j.phantom_id
JOIN public.phantom_merge m ON m.id = p.current_merge_id
WHERE p.id = @contact AND j.invitation_id = @invite
''',
      {'contact': share.contact, 'invite': share.invite},
    )).single;
    expect(
      job,
      fields({
        'state': 'done',
        'last_error': null,
        'merged_user_id': recipient,
        'current_merge_id': isA<String>(),
        'undone_at': null,
      }),
    );
    return job['current_merge_id']! as String;
  }

  Future<String> redeem(PendingPost share) async {
    await accept(share);
    return merge(share);
  }

  Future<String> interrupt(
    PendingPost share, {
    String recipient = joiner,
  }) async {
    await accept(share, recipient: recipient);
    return interruptAfterAcceptance(share, recipient: recipient);
  }

  // Stop at the boundary between the committed merge and the first delivery
  // transaction. No claim, eligibility decision or outcome is synthesized.
  Future<String> interruptAfterAcceptance(
    PendingPost share, {
    required String recipient,
  }) async {
    final worker = PhantomMergeCase(
      getIt<OwnerGraphTransactionPort>(),
      getIt<PhantomRepositoryPort>(),
      getIt<PhantomMergeRepositoryPort>(),
      getIt<UserBlockRepositoryPort>(),
      getIt<PhantomPendingForwardRepositoryPort>(),
      _delivery(() async => throw StateError('Worker stopped after merge')),
      Logger('Post recovery'),
    );
    final id = await merge(share, recipient: recipient, worker: worker);
    expect(
      await pending(share.post),
      fields({
        'state': 'claimed',
        'merge_id': id,
        'recipient_id': recipient,
        'forward_edge_id': null,
        'resolved_at': null,
      }),
    );
    await expectExcluded(share.post, recipient);
    return id;
  }

  PhantomForwardDeliveryCase _delivery(Future<void> Function() before) =>
      PhantomForwardDeliveryCase(
        _DeliveryBoundary(before),
        getIt<PostLockPort>(),
        getIt<PhantomPendingForwardRepositoryPort>(),
        getIt<TransactionalAttentionCase>(),
        getIt<ForwardCase>(),
        Logger('Post delivery'),
      );

  Future<void> sweep() => getIt<PhantomForwardDeliveryCase>().sweep();

  Future<void> overlapSweeps() async {
    // Both workers have fetched the same claim before either can settle it.
    final ready = Completer<void>();
    var workers = 0;
    final delivery = _delivery(() async {
      if (++workers == 2) ready.complete();
      await ready.future.timeout(kStableStateWait);
    });
    await Future.wait([
      delivery.sweep(),
      delivery.sweep(),
    ]).timeout(kStableStateWait + kCompletionWait);
  }

  Future<DeliveryRow> pending(String beacon) async => (await rows(
    '''
SELECT * FROM public.phantom_pending_forward WHERE beacon_id = @id
''',
    {'id': beacon},
  )).single;

  Future<List<DeliveryRow>> edges(String beacon, String user) => rows(
    '''
SELECT * FROM public.beacon_forward_edge
WHERE beacon_id = @id AND recipient_id = @user ORDER BY id
''',
    {'id': beacon, 'user': user},
  );

  Future<List<DeliveryRow>> participants(String beacon, String user) => rows(
    '''
SELECT * FROM public.beacon_participant
WHERE beacon_id = @id AND user_id = @user ORDER BY id
''',
    {'id': beacon, 'user': user},
  );

  Future<bool> canRead(String post, String user) async =>
      (await sql(
            'SELECT public.beacon_can_read_content(@id, @user)',
            {'id': post, 'user': user},
          )).single.single!
          as bool;

  // Keep occurrences even if the outbox receipt is missing: a silent lapse
  // must not emit an event, and a delivery needs the actual presentation.
  Future<List<DeliveryRow>> receipts(String beacon, String user) => rows(
    '''
SELECT o.event_type, o.actor_user_id, r.account_id,
       o.immutable_payload ->> 'beaconId' AS beacon_id,
       r.role_facts ->> 'excerpt' AS excerpt,
       n.id, n.presentation_key, n.kind,
       n.actor_user_id AS outbox_actor, n.beacon_id AS outbox_beacon,
       to_jsonb(o) AS occurrence, to_jsonb(r) AS recipient, to_jsonb(n) AS outbox
FROM public.attention_occurrence o
JOIN public.attention_occurrence_recipient r ON r.occurrence_id = o.id
LEFT JOIN public.notification_outbox n ON n.occurrence_id = o.id AND n.account_id = r.account_id
WHERE o.event_type = 'relayReceived' AND r.account_id = @user
  AND (o.immutable_payload ->> 'beaconId' = @id OR n.beacon_id = @id)
ORDER BY o.id, n.id
''',
    {'id': beacon, 'user': user},
  );

  // The safe-terminal lapse card intentionally has no beacon_id.
  Future<List<DeliveryRow>> lapseCards(String user) => rows(
    '''
SELECT o.source_event_key, n.id, n.account_id, o.actor_user_id
FROM public.attention_occurrence o
JOIN public.attention_occurrence_recipient r ON r.occurrence_id = o.id
LEFT JOIN public.notification_outbox n ON n.occurrence_id = o.id AND n.account_id = r.account_id
WHERE o.event_type = 'requestForwardLapsed' AND r.account_id = @user
ORDER BY o.id, n.id
''',
    {'user': user},
  );

  Future<Map<String, Object>> snapshot(String post, String user) async => {
    'pending': await pending(post),
    'edges': await edges(post, user),
    'participants': await participants(post, user),
    'receipts': await receipts(post, user),
    'cards': await lapseCards(user),
  };

  Future<void> expectExcluded(String post, String user) async {
    expect(await edges(post, user), isEmpty);
    expect(await participants(post, user), isEmpty);
    expect(await canRead(post, user), isFalse);
    expect(await receipts(post, user), isEmpty);
    expect(await lapseCards(user), isEmpty);
  }

  Future<void> expectLapsed(
    String beacon,
    String mergeId, {
    String reason = notAllowed,
  }) async {
    expect(
      await pending(beacon),
      fields({
        'state': 'lapsed',
        'merge_id': mergeId,
        'recipient_id': joiner,
        'lapse_reason': reason,
        'forward_edge_id': null,
      }),
    );
  }

  Future<void> expectRelay(String beacon, String user, String note) async {
    expect(await receipts(beacon, user), [
      fields({
        'event_type': 'relayReceived',
        'actor_user_id': author,
        'account_id': user,
        'beacon_id': beacon,
        'excerpt': note,
        'id': isNotNull,
        'outbox_actor': author,
        'outbox_beacon': beacon,
        'presentation_key': isNotEmpty,
        'kind': isNotEmpty,
      }),
    ]);
  }

  Future<void> expectDelivered(
    String post,
    String mergeId, {
    String recipient = joiner,
    String note = postNote,
    bool closedRequest = false,
  }) async {
    final row = await pending(post);
    expect(
      row,
      fields({
        'state': 'delivered',
        'recipient_id': recipient,
        'merge_id': mergeId,
        'forward_edge_id': isA<String>(),
        'lapse_reason': null,
      }),
    );
    expect(await edges(post, recipient), [
      fields({
        'id': row['forward_edge_id'],
        'beacon_id': post,
        'sender_id': author,
        'recipient_id': recipient,
        'parent_edge_id': null,
        'cancelled_at': null,
        'note': note,
        'preapproved_at': null,
        'preapproval_consumed_at': null,
        'preapproval_revoked_at': null,
      }),
    ]);
    expect(await participants(post, recipient), [
      fields({'role': 6, 'room_access': 3}),
    ]);
    expect(await canRead(post, recipient), isTrue);
    await expectRelay(post, recipient, note);
    if (!closedRequest) expect(await lapseCards(recipient), isEmpty);
  }
}

/// As in Request recovery, only the start of post-commit work is controlled.
/// Once released, the real owner transaction and all repositories run.
final class _DeliveryBoundary implements OwnerGraphTransactionPort {
  const _DeliveryBoundary(this.before);
  final Future<void> Function() before;

  @override
  Future<T> run<T>(
    Set<String> ownerIds,
    String actorUserId,
    Future<T> Function(OwnerGraphScope scope) body,
  ) async {
    await before();
    return getIt<OwnerGraphTransactionPort>().run(ownerIds, actorUserId, body);
  }

  @override
  Future<T> runRepeatableRead<T>(
    String ownerId,
    String actorUserId,
    Future<T> Function(OwnerGraphScope scope) body, {
    int maxAttempts = 3,
    Future<void> Function()? beforeScopeAttempt,
    Future<void> Function()? afterScopeWait,
  }) => getIt<OwnerGraphTransactionPort>().runRepeatableRead(
    ownerId,
    actorUserId,
    body,
    maxAttempts: maxAttempts,
    beforeScopeAttempt: beforeScopeAttempt,
    afterScopeWait: afterScopeWait,
  );
}
