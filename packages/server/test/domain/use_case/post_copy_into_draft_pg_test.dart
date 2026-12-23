@Tags(['pg'])
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/mutation/mutation_beacon.dart';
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
import 'package:tentura_server/data/repository/image_object_gc_repository.dart';
import 'package:tentura_server/data/repository/image_repository.dart';
import 'package:tentura_server/data/repository/inbox_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/person_visibility_repository.dart';
import 'package:tentura_server/data/repository/post_lock_repository.dart';
import 'package:tentura_server/data/repository/upload_quota_repository.dart';
import 'package:tentura_server/data/repository/user_block_repository.dart';
import 'package:tentura_server/data/repository/user_repository.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/entity/task_entity.dart';
import 'package:tentura_server/domain/policy/discussion_product_policy.dart';
import 'package:tentura_server/domain/port/beacon_fact_card_repository_port.dart';
import 'package:tentura_server/domain/port/invite_genealogy_repository_port.dart';
import 'package:tentura_server/domain/port/polling_repository_port.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/port/task_repository_port.dart';
import 'package:tentura_server/domain/use_case/attention_intent_case.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/beacon_lifecycle_effects_case.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/commitment_query_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';
import 'package:tentura_server/domain/util/image_object_key.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/fake_beacon_child_create_port.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/mocks/invite_seed_prompt_repository_mock.dart';
import '../../support/s3_errors.dart';

const _author = 'Upcopyauth01';
const _reader = 'Upcopyread01';
const _blocked = 'Upcopyblok01';
const _stranger = 'Upcopystra01';
const _users = [_author, _reader, _blocked, _stranger];

const _postBody = 'Bring a folding chair for Saturday.';
const _replyBody = 'I can bring two chairs.';
const _attachmentName = 'chairs.txt';
const _attachmentBytes = [67, 104, 97, 105, 114, 115];
const _imageName = 'chairs.png';
const _imageBytes = [
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  1,
  2,
  3,
  4,
];
const _replyAttachmentName = 'reply.txt';

/// What a reader sees of the source attachments, in order.
const _sourceAttachments = [
  (name: _attachmentName, mime: 'text/plain', bytes: _attachmentBytes),
  (name: _imageName, mime: 'image/png', bytes: _imageBytes),
];
const _requestTitle = 'Need a ladder';
const _requestDescription = 'Borrow one for the weekend.';

const _kindPost = 1;
const _kindRequest = 0;
const _statusDraft = 3;

const _forkDoc = r'''
mutation Fork($id: String!) {
  beaconFork(id: $id) { id }
}
''';

/// Copying a readable Post through `beaconFork` over real Postgres: the
/// reader gets a new Post draft with the source text and attachments, and
/// without the source recipients, discussion, TTL or lineage. Unreadable
/// and blocked sources stay refused. Request fork keeps its current draft
/// and lineage behaviour.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_POST_COPY_INTO_DRAFT_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_post_copy_draft',
  );
  final pgSkip = await pgSkipReason(target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }

  late DisposablePgWriterSession session;
  late Connection writer;
  late TenturaDb database;
  late _Storage storage;
  late _Harness harness;

  setUpAll(() async {
    session = await setUpDisposablePgWriter(
      target: target,
      createPgmer2Extension: true,
    );
    writer = session.writer;
    database = openDisposablePgDatabase(target);
    storage = _Storage();
    harness = _Harness.build(database, target.databaseEnv, storage);
  });

  tearDownAll(() async {
    await tearDownDisposablePgWriter(session: session, drift: database);
  });

  setUp(() async {
    storage.objects.clear();
    await writer.execute('''
      TRUNCATE TABLE public.user_block, public.notification_outbox,
        public.attention_occurrence_recipient, public.attention_occurrence,
        public.beacon, public."user" CASCADE
    ''');
    for (var i = 0; i < _users.length; i++) {
      await writer.execute(
        Sql.named(
          'INSERT INTO public."user" (id, display_name, public_key) '
          'VALUES (@id, @id, @key)',
        ),
        parameters: {
          'id': _users[i],
          'key': pgTestPublicKey('pcopy', i + 1),
        },
      );
    }
    for (final peer in [_reader, _blocked]) {
      await writer.execute(
        Sql.named('''
          INSERT INTO public.vote_user (subject, object, amount)
          VALUES (@author, @peer, 1), (@peer, @author, 1)
        '''),
        parameters: {'author': _author, 'peer': peer},
      );
    }
  });

  Future<Map<String, Object?>> beaconRow(String id) async {
    final rows = await writer.execute(
      Sql.named('''
        SELECT user_id, title, description, status, kind, expires_at,
               post_lifetime_hours,
               stored_lineage_parent_beacon_id, stored_lineage_root_beacon_id
        FROM public.beacon WHERE id = @id
      '''),
      parameters: {'id': id},
    );
    return rows.single.toColumnMap();
  }

  Future<int> countWhere(String sql, String id) async {
    final rows = await writer.execute(
      Sql.named(sql),
      parameters: {'id': id},
    );
    return rows.single.single! as int;
  }

  Future<int> draftsOwnedBy(String userId) => countWhere(
    'SELECT count(*) FROM public.beacon '
    'WHERE user_id = @id AND status = $_statusDraft',
    userId,
  );

  /// The draft's attachments with the bytes each row's stored object holds.
  /// An attachment whose object is gone fails the test.
  Future<List<({String name, String mime, List<int> bytes})>> draftAttachments(
    String beaconId,
  ) async {
    final rows = await writer.execute(
      Sql.named('''
        SELECT a.file_name, a.mime, a.size_bytes, a.file_url,
               a.image_id::text AS image_id, i.author_id AS image_author
        FROM public.post_draft_attachment a
        LEFT JOIN public.image i ON i.id = a.image_id
        WHERE a.beacon_id = @id
        ORDER BY a.position, a.id
      '''),
      parameters: {'id': beaconId},
    );
    return rows.map((r) {
      final row = r.toColumnMap();
      final name = row['file_name']! as String;
      final imageId = row['image_id'] as String?;
      final path = imageId == null
          ? row['file_url'] as String?
          : imageObjectKey(row['image_author']! as String, imageId);
      final bytes = storage.objects[path];
      expect(bytes, isNotNull, reason: 'no stored object for $name at $path');
      expect(row['size_bytes'], bytes!.length, reason: name);
      return (name: name, mime: row['mime']! as String, bytes: bytes.toList());
    }).toList();
  }

  void expectSourceAttachments(
    List<({String name, String mime, List<int> bytes})> actual,
  ) {
    expect(
      [for (final a in actual) (a.name, a.mime)],
      [for (final a in _sourceAttachments) (a.name, a.mime)],
    );
    for (final (i, a) in _sourceAttachments.indexed) {
      expect(actual[i].bytes, a.bytes, reason: a.name);
    }
  }

  /// The author's Post draft with a text file and an image; answers the
  /// attachment ids too.
  Future<({String id, List<String> attachmentIds})> createSourceDraft({
    int? lifetimeHours,
  }) async {
    final created = await harness.beacons.create(
      userId: _author,
      title: '',
      kind: BeaconKind.post,
      isDiscoverable: false,
    );
    await harness.posts.updatePostDraft(
      authorId: _author,
      beaconId: created.id,
      body: _postBody,
      forwardPolicy: BeaconForwardPolicyValue.closed,
      lifetimeHours: lifetimeHours,
    );
    return (
      id: created.id,
      attachmentIds: [
        for (final a in _sourceAttachments)
          await harness.posts.addDraftAttachment(
            authorId: _author,
            beaconId: created.id,
            bytes: Stream.value(Uint8List.fromList(a.bytes)),
            filename: a.name,
            mimeType: a.mime,
          ),
      ],
    );
  }

  Future<String> forkAs(String userId, String sourceId) async {
    final result = await harness.graphQL.parseAndExecute(
      _forkDoc,
      variableValues: {'id': sourceId},
      globalVariables: {kGlobalInputQueryJwt: JwtEntity(sub: userId)},
    );
    final payload = result! as Map<String, dynamic>;
    final fork = payload['beaconFork'];
    expect(
      fork,
      isA<Map<String, dynamic>>(),
      reason: 'beaconFork must answer the new draft, got $payload',
    );
    return (fork as Map<String, dynamic>)['id'] as String;
  }

  Future<({String id, String body})> publishReadablePost({
    List<String> recipientIds = const [_reader, _blocked],
  }) async {
    final created = await createSourceDraft(lifetimeHours: 12);
    await harness.posts.publish(
      authorId: _author,
      beaconId: created.id,
      body: _postBody,
      mentionUserIds: const [],
      mentionOffsets: const [],
      mentionLengths: const [],
      recipientIds: recipientIds,
      notes: const {},
      forwardPolicy: BeaconForwardPolicyValue.closed,
      lifetimeHours: 12,
    );
    await harness.room.createMessage(
      beaconId: created.id,
      userId: _reader,
      body: _replyBody,
      attachmentBytes: Stream.value(Uint8List.fromList([1, 2, 3])),
      attachmentFilename: _replyAttachmentName,
      attachmentMimeType: 'text/plain',
    );
    return (id: created.id, body: _postBody);
  }

  Future<int> forwardsOf(String id) => countWhere(
    'SELECT count(*) FROM public.beacon_forward_edge WHERE beacon_id = @id',
    id,
  );

  Future<int> otherParticipantsOf(String id) => countWhere(
    'SELECT count(*) FROM public.beacon_participant '
    'WHERE beacon_id = @id AND user_id <> '
    '(SELECT user_id FROM public.beacon WHERE id = @id)',
    id,
  );

  /// Any domain refusal will do; what matters is that no draft appears. Each
  /// caller pairs it with a copy of the same source that succeeds.
  Future<void> expectCopyRefused({
    required String userId,
    required String sourceId,
  }) async {
    final before = await draftsOwnedBy(userId);
    await expectLater(
      harness.beacons.fork(sourceId: sourceId, userId: userId),
      throwsA(isA<Exception>()),
    );
    expect(await draftsOwnedBy(userId), before);
  }

  group('copying a readable Post into a draft', () {
    test(
      'a reader of a published Post gets a new Post draft with the same text',
      () async {
        final source = await publishReadablePost();

        final draftId = await forkAs(_reader, source.id);

        expect(draftId, isNot(source.id));
        final draft = await beaconRow(draftId);
        expect(draft['user_id'], _reader);
        expect(draft['kind'], _kindPost);
        expect(draft['status'], _statusDraft);
        expect(draft['description'], source.body);
      },
    );

    test(
      'the copied Post draft carries the source attachments',
      () async {
        final source = await publishReadablePost();

        final draftId = await forkAs(_reader, source.id);

        expectSourceAttachments(await draftAttachments(draftId));
      },
    );

    test(
      'the copied Post draft has none of the source recipients',
      () async {
        final source = await publishReadablePost();

        expect(await forwardsOf(source.id), greaterThan(0));
        expect(await otherParticipantsOf(source.id), greaterThan(0));

        final draftId = await forkAs(_reader, source.id);

        expect(await forwardsOf(draftId), 0);
        expect(await otherParticipantsOf(draftId), 0);
      },
    );

    test(
      'the copied Post draft has none of the source discussion',
      () async {
        final source = await publishReadablePost();
        expect(
          await countWhere(
            'SELECT count(*) FROM public.beacon_room_message '
            'WHERE beacon_id = @id',
            source.id,
          ),
          greaterThan(0),
        );

        final draftId = await forkAs(_reader, source.id);

        expect(
          await countWhere(
            'SELECT count(*) FROM public.beacon_room_message '
            'WHERE beacon_id = @id',
            draftId,
          ),
          0,
        );
        final draft = await beaconRow(draftId);
        expect(draft['description'], isNot(contains(_replyBody)));
      },
    );

    test(
      'the copied Post draft does not inherit the source TTL',
      () async {
        final source = await publishReadablePost();
        expect((await beaconRow(source.id))['expires_at'], isNotNull);

        final draftId = await forkAs(_reader, source.id);

        // As any new Post draft: the lifetime starts at its own publish.
        final draft = await beaconRow(draftId);
        expect(draft['expires_at'], isNull);
        expect(draft['post_lifetime_hours'], isNull);
      },
    );

    test(
      'the copied Post draft does not record lineage to the source',
      () async {
        final source = await publishReadablePost();

        final draftId = await forkAs(_reader, source.id);

        // The lineage root links every descendant's forwards, so a private
        // Post must not become a parent or a root.
        final draft = await beaconRow(draftId);
        expect(draft['stored_lineage_parent_beacon_id'], isNull);
        expect(draft['stored_lineage_root_beacon_id'], isNull);
      },
    );

    test(
      'the author copies their own Post draft into a new Post draft',
      () async {
        final created = await createSourceDraft();

        final draftId = await forkAs(_author, created.id);

        expect(draftId, isNot(created.id));
        final draft = await beaconRow(draftId);
        expect(draft['user_id'], _author);
        expect(draft['kind'], _kindPost);
        expect(draft['status'], BeaconStatus.draft.smallintValue);
        expect(draft['description'], _postBody);
        expectSourceAttachments(await draftAttachments(draftId));
      },
    );

    test(
      'the copied attachments survive removing them from the source draft',
      () async {
        final source = await createSourceDraft();
        final draftId = await forkAs(_author, source.id);

        for (final attachmentId in source.attachmentIds) {
          await harness.posts.removeDraftAttachment(
            authorId: _author,
            beaconId: source.id,
            attachmentId: attachmentId,
          );
        }

        expect(await draftAttachments(source.id), isEmpty);
        expectSourceAttachments(await draftAttachments(draftId));
      },
    );
  });

  group('unreadable and blocked Post sources stay refused', () {
    test(
      'a stranger who cannot read a Post cannot copy it, though its reader can',
      () async {
        final source = await publishReadablePost();
        await forkAs(_reader, source.id);

        await expectCopyRefused(userId: _stranger, sourceId: source.id);
      },
    );

    test(
      'a reader who could copy the Post no longer can once the author blocks '
      'them',
      () async {
        final source = await publishReadablePost();
        await forkAs(_blocked, source.id);

        await writer.execute(
          Sql.named('''
            INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
            VALUES (@author, @blocked, @author)
          '''),
          parameters: {'author': _author, 'blocked': _blocked},
        );

        await expectCopyRefused(userId: _blocked, sourceId: source.id);
      },
    );

    test(
      'a Post draft can be copied by its author but not by another person',
      () async {
        final created = await createSourceDraft();
        await forkAs(_author, created.id);

        await expectCopyRefused(userId: _reader, sourceId: created.id);
      },
    );
  });

  group('Request fork stays unchanged', () {
    test(
      'forking a readable Request still creates a Request draft with '
      'the source title, description and lineage',
      () async {
        final source = await harness.beacons.create(
          userId: _author,
          title: _requestTitle,
          description: _requestDescription,
        );
        await harness.forwards.forward(
          senderId: _author,
          beaconId: source.id,
          recipientIds: const [_reader],
        );

        final draftId = await forkAs(_reader, source.id);

        final draft = await beaconRow(draftId);
        expect(draft['user_id'], _reader);
        expect(draft['kind'], _kindRequest);
        expect(draft['status'], _statusDraft);
        expect(draft['title'], _requestTitle);
        expect(draft['description'], _requestDescription);
        expect(draft['stored_lineage_parent_beacon_id'], source.id);
        expect(draft['stored_lineage_root_beacon_id'], source.id);
      },
    );

    test(
      'a stranger who cannot read the Request still cannot fork it',
      () async {
        final source = await harness.beacons.create(
          userId: _author,
          title: _requestTitle,
          description: _requestDescription,
          isDiscoverable: false,
        );

        await forkAs(_author, source.id);

        await expectCopyRefused(userId: _stranger, sourceId: source.id);
      },
    );
  });
}

final class _Harness {
  const _Harness({
    required this.beacons,
    required this.posts,
    required this.forwards,
    required this.room,
    required this.graphQL,
  });

  final BeaconCase beacons;
  final PostCase posts;
  final ForwardCase forwards;
  final BeaconRoomCase room;
  final GraphQL graphQL;

  factory _Harness.build(TenturaDb db, Env env, _Storage storage) {
    final logger = Logger('PostCopyIntoDraftPgTest');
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
    final gc = ImageObjectGcRepository(db, storage);
    final images = ImageRepository(
      db,
      storage,
      UploadQuotaRepository(db),
      gc,
      env,
      logger,
    );
    final tasks = _Tasks();
    final beacons = BeaconCase(
      beaconRepository,
      images,
      gc,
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
      remoteStorage: storage,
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
      storage,
      _UnusedPolling(),
      UploadQuotaRepository(db),
      blocks,
      uow,
      hierarchy,
      const ProductionDiscussionProductPolicy(),
      beaconRepository: beaconRepository,
      attentionIntents: intents,
      attention: attention,
      env: env,
      logger: logger,
    );
    final posts = PostCase(
      beaconCase: beacons,
      forwardCase: forwards,
      roomCase: room,
      beaconRepository: beaconRepository,
      postLock: PostLockRepository(db),
      attention: attention,
    );
    final graphQL = GraphQL(
      GraphQLSchema(
        queryType: GraphQLObjectType('Query', 'Query root')
          ..fields.add(
            GraphQLObjectField(
              '_health',
              graphQLBoolean.nonNullable(),
              resolve: (_, _) => true,
            ),
          ),
        mutationType: GraphQLObjectType('Mutation', 'Mutation root')
          ..fields.addAll(MutationBeacon(beaconCase: beacons).all),
      ),
    );
    return _Harness(
      beacons: beacons,
      posts: posts,
      forwards: forwards,
      room: room,
      graphQL: graphQL,
    );
  }
}

final class _Storage extends Fake implements RemoteStoragePort {
  final objects = <String, Uint8List>{};

  @override
  Future<Uint8List> getObject(String path) async =>
      objects[path] ?? (throw noSuchKeyError(path));

  @override
  Future<String> putObject(
    String path,
    Stream<Uint8List> bytes, {
    Map<String, String>? metadata,
  }) async {
    final builder = BytesBuilder(copy: false);
    await bytes.forEach(builder.add);
    objects[path] = builder.takeBytes();
    return path;
  }

  @override
  Future<void> removeObject(String path) async {
    objects.remove(path);
  }
}

final class _UnusedGenealogy extends Fake
    implements InviteGenealogyRepositoryPort {}

final class _UnusedFactCards extends Fake
    implements BeaconFactCardRepositoryPort {}

final class _UnusedPolling extends Fake implements PollingRepositoryPort {}

final class _Tasks extends Fake implements TaskRepositoryPort {
  @override
  Future<String> schedule(TaskEntity task) async => 'task-id';
}
