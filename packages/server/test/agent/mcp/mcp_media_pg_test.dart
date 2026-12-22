@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:image/image.dart' as image;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/consts/coordination_item_consts.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/room/attachment_filename.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/s3_errors.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../client/agent_client_pg_fixture.dart';
import 'mcp_parity_fixture.dart' show legacySchemaSnapshot;
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

// Authorized media over HTTP MCP against real PostgreSQL, through the app's
// own media services (PostCase draft attachments, BeaconRoomCase message
// attachments and downloads) with an in-memory object store.
//
// Tool contract asserted here:
//   tentura_post_attachment_add     requests.write
//     {operation_id, post_id, file: {name, mime_type, base64}}
//     -> {attachment: {id, kind, mime, sizeBytes, fileName}}
//   tentura_post_attachment_remove  requests.write
//     {operation_id, post_id, attachment_id}
//   tentura_discussion_attach       discussions.write
//     {operation_id, request_id, message_id, file: {name, mime_type, base64}}
//     -> {attachment: {id, kind, mime, sizeBytes, fileName}}
//   tentura_attachment_read         tentura.read
//     {attachment_id} -> {attachment: {..same fields..}, base64}
//     a file on another member's message also needs discussions.read
// The attachment fields use the names tentura_discussion_read already
// returns for message attachments. No URL, storage key or token anywhere.

const postAttachTool = 'tentura_post_attachment_add';
const postDetachTool = 'tentura_post_attachment_remove';
const messageAttachTool = 'tentura_discussion_attach';
const attachmentReadTool = 'tentura_attachment_read';
const _mediaTools = {
  postAttachTool,
  postDetachTool,
  messageAttachTool,
  attachmentReadTool,
};
const _publishTool = 'tentura_post_publish';
const _discussionRead = 'tentura_discussion_read';

const _writerScopes = [
  'tentura.read',
  'discussions.read',
  'discussions.write',
  'requests.write',
];

/// Reads files on other members' messages, as reading the messages does.
const _readerScopes = ['tentura.read', 'discussions.read'];

final _pdf = Uint8List.fromList(utf8.encode('%PDF-1.7 community route plan'));
final _png = Uint8List.fromList(
  image.encodePng(image.Image(width: 4, height: 4)),
);
final _text = Uint8List.fromList(utf8.encode('plain words, not a picture'));

JsonObject _file(
  Uint8List bytes, {
  String name = 'plan.pdf',
  String mime = 'application/pdf',
}) => {'name': name, 'mime_type': mime, 'base64': base64Encode(bytes)};

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_MCP_MEDIA_TEST_DB',
    defaultNamePrefix: 'tentura_test_mcp_media',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  group('Authorized media through MCP', () {
    final storage = _MediaStorage();
    late McpPgFixture harness;
    late PeopleReadPgFixture people;
    late String author;
    late String member;
    late String outsider;
    late String request;
    late String authorToken;

    setUpAll(() async {
      final oauth = await OAuthAuthorizeFixture.start(
        target,
        setUpDatabase: (target) async {
          // BeaconRoomCase and PostCase capture storage during DI startup.
          getIt
            ..skipDoubleRegistration = true
            ..registerSingleton<RemoteStoragePort>(storage);
          try {
            return await setUpAgentClientDatabase(
              target,
              maxConnectionCount: 1,
              oauthPreloadEnabled: false,
              contactMatchHmacKeys: '1:media-test-key',
            );
          } finally {
            getIt.skipDoubleRegistration = false;
          }
        },
      );
      harness = McpPgFixture(oauth, requestContext: const {});
      people = PeopleReadPgFixture(harness);
    });

    Future<String> grant(String user, List<String> scopes) async {
      await harness.oauth.query('DELETE FROM public.oauth_authorize_tx');
      final token = await people.token(user, scopes: scopes);
      // Media writes are private: no confirmation prompt in these tests.
      await harness.oauth.query(
        '''
UPDATE public.agent_grant
SET policy = jsonb_set(policy, '{confirm_mode}', to_jsonb('none'::text))
WHERE user_id = @user
''',
        {'user': user},
      );
      return token;
    }

    setUp(() async {
      await harness.oauth.reset();
      storage.reset();
      author = await people.createUser('Anna Kim');
      member = await people.createUser('Jo Patel');
      outsider = await people.createUser('Lee Morgan');
      // Mutual ties make the member an eligible Post recipient.
      await people.voteFor(author, member);
      await people.voteFor(member, author);
      request = await people.createRequest(author, 'Move the community desk');
      await _admit(harness, request, member);
      authorToken = await grant(author, _writerScopes);
    });

    Future<http.Response> call(
      String token,
      String tool,
      JsonObject arguments,
    ) => callPeopleReadTool(harness, token, tool, arguments);

    Future<void> expectListed(String token, String tool) async {
      expect(
        listedMcpToolNames(await listMcpTools(harness.probe, token)),
        contains(tool),
        reason: '$tool must be registered for this grant',
      );
    }

    Future<String> seedDraft({String? owner}) async {
      final id = generateId('B');
      await harness.oauth.query(
        '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, forward_policy, is_discoverable)
VALUES (@id, @author, '', 'Bring the route map', 1, 3, 1, false)
''',
        {'id': id, 'author': owner ?? author},
      );
      return id;
    }

    Future<String> seedPublishedPost() async {
      final id = generateId('B');
      final root = generateId('M');
      await harness.oauth.query(
        '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, forward_policy, is_discoverable, published_at)
VALUES (@id, @author, '', '', 1, 0, 1, false, now())
''',
        {'id': id, 'author': author},
      );
      await harness.oauth.query(
        '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES (@id, @author, @member)
''',
        {'id': id, 'author': author, 'member': member},
      );
      await harness.oauth.query(
        '''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES (@root, @id, @author, 'A shared Post')
''',
        {'root': root, 'id': id, 'author': author},
      );
      await harness.oauth.query(
        'UPDATE public.beacon SET post_root_message_id = @root WHERE id = @id',
        {'root': root, 'id': id},
      );
      return id;
    }

    Future<String> message(String beaconId, String body, {String? by}) async =>
        (await getIt<BeaconRoomCase>().createMessage(
              beaconId: beaconId,
              userId: by ?? author,
              body: body,
            ))['id']!
            as String;

    Future<List<String>> draftIds(String post) async => [
      for (final row
          in await getIt<BeaconRepositoryPort>().postDraftAttachments(post))
        row.id,
    ];

    Future<List<String>> messageAttachmentIds(String messageId) async => [
      for (final row in await harness.oauth.query(
        '''
SELECT id FROM public.beacon_room_message_attachment
WHERE message_id = @message ORDER BY position, id
''',
        {'message': messageId},
      ))
        row.single! as String,
    ];

    Future<int> usage(String user) async {
      final rows = await harness.oauth.query(
        '''
SELECT bytes FROM public.upload_daily_usage
WHERE user_id = @user AND usage_date = (now() AT TIME ZONE 'UTC')::date
''',
        {'user': user},
      );
      return rows.isEmpty ? 0 : rows.single.single! as int;
    }

    Future<void> seedUsage(String user, int bytes) => harness.oauth.query(
      '''
INSERT INTO public.upload_daily_usage (user_id, usage_date, bytes)
VALUES (@user, (now() AT TIME ZONE 'UTC')::date, @bytes)
ON CONFLICT (user_id, usage_date) DO UPDATE SET bytes = EXCLUDED.bytes
''',
      {'user': user, 'bytes': bytes},
    );

    /// Stored objects not already handed to the image GC.
    Future<List<String>> liveObjects() async {
      final queued = [
        for (final row in await harness.oauth.query(
          'SELECT image_id::text FROM public.image_object_gc',
        ))
          row.single! as String,
      ];
      return [
        for (final key in storage.objects.keys)
          if (!queued.any(key.contains)) key,
      ]..sort();
    }

    /// Everything an upload can leave behind for [user].
    Future<JsonObject> footprint(String user) async {
      final counts = (await harness.oauth.query(
        '''
SELECT
  (SELECT count(*) FROM public.image WHERE author_id = @user)::int AS images,
  (SELECT count(*) FROM public.post_draft_attachment)::int AS draft_files,
  (SELECT count(*) FROM public.beacon_room_message_attachment)::int AS message_files
''',
        {'user': user},
      )).single.toColumnMap();
      return {
        ...counts,
        'objects': await liveObjects(),
        'usage': await usage(user),
      };
    }

    JsonObject attachmentOf(http.Response response) {
      final output = readToolOutput(response);
      final attachment = output['attachment'];
      expect(attachment, isA<JsonObject>(), reason: response.body);
      final row = attachment! as JsonObject;
      expect(
        row['id'],
        allOf(isA<String>(), isNotEmpty),
        reason: response.body,
      );
      return row;
    }

    Future<JsonObject> attachToDraft(
      String post,
      JsonObject file, {
      String operation = 'attach-plan',
      String? token,
    }) async => attachmentOf(
      await call(token ?? authorToken, postAttachTool, {
        'operation_id': operation,
        'post_id': post,
        'file': file,
      }),
    );

    Future<http.Response> attachToMessage(
      String beaconId,
      String messageId,
      JsonObject file, {
      String operation = 'attach-file',
      String? token,
    }) => call(token ?? authorToken, messageAttachTool, {
      'operation_id': operation,
      'request_id': beaconId,
      'message_id': messageId,
      'file': file,
    });

    Future<http.Response> read(String token, String attachmentId) =>
        call(token, attachmentReadTool, {'attachment_id': attachmentId});

    Future<JsonObject> discussionItem(
      String token,
      String beaconId,
      String messageId,
    ) async {
      final items = jsonRows(
        readToolOutput(
          await call(token, _discussionRead, {
            'request_id': beaconId,
            'scope': 'discussion',
            'message_id': messageId,
          }),
        )['items'],
      );
      return items.singleWhere(
        (item) => item['id'] == messageId,
        orElse: () => fail('No message $messageId in $items'),
      );
    }

    group('Post draft attachments', () {
      test(
        'an author attaches a file to a Post draft, the app lists it after earlier files, and publishing delivers it',
        () async {
          final post = await seedDraft();
          final earlier = await getIt<PostCase>().addDraftAttachment(
            authorId: author,
            beaconId: post,
            bytes: Stream.value(_png),
            filename: 'cover.png',
            mimeType: 'image/png',
          );
          final added = await attachToDraft(post, _file(_pdf));
          expect(added['fileName'], 'plan.pdf');
          expect(added['mime'], 'application/pdf');
          expect(added['sizeBytes'], _pdf.length);
          expect(await draftIds(post), [earlier, added['id']]);

          final published = await call(authorToken, _publishTool, {
            'operation_id': 'publish-with-plan',
            'post_id': post,
            'body': 'Bring the route map',
            'recipient_ids': [member],
          });
          final root = readToolOutput(published)['root_message_id'];
          expect(root, isA<String>(), reason: published.body);
          final memberToken = await grant(member, _writerScopes);
          final item = await discussionItem(memberToken, post, root! as String);
          final files = jsonRows(item['attachments']);
          expect(
            files,
            contains(
              allOf(
                containsPair('fileName', readText('plan.pdf', by: 'other')),
                containsPair('mime', 'application/pdf'),
                containsPair('sizeBytes', _pdf.length),
              ),
            ),
          );
          expect(files, hasLength(2));
        },
      );

      test(
        'removing a draft attachment drops it from the app draft and releases its stored file; a repeat or foreign id looks unknown',
        () async {
          final post = await seedDraft();
          final other = await seedDraft();
          final before = await liveObjects();
          final added = await attachToDraft(post, _file(_pdf));
          final kept = await attachToDraft(
            other,
            _file(_text, name: 'notes.txt', mime: 'text/plain'),
            operation: 'attach-other',
          );
          expect(await liveObjects(), hasLength(before.length + 2));

          final removed = await call(authorToken, postDetachTool, {
            'operation_id': 'remove-plan',
            'post_id': post,
            'attachment_id': added['id'],
          });
          readToolOutput(removed);
          expect(await draftIds(post), isEmpty);
          expect(
            await liveObjects(),
            hasLength(before.length + 1),
            reason: 'the removed file leaves storage',
          );
          expect(storage.removed, isNotEmpty);

          Future<Object?> refusal(
            String operation,
            String attachmentId,
          ) async => _refusalShape(
            await call(authorToken, postDetachTool, {
              'operation_id': operation,
              'post_id': post,
              'attachment_id': attachmentId,
            }),
          );
          final unknown = await refusal('remove-unknown', generateId('A'));
          final snapshot = await footprint(author);
          expect(
            await refusal('remove-again', added['id']! as String),
            unknown,
          );
          expect(
            await refusal('remove-foreign', kept['id']! as String),
            unknown,
          );
          expect(await draftIds(other), [kept['id']]);
          expect(await footprint(author), snapshot);
        },
      );
    });

    group('Message attachments', () {
      test(
        'an author attaches a file to their Discussion message and another participant reads its metadata',
        () async {
          final messageId = await message(request, 'Route for Saturday');
          final added = attachmentOf(
            await attachToMessage(request, messageId, _file(_pdf)),
          );
          expect(added['fileName'], 'plan.pdf');
          expect(added['mime'], 'application/pdf');
          expect(added['sizeBytes'], _pdf.length);
          expect(await messageAttachmentIds(messageId), [added['id']]);

          final appRows = await getIt<BeaconRoomCase>().listMessages(
            beaconId: request,
            userId: member,
          );
          final appRow = appRows.singleWhere((row) => row['id'] == messageId);
          final appFiles = jsonRows(
            jsonDecode(appRow['attachmentsJson']! as String),
          );
          expect(appFiles.map((file) => file['id']), [added['id']]);

          final memberToken = await grant(member, _writerScopes);
          final item = await discussionItem(memberToken, request, messageId);
          final files = jsonRows(item['attachments']);
          expect(files, hasLength(1));
          for (final key in ['id', 'mime', 'sizeBytes']) {
            expect(files.single[key], added[key], reason: key);
          }
          expect(
            files.single['fileName'],
            readText(added['fileName']! as String, by: 'other'),
          );
        },
      );

      test(
        'an author attaches a file to their Post Chat message and the addressee sees it',
        () async {
          final post = await seedPublishedPost();
          final messageId = await message(post, 'Here is the map');
          final added = attachmentOf(
            await attachToMessage(post, messageId, _file(_pdf)),
          );
          expect(added['fileName'], 'plan.pdf');
          expect(added['mime'], 'application/pdf');
          expect(added['sizeBytes'], _pdf.length);
          expect(await messageAttachmentIds(messageId), [added['id']]);
          final memberToken = await grant(member, _writerScopes);
          final item = await discussionItem(memberToken, post, messageId);
          final files = jsonRows(item['attachments']);
          expect(files, hasLength(1));
          for (final key in ['id', 'mime', 'sizeBytes']) {
            expect(files.single[key], added[key], reason: key);
          }
          expect(
            files.single['fileName'],
            readText(added['fileName']! as String, by: 'other'),
          );
        },
      );
    });

    group('Bounds, quota and orphan cleanup', () {
      late String post;
      late String messageId;

      setUp(() async {
        post = await seedDraft();
        messageId = await message(request, 'Files go here');
      });

      Future<void> expectRefusedWithoutTrace(
        Future<http.Response> Function() attempt, {
        String? code,
      }) async {
        await expectListed(authorToken, postAttachTool);
        await expectListed(authorToken, messageAttachTool);
        final before = await footprint(author);
        final response = await attempt();
        final shape = _refusalShape(response);
        if (code != null) {
          expect(shape, containsPair('code', code), reason: response.body);
        }
        expect(await footprint(author), before, reason: response.body);
      }

      test(
        'content of exactly 10 MiB is accepted on a draft and a message',
        () async {
          final atLimit = Uint8List(kMaxRoomMessageAttachmentBytes);
          final draft = await attachToDraft(
            post,
            _file(atLimit, name: 'big.bin', mime: 'application/octet-stream'),
            operation: 'draft-at-limit',
          );
          expect(draft['sizeBytes'], kMaxRoomMessageAttachmentBytes);
          expect(await draftIds(post), [draft['id']]);
          final added = attachmentOf(
            await attachToMessage(
              request,
              messageId,
              _file(atLimit, name: 'big.bin', mime: 'application/octet-stream'),
              operation: 'msg-at-limit',
            ),
          );
          expect(added['sizeBytes'], kMaxRoomMessageAttachmentBytes);
          expect(await messageAttachmentIds(messageId), [added['id']]);
        },
      );

      for (final (label, file, code) in [
        (
          'content one byte over the 10 MiB attachment limit',
          () => _file(Uint8List(kMaxRoomMessageAttachmentBytes + 1)),
          'attachment_too_large',
        ),
        ('empty content', () => _file(Uint8List(0)), 'attachment_empty'),
      ]) {
        test(
          '$label is refused on a draft and a message, leaving nothing behind',
          () async {
            await expectRefusedWithoutTrace(
              () => call(authorToken, postAttachTool, {
                'operation_id': 'draft-bound',
                'post_id': post,
                'file': file(),
              }),
              code: code,
            );
            expect(await draftIds(post), isEmpty);
            await expectRefusedWithoutTrace(
              () => attachToMessage(
                request,
                messageId,
                file(),
                operation: 'msg-bound',
              ),
              code: code,
            );
            expect(await messageAttachmentIds(messageId), isEmpty);
          },
        );
      }

      test(
        'a tenth attachment on a draft or a message is accepted and an eleventh is refused without storing anything',
        () async {
          for (var i = 0; i < kMaxRoomMessageAttachments - 1; i++) {
            await harness.oauth.query(
              '''
INSERT INTO public.post_draft_attachment
  (beacon_id, kind, file_url, mime, size_bytes, file_name, position)
VALUES (@post, @kind, @key, 'application/pdf', 10, @name, @i)
''',
              {
                'post': post,
                'kind': BeaconRoomMessageAttachmentKind.file,
                'key': 'room_attachments/seed-draft-$i',
                'name': 'seed-$i.pdf',
                'i': i,
              },
            );
            await harness.oauth.query(
              '''
INSERT INTO public.beacon_room_message_attachment
  (id, message_id, kind, file_url, mime, size_bytes, position, file_name)
VALUES (@id, @message, @kind, @key, 'application/pdf', 10, @i, @name)
''',
              {
                'id': generateId('A'),
                'message': messageId,
                'kind': BeaconRoomMessageAttachmentKind.file,
                'key': 'room_attachments/seed-message-$i',
                'name': 'seed-$i.pdf',
                'i': i,
              },
            );
          }
          final tenthDraft = await attachToDraft(
            post,
            _file(_pdf),
            operation: 'draft-tenth',
          );
          final tenthMessage = attachmentOf(
            await attachToMessage(
              request,
              messageId,
              _file(_pdf),
              operation: 'message-tenth',
            ),
          );
          expect(await draftIds(post), hasLength(kMaxRoomMessageAttachments));
          expect((await draftIds(post)).last, tenthDraft['id']);
          expect(
            await messageAttachmentIds(messageId),
            hasLength(kMaxRoomMessageAttachments),
          );
          expect(
            (await messageAttachmentIds(messageId)).last,
            tenthMessage['id'],
          );

          await expectRefusedWithoutTrace(
            () => call(authorToken, postAttachTool, {
              'operation_id': 'draft-eleventh',
              'post_id': post,
              'file': _file(_pdf),
            }),
            code: 'attachment_limit_reached',
          );
          await expectRefusedWithoutTrace(
            () => attachToMessage(
              request,
              messageId,
              _file(_pdf),
              operation: 'message-eleventh',
            ),
            code: 'attachment_limit_reached',
          );
          expect(await draftIds(post), hasLength(kMaxRoomMessageAttachments));
          expect(
            await messageAttachmentIds(messageId),
            hasLength(kMaxRoomMessageAttachments),
          );
        },
      );

      test(
        'an upload that lands exactly on the daily cap is accepted and the next byte over it is rate limited and charges nothing',
        () async {
          final cap = getIt<Env>().uploadDailyCapBytes;
          await seedUsage(author, cap - _pdf.length);
          final atCap = await attachToDraft(
            post,
            _file(_pdf),
            operation: 'draft-at-cap',
          );
          expect(await draftIds(post), [atCap['id']]);
          expect(await usage(author), cap);

          await seedUsage(author, cap - _pdf.length + 1);
          await expectRefusedWithoutTrace(
            () => call(authorToken, postAttachTool, {
              'operation_id': 'draft-over-cap',
              'post_id': post,
              'file': _file(_pdf),
            }),
            code: 'rate_limited',
          );
          await expectRefusedWithoutTrace(
            () => attachToMessage(
              request,
              messageId,
              _file(_png, name: 'map.png', mime: 'image/png'),
              operation: 'message-over-cap',
            ),
            code: 'rate_limited',
          );
          expect(await draftIds(post), [atCap['id']]);
          expect(await messageAttachmentIds(messageId), isEmpty);
          expect(await usage(author), cap - _pdf.length + 1);
        },
      );

      for (final (label, bytes, name, mime) in [
        ('a file', _pdf, 'plan.pdf', 'application/pdf'),
        ('an image', _png, 'map.png', 'image/png'),
      ]) {
        test(
          'a draft published while $label uploads keeps no attachment, object or quota charge',
          () async {
            await expectListed(authorToken, postAttachTool);
            final before = await footprint(author);
            storage.onPut = () async {
              storage.onPut = null;
              await harness.oauth.query(
                'UPDATE public.beacon SET status = 0, published_at = now() '
                'WHERE id = @id',
                {'id': post},
              );
            };
            final response = await call(authorToken, postAttachTool, {
              'operation_id': 'race-${name.split('.').first}',
              'post_id': post,
              'file': _file(bytes, name: name, mime: mime),
            });
            expect(
              _refusalShape(response),
              containsPair('code', 'post_unavailable'),
              reason: response.body,
            );
            expect(
              storage.puts,
              isNotEmpty,
              reason: 'the upload reached storage',
            );
            expect(await draftIds(post), isEmpty);
            expect(await footprint(author), before, reason: response.body);
          },
        );
      }
    });

    group('Content type', () {
      test(
        'PNG bytes declared as a PDF are stored, listed and returned as image/png',
        () async {
          final post = await seedDraft();
          final draft = await attachToDraft(
            post,
            _file(_png, name: 'x.pdf'),
          );
          expect(draft['mime'], 'image/png');
          expect(draft['sizeBytes'], _png.length);
          final appDraft =
              (await getIt<BeaconRepositoryPort>().postDraftAttachments(
                post,
              )).single;
          expect(appDraft.id, draft['id']);
          expect(appDraft.upload.mime, 'image/png');

          final messageId = await message(request, 'A photo');
          final added = attachmentOf(
            await attachToMessage(
              request,
              messageId,
              _file(_png, name: 'x.pdf'),
            ),
          );
          expect(added['mime'], 'image/png');
          final memberToken = await grant(member, _writerScopes);
          final item = await discussionItem(memberToken, request, messageId);
          expect(jsonRows(item['attachments']).single['mime'], 'image/png');
          final output = readToolOutput(
            await read(memberToken, added['id']! as String),
          );
          expect(
            (output['attachment']! as JsonObject)['mime'],
            'image/png',
          );
          expect(base64Decode(output['base64']! as String), _png);
        },
      );

      test(
        'non-image bytes declared as image/png are stored, listed and returned under one non-image type',
        () async {
          Matcher nonImage(String where) => allOf(
            isA<String>(),
            isNotEmpty,
            isNot(startsWith('image/')),
          );
          final post = await seedDraft();
          final draft = await attachToDraft(
            post,
            _file(_text, name: 'note.png', mime: 'image/png'),
          );
          expect(draft['mime'], nonImage('draft result'));
          final appDraft =
              (await getIt<BeaconRepositoryPort>().postDraftAttachments(
                post,
              )).single;
          expect(appDraft.upload.mime, draft['mime']);
          final draftRead = readToolOutput(
            await read(authorToken, draft['id']! as String),
          );
          expect(
            (draftRead['attachment']! as JsonObject)['mime'],
            draft['mime'],
          );
          expect(base64Decode(draftRead['base64']! as String), _text);

          final messageId = await message(request, 'A note');
          final added = attachmentOf(
            await attachToMessage(
              request,
              messageId,
              _file(_text, name: 'note.png', mime: 'image/png'),
            ),
          );
          expect(added['mime'], nonImage('message result'));
          final memberToken = await grant(member, _writerScopes);
          final item = await discussionItem(memberToken, request, messageId);
          expect(jsonRows(item['attachments']).single['mime'], added['mime']);
          final output = readToolOutput(
            await read(memberToken, added['id']! as String),
          );
          expect((output['attachment']! as JsonObject)['mime'], added['mime']);
          expect(base64Decode(output['base64']! as String), _text);
        },
      );
    });

    group('Ownership', () {
      test(
        "another user cannot add to or remove from the author's draft or attach to the author's message",
        () async {
          final post = await seedDraft();
          final existing = await attachToDraft(post, _file(_pdf));
          final messageId = await message(request, 'Only mine');
          final memberToken = await grant(member, _writerScopes);
          await expectListed(memberToken, postAttachTool);
          final before = await footprint(author);
          final memberBefore = await footprint(member);

          _refusalShape(
            await call(memberToken, postAttachTool, {
              'operation_id': 'foreign-add',
              'post_id': post,
              'file': _file(_pdf),
            }),
          );
          _refusalShape(
            await call(memberToken, postDetachTool, {
              'operation_id': 'foreign-remove',
              'post_id': post,
              'attachment_id': existing['id'],
            }),
          );
          _refusalShape(
            await attachToMessage(
              request,
              messageId,
              _file(_pdf),
              operation: 'foreign-attach',
              token: memberToken,
            ),
          );
          expect(await draftIds(post), [existing['id']]);
          expect(await messageAttachmentIds(messageId), isEmpty);
          expect(await footprint(author), before);
          expect(await footprint(member), memberBefore);
        },
      );

      test('a read-only grant is refused every media write', () async {
        final post = await seedDraft();
        final existing = await attachToDraft(post, _file(_pdf));
        final messageId = await message(request, 'Read-only check');
        final readOnly = await grant(author, ['tentura.read']);
        final before = await footprint(author);
        expectMcpScopeDenial(
          await call(readOnly, postAttachTool, {
            'operation_id': 'ro-add',
            'post_id': post,
            'file': _file(_pdf),
          }),
          'requests.write',
        );
        expectMcpScopeDenial(
          await call(readOnly, postDetachTool, {
            'operation_id': 'ro-remove',
            'post_id': post,
            'attachment_id': existing['id'],
          }),
          'requests.write',
        );
        expectMcpScopeDenial(
          await attachToMessage(
            request,
            messageId,
            _file(_pdf),
            operation: 'ro-attach',
            token: readOnly,
          ),
          'discussions.write',
        );
        expect(await draftIds(post), [existing['id']]);
        expect(await messageAttachmentIds(messageId), isEmpty);
        expect(await footprint(author), before);
      });
    });

    group('Replay', () {
      test(
        'repeating a draft upload returns the first attachment and charges once; different content under the same id conflicts',
        () async {
          final post = await seedDraft();
          final objects = (await liveObjects()).length;
          final first = await attachToDraft(
            post,
            _file(_pdf),
            operation: 'once',
          );
          final charged = await usage(author);
          final again = await attachToDraft(
            post,
            _file(_pdf),
            operation: 'once',
          );
          expect(again['id'], first['id']);
          expect(await draftIds(post), [first['id']]);
          expect(await liveObjects(), hasLength(objects + 1));
          expect(await usage(author), charged);
          expect(charged, _pdf.length);

          final conflict = await call(authorToken, postAttachTool, {
            'operation_id': 'once',
            'post_id': post,
            'file': _file(_text, name: 'other.txt', mime: 'text/plain'),
          });
          expect(
            _refusalShape(conflict),
            containsPair('code', 'operation_id_reused'),
          );
          final other = await seedDraft();
          final retarget = await call(authorToken, postAttachTool, {
            'operation_id': 'once',
            'post_id': other,
            'file': _file(_pdf),
          });
          expect(
            _refusalShape(retarget),
            containsPair('code', 'operation_id_reused'),
          );
          expect(await draftIds(post), [first['id']]);
          expect(await draftIds(other), isEmpty);
          expect(await liveObjects(), hasLength(objects + 1));
          expect(await usage(author), charged);
        },
      );

      test(
        'a draft upload that outlives its lease saves nothing, so its retry stores and charges one file',
        () async {
          final post = await seedDraft();
          final before = await footprint(author);
          storage.onPut = () async {
            storage.onPut = null;
            await harness.oauth.query(
              "UPDATE public.agent_operation SET lease_until = now() - interval '1 second' "
              "WHERE operation_id = 'slow'",
            );
          };
          JsonObject arguments() => {
            'operation_id': 'slow',
            'post_id': post,
            'file': _file(_pdf),
          };
          Object? failure;
          try {
            await call(authorToken, postAttachTool, arguments());
          } on Object catch (error) {
            failure = error;
          }
          expect(await draftIds(post), isEmpty, reason: '$failure');
          expect(await footprint(author), before);

          final added = attachmentOf(
            await call(authorToken, postAttachTool, arguments()),
          );
          expect(await draftIds(post), [added['id']]);
          expect(await usage(author), _pdf.length);
        },
      );

      test(
        'a submitted replay value is refused instead of answering with a stored attachment',
        () async {
          final messageId = await message(request, 'Plan attached');
          final added = attachmentOf(
            await attachToMessage(request, messageId, _file(_pdf)),
          );
          final memberToken = await grant(member, _writerScopes);
          final response = await call(memberToken, messageAttachTool, {
            'operation_id': 'forged-replay',
            'request_id': request,
            'message_id': messageId,
            'file': _file(_text, name: 'b.txt', mime: 'text/plain'),
            'replay': {'attachment_id': added['id']},
          });
          _invalid(response);
          expect(response.body, isNot(contains('plan.pdf')));
          expect(await messageAttachmentIds(messageId), [added['id']]);
        },
      );

      test(
        'repeating a message attachment returns the first attachment and stores one row',
        () async {
          final messageId = await message(request, 'Once only');
          final first = attachmentOf(
            await attachToMessage(
              request,
              messageId,
              _file(_pdf),
              operation: 'm-once',
            ),
          );
          final again = attachmentOf(
            await attachToMessage(
              request,
              messageId,
              _file(_pdf),
              operation: 'm-once',
            ),
          );
          expect(again['id'], first['id']);
          expect(await messageAttachmentIds(messageId), [first['id']]);
          expect(await usage(author), _pdf.length);
          expect(
            _refusalShape(
              await attachToMessage(
                request,
                messageId,
                _file(_text, name: 'b.txt', mime: 'text/plain'),
                operation: 'm-once',
              ),
            ),
            containsPair('code', 'operation_id_reused'),
          );
          final otherMessage = await message(request, 'Another one');
          expect(
            _refusalShape(
              await attachToMessage(
                request,
                otherMessage,
                _file(_pdf),
                operation: 'm-once',
              ),
            ),
            containsPair('code', 'operation_id_reused'),
          );
          expect(await messageAttachmentIds(messageId), [first['id']]);
          expect(await messageAttachmentIds(otherMessage), isEmpty);
          expect(await usage(author), _pdf.length);
        },
      );

      test(
        'repeating a draft removal returns the first result and changes nothing; the same id for another removal conflicts',
        () async {
          final post = await seedDraft();
          final gone = await attachToDraft(post, _file(_pdf));
          final kept = await attachToDraft(
            post,
            _file(_png, name: 'map.png', mime: 'image/png'),
            operation: 'attach-map',
          );
          Future<http.Response> remove(String attachmentId, {String? on}) =>
              call(authorToken, postDetachTool, {
                'operation_id': 'remove-once',
                'post_id': on ?? post,
                'attachment_id': attachmentId,
              });

          final first = readToolOutput(await remove(gone['id']! as String));
          expect(await draftIds(post), [kept['id']]);
          final snapshot = await footprint(author);
          final removedObjects = List.of(storage.removed);

          final again = readToolOutput(await remove(gone['id']! as String));
          expect(again, first, reason: 'a replay returns the first result');
          expect(await draftIds(post), [kept['id']]);
          expect(await footprint(author), snapshot);
          expect(storage.removed, removedObjects);

          expect(
            _refusalShape(await remove(kept['id']! as String)),
            containsPair('code', 'operation_id_reused'),
          );
          final other = await seedDraft();
          expect(
            _refusalShape(await remove(gone['id']! as String, on: other)),
            containsPair('code', 'operation_id_reused'),
          );
          expect(await draftIds(post), [kept['id']]);
          expect(await footprint(author), snapshot);
          expect(storage.removed, removedObjects);
        },
      );
    });

    group('Metadata and content retrieval', () {
      Future<void> address(String beaconId, String viewer) =>
          harness.oauth.query(
            '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES (@id, @author, @viewer)
''',
            {'id': beaconId, 'author': author, 'viewer': viewer},
          );

      /// A file on an author's message in the Request's Questions.
      Future<String> seedQuestionFile() async {
        final lobby = generateId('C');
        await harness.oauth.query(
          '''
INSERT INTO public.coordination_item
  (id, beacon_id, kind, status, title, body, creator_id, published, published_at, source, ordering)
VALUES (@lobby, @id, @kind, 0, 'Questions', '', @author, true, now(), 0, 0)
''',
          {
            'lobby': lobby,
            'id': request,
            'author': author,
            'kind': CoordinationItemKind.lobby.smallintValue,
          },
        );
        final question = generateId('M');
        await harness.oauth.query(
          '''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body, thread_item_id)
VALUES (@id, @beacon, @author, 'Question with a file', @lobby)
''',
          {'id': question, 'beacon': request, 'author': author, 'lobby': lobby},
        );
        const questionKey = 'room_attachments/question-file';
        storage.objects[questionKey] = _pdf;
        final questionFile = generateId('A');
        await harness.oauth.query(
          '''
INSERT INTO public.beacon_room_message_attachment
  (id, message_id, kind, file_url, mime, size_bytes, position, file_name)
VALUES (@id, @message, @kind, @key, 'application/pdf', @size, 0, 'question.pdf')
''',
          {
            'id': questionFile,
            'message': question,
            'kind': BeaconRoomMessageAttachmentKind.file,
            'key': questionKey,
            'size': _pdf.length,
          },
        );
        return questionFile;
      }

      void expectLooksUnknown(
        http.Response response,
        Object? unknown,
        String label,
      ) {
        expect(_invalid(response), unknown, reason: label);
        for (final leak in ['plan.pdf', 'question.pdf', '"sizeBytes"']) {
          expect(response.body, isNot(contains(leak)), reason: label);
        }
      }

      test(
        'a participant gets the metadata and exact bytes of a message attachment in a Request and a Post Chat',
        () async {
          final messageId = await message(request, 'Plan attached');
          final added = attachmentOf(
            await attachToMessage(request, messageId, _file(_pdf)),
          );
          final memberToken = await grant(member, _readerScopes);
          final output = readToolOutput(
            await read(memberToken, added['id']! as String),
          );
          final meta = output['attachment']! as JsonObject;
          for (final key in ['id', 'mime', 'sizeBytes']) {
            expect(meta[key], added[key], reason: key);
          }
          expect(
            meta['fileName'],
            readText(added['fileName']! as String, by: 'other'),
          );
          expect(base64Decode(output['base64']! as String), _pdf);

          final shared = await seedPublishedPost();
          final postMessage = await message(shared, 'Map for recipients');
          final postFile = attachmentOf(
            await attachToMessage(
              shared,
              postMessage,
              _file(_png, name: 'map.png', mime: 'image/png'),
              operation: 'post-file',
            ),
          );
          final postRead = readToolOutput(
            await read(memberToken, postFile['id']! as String),
          );
          expect(
            (postRead['attachment']! as JsonObject)['fileName'],
            readText('map.png', by: 'other'),
          );
          expect(base64Decode(postRead['base64']! as String), _png);
        },
      );

      test(
        "without discussions.read a file on another member's message looks unknown and fetches nothing; the author's own stays readable",
        () async {
          final messageId = await message(request, 'Plan attached');
          final added = attachmentOf(
            await attachToMessage(request, messageId, _file(_pdf)),
          );
          final id = added['id']! as String;
          final memberToken = await grant(member, ['tentura.read']);
          final ownToken = await grant(author, ['tentura.read']);
          final unknown = _invalid(await read(memberToken, generateId('A')));
          storage.gets.clear();
          expectLooksUnknown(
            await read(memberToken, id),
            unknown,
            'no permission to read messages',
          );
          expect(storage.gets, isEmpty);
          final own = readToolOutput(await read(ownToken, id));
          expect(base64Decode(own['base64']! as String), _pdf);
        },
      );

      test(
        "a Post draft's author gets the metadata and exact bytes of its attachments",
        () async {
          final post = await seedDraft();
          final file = await attachToDraft(
            post,
            _file(_pdf, name: 'draft-plan.pdf'),
          );
          final image = await attachToDraft(
            post,
            _file(_png, name: 'cover.png', mime: 'image/png'),
            operation: 'attach-cover',
          );
          final readOnly = await grant(author, ['tentura.read']);
          for (final (added, bytes) in [(file, _pdf), (image, _png)]) {
            final output = readToolOutput(
              await read(readOnly, added['id']! as String),
            );
            final meta = output['attachment']! as JsonObject;
            for (final key in ['id', 'mime', 'sizeBytes']) {
              expect(meta[key], added[key], reason: key);
            }
            expect(
              meta['fileName'],
              readText(added['fileName']! as String, by: 'self'),
            );
            expect(base64Decode(output['base64']! as String), bytes);
          }
        },
      );

      test(
        'a Questions attachment is readable by a viewer Questions admits and looks unknown to one it shuts out',
        () async {
          final questionFile = await seedQuestionFile();
          final messageId = await message(request, 'Members only');
          final discussionFile = attachmentOf(
            await attachToMessage(request, messageId, _file(_pdf)),
          );
          // Both viewers are addressed but not admitted to the room; the
          // author blocked the second, which shuts Questions for them only.
          final allowed = await people.createUser('Sam Rivera');
          final shut = await people.createUser('Kit Novak');
          await address(request, allowed);
          await address(request, shut);
          await harness.oauth.query(
            '''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@author, @viewer, @author)
''',
            {'author': author, 'viewer': shut},
          );
          final allowedToken = await grant(allowed, _readerScopes);
          final shutToken = await grant(shut, _readerScopes);

          final output = readToolOutput(await read(allowedToken, questionFile));
          expect(
            (output['attachment']! as JsonObject)['fileName'],
            readText('question.pdf', by: 'other'),
          );
          expect(base64Decode(output['base64']! as String), _pdf);

          storage.gets.clear();
          final unknown = _invalid(await read(shutToken, generateId('A')));
          expectLooksUnknown(
            await read(shutToken, questionFile),
            unknown,
            'Questions shut to the viewer',
          );
          final allowedUnknown = _invalid(
            await read(allowedToken, generateId('A')),
          );
          expectLooksUnknown(
            await read(allowedToken, discussionFile['id']! as String),
            allowedUnknown,
            'Questions access does not open the Discussion',
          );
          expect(
            storage.gets,
            isEmpty,
            reason: 'a refused read fetches no bytes',
          );
        },
      );

      test(
        'an inaccessible Request, an unaddressed Post, a foreign draft and an unknown id all look the same and fetch nothing',
        () async {
          final messageId = await message(request, 'Plan attached');
          final added = attachmentOf(
            await attachToMessage(request, messageId, _file(_pdf)),
          );
          final post = await seedDraft();
          final draftFile = await attachToDraft(
            post,
            _file(_pdf, name: 'secret-plan.pdf'),
            operation: 'draft-secret',
          );
          final shared = await seedPublishedPost();
          final postMessage = await message(shared, 'Map for recipients');
          final postFile = attachmentOf(
            await attachToMessage(
              shared,
              postMessage,
              _file(_pdf, name: 'post-plan.pdf'),
              operation: 'post-file',
            ),
          );
          final memberToken = await grant(member, _readerScopes);
          final outsiderToken = await grant(outsider, _readerScopes);
          final unknown = _invalid(await read(outsiderToken, generateId('A')));
          final memberUnknown = _invalid(
            await read(memberToken, generateId('A')),
          );
          expect(memberUnknown, unknown);

          storage.gets.clear();
          for (final (label, token, id) in [
            ('a Request the viewer cannot access', outsiderToken, added['id']),
            (
              'a Post the viewer is not addressed',
              outsiderToken,
              postFile['id'],
            ),
            ("another author's Post draft", memberToken, draftFile['id']),
            ("another author's Post draft", outsiderToken, draftFile['id']),
          ]) {
            expectLooksUnknown(
              await read(token, id! as String),
              unknown,
              label,
            );
          }
          expect(
            storage.gets,
            isEmpty,
            reason: 'a refused read fetches no bytes',
          );
        },
      );
    });

    group('Revoked download', () {
      test(
        'a retrieval that worked fails like an unknown id once room access is revoked',
        () async {
          final messageId = await message(request, 'Plan');
          final added = attachmentOf(
            await attachToMessage(request, messageId, _file(_pdf)),
          );
          final memberToken = await grant(member, _readerScopes);
          final unknown = _invalid(await read(memberToken, generateId('A')));
          readToolOutput(await read(memberToken, added['id']! as String));
          await harness.oauth.query(
            '''
UPDATE public.beacon_participant SET room_access = @none
WHERE beacon_id = @id AND user_id = @member
''',
            {'id': request, 'member': member, 'none': RoomAccessBits.none},
          );
          expect(
            _invalid(await read(memberToken, added['id']! as String)),
            unknown,
          );
        },
      );

      test(
        'a retrieval that worked fails like an unknown id once the reader is no longer addressed',
        () async {
          final post = await seedPublishedPost();
          final messageId = await message(post, 'Map for the Post');
          final added = attachmentOf(
            await attachToMessage(post, messageId, _file(_pdf)),
          );
          final memberToken = await grant(member, _readerScopes);
          final unknown = _invalid(await read(memberToken, generateId('A')));
          readToolOutput(await read(memberToken, added['id']! as String));
          await harness.oauth.query(
            '''
UPDATE public.beacon_forward_edge SET cancelled_at = now()
WHERE beacon_id = @id AND recipient_id = @member
''',
            {'id': post, 'member': member},
          );
          expect(
            _invalid(await read(memberToken, added['id']! as String)),
            unknown,
          );
        },
      );

      test(
        'a retrieval that worked fails like an unknown id once the message is deleted',
        () async {
          final messageId = await message(request, 'Soon gone');
          final added = attachmentOf(
            await attachToMessage(request, messageId, _file(_pdf)),
          );
          final memberToken = await grant(member, _readerScopes);
          final unknown = _invalid(await read(memberToken, generateId('A')));
          readToolOutput(await read(memberToken, added['id']! as String));
          await getIt<BeaconRoomCase>().deleteMessage(
            beaconId: request,
            messageId: messageId,
            userId: author,
          );
          expect(
            _invalid(await read(memberToken, added['id']! as String)),
            unknown,
          );
        },
      );
    });

    group('Hostile filenames and URLs', () {
      const hostile = '../../etc/passwd\r\n"evil.pdf';

      test(
        'a hostile filename is stored and returned as its safe display name',
        () async {
          final safe = attachmentDisplayName(hostile);
          final post = await seedDraft();
          final draft = await attachToDraft(
            post,
            _file(_pdf, name: hostile),
          );
          final messageId = await message(request, 'Odd name');
          final added = attachmentOf(
            await attachToMessage(
              request,
              messageId,
              _file(_pdf, name: hostile),
            ),
          );
          final stored =
              (await getIt<BeaconRepositoryPort>().postDraftAttachments(
                post,
              )).single.upload.displayName;
          final fetched = readToolOutput(
            await call(authorToken, attachmentReadTool, {
              'attachment_id': added['id'],
            }),
          );
          for (final name in [
            draft['fileName'],
            added['fileName'],
            stored,
            ((fetched['attachment']! as JsonObject)['fileName']!
                as JsonObject)['text'],
          ]) {
            expect(name, allOf(isA<String>(), isNotEmpty, safe));
            expect(name, isNot(matches(RegExp(r'[/\\"\x00-\x1F\x7F]'))));
          }
        },
      );

      test(
        'a URL, storage key or image path instead of content or an attachment id is invalid and fetches nothing',
        () async {
          final post = await seedDraft();
          final messageId = await message(request, 'No remote files');
          final seeded = attachmentOf(
            await attachToMessage(request, messageId, _file(_pdf)),
          );
          storage.gets.clear();
          final keys = storage.objects.keys.toList();
          expect(keys, isNotEmpty);
          final references = [
            'https://${getIt<Env>().kS3Endpoint.isEmpty ? 'minio.example' : getIt<Env>().kS3Endpoint}/bucket/${keys.first}',
            keys.first,
            '/api/v2/images/$author/${generateId('I')}.jpg',
            'https://tentura.test/api/v2/room-attachments/${seeded['id']}',
          ];
          for (final reference in references) {
            for (final file in [
              {
                'name': 'remote.pdf',
                'mime_type': 'application/pdf',
                'url': reference,
              },
              {
                'name': 'remote.pdf',
                'mime_type': 'application/pdf',
                'storage_key': reference,
              },
            ]) {
              _invalid(
                await call(authorToken, postAttachTool, {
                  'operation_id': 'remote-draft',
                  'post_id': post,
                  'file': file,
                }),
              );
              _invalid(
                await attachToMessage(
                  request,
                  messageId,
                  file,
                  operation: 'remote-message',
                ),
              );
            }
            _invalid(await read(authorToken, reference));
          }
          expect(
            storage.gets,
            isEmpty,
            reason: 'nothing was fetched by reference',
          );
          expect(await draftIds(post), isEmpty);
          expect(await messageAttachmentIds(messageId), [seeded['id']]);
        },
      );
    });

    test(
      'no result, error, tool schema or operation log exposes storage keys, URLs, tokens or cookies',
      () async {
        final post = await seedDraft();
        final messageId = await message(request, 'Exposure check');
        final bodies = <String>[];
        Future<http.Response> keep(Future<http.Response> response) async {
          final value = await response;
          bodies.add(value.body);
          return value;
        }

        final draft = attachmentOf(
          await keep(
            call(authorToken, postAttachTool, {
              'operation_id': 'expose-draft',
              'post_id': post,
              'file': _file(_png, name: 'map.png', mime: 'image/png'),
            }),
          ),
        );
        final added = attachmentOf(
          await keep(attachToMessage(request, messageId, _file(_pdf))),
        );
        final contentResponse = await keep(
          read(authorToken, added['id']! as String),
        );
        readToolOutput(contentResponse);
        await keep(read(authorToken, generateId('A')));
        await keep(
          call(authorToken, postDetachTool, {
            'operation_id': 'expose-remove',
            'post_id': post,
            'attachment_id': draft['id'],
          }),
        );
        await keep(
          call(authorToken, postDetachTool, {
            'operation_id': 'expose-remove-again',
            'post_id': post,
            'attachment_id': draft['id'],
          }),
        );
        final listed = listedMcpTools(
          await listMcpTools(harness.probe, authorToken),
        ).where((tool) => _mediaTools.contains(tool['name'])).toList();
        expect(listed, hasLength(_mediaTools.length));
        bodies.add(jsonEncode(listed));
        final log = [
          for (final row in await harness.oauth.query(
            '''
SELECT to_jsonb(o)::text FROM public.agent_operation o
JOIN public.agent_grant g ON g.id = o.grant_id
WHERE g.user_id = @author
''',
            {'author': author},
          ))
            row.single! as String,
        ];
        expect(log, isNotEmpty, reason: 'media writes are logged');

        final env = getIt<Env>();
        final secrets = [
          ...storage.objects.keys,
          ...storage.removed,
          ...storage.puts,
          'room_attachments/',
          'images/$author/',
          if (env.kS3Endpoint.isNotEmpty) env.kS3Endpoint,
          if (env.kS3Bucket.isNotEmpty) '/${env.kS3Bucket}/',
          if (env.kS3AccessKey.isNotEmpty) env.kS3AccessKey,
          'X-Amz-',
          'Bearer ',
          authorToken,
        ];
        final patterns = [
          RegExp(r'eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}'),
          RegExp('cookie', caseSensitive: false),
          RegExp('file_?url', caseSensitive: false),
          RegExp('storage_?(key|path)', caseSensitive: false),
        ];
        final pdfContent = base64Encode(_pdf);
        for (final text in [...bodies, ...log]) {
          for (final secret in secrets.toSet()) {
            expect(text, isNot(contains(secret)), reason: secret);
          }
          for (final pattern in patterns) {
            expect(text, isNot(matches(pattern)), reason: pattern.pattern);
          }
          if (text != contentResponse.body) {
            expect(
              text,
              isNot(contains(pdfContent)),
              reason: 'bytes appear only in the authorized retrieval result',
            );
          }
        }
      },
    );

    test(
      'tools/list advertises each media tool only under its scope',
      () async {
        Future<Iterable<Object?>> names(List<String> scopes) async =>
            listedMcpToolNames(
              await listMcpTools(harness.probe, await grant(outsider, scopes)),
            );
        expect(
          await names(['requests.write']),
          allOf(
            contains(postAttachTool),
            contains(postDetachTool),
            isNot(contains(messageAttachTool)),
          ),
        );
        expect(
          await names(['discussions.write']),
          allOf(contains(messageAttachTool), isNot(contains(postAttachTool))),
        );
        expect(
          await names(['tentura.read']),
          allOf(
            contains(attachmentReadTool),
            isNot(contains(postAttachTool)),
            isNot(contains(postDetachTool)),
            isNot(contains(messageAttachTool)),
          ),
        );
      },
    );

    test(
      'production tools/list keeps every earlier tool schema as frozen and serves the media schemas',
      () async {
        final frozen =
            (jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
                    as JsonObject)['tools']!
                as JsonObject;
        final live = {
          for (final entry in listedMcpTools(
            await listMcpTools(harness.probe, authorToken),
          ))
            entry['name']: entry,
        };
        expect(live.keys, containsAll(_mediaTools));
        for (final MapEntry(key: name, value: tool) in live.entries) {
          final snapshot = frozen[name];
          expect(snapshot, isA<JsonObject>(), reason: '$name is not frozen');
          for (final field in ['inputSchema', 'outputSchema']) {
            expect(
              tool[field],
              (snapshot! as JsonObject)[field],
              reason: '$name $field',
            );
          }
        }
      },
    );
  });
}

Future<void> _admit(McpPgFixture harness, String request, String user) =>
    harness.oauth.query(
      '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES (@id, @user, @role, @access)
''',
      {
        'id': request,
        'user': user,
        'role': BeaconParticipantRoleBits.helper,
        'access': RoomAccessBits.admitted,
      },
    );

/// A refusal of a registered tool: either a JSON-RPC error other than an
/// unknown tool, or a tool error result with a machine-readable code.
/// Returns what the caller sees, for comparing two refusals.
Object? _refusalShape(http.Response response) {
  expect(response.statusCode, 200, reason: response.body);
  final envelope = jsonDecode(response.body) as JsonObject;
  final error = envelope['error'];
  if (error != null) {
    expect(
      jsonEncode(error),
      isNot(
        matches(RegExp('unknown tool|tool not found', caseSensitive: false)),
      ),
      reason: response.body,
    );
    return error;
  }
  final result = requireResult(response);
  expect(result['isError'], isTrue, reason: response.body);
  final refusal = result['structuredContent'];
  expect(refusal, isA<JsonObject>(), reason: response.body);
  expect(
    (refusal! as JsonObject)['code'],
    allOf(isA<String>(), isNotEmpty),
    reason: response.body,
  );
  return refusal;
}

Object? _invalid(http.Response response) {
  expectMcpError(response, -32602);
  final error = (jsonDecode(response.body) as JsonObject)['error'];
  expect(error, containsPair('message', 'Invalid params'));
  return error;
}

final class _MediaStorage implements RemoteStoragePort {
  final objects = <String, Uint8List>{};
  final puts = <String>[];
  final gets = <String>[];
  final removed = <String>[];
  Future<void> Function()? onPut;

  void reset() {
    objects.clear();
    puts.clear();
    gets.clear();
    removed.clear();
    onPut = null;
  }

  @override
  Future<Uint8List> getObject(String path) async {
    gets.add(path);
    return objects[path] ?? (throw noSuchKeyError(path));
  }

  @override
  Future<String> putObject(
    String path,
    Stream<Uint8List> bytes, {
    Map<String, String>? metadata,
  }) async {
    final buffer = BytesBuilder(copy: false);
    await bytes.forEach(buffer.add);
    puts.add(path);
    objects[path] = buffer.takeBytes();
    await onPut?.call();
    return path;
  }

  @override
  Future<void> removeObject(String path) async {
    removed.add(path);
    objects.remove(path);
  }
}
