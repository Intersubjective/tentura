import 'constellation_anchor_composition.dart';
import 'constellation_trust_badge.dart';
import 'entity/constellation_field.dart';

/// The people on the field whose online presence the field asks for.
///
/// Watch mapped contacts, mutual-trust people and shared-Request bond peers
/// together. The server still decides whose status may be disclosed.
Set<String> constellationPresenceWatchIds({
  required ConstellationField? field,
  required ConstellationComposedPresentation? composition,
  required String viewerId,
}) {
  if (field == null || composition == null || viewerId.isEmpty) {
    return const <String>{};
  }
  final projection = field.resolvedAnchorProjection;
  final people = {
    for (final peer in projection.supportPeers) peer.id: peer,
    for (final peer in projection.pinnedPeers) peer.id: peer,
    for (final peer in field.peers) peer.id: peer,
  };
  final contacts = field.directContactIds.toSet();
  final badges = constellationTrustBadges(field: field, viewerId: viewerId);
  return Set.unmodifiable(<String>{
    for (final id in composition.eligiblePersonIds)
      if (people[id] case final person? when id != viewerId)
        if (person.fieldMembership != ConstellationFieldMembership.temporary &&
            person.pinState != 'tombstone' &&
            person.pinState != 'blockedByMe' &&
            (contacts.contains(id) ||
                badges[id] == ConstellationTrustBadge.mutual ||
                person.fieldMembership == ConstellationFieldMembership.bond))
          id,
  });
}
