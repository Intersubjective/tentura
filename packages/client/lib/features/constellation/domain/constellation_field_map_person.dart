import 'constellation_field_unread_glow.dart';

/// Scene graph id prefix for a private phantom on the Field map (`fh:`).
const kConstellationFieldPhantomGraphPrefix = 'fh:';

/// Whether [personId] is a private phantom ("not on Tentura yet") on the Field.
bool constellationFieldPersonIdIsPhantom(String personId) =>
    personId.startsWith('PH');

/// Scene graph id for an account peer or private phantom on the Field map.
String constellationFieldMapPersonGraphId(String personId) =>
    constellationFieldPersonIdIsPhantom(personId)
    ? '$kConstellationFieldPhantomGraphPrefix$personId'
    : constellationFieldPersonGraphId(personId);

/// Domain ids of everyone who may appear as a person marker on the map for
/// tag membership (peers the UI lists on the field plus private phantoms).
Set<String> constellationFieldTagMemberIdsOnMap({
  required Iterable<String> peerIdsOnMap,
  required Iterable<String> phantomIds,
}) => {...peerIdsOnMap, ...phantomIds};
