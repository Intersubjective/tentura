@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Алекс');
const _authorId = 'Upeer00000001';
const _postId = 'Ppost00000001';
const _fetch = 'ConstellationFieldFetch';

Map<String, dynamic> _fieldResponse(DateTime now) {
  final response = constellationFieldWire(
    now: now,
    viewerId: _viewer.id,
    contacts: {_authorId: 'Анна'},
    // Two distinct people whose IDs only match across namespaces.
    phantoms: [constellationPhantomWire(_authorId, 'Вера', now: now)],
  );
  final field = response['constellationField'] as Map<String, dynamic>;
  field['posts'] = [
    {
      '__typename': 'v2_ConstellationPost',
      'id': _postId,
      'authorId': _authorId,
      'lastActivityAt': now.toIso8601String(),
      'expiresAt': now.add(const Duration(days: 2)).toIso8601String(),
      'status': 0,
      'rootExcerpt': 'Нужна лестница',
      'isPinned': false,
      'hiddenReachCount': 0,
      'has_unread': false,
    },
  ];
  return response;
}

void main() {
  for (final (label, size, locale) in [
    ('desktop', const Size(1200, 800), const Locale('en')),
    ('375×667 Russian phone', kPhoneSurface, const Locale('ru')),
  ]) {
    testWidgets(
      'selected Post connects to its author, not the accountless person '
      'with the same ID ($label)',
      (tester) async {
        final now = DateTime.now().toUtc();
        final sent = <WireSent>[];
        late ConstellationCubit cubit;
        await tester.runAsync(
          () => withRemoteWire({_fetch: _fieldResponse(now)}, sent, (
            remote,
          ) async {
            final store = ConstellationStoreFixture(
              ConstellationRepository(remote),
              accountId: _viewer.id,
            );
            cubit = store.createCubit(viewer: _viewer);
            await store.ready();
            await cubit.load().timeout(const Duration(seconds: 15));
          }),
        );
        expect(sent.map((request) => request.operationName), contains(_fetch));
        expect(cubit.state.loadError, isNull);
        await pumpConstellationBody(
          tester,
          cubit,
          size: size,
          locale: locale,
          disableAnimations: true,
        );

        // Read the topology the mounted graph uses to place edge endpoints.
        final graph = tester.widget<GraphView<NodeDetails, EdgeDetails>>(
          find.byType(GraphView<NodeDetails, EdgeDetails>),
        );
        final controller = graph.controller;
        const author = 'fp:$_authorId';
        const accountlessPerson = 'fh:$_authorId';
        const post = 'fr:$_postId';
        Iterable<String> incomingSources() => controller
            .renderSnapshot
            .topology
            .edgesById
            .values
            .where((edge) => edge.destinationId == post)
            .map((edge) => edge.sourceId);

        expect(
          controller.renderSnapshot.topology.nodesById.keys,
          containsAll([author, accountlessPerson, post]),
        );
        expect(incomingSources(), isEmpty);

        cubit.selectRequest(_postId);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(cubit.state.selectedRequestId, _postId);
        expect(
          controller.renderSnapshot.topology.nodesById.keys,
          containsAll([author, accountlessPerson, post]),
          reason: 'Selection must leave both people and the Post on the Field',
        );
        expect(
          incomingSources(),
          [author],
          reason:
              'The only connection into this Post must come from its author',
        );
      },
    );
  }
}
