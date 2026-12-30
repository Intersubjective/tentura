@Tags(['pg', 'multi-connection'])
library;

import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_post_lifetime.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/attention_dispatch_repository.dart';
import 'package:tentura_server/data/repository/beacon_access_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_outbox_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_repository.dart';
import 'package:tentura_server/data/repository/beacon_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_notification_context_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_repository.dart';
import 'package:tentura_server/data/repository/capability_evidence_repository.dart';
import 'package:tentura_server/data/repository/closure_repository.dart';
import 'package:tentura_server/data/repository/commitment_repository.dart';
import 'package:tentura_server/data/repository/coordination_item_repository.dart';
import 'package:tentura_server/data/repository/forward_attribution_repository.dart';
import 'package:tentura_server/data/repository/forward_edge_repository.dart';
import 'package:tentura_server/data/repository/help_offer_repository.dart';
import 'package:tentura_server/data/repository/inbox_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/person_visibility_repository.dart';
import 'package:tentura_server/data/repository/post_lock_repository.dart';
import 'package:tentura_server/data/repository/user_block_repository.dart';
import 'package:tentura_server/data/repository/user_repository.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/post_publish_result.dart';
import 'package:tentura_server/domain/entity/task_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/policy/discussion_product_policy.dart';
import 'package:tentura_server/domain/port/beacon_fact_card_repository_port.dart';
import 'package:tentura_server/domain/port/image_object_gc_port.dart';
import 'package:tentura_server/domain/port/image_repository_port.dart';
import 'package:tentura_server/domain/port/invite_genealogy_repository_port.dart';
import 'package:tentura_server/domain/port/polling_repository_port.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/port/task_repository_port.dart';
import 'package:tentura_server/domain/port/upload_quota_repository_port.dart';
import 'package:tentura_server/domain/use_case/attention_intent_case.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/beacon_lifecycle_effects_case.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/commitment_query_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/fake_beacon_child_create_port.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/post_forward_delivery_fixture.dart';
import '../../support/mocks/invite_seed_prompt_repository_mock.dart';

const _author = 'Ulifeauthor01';
const _bob = 'Ulifebob00001';
const _carol = 'Ulifecarol001';
const _stranger = 'Ulifestrang01';
const _beacon = 'Blifedraft001';
const _body = 'Hello @Bob, welcome to the thread';
const _users = [_author, _bob, _carol, _stranger];
const _kindPost = 1;
const _statusOpen = 0;
const _statusDraft = 3;

Future<void> main() async {
  await postDeliveryGroup(
    '$deferredPostAvailability at publication deadlines',
    'post_deferred_lifetime',
    _deferredLifetimeTests,
  );
  await _publicationTests();
}

Future<void> _publicationTests() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_POST_PUBLISH_LIFETIME_TEST_DB',
    defaultNamePrefix: 'tentura_test_post_publish_lifetime',
  );

  final pgSkip = await pgSkipReason(target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }

  group('PostCase.publish with a chosen lifetime', () {
    late DisposablePgWriterSession session;
    late TenturaDb database;
    late _Harness harness;
    late Connection writer;

    setUpAll(() async {
      session = await setUpDisposablePgWriter(
        target: target,
        createPgmer2Extension: true,
      );
      writer = session.writer;
      database = openDisposablePgDatabase(target);
      harness = _Harness.build(database, target.databaseEnv);
    });
    setUp(() async => _seed(writer));
    tearDownAll(() async {
      await tearDownDisposablePgWriter(session: session, drift: database);
    });

    Future<PostPublishResult> publishWithoutLifetime() => harness.posts.publish(
      authorId: _author,
      beaconId: _beacon,
      body: _body,
      mentionUserIds: const [],
      mentionOffsets: const [],
      mentionLengths: const [],
      recipientIds: const [_bob],
      notes: const {},
      forwardPolicy: BeaconForwardPolicyValue.closed,
    );

    Future<PostPublishResult> publish({required int lifetimeHours}) =>
        harness.posts.publish(
          authorId: _author,
          beaconId: _beacon,
          body: _body,
          mentionUserIds: const [],
          mentionOffsets: const [],
          mentionLengths: const [],
          recipientIds: const [_bob],
          notes: const {},
          forwardPolicy: BeaconForwardPolicyValue.closed,
          lifetimeHours: lifetimeHours,
        );

    /// status, published_at set, expires_at, expiry_warning_eligible.
    Future<List<Object?>> lifetimeRow() async => (await writer.execute(
      Sql.named('''
        SELECT status, published_at IS NOT NULL, expires_at,
               expiry_warning_eligible
        FROM public.beacon WHERE id = @id
      '''),
      parameters: {'id': _beacon},
    )).single.toList();

    /// Whether `expires_at - published_at` is exactly [hours] hours, plus
    /// the warning flag.
    Future<(bool, bool)> expiryAfter(int hours) async {
      final row = (await writer.execute(
        Sql.named('''
          SELECT expires_at = published_at + make_interval(hours => @hours),
                 expiry_warning_eligible
          FROM public.beacon WHERE id = @id
        '''),
        parameters: {'id': _beacon, 'hours': hours},
      )).single;
      return (row[0]! as bool, row[1]! as bool);
    }

    test('without a lifetime the Post expires 72 hours after publication '
        'and is eligible for the expiry warning', () async {
      await publishWithoutLifetime();

      expect(await expiryAfter(72), (true, true));
    });

    test('a six hour lifetime expires six hours after publication and is '
        'eligible for the expiry warning', () async {
      await publish(lifetimeHours: 6);

      expect((await lifetimeRow())[0], _statusOpen);
      expect(await expiryAfter(6), (true, true));
    });

    test('a three hour lifetime is published but not eligible for the '
        'expiry warning', () async {
      await publish(lifetimeHours: 3);

      expect((await lifetimeRow())[0], _statusOpen);
      expect(await expiryAfter(3), (true, false));
    });

    test('a four hour lifetime, just over the warning lead time, is '
        'eligible for the expiry warning', () async {
      await publish(lifetimeHours: 4);

      expect(await expiryAfter(4), (true, true));
    });

    test('the shortest lifetime, one hour, is accepted and not eligible '
        'for the expiry warning', () async {
      await publish(lifetimeHours: 1);

      expect(await expiryAfter(1), (true, false));
    });

    test('the longest lifetime, 72 hours, is accepted', () async {
      await publish(lifetimeHours: 72);

      expect(await expiryAfter(72), (true, true));
    });

    test(
      'an explicit lifetime on publish wins over the saved draft value',
      () async {
        await harness.posts.updatePostDraft(
          authorId: _author,
          beaconId: _beacon,
          body: _body,
          forwardPolicy: BeaconForwardPolicyValue.closed,
          lifetimeHours: 6,
        );

        await publish(lifetimeHours: 24);

        expect(await expiryAfter(24), (true, true));
      },
    );

    for (final invalid in [0, 73, -1]) {
      test('a lifetime of $invalid hours is rejected and the draft stays a '
          'draft', () async {
        await expectLater(
          publish(lifetimeHours: invalid),
          throwsA(isA<PostLifetimeInvalidException>()),
        );

        expect(await _state(writer), _untouchedDraftState);
        final row = await lifetimeRow();
        expect(row[0], _statusDraft);
        expect(row[1], isFalse, reason: 'published_at stays unset');
        expect(row[2], isNull, reason: 'no lifetime is stamped');
        expect(row[3], isFalse);
      });
    }

    test('republishing an already published Post keeps its expiry and '
        'warning eligibility', () async {
      final first = await publish(lifetimeHours: 6);
      final before = await lifetimeRow();

      final second = await publish(lifetimeHours: 48);

      expect(second.rootMessageId, first.rootMessageId);
      expect(await lifetimeRow(), before);
    });
  });
}

void _deferredLifetimeTests(PostDeliveryFixture db) {
  Future<DeliveryRow> expectLifetime(String post, int hours) async {
    final lifecycle = await db.lifecycle(post);
    expect(lifecycle['status'], 0);
    expect(
      (lifecycle['expires_at']! as DateTime).difference(
        lifecycle['published_at']! as DateTime,
      ),
      Duration(hours: hours),
    );
    return lifecycle;
  }

  for (final (lifetime, label) in [
    (1, 'one hour'),
    (72, '72 hours'),
    (null, 'the default'),
  ]) {
    for (final before in [true, false]) {
      test(
        'with $label, a personal invite ${before ? 'delivers just before' : 'lapses just after'} its deadline',
        () async {
          final share = await db.publish(lifetimeHours: lifetime);
          await expectLifetime(share.post, lifetime ?? 72);
          final moved = await db.moveDeadline(
            share.post,
            minutes: before ? 1 : -1,
          );
          await expectLifetime(share.post, lifetime ?? 72);
          final merge = await db.redeem(share);
          expect(
            await db.lifecycle(share.post),
            fields({
              'status': 0,
              'expires_at': moved['expires_at'],
            }),
          );
          if (before) {
            await db.expectDelivered(share.post, merge);
          } else {
            await db.expectUnavailable(share.post, joiner, mergeId: merge);
          }
        },
      );
    }
  }

  test(
    'the Post stops being deliverable at the deadline, not a minute later',
    () async {
      final share = await db.publish();
      final deadline = await db.moveDeadline(share.post, minutes: 0);
      expect(deadline['expires_at'], deadline['check_instant']);
      // The policy has an injectable instant; the delivery use case reads the
      // real clock and evaluates the deadline in its own transaction.
      expect(
        BeaconPostLifetime.isExpired(
          kind: BeaconKind.post.value,
          status: BeaconStatus.open,
          expiresAt: deadline['expires_at']! as DateTime,
          now: deadline['check_instant']! as DateTime,
        ),
        isTrue,
      );
      final merge = await db.redeem(share);
      expect(await db.lifecycle(share.post), containsPair('status', 0));
      await db.expectUnavailable(share.post, joiner, mergeId: merge);
    },
  );

  test(
    'a personal invite lapses at the shortened deadline, not the original deadline',
    () async {
      final share = await db.publish();
      final original = await expectLifetime(share.post, 72);
      final shortened = (original['published_at']! as DateTime).add(
        const Duration(hours: 2),
      );
      await getIt<PostCase>().shorten(
        userId: author,
        beaconId: share.post,
        expiresAt: shortened,
      );
      expect((await expectLifetime(share.post, 2))['expires_at'], shortened);
      final moved = await db.moveDeadline(share.post, minutes: -1);
      final earlierPublish = moved['published_at']! as DateTime;
      final check = moved['check_instant']! as DateTime;
      expect(
        earlierPublish.add(const Duration(hours: 72)).isAfter(check),
        isTrue,
      );
      expect((moved['expires_at']! as DateTime).isBefore(check), isTrue);
      final merge = await db.redeem(share);
      expect(await db.lifecycle(share.post), containsPair('status', 0));
      await db.expectUnavailable(share.post, joiner, mergeId: merge);
    },
  );

  test(
    'repeating publication returns pending invite codes only until the deadline',
    () async {
      final share = await db.publish();
      Future<PostPublishResult> republish() => getIt<PostCase>().publish(
        authorId: author,
        beaconId: share.post,
        body: 'The greenhouse is open on Sunday.',
        mentionUserIds: const [],
        mentionOffsets: const [],
        mentionLengths: const [],
        recipientIds: const [],
        notes: const {},
        phantomRecipientIds: [share.contact],
      );
      final whileOpen = await republish();
      expect(whileOpen.alreadyPublished, isTrue);
      expect(whileOpen.phantomInviteCodes, {share.contact: share.invite});

      final deadline = await db.moveDeadline(share.post, minutes: -1);
      final afterDeadline = await republish();
      expect(afterDeadline.alreadyPublished, isTrue);
      expect(afterDeadline.rootMessageId, whileOpen.rootMessageId);
      expect(afterDeadline.expiresAt, deadline['expires_at']);
      expect(
        await db.lifecycle(share.post),
        fields({
          'expires_at': deadline['expires_at'],
          'status': 0,
        }),
      );
      expect(afterDeadline.phantomInviteCodes, isEmpty);
    },
  );
}

/// status, policy, edges, addressees, messages, receipts, root message id.
const _untouchedDraftState = <Object?>[_statusDraft, 1, 0, 0, 0, 0, null];

Future<void> _seed(Connection writer) async {
  await writer.execute('''
    TRUNCATE TABLE public.notification_outbox,
      public.attention_occurrence_recipient, public.attention_occurrence,
      public.beacon, public."user" CASCADE
  ''');
  for (final id in _users) {
    await writer.execute(
      Sql.named('''
        INSERT INTO public."user" (id, display_name, public_key)
        VALUES (@id, @name, @key)
      '''),
      parameters: {
        'id': id,
        'name': switch (id) {
          _bob => 'Bob',
          _carol => 'Carol',
          _ => id,
        },
        'key': pgTestPublicKey('life', _users.indexOf(id) + 1),
      },
    );
  }
  for (final peer in [_bob, _carol]) {
    await writer.execute(
      Sql.named('''
        INSERT INTO public.vote_user (subject, object, amount)
        VALUES (@author, @peer, 1), (@peer, @author, 1)
      '''),
      parameters: {'author': _author, 'peer': peer},
    );
  }
  await writer.execute(
    Sql.named('''
      INSERT INTO public.beacon
        (id, user_id, title, description, status, kind, forward_policy,
         is_discoverable)
      VALUES (@beacon, @author, '', '', @draft, @kind, 1, false)
    '''),
    parameters: {
      'beacon': _beacon,
      'author': _author,
      'draft': _statusDraft,
      'kind': _kindPost,
    },
  );
}

Future<List<Object?>> _state(Connection writer) async {
  final rows = await writer.execute(
    Sql.named('''
      SELECT status, forward_policy,
        (SELECT count(*) FROM public.beacon_forward_edge WHERE beacon_id = @id),
        (SELECT count(*) FROM public.beacon_participant
         WHERE beacon_id = @id AND role = 6),
        (SELECT count(*) FROM public.beacon_room_message WHERE beacon_id = @id),
        (SELECT count(*) FROM public.notification_outbox WHERE beacon_id = @id),
        post_root_message_id
      FROM public.beacon WHERE id = @id
    '''),
    parameters: {'id': _beacon},
  );
  return rows.single.toList();
}

final class _Harness {
  const _Harness(this.posts, this.room);

  final PostCase posts;
  final BeaconRoomCase room;

  factory _Harness.build(TenturaDb db, Env env) {
    final logger = Logger('PostCasePublishPgTest');
    final uow = MutatingUnitOfWork(db);
    final attention = TransactionalAttentionCase(
      uow,
      AttentionDispatchRepository(db, logger),
    );
    final beaconRepository = BeaconRepository(db);
    final roomRepository = BeaconRoomRepository(db);
    final help = HelpOfferRepository(db);
    final commitments = CommitmentRepository(db);
    final access = BeaconAccessRepository(db);
    final blocks = UserBlockRepository(env, db);
    final hierarchy = BeaconHierarchyRepository(db);
    final intents = AttentionIntentCase(
      BeaconRoomNotificationContextRepository(
        roomRepository,
        db,
        help,
        commitments,
      ),
      UserRepository(
        env,
        db,
        _UnusedGenealogy(),
        InviteSeedPromptRepositoryMock(),
      ),
      access,
      blocks,
    );
    final commitmentQuery = CommitmentQueryCase(
      commitments,
      help,
      env: env,
      logger: logger,
    );
    final images = _UnusedImages();
    final tasks = _Tasks();
    final beacons = BeaconCase(
      beaconRepository,
      images,
      _UnusedImageGc(),
      tasks,
      commitmentQuery,
      access,
      hierarchy,
      FakeBeaconChildCreatePort(),
      BeaconLifecycleEffectsCase(
        BeaconHierarchyOutboxRepository(db),
        env: env,
        logger: logger,
      ),
      closureRepository: ClosureRepository(db),
      attentionIntents: intents,
      attention: attention,
      env: env,
      logger: logger,
    );
    final forwards = ForwardCase(
      ForwardEdgeRepository(db),
      ForwardAttributionRepository(db),
      help,
      InboxRepository(db),
      CapabilityEvidenceRepository(db),
      beaconRepository,
      blocks,
      PersonVisibilityRepository(db),
      access,
      attentionIntents: intents,
      attention: attention,
      postLock: PostLockRepository(db),
      env: env,
      logger: logger,
    );
    final room = BeaconRoomCase(
      roomRepository,
      CoordinationItemRepository(db),
      _UnusedFactCards(),
      images,
      tasks,
      _Storage(),
      _UnusedPolling(),
      _Quota(),
      blocks,
      uow,
      hierarchy,
      const ProductionDiscussionProductPolicy(),
      attentionIntents: intents,
      attention: attention,
      env: env,
      logger: logger,
    );
    return _Harness(
      PostCase(
        beaconCase: beacons,
        forwardCase: forwards,
        roomCase: room,
        beaconRepository: beaconRepository,
        postLock: PostLockRepository(db),
        attention: attention,
      ),
      room,
    );
  }
}

final class _UnusedGenealogy extends Fake
    implements InviteGenealogyRepositoryPort {}

final class _UnusedImages extends Fake implements ImageRepositoryPort {}

final class _UnusedImageGc extends Fake implements ImageObjectGcPort {}

final class _UnusedFactCards extends Fake
    implements BeaconFactCardRepositoryPort {}

final class _UnusedPolling extends Fake implements PollingRepositoryPort {}

final class _Tasks extends Fake implements TaskRepositoryPort {
  @override
  Future<String> schedule(TaskEntity task) async => 'task-id';
}

final class _Storage extends Fake implements RemoteStoragePort {
  @override
  Future<String> putObject(
    String path,
    Stream<Uint8List> bytes, {
    Map<String, String>? metadata,
  }) async {
    await bytes.drain<void>();
    return path;
  }
}

final class _Quota extends Fake implements UploadQuotaRepositoryPort {
  @override
  Future<bool> tryReserveDailyBytes({
    required String userId,
    required int bytes,
    required int dailyCapBytes,
  }) async => true;
}
