import 'package:meta/meta.dart';

import 'package:tentura/domain/contacts/contact_name_overlay.dart';
import 'package:tentura/domain/entity/profile.dart';

import 'constellation_anchor_composition.dart';
import 'entity/constellation_field.dart';

/// One person of the field's population (#253, D4): the map and the list
/// show exactly these people.
@immutable
class ConstellationFieldPerson {
  const ConstellationFieldPerson({
    required this.id,
    required this.name,
    this.handle,
    this.isViewer = false,
    this.isDirectContact = false,
    this.contactOnly = false,
  });

  final String id;

  /// Display name, or the id when the field has no name for the person.
  final String name;
  final String? handle;
  final bool isViewer;

  /// The viewer trusts this person directly (#246).
  final bool isDirectContact;

  /// A contact node without content: identity only (#246, Q5).
  final bool contactOnly;

  @override
  bool operator ==(Object other) =>
      other is ConstellationFieldPerson &&
      other.id == id &&
      other.name == name &&
      other.handle == handle &&
      other.isViewer == isViewer &&
      other.isDirectContact == isDirectContact &&
      other.contactOnly == contactOnly;

  @override
  int get hashCode =>
      Object.hash(id, name, handle, isViewer, isDirectContact, contactOnly);
}

/// The people on the field: everyone the composition puts on the map (the
/// viewer, kept peers, pinned people, support-path people and every direct
/// contact), ordered by name. The viewer comes first.
List<ConstellationFieldPerson> constellationFieldPeople({
  required ConstellationField field,
  required ConstellationComposedPresentation composition,
  required String viewerId,
  required String viewerName,
}) {
  final projection = field.resolvedAnchorProjection;
  final peerById = <String, ConstellationPerson>{
    for (final peer in projection.supportPeers) peer.id: peer,
    for (final peer in projection.pinnedPeers) peer.id: peer,
    for (final peer in field.peers) peer.id: peer,
  };
  final direct = field.directContactIds.toSet();
  final people = <ConstellationFieldPerson>[
    for (final id in composition.eligiblePersonIds)
      if (id != viewerId)
        ConstellationFieldPerson(
          id: id,
          name: _nameOf(peerById[id]) ?? id,
          handle: peerById[id]?.handle,
          isDirectContact: direct.contains(id),
          contactOnly: peerById[id]?.contactOnly ?? false,
        ),
  ]..sort(_byName);
  return [
    ConstellationFieldPerson(id: viewerId, name: viewerName, isViewer: true),
    ...people,
  ];
}

/// Whether [person] matches a name search: every word of [query] is found,
/// ignoring case (and «ё» vs «е»), in the name or the handle.
bool constellationPersonMatches(
  ConstellationFieldPerson person,
  String query,
) => constellationNameMatches('${person.name} ${person.handle ?? ''}', query);

bool constellationNameMatches(String name, String query) {
  final words = _fold(query).split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  final haystack = _fold(name);
  return words.every(haystack.contains);
}

/// People tab inline search (#1394): match the row title ([Profile.shownName])
/// and the account display name on the secondary line.
bool friendsTrustedPeopleSearchMatches(Profile profile, String query) {
  final haystack = '${profile.shownName} ${profile.canonicalSecondaryLabel}'
      .trim();
  return constellationNameMatches(haystack, query);
}

String? _nameOf(ConstellationPerson? peer) {
  if (peer == null) {
    return null;
  }
  final shown = profileWithContactOverlay(
    Profile(id: peer.id, displayName: peer.displayName ?? ''),
  ).shownName.trim();
  return shown.isEmpty ? null : shown;
}

/// Map/list label for a field person when a live profile lookup is available.
///
/// Prefer [liveProfile]'s [Profile.shownName] (contact overlay applied) so
/// in-app renames stay aligned with [ConstellationCubit.profileForPersonId].
String constellationFieldPersonShownName({
  required ConstellationFieldPerson person,
  Profile? liveProfile,
}) {
  final live = liveProfile?.shownName.trim();
  if (live != null && live.isNotEmpty) {
    return live;
  }
  return person.name;
}

String _fold(String text) =>
    text.toLowerCase().replaceAll('ё', 'е').replaceAll('@', '');

int _byName(ConstellationFieldPerson a, ConstellationFieldPerson b) {
  final byName = _fold(a.name).compareTo(_fold(b.name));
  return byName != 0 ? byName : a.id.compareTo(b.id);
}
