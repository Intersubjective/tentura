import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/constellation_field.dart';

ConstellationRequestRecord _record({
  required List<String> pending,
  required bool muted,
}) => ConstellationRequestRecord(
  id: 'B1',
  authorId: 'U1',
  title: 'Move a sofa',
  status: 0,
  needs: const [],
  hasCoordinates: false,
  isMine: true,
  viewerHasActiveHelpOffer: false,
  viewerIsRoomParticipant: false,
  viewerHasForwardEdge: false,
  helpOfferCount: 2,
  pendingHelpOfferUserIds: pending,
  viewerMuted: muted,
);

void main() {
  group('An identity-only Field Request has no waiting offers and no mute', () {
    test('for an inaccessible pin', () {
      const record = ConstellationRequestRecord.placeholder(
        'B1',
        pinState: 'blockedByMe',
      );
      expect(record.pendingHelpOfferUserIds, isEmpty);
      expect(record.viewerMuted, isFalse);
    });

    test('for a deleted pin', () {
      const record = ConstellationRequestRecord.tombstone('B1');
      expect(record.pendingHelpOfferUserIds, isEmpty);
      expect(record.viewerMuted, isFalse);
    });
  });

  group('Field Request equality', () {
    test('holds for separately built records with the same values', () {
      final a = _record(pending: ['U2', 'U3'], muted: true);
      final b = _record(pending: ['U2', 'U3'], muted: true);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('tells apart different people waiting', () {
      final base = _record(pending: ['U2', 'U3'], muted: false);
      expect(base, isNot(_record(pending: ['U2', 'U4'], muted: false)));
      expect(base, isNot(_record(pending: ['U2'], muted: false)));
      expect(base, isNot(_record(pending: [], muted: false)));
    });

    test('tells apart the order in which people wait', () {
      expect(
        _record(pending: ['U2', 'U3'], muted: false),
        isNot(_record(pending: ['U3', 'U2'], muted: false)),
      );
    });

    test('tells a muted Request from an unmuted one', () {
      expect(
        _record(pending: ['U2'], muted: true),
        isNot(_record(pending: ['U2'], muted: false)),
      );
    });
  });
}
