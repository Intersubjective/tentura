import 'package:test/test.dart';
import 'package:tentura_server/api/controllers/graphql/custom_types.dart';
import 'package:tentura_server/api/controllers/graphql/mappers/constellation_gql_maps.dart';
import 'package:tentura_server/domain/entity/constellation_field.dart';

void main() {
  test('a Field peer offers a nullable list of non-null tag kinds', () {
    expect(
      {
        for (final field in gqlTypeConstellationPeer.fields)
          field.name: field.type.toString(),
      },
      containsPair('autoTagKinds', '[Int!]'),
    );
  });

  test('the Field response preserves all snapshot kinds, including non-chip '
      'kinds and an empty membership', () {
    final field = constellationFieldToGqlMap(
      ConstellationFieldSnapshot(
        loadedAt: DateTime.utc(2026, 12),
        context: '',
        peers: const [
          ConstellationPeerRecord(id: 'ann', autoTagKinds: [0, 1, 2, 8]),
          ConstellationPeerRecord(id: 'bob'),
        ],
        edges: const [],
        requests: const [],
        peersCapped: false,
        requestsCapped: false,
      ),
    );
    expect(
      field['peers'],
      unorderedEquals([
        allOf(
          containsPair('id', 'ann'),
          containsPair('autoTagKinds', [0, 1, 2, 8]),
        ),
        allOf(containsPair('id', 'bob'), containsPair('autoTagKinds', isEmpty)),
      ]),
    );
  });
}
