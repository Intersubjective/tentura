import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/data/gql/_g/constellation_field_fetch.data.gql.dart';
import 'package:tentura/features/constellation/data/model/constellation_field_mapper.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';

import '../fixtures/auto_tag_field_wire.dart';

void main() {
  test('Field peers retain only chip kinds and never inherit membership '
      'from another peer or from graph edges', () {
    final wire = autoTagFieldWire({
      ...trustedFieldPeers,
      'Ubob': [1, 3, 4, 5, 6, 7, 8],
    });
    // The chips are a wire fact, even when no trust edges are supplied.
    (wire['constellationField'] as Map)['edges'] = <Object?>[];
    final data = GConstellationFieldFetchData.fromJson(wire)!;
    final field = mapConstellationFieldFromFieldFetch(data.constellationField);
    expect(
      {for (final peer in field.peers) peer.id: peer.autoTagKinds},
      {
        'Uann': {
          ConstellationAutoTagKind.mutualContact,
          ConstellationAutoTagKind.iTrust,
          ConstellationAutoTagKind.trustsMe,
        },
        'Ubob': {ConstellationAutoTagKind.iTrust},
        'Ucid': <ConstellationAutoTagKind>{},
      },
    );
  });
}
