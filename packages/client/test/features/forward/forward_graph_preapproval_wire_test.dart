import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/forward_graph.dart';

import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import 'support/forward_preapproval_test_support.dart';
import 'support/preapproval_graph_fixture.dart';

void main() {
  test(
    'the forward graph preserves approval, consumption and revocation timestamps and nulls',
    () async {
      final author = preapprovalAuthor.id;
      final edges = [
        for (final (id, approved, consumed, revoked) in const [
          ('live', approvedOnWire, null, null),
          ('consumed', approvedOnWire, consumedOnWire, null),
          ('revoked', approvedOnWire, null, revokedOnWire),
          ('plain', null, null, null),
        ])
          graphEdgeOnWire(
            id: id,
            beaconId: preapprovalRequestId,
            authorId: author,
            recipientId: 'recipient-$id',
            preapprovedAt: approved,
            preapprovalConsumedAt: consumed,
            preapprovalRevokedAt: revoked,
          ),
      ];
      final sent = <WireSent>[];
      await withRemoteWire(
        {
          'BeaconForwardGraph': graphOnWire(
            beaconId: preapprovalRequestId,
            authorId: author,
            viewerId: author,
            edges: edges,
          ),
        },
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
          final graph = await repo.fetchForwardGraph(
            beaconId: preapprovalRequestId,
          );
          expect(sent.single.operationName, 'BeaconForwardGraph');
          expect(sent.single.variables, {'id': preapprovalRequestId});
          final approved = DateTime.parse(approvedOnWire);
          expect(
            {for (final edge in graph.edges) edge.id: _timestamps(edge)},
            {
              'live': (approved, null, null),
              'consumed': (approved, DateTime.parse(consumedOnWire), null),
              'revoked': (approved, null, DateTime.parse(revokedOnWire)),
              'plain': (null, null, null),
            },
          );
        },
        selectResponse: selectGraphEdgeFields,
      );
    },
  );
}

(DateTime?, DateTime?, DateTime?) _timestamps(ForwardGraphEdge edge) => (
  edge.preapprovedAt,
  edge.preapprovalConsumedAt,
  edge.preapprovalRevokedAt,
);
