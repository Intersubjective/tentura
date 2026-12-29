@TestOn('vm')
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:logging/logging.dart';
import 'package:tentura/data/service/invalidation_service.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_targeted_read_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_freshness_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/like/domain/port/person_trust_writes_port.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/fake_clock_port.dart';
import '../../support/fake_wake_up_port.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Я');
const _changed = 'Uzzzzzzzzzzzz';
const _unchanged = 'Uaaaaaaaaaaaa';

void main() {
  testWidgets('an actorless relationship hint updates the trust edge on an '
      'open Field with more peers than one refresh burst can cover', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final clock = FakeClockPort();
    final wakeUp = FakeWakeUpPort();
    final contacts = {
      _unchanged: 'Анна',
      for (var i = 1; i < 20; i++)
        'Upeer${i.toString().padLeft(8, '0')}': 'Друг $i',
      _changed: 'Макс',
    };
    var trustsViewer = true;
    late StreamController<Map<String, dynamic>> socket;
    late RealtimeSyncCase sync;
    final cubit = (await tester.runAsync(() async {
      late ConstellationCubit loadedCubit;
      await withRemoteWire(
        const {},
        <WireSent>[],
        (remote) async {
          socket = StreamController<Map<String, dynamic>>();
          addTearDown(socket.close);
          final invalidation = InvalidationService.forTesting(socket.stream);
          addTearDown(invalidation.dispose);
          sync = RealtimeSyncCase(invalidation);
          final fixture = ConstellationStoreFixture(
            ConstellationRepository(remote),
            accountId: _viewer.id,
            clock: clock,
            wakeUp: wakeUp,
            realtime: sync,
          );
          final freshness = ConstellationFieldFreshnessCase(
            fixture.store,
            ConstellationTargetedReadRepository(remote),
            const _NoLocalTrustWrites(),
            sync,
            wakeUp,
            clock,
            env: const Env(),
            logger: Logger('CrowdedFieldRelationshipRefresh'),
          );
          addTearDown(freshness.dispose);
          loadedCubit = fixture.createCubit(viewer: _viewer);
          await loadedCubit.load().timeout(const Duration(seconds: 10));
          expect(fixture.store.canFetch, isTrue);
        },
        deferClose: addTearDown,
        sessionSubject: _viewer.id,
        responseFor: (request) async => switch (request.operationName) {
          'ConstellationFieldFetch' => _fieldResponse(
            clock.now(),
            contacts,
            trustsViewer,
          ),
          'ConstellationViewerRelations' => {
            '__typename': 'query_root',
            'user': [
              for (final id
                  in (request.variables['ids'] as List).cast<String>())
                if (contacts.containsKey(id))
                  {
                    '__typename': 'user',
                    'id': id,
                    'my_vote': 1,
                    'trusts_viewer':
                        id == _unchanged || (id == _changed && trustsViewer),
                  },
            ],
          },
          final operation => throw StateError(
            'Unexpected operation: $operation',
          ),
        },
      );
      return loadedCubit;
    }))!;
    expect(cubit.state.loadError, isNull);
    expect(cubit.state.field!.peers, hasLength(21));
    await pumpConstellationBody(
      tester,
      cubit,
      size: kPhoneSurface,
      disableAnimations: true,
    );
    final viewerNode = cubit
        .graphController
        .renderSnapshot
        .topology
        .nodesById['fp:${_viewer.id}']!
        .payload;
    cubit.selectMapNode(viewerNode);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(_trustEdges(tester, cubit, _changed), [
      ConstellationEdgeKind.mutualTrust,
    ]);
    expect(_trustEdges(tester, cubit, _unchanged), [
      ConstellationEdgeKind.mutualTrust,
    ]);

    // The system removed Max's trust in the viewer. The delivered
    // relationship frame intentionally names only the viewer.
    trustsViewer = false;
    await tester.runAsync(() async {
      final delivered = sync
          .changesFor(const {RealtimeEntityKind.relationship})
          .first
          .timeout(const Duration(seconds: 3));
      socket.add({
        'type': 'subscription',
        'path': 'entity_changes',
        'payload': {
          'entity': 'relationship',
          'id': _viewer.id,
          'event': 'update',
          'actor_user_id': null,
        },
      });
      await delivered;
    });

    // Drain both targeted reads and deferred snapshot refreshes. The virtual
    // time bound keeps a dropped hint from hanging the test; it is not a
    // product latency requirement.
    const step = Duration(minutes: 1);
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(() async {
        clock.advance(step);
        wakeUp.elapse(step);
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pump();
      if (_trustEdges(tester, cubit, _changed) case [
        ConstellationEdgeKind.tier1Path,
      ]) {
        break;
      }
    }
    expect(tester.takeException(), isNull);
    expect(_trustEdges(tester, cubit, _unchanged), [
      ConstellationEdgeKind.mutualTrust,
    ]);
    expect(
      _trustEdges(tester, cubit, _changed),
      [ConstellationEdgeKind.tier1Path],
      reason:
          'Max no longer trusts the viewer, but the viewer still trusts Max',
    );
  });
}

Map<String, dynamic> _fieldResponse(
  DateTime now,
  Map<String, String> contacts,
  bool trustsViewer,
) {
  final response = constellationFieldWire(
    now: now,
    viewerId: _viewer.id,
    phantoms: const [],
    contacts: contacts,
  );
  final field = response['constellationField'] as Map<String, dynamic>;
  field['edges'] = [
    ...(field['edges'] as List<Object?>),
    for (final id in [_unchanged, if (trustsViewer) _changed])
      {
        '__typename': 'v2_ConstellationEdge',
        'src': id,
        'dst': _viewer.id,
        'tier': 1,
      },
  ];
  return response;
}

List<ConstellationEdgeKind?> _trustEdges(
  WidgetTester tester,
  ConstellationCubit cubit,
  String personId,
) {
  final graph = tester.widget<GraphView<dynamic, dynamic>>(
    find.byWidgetPredicate((widget) => widget is GraphView),
  );
  final painter = graph.edgePainter as ConstellationEdgePainter;
  final pair = {_viewer.id, personId};
  return [
    for (final edge
        in cubit.graphController.renderSnapshot.topology.edgesById.values)
      if (pair.contains(edge.payload.source.id) &&
          pair.contains(edge.payload.destination.id) &&
          edge.payload.source.id != edge.payload.destination.id)
        painter.edgeKindByPair[edge.payload.semanticId],
  ];
}

final class _NoLocalTrustWrites implements PersonTrustWritesPort {
  const _NoLocalTrustWrites();

  @override
  Stream<PersonTrustWrite> get personTrustWrites => const Stream.empty();
}
