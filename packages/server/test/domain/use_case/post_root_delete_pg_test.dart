@Tags(['pg'])
library;

import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/attention_dispatch_repository.dart';
import 'package:tentura_server/data/repository/beacon_access_repository.dart';
import 'package:tentura_server/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_outbox_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_repository.dart';
import 'package:tentura_server/data/repository/beacon_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_notification_context_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_repository.dart';
import 'package:tentura_server/data/repository/closure_repository.dart';
import 'package:tentura_server/data/repository/commitment_repository.dart';
import 'package:tentura_server/data/repository/coordination_item_repository.dart';
import 'package:tentura_server/data/repository/help_offer_repository.dart';
import 'package:tentura_server/data/repository/image_object_gc_repository.dart';
import 'package:tentura_server/data/repository/image_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/post_lock_repository.dart';
import 'package:tentura_server/data/repository/upload_quota_repository.dart';
import 'package:tentura_server/data/repository/user_block_repository.dart';
import 'package:tentura_server/data/repository/user_repository.dart';
import 'package:tentura_server/domain/entity/task_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/policy/discussion_product_policy.dart';
import 'package:tentura_server/domain/port/invite_genealogy_repository_port.dart';
import 'package:tentura_server/domain/port/polling_repository_port.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/port/task_repository_port.dart';
import 'package:tentura_server/domain/use_case/attention_intent_case.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/beacon_lifecycle_effects_case.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/commitment_query_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';
import 'package:tentura_server/env.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/fake_beacon_child_create_port.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/mocks/invite_seed_prompt_repository_mock.dart';

const _author = 'Ufirstrespauth1';
const _memberB = 'Ufirstrespmemb1';
const _memberC = 'Ufirstrespmemb2';
const _users = [_author, _memberB, _memberC];

const _post = 'Bfirstresppost01';
const _request = 'Bfirstrespreq001';
const _postRoot = 'Rfirstresppost01';
const _requestRoot = 'Rfirstrespreq001';

/// Root deletion shares the Post lifecycle; a historical converted Request's
/// former root is an ordinary message.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_POST_ROOT_DELETE_TEST_DB',
    defaultNamePrefix: 'tentura_test_post_root_delete',
  );
  final pgSkip = await pgSkipReason(target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }
  group('Post root deletion', () {
    late DisposablePgWriterSession session;
    late TenturaDb database;
    late BeaconRoomCase room;
    late Connection writer;

    setUpAll(() async {
      session = await setUpDisposablePgWriter(target: target);
      writer = session.writer;
      database = openDisposablePgDatabase(target);
      room = _buildRoom(database, target.databaseEnv).room;
    });
    setUp(() async => _seed(writer));
    tearDownAll(() async {
      await tearDownDisposablePgWriter(session: session, drift: database);
    });

    Future<List<Object?>> postRow() async => (await writer.execute(
      "SELECT status, kind, post_root_message_id FROM public.beacon WHERE id = '$_post'",
    )).single;
    Future<bool> messageExists(String id) async =>
        (await writer.execute(
              Sql.named(
                'SELECT EXISTS(SELECT 1 FROM public.beacon_room_message WHERE id = @id)',
              ),
              parameters: {'id': id},
            )).single.single!
            as bool;

    test('author deleting the root deletes the Post', () async {
      expect(
        await room.deleteMessage(
          beaconId: _post,
          messageId: _postRoot,
          userId: _author,
        ),
        isTrue,
      );
      expect((await postRow())[0], 2);
    });

    test(
      'the Post owns root media cleanup, while deleting a reply collects its photo',
      () async {
        const draft = 'Brootdeldraft01';
        const draftRoot = 'Rrootdeldraft01';
        const reply = 'Rrootdelreply01';
        await writer.execute("""
INSERT INTO public.beacon (id, user_id, title, description, status, kind, is_discoverable)
VALUES ('$draft', '$_author', '', '', 3, 1, false)
""");
        await writer.execute("""
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES ('$draftRoot', '$draft', '$_author', 'Draft root'),
       ('$reply', '$_post', '$_author', 'Ordinary reply')
""");
        await writer.execute("""
UPDATE public.beacon SET post_root_message_id = '$draftRoot' WHERE id = '$draft';
""");

        Future<String> addPhoto(String messageId) async {
          final id =
              (await writer.execute("""
INSERT INTO public.image (author_id) VALUES ('$_author') RETURNING id::text
""")).single.single!
                  as String;
          await writer.execute(
            Sql.named('''
INSERT INTO public.beacon_room_message_attachment (message_id, kind, image_id)
VALUES (@message, ${BeaconRoomMessageAttachmentKind.image}, @image::uuid)
'''),
            parameters: {'message': messageId, 'image': id},
          );
          return id;
        }

        Future<Result> gcRows() => writer.execute('''
SELECT image_id::text, author_id FROM public.image_object_gc
''');

        final draftPhoto = await addPhoto(draftRoot);
        final publishedPhoto = await addPhoto(_postRoot);
        final replyPhoto = await addPhoto(reply);
        // The draft's saved attachment is owned by the Post, even when its
        // recorded root references the same image.
        await writer.execute(
          Sql.named('''
INSERT INTO public.post_draft_attachment (beacon_id, kind, image_id)
VALUES (@draft, ${BeaconRoomMessageAttachmentKind.image}, @image::uuid)
'''),
          parameters: {'draft': draft, 'image': draftPhoto},
        );

        expect(
          await room.deleteMessage(
            beaconId: draft,
            messageId: draftRoot,
            userId: _author,
          ),
          isTrue,
        );
        expect(await messageExists(draftRoot), isFalse);
        expect(await gcRows(), [
          [draftPhoto, _author],
        ]);

        expect(
          await room.deleteMessage(
            beaconId: _post,
            messageId: reply,
            userId: _author,
          ),
          isTrue,
        );
        expect(await messageExists(reply), isFalse);
        final afterReply = await gcRows();

        expect(
          await room.deleteMessage(
            beaconId: _post,
            messageId: _postRoot,
            userId: _author,
          ),
          isTrue,
        );
        expect((await postRow()).first, 2);
        expect(await messageExists(_postRoot), isTrue);
        expect(
          (await writer.execute(
            Sql.named(
              'SELECT image_id::text FROM public.beacon_room_message_attachment WHERE message_id = @root',
            ),
            parameters: {'root': _postRoot},
          )).single.single,
          publishedPhoto,
        );
        expect(
          await gcRows(),
          unorderedEquals(afterReply),
          reason: 'the status transition does not enqueue published root media',
        );
        expect(
          afterReply,
          unorderedEquals([
            [draftPhoto, _author],
            [replyPhoto, _author],
          ]),
          reason: 'draft and reply photos are queued once each',
        );
      },
    );

    test(
      'member deleting their own message leaves the Post and root',
      () async {
        const messageId = 'Rrootdelmember01';
        await writer.execute(
          Sql.named("""
        INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
        VALUES (@id, @beacon, @author, 'Reply')
      """),
          parameters: {'id': messageId, 'beacon': _post, 'author': _memberB},
        );
        expect(
          await room.deleteMessage(
            beaconId: _post,
            messageId: messageId,
            userId: _memberB,
          ),
          isTrue,
        );
        expect(await messageExists(messageId), isFalse);
        expect(await messageExists(_postRoot), isTrue);
        expect(await postRow(), [0, 1, _postRoot]);
      },
    );

    test('a member cannot delete the author root', () async {
      await expectLater(
        room.deleteMessage(
          beaconId: _post,
          messageId: _postRoot,
          userId: _memberB,
        ),
        throwsA(isA<UnauthorizedException>()),
      );
      expect(await postRow(), [0, 1, _postRoot]);
      expect(await messageExists(_postRoot), isTrue);
    });

    test(
      'the former root of a historical converted Request is an ordinary '
      'message',
      () async {
        // Conversion is gone (E1); a converted Request kept its root pointer.
        await writer.execute(
          "UPDATE public.beacon SET post_root_message_id = '$_requestRoot' "
          "WHERE id = '$_request'",
        );
        expect(
          await room.deleteMessage(
            beaconId: _request,
            messageId: _requestRoot,
            userId: _author,
          ),
          isTrue,
        );
        expect(await messageExists(_requestRoot), isFalse);
        expect(
          (await writer.execute(
            'SELECT status, kind, post_root_message_id FROM public.beacon '
            "WHERE id = '$_request'",
          )).single,
          [0, 0, null],
        );
      },
    );
  });
}

BeaconCase _buildBeaconCase(
  TenturaDb db,
  Env env,
  ImageRepository images,
  ImageObjectGcRepository imageGc,
) {
  final logger = Logger('PostRootDeletePgTest');
  final uow = MutatingUnitOfWork(db);
  final attention = TransactionalAttentionCase(
    uow,
    AttentionDispatchRepository(db, logger),
  );
  final help = HelpOfferRepository(db);
  final commitments = CommitmentRepository(db);
  final access = BeaconAccessRepository(db);
  final blocks = UserBlockRepository(env, db);
  final intents = AttentionIntentCase(
    BeaconRoomNotificationContextRepository(
      BeaconRoomRepository(db),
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
  return BeaconCase(
    BeaconRepository(db),
    images,
    imageGc,
    _Tasks(),
    CommitmentQueryCase(commitments, help, env: env, logger: logger),
    access,
    BeaconHierarchyRepository(db),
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
}

({BeaconRoomCase room, BeaconRoomRepository roomRepository}) _buildRoom(
  TenturaDb db,
  Env env,
) {
  final logger = Logger('PostRootDeletePgTest');
  final storage = _Storage();
  final imageGc = ImageObjectGcRepository(db, storage);
  final quota = UploadQuotaRepository(db);
  final images = ImageRepository(db, storage, quota, imageGc, env, logger);
  final uow = MutatingUnitOfWork(db);
  final attention = TransactionalAttentionCase(
    uow,
    AttentionDispatchRepository(db, logger),
  );
  final roomRepository = BeaconRoomRepository(db);
  final blocks = UserBlockRepository(env, db);
  final intents = AttentionIntentCase(
    BeaconRoomNotificationContextRepository(
      roomRepository,
      db,
      HelpOfferRepository(db),
      CommitmentRepository(db),
    ),
    UserRepository(
      env,
      db,
      _UnusedGenealogy(),
      InviteSeedPromptRepositoryMock(),
    ),
    BeaconAccessRepository(db),
    blocks,
  );
  return (
    room: BeaconRoomCase(
      roomRepository,
      CoordinationItemRepository(db),
      BeaconFactCardRepository(db, roomRepository),
      images,
      _Tasks(),
      storage,
      _UnusedPolling(),
      quota,
      blocks,
      uow,
      BeaconHierarchyRepository(db),
      const ProductionDiscussionProductPolicy(),
      beaconRepository: BeaconRepository(db),
      beaconCase: _buildBeaconCase(db, env, images, imageGc),
      postLock: PostLockRepository(db),
      attentionIntents: intents,
      attention: attention,
      env: env,
      logger: logger,
    ),
    roomRepository: roomRepository,
  );
}

Future<void> _seed(Connection writer) async {
  await writer.execute('''
TRUNCATE TABLE
  public.image_object_gc,
  public.post_first_response,
  public.notification_outbox,
  public.attention_occurrence_recipient,
  public.attention_occurrence,
  public.inbox_item,
  public.beacon_room_message_reaction,
  public.beacon_room_message,
  public.beacon_forward_edge,
  public.beacon_participant,
  public.beacon,
  public."user"
CASCADE
''');
  for (var i = 0; i < _users.length; i++) {
    await writer.execute(
      Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
      parameters: {'id': _users[i], 'key': pgTestPublicKey('firstresp', i + 1)},
    );
  }
  // The Post: the author forwards it to both members; the forward-edge trigger
  // admits them as addressees.
  await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, forward_policy,
   is_discoverable, published_at)
VALUES ('$_post', '$_author', '', '', 0, 1, 1, false, now())
''');
  await writer.execute('''
INSERT INTO public.beacon_forward_edge (id, beacon_id, sender_id, recipient_id)
VALUES
  ('Ffirstrespedge1', '$_post', '$_author', '$_memberB'),
  ('Ffirstrespedge2', '$_post', '$_author', '$_memberC')
''');
  await writer.execute('''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES ('$_postRoot', '$_post', '$_author', 'Heads up')
''');
  await writer.execute('''
UPDATE public.beacon SET post_root_message_id = '$_postRoot'
WHERE id = '$_post'
''');
  // A Request with the same people in its room.
  await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, published_at)
VALUES ('$_request', '$_author', 'Request', '', 0, now())
''');
  await writer.execute('''
INSERT INTO public.beacon_forward_edge (id, beacon_id, sender_id, recipient_id)
VALUES ('Ffirstrespedge3', '$_request', '$_author', '$_memberB')
''');
  await writer.execute('''
INSERT INTO public.beacon_participant
  (id, beacon_id, user_id, role, status, room_access)
VALUES ('Pfirstrespreqb01', '$_request', '$_memberB', 0, 0, 3)
''');
  await writer.execute('''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES ('$_requestRoot', '$_request', '$_author', 'Welcome')
''');
}

final class _UnusedGenealogy extends Fake
    implements InviteGenealogyRepositoryPort {}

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
