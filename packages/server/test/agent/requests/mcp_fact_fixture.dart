import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:image/image.dart' as image;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/use_case/beacon_fact_card_case.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/room_message_storage_fixture.dart';
import '../mcp/mcp_knowledge_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_refusal_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';

export '../mcp/mcp_knowledge_pg_fixture.dart' show KnowledgeViewer;
export '../mcp/mcp_people_read_pg_fixture.dart';
export '../mcp/mcp_pg_fixture.dart';
export 'mcp_request_lifecycle_fixture.dart' show lifecycleTests;

const factsList = 'tentura_facts_list';
const factGet = 'tentura_fact_get';
const factSearch = 'tentura_fact_search';
const factRevisions = 'tentura_fact_revisions';
const factOrigin = 'tentura_fact_origin';
const factDestinations = 'tentura_fact_copy_destinations';
const attachmentRead = 'tentura_attachment_read';
const factActions = {
  'gql.BeaconFactCardList': factsList,
  'gql.BeaconFactCardSearch': factSearch,
  'gql.BeaconFactCardRevisions': factRevisions,
  'gql.BeaconFactCardOrigin': factOrigin,
  'gql.BeaconFactCopyDestinations': factDestinations,
};
const factTools = [
  factsList,
  factGet,
  factSearch,
  factRevisions,
  factOrigin,
  factDestinations,
];

JsonObject target(String request, String fact) => {
  'request_id': request,
  'fact_id': fact,
};
JsonObject factArgs(String tool, String request, String fact) => switch (tool) {
  factsList => {'request_id': request},
  factSearch => {'query': 'orchard'},
  factDestinations => {'fact_id': fact},
  _ => target(request, fact),
};

void absent(String body, Iterable<String> secrets) {
  for (final secret in secrets) {
    expect(
      body,
      isNot(contains(secret)),
      reason: 'Unexpected disclosure: $secret',
    );
  }
}

void refused(http.Response response) {
  final result = requireResult(expectDocumentedCode(response));
  expect(result['isError'], isTrue, reason: response.body);
  expect(toolErrorDetails(result), containsPair('code', isNotEmpty));
}

Future<KnowledgeViewer> factReader(
  McpPgFixture api,
  String user, {
  bool discussion = false,
}) async {
  final reader = await KnowledgeViewer.create(
    api,
    user,
    scopes: ['tentura.read', if (discussion) 'discussions.read'],
  );
  reader.onToolResponse = (_, reply) {
    final storage = getIt<RemoteStoragePort>();
    absent(reply.body, [
      reader.token,
      reader.jwt,
      'http://',
      'https://',
      'Bearer ',
      if (storage is RoomMediaMemoryStorage) ...storage.writtenKeys,
    ]);
    expect(
      reply.body,
      isNot(
        matches(
          RegExp(
            r'"(image_?id|file_?key|storage_?key|url|link|token|downloadUrl|fileUrl|accessToken)"\s*:',
            caseSensitive: false,
          ),
        ),
      ),
    );
  };
  return reader;
}

final factFiles = {
  'map.png': Uint8List.fromList(
    image.encodePng(image.Image(width: 4, height: 4)),
  ),
  'route.pdf': Uint8List.fromList(utf8.encode('%PDF-1.7 orchard route')),
};

/// Creates real room data, mutates through the app cases and reads via GraphQL.
final class FactRoom {
  FactRoom(this.api, this.id, this.author);
  final McpPgFixture api;
  final String id;
  final String author;
  BeaconFactCardCase get cards => getIt<BeaconFactCardCase>();

  static Future<FactRoom> create(
    McpPgFixture api, {
    String? owner,
    bool post = false,
    bool draft = false,
    bool expired = false,
    BeaconStatus? status,
  }) async {
    final author =
        owner ?? await PeopleReadPgFixture(api).createUser('Orchard organizer');
    final id = generateId('B');
    await api.oauth.query(
      '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable, published_at, expires_at)
VALUES (@id, @author, @title, '', @kind, @status, false, @published, @expiry)
''',
      {
        'id': id,
        'author': author,
        'title': post ? '' : 'Orchard $id',
        'kind': post ? 1 : 0,
        'status': draft && !post
            ? BeaconStatus.draft.smallintValue
            : status?.smallintValue ?? 0,
        'published': draft ? null : DateTime.utc(2025),
        'expiry': post ? DateTime.utc(2099) : null,
      },
    );
    if (post && !draft) {
      final root = generateId('R');
      await api.oauth.query(
        '''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES (@root,@id,@author,'Orchard updates')
''',
        {'root': root, 'id': id, 'author': author},
      );
      await api.oauth.query(
        'UPDATE public.beacon SET post_root_message_id=@root WHERE id=@id',
        {'root': root, 'id': id},
      );
    }
    if (expired) {
      await api.oauth.query(
        "UPDATE public.beacon SET expires_at=now()-interval '1 hour' WHERE id=@id",
        {'id': id},
      );
    }
    return FactRoom(api, id, author);
  }

  Future<String> invite({bool member = true, String? user}) async {
    final person =
        user ??
        await PeopleReadPgFixture(
          api,
        ).createUser(member ? 'Helper' : 'Recipient');
    await api.oauth.query(
      '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES (@id, @author, @person)
''',
      {'id': id, 'author': author, 'person': person},
    );
    if (member) {
      await api.oauth.query(
        '''
INSERT INTO public.beacon_participant (id, beacon_id, user_id, role, status, room_access)
VALUES (@participant, @id, @person, 0, 0, 3)
ON CONFLICT (beacon_id,user_id) DO UPDATE SET room_access=3
''',
        {'participant': generateId('P'), 'id': id, 'person': person},
      );
    }
    return person;
  }

  Future<String> pin(
    String text, {
    int visibility = 0,
    bool files = false,
  }) async {
    String? message;
    if (files) {
      final room = getIt<BeaconRoomCase>();
      message =
          (await room.createMessage(
                beaconId: id,
                userId: author,
                body: text,
              ))['id']!
              as String;
      for (final entry in factFiles.entries) {
        expect(
          await room.addMessageAttachment(
            beaconId: id,
            userId: author,
            messageId: message,
            attachmentBytes: Stream.value(entry.value),
            attachmentFilename: entry.key,
            attachmentMimeType: entry.key.endsWith('.png')
                ? 'image/png'
                : 'application/pdf',
          ),
          isTrue,
        );
      }
    }
    return (await cards.pin(
          beaconId: id,
          userId: author,
          factText: text,
          visibility: visibility,
          sourceMessageId: message,
        ))['id']!
        as String;
  }

  Future<void> edit(
    String fact,
    String text, {
    String? by,
    int base = 1,
    bool clear = false,
  }) async {
    expect(
      await cards.correct(
        factCardId: fact,
        beaconId: id,
        actorUserId: by ?? author,
        newText: text,
        baseRevisionSeq: base,
        attachmentsJson: clear ? '[]' : null,
      ),
      base + 1,
    );
  }

  Future<void> remove(String fact) async {
    expect(
      await cards.remove(factCardId: fact, beaconId: id, actorUserId: author),
      isTrue,
    );
  }

  Future<String> copyIn(String fact) async => (await cards.copy(
    sourceFactCardId: fact,
    destinationBeaconId: id,
    actorUserId: author,
  )).factCardId;

  Future<List<JsonObject>> appList(KnowledgeViewer who) async => jsonRows(
    await who.graph(
      'BeaconFactCardList',
      'BeaconFactCardList(beaconId: "$id") {\n'
          '      id factText visibility pinnedBy revisionSeq lastEditedBy '
          'originBeaconKind attachmentsJson\n'
          '    }',
    ),
  );
}

List<JsonObject> appFiles(JsonObject fact) =>
    jsonRows(jsonDecode(fact['attachmentsJson']! as String));

void expectFile(JsonObject file, JsonObject expected) {
  for (final field in ['id', 'kind', 'mime', 'sizeBytes']) {
    expect(file, containsPair(field, expected[field]));
  }
  expect(file['fileName'], readText(expected['fileName']! as String));
}

void expectDetail(JsonObject fact, JsonObject expected) {
  for (final field in [
    'id',
    'visibility',
    'pinnedBy',
    'revisionSeq',
    'lastEditedBy',
    'originBeaconKind',
  ]) {
    expect(fact, containsPair(field, expected[field]));
  }
  expect(fact['factText'], readText(expected['factText']! as String));
  final files = jsonRows(fact['attachments']);
  final snapshots = appFiles(expected);
  expect(files, hasLength(snapshots.length));
  for (final (i, file) in files.indexed) {
    expectFile(file, snapshots[i]);
  }
}

/// Preserve the application's id format while pointing at no stored card.
String missingFact(String existing) => existing.replaceRange(
  existing.length - 1,
  existing.length,
  existing.endsWith('a') ? 'b' : 'a',
);
