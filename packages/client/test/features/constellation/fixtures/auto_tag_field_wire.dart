import '../../../support/constellation_field_wire_fixture.dart';

const fieldPeerNames = {'Uann': 'Ann', 'Ubob': 'Bob', 'Ucid': 'Cid'};
const trustedFieldPeers = <String, List<int>?>{
  'Uann': [0, 1, 2, 8],
  'Ubob': [1],
  'Ucid': null,
};

/// The Field response, not the global People membership list. A missing row
/// means the peer isn't on the Field; a null kind list keeps the peer visible.
Map<String, dynamic> autoTagFieldWire([
  Map<String, List<int>?> kinds = trustedFieldPeers,
  Map<String, List<int>?>? graph,
]) {
  final data = constellationFieldWire(
    now: DateTime.utc(2026, 12, 1),
    viewerId: 'ego',
    contacts: {for (final id in kinds.keys) id: fieldPeerNames[id]!},
    phantoms: const [],
  );
  final field = data['constellationField'] as Map<String, dynamic>;
  for (final peer in field['peers'] as List<Map<String, dynamic>>) {
    peer['autoTagKinds'] = kinds[peer['id']];
  }
  // Trust lines can be omitted from a projection independently of the chips.
  final links = graph ?? kinds;
  field['directContactIds'] = [
    for (final e in links.entries)
      if (e.value?.contains(1) ?? false) e.key,
  ];
  field['edges'] = [
    for (final e in links.entries)
      for (final direction in e.value ?? const <int>[])
        if (direction == 1 || direction == 2)
          {
            '__typename': 'v2_ConstellationEdge',
            'src': direction == 1 ? 'ego' : e.key,
            'dst': direction == 1 ? e.key : 'ego',
            'tier': 1,
          },
  ];
  return data;
}
