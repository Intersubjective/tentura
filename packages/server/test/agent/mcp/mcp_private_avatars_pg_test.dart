@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:image/image.dart' as image;
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/room_message_storage_fixture.dart';
import '../grants/agent_grants_pg_fixture.dart';
import 'mcp_knowledge_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_MCP_PRIVATE_AVATAR_TEST_DB',
    defaultNamePrefix: 'tentura_test_mcp_private_avatar',
  );
  final skip = await pgSkipReason(target);
  group('Private avatar download authorization', () {
    late McpPgFixture mcp;
    final storage = RoomMediaMemoryStorage();
    setUpAll(() async {
      mcp = await startWithAvatarStorage(target, storage);
    });
    for (final phantom in [false, true]) {
      test(
        'only the owner can download a ${phantom ? 'phantom' : 'user'} photo and only until deletion',
        () async {
          await mcp.oauth.reset();
          final people = PeopleReadPgFixture(mcp);
          final owner = await KnowledgeViewer.create(
            mcp,
            await people.createUser('Owner'),
          );
          final other = await people.createUser('Neighbour');
          final otherJwt = await mcp.humanJwt(user: other);
          final id = phantom
              ? await people.createPhantom(owner.id, 'Sam')
              : other;
          if (!phantom) await people.voteFor(owner.id, id);
          final column = phantom ? 'subject_phantom_id' : 'subject_user_id';
          Future<List<String>> keys() async => [
            for (final row in await mcp.oauth.query(
              'SELECT object_key FROM public.person_private_avatar '
              'WHERE owner_id = @owner AND $column = @id',
              {'owner': owner.id, 'id': id},
            ))
              row.single! as String,
          ];
          final before = storage.objects.keys.toSet();
          // A decodable JPEG with trailing padding distinguishes the byte
          // limit from the bad-image check.
          final oversized = Uint8List(2 * 1024 * 1024 + 1)
            ..setAll(0, image.encodeJpg(image.Image(width: 8, height: 8)));
          expect(image.decodeJpg(oversized), isNotNull);
          // Legacy person_update returns IdWrongException (1001) for both
          // invalid image data and the decoded-byte cap, not an auth failure.
          for (final (kind, bad, code) in [
            ('non-image', utf8.encode('not a photo'), '1001'),
            ('over-limit', oversized, '1001'),
          ]) {
            final denied = refusal(
              await owner.call(personUpdate, {
                'operation_id': 'invalid-${bad.length}',
                'person_id': id,
                'photo': {'base64': base64Encode(bad)},
              }),
            );
            expect(denied['code'], code, reason: kind);
            expect(await keys(), isEmpty);
            expect(storage.objects.keys, unorderedEquals(before));
          }
          final bytes = image.encodePng(image.Image(width: 32, height: 24));
          await owner.update(id, 'upload', {
            'photo': {'base64': base64Encode(bytes)},
          });
          final key = (await keys()).single;
          final uri = mcp.probe.baseUrl
              .resolve('/api/v2/private-avatars')
              .replace(queryParameters: {'objectKey': key});
          Future<http.Response> download(String jwt) => mcp.probe.client.get(
            uri,
            headers: {'authorization': 'Bearer $jwt'},
          );
          final photo = await download(owner.jwt);
          expect(photo.statusCode, 200);
          expect(image.decodeJpg(photo.bodyBytes)?.width, 32);
          expect((await download(otherJwt)).statusCode, anyOf(403, 404));
          await owner.write('tentura_person_photo_delete', 'remove', {
            'person_id': id,
          }, destructive: true);
          expect(await keys(), isEmpty);
          expect((await download(owner.jwt)).statusCode, anyOf(403, 404));
          expect((await owner.person(id))['hasPrivateAvatar'], isFalse);
        },
      );
    }
  }, skip: skip);
}
