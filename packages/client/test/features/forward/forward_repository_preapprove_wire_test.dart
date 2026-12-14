import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';

import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import 'support/forward_preapproval_test_support.dart';

void main() {
  test(
    'ForwardBeacon sends the requested pre-approval for the batch',
    () async {
      final sent = <WireSent>[];
      final paths = <String>[];
      final arguments = <ArgumentNode?>[];
      await withRemoteWire(
        preapprovalShareResponses,
        sent,
        (remote) async {
          final realtime = buildTestRealtimeSync();
          addTearDown(realtime.port.dispose);
          final repo = ForwardRepository(
            remote,
            UnusedBeaconRepository(),
            realtime.port,
          );
          addTearDown(repo.dispose);
          for (final checked in [false, true]) {
            final result = await repo.forwardBeacon(
              beaconId: preapprovalRequestId,
              recipientIds: preapprovalRecipients,
              preapprove: checked,
            );
            expect(result.batchId, 'batch-1');
          }
          expect(sent.map((r) => r.operationName), [
            'ForwardBeacon',
            'ForwardBeacon',
          ]);
          expect(paths, [kPathGraphQLEndpointV2, kPathGraphQLEndpointV2]);
          expect(sent.first.variables['preapprove'], isIn([false, null]));
          expect(sent.last.variables['preapprove'], isTrue);
          expect(
            arguments.last?.value,
            isA<VariableNode>().having(
              (v) => v.name.value,
              'variable',
              'preapprove',
            ),
          );
        },
        requestPaths: paths,
        selectResponse: (query, data) {
          final operation = parseString(
            query,
          ).definitions.whereType<OperationDefinitionNode>().single;
          final field = operation.selectionSet.selections
              .whereType<FieldNode>()
              .singleWhere((field) => field.name.value == 'beaconForward');
          arguments.add(
            field.arguments
                .where((arg) => arg.name.value == 'preapprove')
                .firstOrNull,
          );
          return data;
        },
      );
    },
  );

  test('revoking a share pre-approval sends the edge id to the API', () async {
    const edgeId = 'E000000000001';
    final sent = <WireSent>[];
    final paths = <String>[];
    final documents = <OperationDefinitionNode>[];
    await withRemoteWire(
      const {},
      sent,
      (remote) async {
        final realtime = buildTestRealtimeSync();
        addTearDown(realtime.port.dispose);
        final repo = ForwardRepository(
          remote,
          UnusedBeaconRepository(),
          realtime.port,
        );
        addTearDown(repo.dispose);

        expect(await repo.revokePreapproval(edgeId), isTrue);

        expect(sent, hasLength(1));
        expect(paths, [kPathGraphQLEndpointV2]);
        final mutation = documents.single;
        expect(mutation.type, OperationType.mutation);
        final field = mutation.selectionSet.selections
            .whereType<FieldNode>()
            .singleWhere((field) => field.name.value != '__typename');
        expect(field.name.value, 'beaconForwardPreapprovalRevoke');
        final id = field.arguments.singleWhere((arg) => arg.name.value == 'id');
        expect(id.value, isA<VariableNode>());
        final variableName = (id.value as VariableNode).name.value;
        expect(sent.single.variables[variableName], edgeId);
      },
      requestPaths: paths,
      responseFor: (_) async => {'beaconForwardPreapprovalRevoke': true},
      selectResponse: (query, data) {
        documents.add(
          parseString(
            query,
          ).definitions.whereType<OperationDefinitionNode>().single,
        );
        return data;
      },
    );
  });
}
