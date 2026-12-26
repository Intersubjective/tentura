// #1046: sibling Field reads use Tentura V2 direct routing (not Hasura proxy).

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/constellation/data/repository/constellation_field_hide_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_person_field_items_repository.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_person_field_item.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';

import 'fixtures/constellation_reference_fixture.dart';
import '../../support/remote_wire_harness.dart';

void main() {
  test('FieldHiddenItems repository calls V2', () async {
    final sent = <WireSent>[];
    final paths = <String>[];
    await withRemoteWire(
      {
        'FieldHiddenItems': {
          '__typename': 'query_root',
          'fieldHiddenItems': <dynamic>[],
        },
      },
      sent,
      (remote) async {
        final repo = ConstellationFieldHideRepository(remote);
        final rows = await repo.fetchHiddenItems();
        expect(rows, isEmpty);
        expect(sent.single.operationName, 'FieldHiddenItems');
        expect(paths.single, endsWith('/api/v2/graphql'));
      },
      requestPaths: paths,
    );
  });

  test('FieldHide person hide goes through V2 into the Field store', () async {
    final sent = <WireSent>[];
    final paths = <String>[];
    final field = ConstellationField(
      loadedAt: DateTime.utc(2026, 12, 1),
      context: '',
      peers: const [
        ConstellationPerson(id: 'ego', displayName: 'Ego'),
        ConstellationPerson(id: 'peer-wire', displayName: 'Peer'),
      ],
      edges: const [
        ConstellationTrustEdgeEntity(src: 'ego', dst: 'peer-wire', tier: 1),
      ],
      directContactIds: const ['peer-wire'],
    );
    await withRemoteWire(
      {
        'FieldHide': {
          '__typename': 'mutation_root',
          'fieldHide': true,
        },
      },
      sent,
      (remote) async {
        final store = constellationCaseForField(field);
        final loadCubit = ConstellationCubit(
          case_: store,
          viewer: kRefEgo,
        );
        await loadCubit.stream.firstWhere((state) => state.field != null);
        await loadCubit.close();
        final hideCase = ConstellationFieldHideCase(
          ConstellationFieldHideRepository(remote),
          store,
        );
        final result = await hideCase.hidePersonFromField(
          viewerId: 'ego',
          personId: 'peer-wire',
        );
        expect(result.outcome, ConstellationPersonFieldHideOutcome.hidden);
        expect(store.current.hiddenPersonIds, contains('peer-wire'));
        expect(sent.single.operationName, 'FieldHide');
        expect(sent.single.variables['targetKind'], 2);
        expect(sent.single.variables['targetId'], 'peer-wire');
      },
      requestPaths: paths,
    );
    expect(paths.single, endsWith('/api/v2/graphql'));
  });

  test('PersonFieldItems repository calls V2', () async {
    final sent = <WireSent>[];
    final paths = <String>[];
    await withRemoteWire(
      {
        'PersonFieldItems': {
          '__typename': 'query_root',
          'personFieldItems': {
            '__typename': 'v2_PersonFieldItemsPage',
            'items': <dynamic>[],
            'nextCursor': null,
            'counts': {
              '__typename': 'v2_PersonFieldCounts',
              'active': 0,
              'closed': 0,
              'hidden': 0,
            },
          },
        },
      },
      sent,
      (remote) async {
        final repo = ConstellationPersonFieldItemsRepository(remote);
        final page = await repo.fetch(
          personId: 'peer-1',
          bucket: ConstellationPersonFieldBucket.active,
          query: 'move',
        );
        expect(page.items, isEmpty);
        expect(sent.single.operationName, 'PersonFieldItems');
        expect(sent.single.variables['personId'], 'peer-1');
        expect(paths.single, endsWith('/api/v2/graphql'));
      },
      requestPaths: paths,
    );
  });
}
