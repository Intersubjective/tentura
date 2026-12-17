import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';

import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../forward/support/preapproval_graph_fixture.dart';
import 'fixtures/field_edge_paint.dart';
import 'fixtures/forward_tree_field.dart';

void main() {
  group('Field forwarding tree: wire response', () {
    for (final (label, code) in [
      ('renders both deliveries and returns to the caller on close', null),
      ('explains denied access without drawing any deliveries', 1102),
      ('explains a missing request without drawing any deliveries', 1002),
    ]) {
      testWidgets(label, (tester) async {
        final sent = <WireSent>[];
        const locale = Locale('ru');
        await tester.runAsync(
          () => withRemoteWire(
            {
              'BeaconForwardGraph': graphOnWire(
                beaconId: treeRequest,
                authorId: 'am',
                viewerId: 'ego',
                edges: [
                  for (final person in ['ego', 'in'])
                    graphEdgeOnWire(
                      id: 'delivery-$person',
                      beaconId: treeRequest,
                      authorId: 'am',
                      recipientId: person,
                    ),
                ],
              ),
            },
            sent,
            (remote) async {
              final realtime = buildTestRealtimeSync();
              final beacons = BeaconRepository(remote, realtime.port);
              final repository = ForwardRepository(
                remote,
                beacons,
                realtime.port,
              );
              addTearDown(() async {
                await repository.dispose();
                await beacons.dispose();
                await realtime.port.dispose();
              });
              final cubit = treeField(repository);
              await cubit.load();
              await mountTreeField(tester, cubit);
              cubit.selectPerson('sm');
              final before = await frameCaller(tester, cubit);
              await cubit.enterForwardTreeMode(beaconId: treeRequest);
              await tester.pumpAndSettle();
              expect(sent.single.operationName, 'BeaconForwardGraph');
              expect(sent.single.variables, {'id': treeRequest});
              if (code != null) {
                await expectExplainedTree(
                  tester,
                  cubit,
                  locale,
                  errorCode: '$code',
                );
              } else {
                expect(cubit.state.forwardTreeOverlay?.error, isNull);
                expect(closeTree, findsOneWidget);
                final edges = treeEdgeIds(cubit);
                expect(edges, hasLength(2));
                for (final person in ['ego', 'in']) {
                  final id = edges.singleWhere(
                    (id) => id.endsWith('#ft_delivery-$person'),
                  );
                  // Exercise the mounted GraphView's edge painter, not just the DTO.
                  fieldEdgeStrokeRgb(tester, cubit, id);
                }
                await tester.tap(closeTree);
                await tester.pumpAndSettle();
                expect(treeEdgeIds(cubit), isEmpty);
              }
              before.expectRestored(cubit);
            },
            selectResponse: selectGraphEdgeFields,
            errors: {
              if (code != null) 'BeaconForwardGraph': wireCodeError(code),
            },
          ),
        );
      });
    }
  });
}
