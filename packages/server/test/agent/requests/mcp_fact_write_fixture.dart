import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';

import '../../support/room_message_storage_fixture.dart';
import '../discussion/mcp_discussion_actions_pg_fixture.dart';
import '../discussion/mcp_discussion_pg_fixture.dart';
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import 'mcp_fact_fixture.dart';
import 'mcp_request_lifecycle_fixture.dart' show picture, writer;
import 'mcp_request_pg_fixture.dart';

export '../discussion/mcp_discussion_pg_fixture.dart' show discussionPost;
export '../mcp/mcp_confirmation_pg_fixture.dart'
    show expectConfirmationRequired;
export '../mcp/mcp_refusal_fixture.dart' show expectMcpRefusal;
export 'mcp_fact_fixture.dart';
export 'mcp_request_lifecycle_fixture.dart' show picture;
export 'mcp_request_pg_fixture.dart' show expectApplied;

const pinFact = 'tentura_fact_pin';
const correctFact = 'tentura_fact_correct';
const setVisibility = 'tentura_fact_set_visibility';
const removeFact = 'tentura_fact_remove';
const restoreFact = 'tentura_fact_restore';
const addAttachment = 'tentura_fact_attachment_add';
const factWrites = {
  'gql.BeaconFactCardPin': pinFact,
  'gql.BeaconFactCardCorrect': correctFact,
  'gql.BeaconFactCardSetVisibility': setVisibility,
  'gql.BeaconFactCardRemove': removeFact,
  'gql.BeaconFactCardRestore': restoreFact,
  'gql.BeaconFactCardAttachmentUpload': addAttachment,
};

JsonObject pinFields(String text, {int visibility = 1, String? source}) => {
  'text': text,
  'visibility': visibility,
  'source_message_id': ?source,
};

JsonObject quoteFields(String id, {int seq = 1}) => {
  'scope': 'discussion',
  'body': '',
  'quoted_fact_id': id,
  'quoted_fact_revision_seq': seq,
};

/// Each action changes a live, discussion-only card at revision two.
JsonObject actionFields(String tool, String fact, {int base = 2}) =>
    switch (tool) {
      pinFact => pinFields('Fresh directions'),
      correctFact => {
        'fact_id': fact,
        'text': 'New directions',
        'base_revision_seq': base,
      },
      setVisibility => {'fact_id': fact, 'visibility': 0},
      removeFact => {'fact_id': fact},
      restoreFact => {
        'fact_id': fact,
        'from_seq': 1,
        'base_revision_seq': base,
      },
      addAttachment => {
        'fact_id': fact,
        'base_revision_seq': base,
        'file': picture(),
      },
      discussionPost => quoteFields(fact),
      _ => throw ArgumentError(tool),
    };

Future<String> revisedCard(FactRoom room) async {
  final fact = await room.pin('Original directions', visibility: 1);
  await room.edit(fact, 'Current directions');
  return fact;
}

/// Same principal, two independent transports: OAuth MCP and the app's JWT.
final class FactSession {
  FactSession(this.room, this.who);
  final FactRoom room;
  final KnowledgeViewer who;
  int _operation = 0;

  static Future<FactSession> open(
    FactRoom room, {
    String? asUser,
    bool confirmAll = false,
  }) async {
    const scopes = ['tentura.read', 'discussions.read', 'discussions.write'];
    final user = asUser ?? await room.invite();
    final viewer = confirmAll
        ? await KnowledgeViewer.create(room.api, user, scopes: scopes)
        : await writer(room.api, user, scopes: scopes);
    viewer.onToolResponse = (_, reply) {
      final storage = getIt<RemoteStoragePort>();
      absent(reply.body, [
        viewer.token,
        viewer.jwt,
        'https://',
        'http://',
        if (storage is RoomMediaMemoryStorage) ...storage.writtenKeys,
      ]);
      expect(
        reply.body,
        isNot(
          matches(
            RegExp(
              r'"(image_?id|storage_?key|file_?key|url|downloadUrl|fileUrl)"\s*:',
              caseSensitive: false,
            ),
          ),
        ),
      );
    };
    return FactSession(room, viewer);
  }

  DiscussionPgFixture get discussion => DiscussionPgFixture(
    RequestPgFixture(ConfirmationPgFixture(room.api.oauth), (
      id: who.grant,
      token: who.token,
    ), who.id),
    room.author,
    room.id,
  );

  Future<String> question(String body) async =>
      discussion.organizerQuestion(await discussion.openQuestions(), body);

  Future<String> message(String text, {bool files = false}) async {
    final id = await discussion.humanMessage(text, other: true);
    if (files) {
      for (final entry in factFiles.entries) {
        expect(
          await discussion.app.addMessageAttachment(
            beaconId: room.id,
            userId: room.author,
            messageId: id,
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
    return id;
  }

  Future<http.Response> attempt(
    String tool,
    JsonObject fields, {
    String? operation,
    bool confirm = false,
  }) => who.call(tool, {
    'request_id': room.id,
    'operation_id': operation ?? 'change-${_operation++}',
    ...fields,
    if (confirm) 'confirm': true,
  });

  // Negative-only grants prompt before a destructive action. A preview is
  // not a denial: follow it through to the actual authorization decision.
  Future<http.Response> submit(String tool, JsonObject fields) async {
    final response = await attempt(tool, fields);
    if (tool == removeFact &&
        asksConfirmation(
          (jsonDecode(response.body) as JsonObject)['result'] as JsonObject?,
        )) {
      return attempt(
        tool,
        fields,
        operation: expectConfirmationRequired(response),
        confirm: true,
      );
    }
    return response;
  }

  Future<JsonObject> apply(String tool, JsonObject fields) async =>
      requireJsonMap(
        expectApplied(await submit(tool, fields))['structuredContent'],
      );

  Future<JsonObject> card(String id) async =>
      (await room.appList(who)).singleWhere((r) => r['id'] == id);

  Future<JsonObject> get(String id) => who.read(factGet, target(room.id, id));

  Future<List<JsonObject>> history(String id) async => jsonRows(
    (await who.read(factRevisions, target(room.id, id)))['items'],
  ).where((r) => r['entry'] == 'revision').toList();

  Future<JsonObject> appMessage(String id) async => messageItem(
    jsonRows(
      await who.graph(
        'RoomMessageList',
        '''
    RoomMessageList(beaconId:"${room.id}") {
      id body viaAgent linkedFactCardId quotedFact { factCardId seq text }
    }''',
      ),
    ),
    id,
  );

  Future<Object?> mutate(String action, String fields) {
    final name = 'BeaconFactCard$action';
    return room.api.graphqlSuccess(
      who.jwt,
      'mutation { $name(beaconId:"${room.id}", $fields) }',
      name,
    );
  }

  Future<void> appCorrect(
    String fact,
    int base,
    String text, {
    bool clear = false,
  }) async {
    expect(
      await mutate(
        'Correct',
        'factCardId:"$fact", baseRevisionSeq:$base, '
            'newText:${jsonEncode(text)}${clear ? ', attachmentsJson:"[]"' : ''}',
      ),
      base + 1,
    );
  }

  /// Full rows catch changes to existing messages, links and old revisions,
  /// not merely duplicate inserts. Include media left by failed uploads.
  Future<JsonObject> effects() async {
    final storage = getIt<RemoteStoragePort>();
    final usage = await room.api.oauth.query(
      'SELECT coalesce(sum(bytes),0)::bigint FROM public.upload_daily_usage WHERE user_id=@user',
      {'user': who.id},
    );
    return {
      for (final table in [
        'beacon_fact_card',
        'beacon_fact_card_revision',
        'beacon_room_message',
        'beacon_activity_event',
        'image',
      ])
        table: await who.rows(table),
      'uploadBytes': usage.single.single,
      if (storage is RoomMediaMemoryStorage)
        'objects': storage.objects.keys.toList()..sort(),
    };
  }
}

/// Input validation may use JSON-RPC invalid params rather than a domain
/// refusal. Unknown tools, server errors and pending approvals do not count.
void expectInvalidWrite(http.Response response) {
  expect(response.statusCode, 200);
  if (jsonDecode(response.body) case {'error': final JsonObject error}) {
    expect(error['code'], -32602, reason: response.body);
    expect(error['message'], isNot('Unknown tool'), reason: response.body);
  } else {
    refused(response);
    expect(response.body, isNot(contains('confirmation_required')));
  }
}
