import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/contacts/contact_name_overlay.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_request_status_marker.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/beacon_schedule_presenter.dart';

/// Two title lines plus two provenance lines, also reserved by scene layout.
const kConstellationRequestMapLabelMaxLines = 4;

/// The title of a Request on the Field, or neutral text when it has none.
String constellationTitleText(L10n l10n, ConstellationRequest request) {
  final title = request.title.trim();
  if (title.isNotEmpty) {
    return title;
  }
  return l10n.constellationNeedUnspecified;
}

/// Timing snippet using beacon-schedule semantics (event vs deadline by nullability).
String? constellationTimingSnippet(
  L10n l10n,
  ConstellationRequest request, {
  DateTime? now,
}) {
  final beacon = _scheduleBeacon(request);
  final presentation = beaconSchedulePresentation(
    beacon: beacon,
    l10n: l10n,
    now: now,
  );
  return presentation?.visibleText;
}

/// Coverage snippet from author-supplied coordination status only — never from offer counts.
String? constellationCoverageSnippet(L10n l10n, ConstellationRequest request) {
  final status = BeaconStatus.fromSmallint(request.status);
  return switch (status) {
    BeaconStatus.needsMoreHelp => l10n.beaconPhaseNeedsMoreHelp,
    BeaconStatus.enoughHelp =>
      '${l10n.coordinationEnoughHelp} · ${l10n.constellationCoverageBackupsWelcome}',
    _ => null,
  };
}

/// Text list card (#352): title as the primary line, then timing · coverage.
({String title, String? meta}) constellationRequestCardText(
  L10n l10n,
  ConstellationRequest request, {
  DateTime? now,
}) {
  final meta = <String>[
    ?constellationTimingSnippet(l10n, request, now: now),
    ?constellationCoverageSnippet(l10n, request),
  ];
  return (
    title: constellationTitleText(l10n, request),
    meta: meta.isEmpty ? null : meta.join(' · '),
  );
}

/// One semantics announcement for a Field list Request card; status marker
/// labels that already appear in the card metadata are not repeated (#9gc4g).
String constellationRequestFieldListSemanticsLabel(
  L10n l10n,
  TenturaTokens tt,
  ConstellationRequest request, {
  required bool isPinned,
  DateTime? now,
}) {
  final card = constellationRequestCardText(l10n, request, now: now);
  final markerSemantics = constellationRequestMarkerSemantics(
    l10n: l10n,
    tt: tt,
    rawStatus: request.status,
    isPinned: isPinned,
  );
  final dedupedMarkers = [
    for (final marker in markerSemantics)
      if (card.meta == null || !card.meta!.contains(marker)) marker,
  ];
  return [
    card.title,
    if (card.meta != null) card.meta,
    ...dedupedMarkers,
  ].join('. ');
}

/// UX1 satellite label: title · timing · coverage (unknown parts omitted).
String constellationRequestLabelText(
  L10n l10n,
  ConstellationRequest request, {
  DateTime? now,
}) {
  final parts = <String>[
    constellationTitleText(l10n, request),
    ?constellationTimingSnippet(l10n, request, now: now),
    ?constellationCoverageSnippet(l10n, request),
  ];
  return parts.join(' · ');
}

/// D16 held-state annotation shown alongside the request, never hiding it.
String? constellationHeldAnnotation(L10n l10n, ConstellationRequest request) {
  return switch (request.heldState) {
    ConstellationHeldState.mine => l10n.constellationHeldMine,
    ConstellationHeldState.offered => l10n.constellationHeldOffered,
    ConstellationHeldState.participant => l10n.constellationHeldParticipant,
    ConstellationHeldState.forwarded => switch (request.forwardedBy) {
      final fwd? when fwd.id.isNotEmpty => () {
        final name = profileWithContactOverlay(
          Profile(id: fwd.id, displayName: fwd.displayName ?? ''),
        ).shownName.trim();
        return name.isNotEmpty
            ? l10n.attentionCardForwardedBy(name)
            : l10n.constellationHeldForwarded;
      }(),
      _ => l10n.constellationHeldForwarded,
    },
    ConstellationHeldState.none => null,
  };
}

/// First-hop peer id on the selected path to [authorId], or null when direct / ego-owned.
String? constellationConnectionThroughPeerId({
  required String egoId,
  required String authorId,
  required Map<String, String> parent,
}) {
  if (authorId == egoId) {
    return null;
  }
  if (parent[authorId] == egoId) {
    return null;
  }
  var node = authorId;
  while (true) {
    final nextParent = parent[node];
    if (nextParent == null) {
      return null;
    }
    if (nextParent == egoId) {
      return node;
    }
    node = nextParent;
  }
}

/// Resolve the frozen §0.6 connection label, or null when no intermediary applies.
String? constellationConnectionLabelText(
  L10n l10n, {
  required String? throughPeerName,
}) {
  final name = throughPeerName?.trim();
  if (name == null || name.isEmpty) {
    return null;
  }
  return l10n.constellationConnectionLabel(name);
}

Beacon _scheduleBeacon(ConstellationRequest request) => Beacon(
  createdAt: DateTime.fromMillisecondsSinceEpoch(0),
  updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
  startAt: request.startAt,
  endAt: request.endAt,
  deadlineDate: request.deadlineDate,
  status: BeaconStatus.fromSmallint(request.status),
);
