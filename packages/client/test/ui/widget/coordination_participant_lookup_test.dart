import 'package:flutter/material.dart';
import 'package:test/test.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/widget/coordination_participant_lookup.dart';

void main() {
  test(
    'participant identity prefers the viewer, then the roster, then the visible author',
    () {
      const author = Profile(
        id: 'author1',
        displayName: 'Author',
        image: ImageEntity(id: 'author-photo'),
      );
      const viewer = Profile(
        id: 'author1',
        displayName: 'Viewer',
        image: ImageEntity(id: 'viewer-photo'),
      );
      final row = BeaconParticipant(
        id: 'p-ann',
        beaconId: 'b1',
        userId: author.id,
        userTitle: 'Ann',
        handle: 'ann',
        userHasPicture: true,
        userImageId: 'img1',
        role: 0,
        status: 0,
        roomAccess: 0,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      final profile = profileForBeaconParticipant(row);
      expect(profile.displayName, 'Ann');
      expect(profile.handle, 'ann');
      expect(profile.image?.id, 'img1');
      expect(
        profileForBeaconParticipant(row.copyWith(userHasPicture: false)).image,
        isNull,
      );

      final rosterMatch = profileForParticipant(
        [row],
        author.id,
        authorProfile: author,
      );
      expect(rosterMatch.displayName, 'Ann');
      expect(rosterMatch.image?.id, 'img1');
      expect(
        profileForParticipant(
          [row],
          author.id,
          authorProfile: author,
          viewerProfile: viewer,
        ),
        viewer,
      );

      final unknown = lookupL10n(const Locale('ru')).unknownPerson;
      final missing = profileForParticipant(
        [row],
        'x9',
        authorProfile: author,
        viewerProfile: viewer,
      );
      expect(missing, const Profile(id: 'x9'));
      expect(missing.displayLabel(unknown), unknown);
      expect(participantDisplayLabel([row], author.id, unknown), 'Ann');
      final missingLabel = participantDisplayLabel([row], 'x9', unknown);
      expect(missingLabel, unknown);
      expect(missingLabel, isNot(contains('x9')));

      expect(
        profileForParticipant(const [], author.id, authorProfile: author),
        author,
      );
    },
  );

  group('profileForParticipant viewer fallback', () {
    const viewer = Profile(id: 'me', displayName: 'Current User');

    test('uses viewer profile when id matches and not in participants', () {
      final profile = profileForParticipant(
        const [],
        'me',
        viewerProfile: viewer,
      );
      expect(profile.displayName, 'Current User');
    });

    test('prefers viewer profile over empty participant row for self', () {
      final profile = profileForParticipant(
        const [],
        'me',
        viewerProfile: viewer,
      );
      expect(profile.id, 'me');
      expect(profile.displayName, isNotEmpty);
    });
  });
}
