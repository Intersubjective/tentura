import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/domain/constellation_field_map_person.dart';
import 'package:tentura/features/constellation/domain/constellation_tag_filter.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';

void main() {
  group('constellationFieldMapPersonGraphId', () {
    test('account peers use fp', () {
      expect(constellationFieldMapPersonGraphId('ann'), 'fp:ann');
    });

    test('private phantoms use fh', () {
      expect(
        constellationFieldMapPersonGraphId('PHpat00000001'),
        'fh:PHpat00000001',
      );
    });
  });

  group('tag lens counts phantoms with account peers', () {
    const trio = 'T-trio';
    const filter = ConstellationTagFilter(selectedOwn: {trio});

    Set<String> ownTags(String id) => switch (id) {
      'ann' || 'bob' || 'PHpat' => {trio},
      _ => const {},
    };

    const peers = [
      ConstellationPerson(id: 'ann', displayName: 'PalA'),
      ConstellationPerson(id: 'bob', displayName: 'PalB'),
    ];

    Phantom phantom({required List<String> tags}) => Phantom(
      id: 'PHpat',
      displayName: 'Pat',
      hasPrivateAvatar: false,
      ownTagIds: tags,
      inviteState: PhantomInviteState.none,
      createdAt: DateTime.utc(2026, 1, 1),
    );

    test('phantom listed after peers in tag membership', () {
      final lens = ConstellationTagLens(
        filter: filter,
        people: peers,
        phantoms: [
          phantom(tags: const [trio]),
        ],
        ownTagIdsOf: ownTags,
        viewerId: 'ego',
      );

      expect(lens.brightPeopleCount, 3);
      expect(lens.brightPhantomIds, {'PHpat'});
    });

    test('phantom listed before peers in tag membership', () {
      final lens = ConstellationTagLens(
        filter: filter,
        people: peers.reversed,
        phantoms: [
          phantom(tags: const [trio]),
        ],
        ownTagIdsOf: ownTags,
        viewerId: 'ego',
      );

      expect(lens.brightPeopleCount, 3);
    });
  });
}
