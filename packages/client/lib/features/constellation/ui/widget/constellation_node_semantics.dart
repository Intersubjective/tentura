import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/constellation_trust_badge.dart';
import '../../domain/entity/constellation_field.dart';
import 'constellation_node_ring_layer.dart';
import 'constellation_request_status_marker.dart';
import 'constellation_tag_row.dart';

/// The viewer's own tags on a map person, in the tag store's display order.
List<PersonTag> constellationNodeOwnTags(
  PeopleTagsCase? store,
  NodeDetails node,
) {
  if (store == null) return const [];
  final ids = switch (node) {
    FieldPersonNode(:final id) => store.tagsOfPerson(id),
    FieldPhantomNode(phantom: Phantom(:final ownTagIds)) => ownTagIds,
    _ => const <String>[],
  };
  return [
    for (final tag in store.tags)
      if (ids.contains(tag.id)) tag,
  ];
}

String _ownTagCaption(L10n l10n, Iterable<String> names) =>
    l10n.constellationNodeOwnTagsSemantics(names.join(', '));

String constellationPlaceholderCaption(
  L10n l10n,
  String name,
  List<String> ownTagNames, {
  bool onPlate = false,
}) {
  final status = l10n.constellationPhantomStatus;
  if (ownTagNames.isEmpty) return onPlate ? name : '$name, $status';
  final tags = _ownTagCaption(l10n, ownTagNames);
  // Put the tags ahead of the status in the one-line visual plate so
  // truncation doesn't always hide the tags. The announcement reads in full.
  return onPlate ? '$name, $tags, $status' : '$name, $status, $tags';
}

/// Combined accessibility label for a Constellation map node (body + pin/status).
///
/// [online]: the person is online now (their presence halo is drawn).
/// [ownTagNames]: the viewer's own tags on the person, in tag order; the
/// person's automatic tags follow them in the label.
String constellationNodeSemanticLabel({
  required L10n l10n,
  required TenturaTokens tt,
  required ConstellationCubit cubit,
  required NodeDetails node,
  bool online = false,
  List<String> ownTagNames = const [],
  bool unreadAuthorRollup = false,
}) {
  return switch (node) {
    FieldPersonNode(:final person) => () {
      final field = cubit.state.field;
      final trust = field == null
          ? null
          : constellationTrustBadges(
              field: field,
              viewerId: cubit.viewerId,
            )[person.id];
      final pinState = cubit.fieldPersonById(person.id)?.pinState;
      final isNewOnField = cubit.isNewOnField(person.id);
      final shownName =
          cubit.profileForPersonId(person.id)?.shownName ?? person.shownName;
      final base = [
        if (pinState == 'tombstone')
          l10n.constellationPinAccountDeleted
        else if (isNewOnField)
          l10n.constellationFieldNewSemantics(shownName)
        else if (unreadAuthorRollup)
          l10n.constellationFieldUnreadAuthorSemantics(shownName)
        else
          shownName,
        if (pinState == 'blockedByMe') l10n.constellationPinBlocked,
        if (trust != null) constellationTrustBadgeLabel(l10n, trust),
        if (online) l10n.chatPresenceOnline,
      ].join(', ');
      final autoKinds = [
        for (final peer in field?.peers ?? const <ConstellationPerson>[])
          if (peer.id == person.id) ...peer.autoTagKinds,
      ];
      final tagParts = [
        if (ownTagNames.isNotEmpty) _ownTagCaption(l10n, ownTagNames),
        if (autoKinds.isNotEmpty)
          l10n.constellationNodeAutoTagsSemantics(
            [
              for (final kind in autoKinds)
                constellationAutoTagName(l10n, kind),
            ].join(', '),
          ),
      ];
      final labelled = tagParts.isEmpty
          ? base
          : '$base, ${tagParts.join('; ')}';
      if (cubit.isAnchored(ConstellationAnchorTarget.person(person.id))) {
        return '$labelled, ${l10n.constellationPinMarkerSemantics}';
      }
      return labelled;
    }(),
    FieldPhantomNode(:final id, :final label) =>
      ownTagNames.isEmpty && cubit.isNewOnField(id)
          ? l10n.constellationFieldNewSemantics(label)
          : constellationPlaceholderCaption(
              l10n,
              cubit.isNewOnField(id)
                  ? l10n.constellationFieldNewSemantics(label)
                  : label,
              ownTagNames,
            ),
    FieldBeaconNode(request: final request?) => () {
      if (request.isPlaceholder) {
        return '${constellationPinStateLabel(l10n, request.pinState)}, '
            '${l10n.constellationPinMarkerSemantics}';
      }
      final title = request.title.trim();
      final titlePart = title.isEmpty
          ? l10n.beaconViewTitle
          : '${l10n.beaconViewTitle}: $title';
      final markerParts = constellationRequestMarkerSemantics(
        l10n: l10n,
        tt: tt,
        rawStatus: request.status,
        isPinned: cubit.isAnchored(
          ConstellationAnchorTarget.beacon(request.id),
        ),
      );
      final label = markerParts.isEmpty
          ? titlePart
          : '$titlePart, ${markerParts.join(', ')}';
      if (request.hasUnread) {
        return l10n.constellationFieldUnreadBeaconSemantics(label);
      }
      return label;
    }(),
    FieldBeaconNode(post: final post?) => () {
      final excerpt = post.rootExcerpt.trim();
      var label = excerpt.isEmpty
          ? l10n.postCreateMenuPost
          : '${l10n.postCreateMenuPost}: $excerpt';
      if (cubit.isAnchored(ConstellationAnchorTarget.beacon(post.id))) {
        label = '$label, ${l10n.constellationPinMarkerSemantics}';
      }
      if (post.hasUnread) {
        return l10n.constellationFieldUnreadBeaconSemantics(label);
      }
      return label;
    }(),
    _ => '',
  };
}
