import 'package:ferry/ferry.dart'
    show
        Client,
        FetchPolicy,
        Link,
        NextLink,
        OperationRequest,
        OperationResponse,
        OperationType;
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql_exec/gql_exec.dart' show Request, Response;
import 'package:tentura/data/service/remote_api_client/remote_api_client_web.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_threads_repository.dart';

import '../../../support/test_realtime_sync.dart';
import 'room_hint_wire_harness.dart';

const assistantMessageId = 'Massistant001';
const manualMessageId = 'Mmanual00001';
const assistantMessageBody = 'I can bring the supplies';
const manualMessageBody = 'I will meet you there';
const assistantLabelEn = 'via assistant';
const assistantLabelRu = 'через ассистента';

Map<String, dynamic> assistantMessageRow({
  String authorId = 'Uauthor000001',
  String body = assistantMessageBody,
  DateTime? sentAt,
  DateTime? editedAt,
}) => {
  ...roomHintWireMessageRow(
    id: assistantMessageId,
    authorId: authorId,
    authorTitle: 'Alex',
    body: body,
    createdAt: (sentAt ?? DateTime.utc(2026, 10, 5, 10)).toIso8601String(),
  ),
  'editedAt': editedAt?.toIso8601String(),
  'viaAgent': true,
};

Map<String, dynamic> manualMessageRow() => {
  ...roomHintWireMessageRow(
    id: manualMessageId,
    authorId: 'Uauthor000001',
    authorTitle: 'Alex',
    body: manualMessageBody,
    createdAt: '2026-10-05T10:01:00Z',
  ),
  'viaAgent': false,
};

/// The field is deliberately bound at runtime so the test can load before the
/// domain API is added. A missing getter is not the same as a false flag.
Object? messageViaAgent(RoomMessage message) {
  try {
    // ignore: avoid_dynamic_calls
    return (message as dynamic).viaAgent as Object?;
  } on NoSuchMethodError {
    return 'RoomMessage has no viaAgent getter';
  }
}

/// Matches a whole metadata entry, also when the entry shares a Text/RichText
/// with the send time or edited suffix.
Finder messageMetaText(String text) => find.textContaining(
  RegExp('(?:^| · )${RegExp.escape(text)}(?: · |\$)'),
  findRichText: true,
);

class RoomMessageProvenanceLink extends Link {
  RoomMessageProvenanceLink(this.responses);

  final Map<String, Map<String, dynamic>> responses;
  final requests = <Request>[];

  @override
  Stream<Response> request(Request request, [NextLink? forward]) {
    requests.add(request);
    final operation = request.operation.operationName;
    final data = responses[operation]!;
    // GraphQL does not return fields that the client didn't select.
    return Stream.value(
      Response(
        data: {
          '__typename': 'query_root',
          for (final entry in data.entries)
            entry.key: switch (entry.value) {
              final List<Map<String, dynamic>> rows => [
                for (final row in rows) _projectRow(request, entry.key, row),
              ],
              final Map<String, dynamic> row => _projectRow(
                request,
                entry.key,
                row,
              ),
              final value => value,
            },
        },
        response: const {},
      ),
    );
  }

  static Map<String, dynamic> _projectRow(
    Request request,
    String rootField,
    Map<String, dynamic> row,
  ) =>
      {
        ...row,
      }..removeWhere(
        (key, _) => key == 'viaAgent' && !requestsViaAgent(request, rootField),
      );

  static bool requestsViaAgent(Request request, String rootField) => request
      .operation
      .document
      .definitions
      .whereType<OperationDefinitionNode>()
      .expand((operation) => operation.selectionSet.selections)
      .whereType<FieldNode>()
      .where((field) => field.name.value == rootField)
      .expand((field) => field.selectionSet!.selections)
      .whereType<FieldNode>()
      .any((field) => field.name.value == 'viaAgent');
}

final class _FerryRemoteApiClient extends RemoteApiClient {
  _FerryRemoteApiClient(this.client)
    : super(
        apiEndpointUrl: 'http://test/graphql',
        apiEndpointUrlV2: 'http://test/api/v2/graphql',
        authJwtExpiresIn: const Duration(hours: 1),
        requestTimeout: const Duration(minutes: 1),
        userAgent: 'test',
      );

  final Client client;

  @override
  Stream<OperationResponse<TData, TVars>> request<TData, TVars>(
    OperationRequest<TData, TVars> request, [
    Stream<OperationResponse<TData, TVars>> Function(
      OperationRequest<TData, TVars>,
    )?
    forward,
  ]) => client.request(request);
}

BeaconThreadsRepository provenanceRepository(RoomMessageProvenanceLink link) {
  final realtime = buildTestRealtimeSync();
  final client = Client(
    link: link,
    defaultFetchPolicies: const {OperationType.query: FetchPolicy.NoCache},
  );
  addTearDown(realtime.port.dispose);
  addTearDown(client.dispose);
  return BeaconThreadsRepository(_FerryRemoteApiClient(client), realtime.port);
}
