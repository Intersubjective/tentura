@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/room_baton.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';
import 'package:tentura_server/domain/use_case/room_baton_case.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/post_publish_pg_support.dart';

final _author = postPublishAuthor(0);
const _request = 'Btextroom0001';
const _family = '👨‍👩‍👧';
const _flag = '🇺🇦';
const _accent = 'e\u0301';
final _lengthRefusal = throwsA(
  isA<BeaconCreateException>().having(
    (e) => e.code.codeNumber,
    'code',
    const BeaconExceptionCodes(
      BeaconExceptionCode.beaconCreateException,
    ).codeNumber,
  ),
);

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_ROOM_MESSAGE_GRAPHEME_TEST_DB',
    defaultNamePrefix: 'tentura_test_room_message_grapheme',
    useDevBindings: true,
  );
  final unavailable = await pgSkipReason(target);
  if (unavailable != null) {
    test('Room text persistence requires reachable Postgres', () {
      fail(unavailable);
    });
    return;
  }

  late DisposablePgWriterSession session;
  late Connection writer;
  late BeaconRoomCase rooms;
  late RoomBatonCase batons;
  late PostCase posts;

  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    writer = session.writer;
    await configureDependencies(target.databaseEnv);
    await getIt.allReady(ignorePendingAsyncCreation: true);
    rooms = getIt<BeaconRoomCase>();
    batons = getIt<RoomBatonCase>();
    posts = getIt<PostCase>();
  });

  tearDownAll(() async {
    await getIt.reset();
    await tearDownDisposablePgWriter(session: session);
  });

  setUp(() async {
    await seedPostPublishFixture(writer);
    await writer.execute(
      Sql.named('''
        INSERT INTO public.beacon
          (id, user_id, title, description, status, published_at)
        VALUES (@id, @author, 'Moving day', '', 0, now())
      '''),
      parameters: {'id': _request, 'author': _author},
    );
    await writer.execute(
      Sql.named('''
        INSERT INTO public.beacon_participant
          (beacon_id, user_id, role, status, room_access)
        VALUES (@id, @candidate, 0, 0, 3)
      '''),
      parameters: {'id': _request, 'candidate': postPublishRecipient},
    );
  });

  Future<Result> messagesIn(String beaconId) => writer.execute(
    Sql.named('''
      SELECT id, body, thread_item_id, reply_to_message_id
      FROM public.beacon_room_message WHERE beacon_id = @id ORDER BY id
    '''),
    parameters: {'id': beaconId},
  );

  Future<String> storedBody(String messageId) async =>
      (await writer.execute(
            Sql.named(
              'SELECT body FROM public.beacon_room_message WHERE id = @id',
            ),
            parameters: {'id': messageId},
          )).single.single!
          as String;

  for (final (surface, createCluster, editCluster) in [
    ('Request chat', _family, _flag),
    ('Request Questions', _accent, _accent),
    ('Post replies', _family, _family),
  ]) {
    group(surface, () {
      late String roomId;
      String? questionsId;
      String? replyTo;
      setUp(() async {
        roomId = _request;
        if (surface == 'Request Questions') {
          final lobby = await rooms.beaconLobby(
            beaconId: roomId,
            userId: _author,
          );
          questionsId = lobby['lobbyId']! as String;
        } else if (surface == 'Post replies') {
          roomId = postPublishId('warm', 0);
          final published = await posts.publish(
            authorId: _author,
            beaconId: roomId,
            body: 'A conversation starter',
            mentionUserIds: const [],
            mentionOffsets: const [],
            mentionLengths: const [],
            recipientIds: const [],
            notes: const {},
          );
          replyTo = published.rootMessageId;
        }
      });

      Future<Map<String, Object?>> send(String body) => rooms.createMessage(
        beaconId: roomId,
        userId: _author,
        body: body,
        threadItemId: questionsId,
        replyToMessageId: replyTo,
      );

      test('stores 4,000 graphemes and creates no row at 4,001', () async {
        final before = await messagesIn(roomId);
        final body = createCluster * 4000;
        final posted = await send(body);
        final after = await messagesIn(roomId);
        expect(after, hasLength(before.length + 1));
        expect(
          after.singleWhere((r) => r[0] == posted['id']).toList(),
          [posted['id'], body, questionsId, replyTo],
        );

        await expectLater(send(createCluster * 4001), _lengthRefusal);
        expect(
          (await messagesIn(roomId)).map((r) => r.toList()),
          after.map((r) => r.toList()),
        );
      });

      test('edits to 4,000 graphemes and keeps that body at 4,001', () async {
        final original = await send('Earlier text');
        final id = original['id']! as String;
        Future<bool> edit(String body) => rooms.editMessage(
          beaconId: roomId,
          messageId: id,
          userId: _author,
          newBody: body,
        );

        final body = editCluster * 4000;
        expect(await edit(body), isTrue);
        expect(await storedBody(id), body);
        await expectLater(edit(editCluster * 4001), _lengthRefusal);
        expect(await storedBody(id), body);
      });
    });
  }

  group('Request baton text', () {
    const candidates = [(userId: postPublishRecipient, tier: 1)];
    Future<RoomBaton> create(String text) => batons.create(
      actorId: _author,
      beaconId: _request,
      text: text,
      candidates: candidates,
    );
    Future<Result> storedBatons() => writer.execute(
      Sql.named('''
        SELECT id, message_id FROM public.beacon_room_baton
        WHERE beacon_id = @id ORDER BY id
      '''),
      parameters: {'id': _request},
    );

    test(
      'stores 4,000 flags and creates neither baton nor message at 4,001',
      () async {
        final body = _flag * 4000;
        final baton = await create(body);
        expect(await storedBody(baton.messageId), body);
        expect((await storedBatons()).single.toList(), [
          baton.id,
          baton.messageId,
        ]);
        expect((await messagesIn(_request)).single[0], baton.messageId);

        await expectLater(create(_flag * 4001), _lengthRefusal);
        expect((await storedBatons()).single.toList(), [
          baton.id,
          baton.messageId,
        ]);
        expect((await messagesIn(_request)).single[0], baton.messageId);
      },
    );

    test('edits to 4,000 flags and keeps the baton text at 4,001', () async {
      final baton = await create('Earlier ask');
      Future<void> edit(String text) => batons.update(
        actorId: _author,
        batonId: baton.id,
        text: text,
        candidates: candidates,
      );
      final body = _flag * 4000;
      await edit(body);
      expect(await storedBody(baton.messageId), body);
      await expectLater(edit(_flag * 4001), _lengthRefusal);
      expect(await storedBody(baton.messageId), body);
    });
  });
}
