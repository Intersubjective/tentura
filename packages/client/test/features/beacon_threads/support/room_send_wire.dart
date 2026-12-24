import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:tentura/data/service/invalidation_service.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_threads_repository.dart';

import '../../../support/remote_wire_harness.dart';
import '../room_cubit_fakes.dart';
import 'room_hint_wire_harness.dart';

const sentOnWireId = 'Mcreated00001';

/// The HTTP fixture handles the same JSON and multipart requests as the
/// server. The real Ferry links and repository handle all client mapping.
final class RoomSendWire {
  RoomSendWire({List<Map<String, dynamic>> initialRows = const []})
    : _savedRows = [...initialRows];

  final writes = <WireSent>[];
  final committedIds = <String>[];
  final abortedUploads = <String>[];
  final abortedResponses = <String>[];
  final uploadedFiles = <String>[];
  Completer<void>? beforeUploadCommit;
  Completer<void>? afterUploadCommit;
  Exception? createMessageError;
  bool refuseClosedRoom = false;
  bool failMessageReads = false;
  int failedMessageReads = 0;
  final List<Map<String, dynamic>> _savedRows;
  final _idsBySendKey = <String, String>{};

  Future<void> run(
    WidgetTester tester,
    Future<void> Function(WireMessageRepository) test,
  ) => http.runWithClient(() async {
    // The real realtime subscriptions capture their construction zone. Use
    // real async for that lifecycle, and fake time only for the widget steps.
    final wire = (await tester.runAsync(() async {
      final remote = RemoteApiService(
        const Env(),
        const WebSocketClientRealtimeSocketFactory(),
      );
      final realtime = InvalidationService(remote);
      final repo = BeaconThreadsRepository(remote, realtime);
      await remote.setSessionAuth();
      return (remote: remote, realtime: realtime, repo: repo);
    }))!;
    try {
      await test(WireMessageRepository(wire.repo));
    } finally {
      await tester.runAsync(() async {
        await wire.repo.dispose();
        await wire.realtime.dispose();
        await wire.remote.close();
      });
    }
  }, () => MockClient.streaming(_respond));

  Future<http.StreamedResponse> _respond(
    http.BaseRequest request,
    http.ByteStream stream,
  ) async {
    if (request.url.path.endsWith('/session/access-token')) {
      return _json({
        'subject': roomHintWireViewerId,
        'access_token': 'test-token',
        'expires_in': 3600,
      });
    }
    final multipart = request is http.MultipartRequest ? request : null;
    final operations =
        multipart?.fields['operations'] ?? await stream.bytesToString();
    final payload = jsonDecode(operations) as Map<String, dynamic>;
    final name = payload['operationName'] as String;
    final vars = (payload['variables'] as Map).cast<String, dynamic>();
    if (name == 'RoomMessageList') {
      if (failMessageReads) {
        failedMessageReads++;
        return _json({
          'data': null,
          'errors': [wireCodeError(1000)],
        });
      }
      return _json({
        'data': {
          'RoomMessageList': _savedRows,
        },
      });
    }
    if (name != 'RoomMessageCreate') {
      throw StateError('Unexpected operation $name in room send test');
    }
    writes.add((operationName: name, variables: vars));
    if (createMessageError case final error?) throw error;
    if (multipart != null) {
      final filename = multipart.files.single.filename!;
      uploadedFiles.add(filename);
      if (beforeUploadCommit case final gate?) {
        final abort = request is http.Abortable ? request.abortTrigger : null;
        final commit = await Future.any([
          gate.future.then((_) => true),
          if (abort != null) abort.then((_) => false),
        ]);
        if (!commit) {
          abortedUploads.add(filename);
          throw http.RequestAbortedException(request.url);
        }
      }
      // Only a fully received upload can become a committed message.
      await stream.drain<void>();
    }
    if (refuseClosedRoom) {
      return _json({
        'data': null,
        'errors': [
          {
            'message': 'Discussion is read-only for this request',
            'path': ['RoomMessageCreate'],
            'extensions': {'code': '1301'},
          },
        ],
      });
    }
    final key = vars['clientMessageId'] as String?;
    final existingId = _idsBySendKey[key];
    final id =
        existingId ??
        (committedIds.isEmpty
            ? sentOnWireId
            : 'Mcreated${(committedIds.length + 1).toString().padLeft(5, '0')}');
    if (existingId == null) {
      if (key != null) _idsBySendKey[key] = id;
      committedIds.add(id);
      _savedRows.add(
        roomHintWireMessageRow(
          id: id,
          authorId: roomHintWireViewerId,
          authorTitle: 'Я',
          createdAt: DateTime.utc(
            2026,
            12,
            14,
            0,
            0,
            committedIds.length - 1,
          ).toIso8601String(),
          body: vars['body'] as String,
        ),
      );
    }
    if (afterUploadCommit case final gate? when multipart != null) {
      // Commit already happened. Aborting the HTTP call can hide the ack
      // from the client, but cannot undo the saved row.
      final abort = request is http.Abortable ? request.abortTrigger : null;
      final replied = await Future.any([
        gate.future.then((_) => true),
        if (abort != null) abort.then((_) => false),
      ]);
      if (!replied) {
        abortedResponses.add(id);
        throw http.RequestAbortedException(request.url);
      }
    }
    return _json({
      'data': {
        '__typename': 'mutation_root',
        'RoomMessageCreate': {
          '__typename': 'v2_RoomMessageCreatePayload',
          'id': id,
        },
      },
    });
  }

  static http.StreamedResponse _json(Object body) => http.StreamedResponse(
    Stream.value(utf8.encode(jsonEncode(body))),
    200,
    headers: {'content-type': 'application/json'},
  );
}

/// Room reads and writes go over the wire; unrelated participant and presence
/// services still use the standard room test fixtures.
final class WireMessageRepository extends FakeBeaconThreadsRepository {
  WireMessageRepository(this.real) : super(userId: roomHintWireViewerId);

  final BeaconThreadsRepository real;

  @override
  Future<List<RoomMessage>> fetchMessages({
    required String beaconId,
    String? beforeIso,
    String? threadItemId,
  }) => real.fetchMessages(
    beaconId: beaconId,
    beforeIso: beforeIso,
    threadItemId: threadItemId,
  );

  @override
  Future<String> createMessage({
    required String beaconId,
    required String body,
    String? replyToMessageId,
    String? threadItemId,
    RoomPendingUpload? firstAttachment,
    List<String> explicitMentionUserIds = const [],
    List<int> explicitMentionOffsets = const [],
    List<int> explicitMentionLengths = const [],
    String? quotedFactCardId,
    int? quotedFactRevisionSeq,
    String? clientMessageId,
  }) => real.createMessage(
    beaconId: beaconId,
    body: body,
    replyToMessageId: replyToMessageId,
    threadItemId: threadItemId,
    firstAttachment: firstAttachment,
    explicitMentionUserIds: explicitMentionUserIds,
    explicitMentionOffsets: explicitMentionOffsets,
    explicitMentionLengths: explicitMentionLengths,
    quotedFactCardId: quotedFactCardId,
    quotedFactRevisionSeq: quotedFactRevisionSeq,
    clientMessageId: clientMessageId,
  );
}
