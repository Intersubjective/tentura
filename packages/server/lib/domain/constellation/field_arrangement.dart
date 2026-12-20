import 'dart:math' as math;

import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_fit_cluster.dart';
import 'package:tentura_root/domain/constellation/constellation_gather.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura_root/domain/constellation/constellation_path_resolution.dart';
import 'package:tentura_root/domain/constellation/constellation_rearrange_all.dart';
import 'package:tentura_server/consts/constellation_consts.dart';

import '../entity/beacon_kind.dart';
import '../entity/constellation_field.dart';
import '../entity/constellation_tag_magnet.dart';

typedef FieldGroup = ({String? tagId, List<String>? personIds});

/// Selected IDs that are not people on the viewer's Field, such as another
/// owner's person or a merged one.
final class FieldInvalidNodes implements Exception {
  const FieldInvalidNodes(this.ids);
  final List<String> ids;
}

typedef FieldPoints = Map<String, ConstellationPoint>;
typedef FieldGroupSummary = ({
  String? tagId,
  int count,
  ConstellationPoint centre,
});
typedef FieldArrangement = ({
  FieldPoints positions,
  List<FieldGroupSummary> groups,
});

const _body = 64.0;
const _gap = 16.0;
const _spacing = (_body + _gap) / kConstellationRingUnitPixels;
const _limit = kConstellationCoordinateMaxUnits;

ConstellationPoint _units(ConstellationPoint p) {
  final a = constellationPointToV1Anchor(p);
  return (x: a.xUnits, y: a.yUnits);
}

/// The same nodes are available to Field reads and to pin operations.
extension FieldNodes on ConstellationFieldSnapshot {
  Iterable<ConstellationPeerRecord> fieldUsers(String viewerId) => peers.where(
    (peer) => peer.id != viewerId && peer.displayName != null,
  );

  Map<String, ConstellationRequestRecord> get fieldRequests => {
    for (final request in [...requests, ...anchorProjection.pinnedRequests])
      if (request.kind == BeaconKind.request.value && !request.isPlaceholder)
        request.id: request,
  };

  Map<String, ConstellationAnchorTarget> fieldTargets(String viewerId) => {
    for (final p in fieldUsers(viewerId))
      p.id: ConstellationAnchorTarget.person(p.id),
    for (final p in phantoms) p.id: ConstellationAnchorPhantomTarget(p.id),
    for (final id in fieldRequests.keys)
      id: ConstellationAnchorTarget.beacon(id),
  };
}

/// Resolve unspecified positions once, using the shared automatic layout for
/// nodes without a stored anchor. The preview signs the resulting coordinates.
FieldPoints fieldPinPositions({
  required String viewerId,
  required ConstellationFieldSnapshot field,
  required Set<String> ids,
  required FieldPoints positions,
  required Map<String, ConstellationAnchorPosition> pins,
}) {
  final result = {
    for (final id in ids)
      if (pins[id] case final pin?) id: (x: pin.xUnits, y: pin.yUnits),
    ...positions,
  };
  if (result.length == ids.length) return result;
  final requests = field.fieldRequests;
  final people = {
    for (final p in field.fieldUsers(viewerId)) p.id,
    for (final p in field.phantoms) p.id,
  };
  final satellites = <String, List<String>>{};
  for (final request in requests.values) {
    if (request.authorId != viewerId) {
      (satellites[request.authorId] ??= []).add(request.id);
    }
  }
  final layout = computeConstellationLayout(
    egoId: viewerId,
    paths: _paths(viewerId, people, field),
    keptPeerIds: people,
    visibleRequestsByAuthor: satellites,
    egoOwnRequestIds: {
      for (final r in requests.values)
        if (r.authorId == viewerId) r.id,
    },
    pinnedPersonIds: people.intersection(pins.keys.toSet()),
    pinnedRequestIds: requests.keys.toSet().intersection(pins.keys.toSet()),
    anchorByNodeId: pins,
    nodeSizes: {
      for (final id in [viewerId, ...people, ...requests.keys])
        id: (width: _body, height: _body),
    },
  );
  final occupied = {
    ...result.values,
    for (final p in pins.values) (x: p.xUnits, y: p.yUnits),
  };
  for (final id in ids.where((id) => !result.containsKey(id))) {
    final point = layout.positions[id];
    final proposed = point == null ? (x: 0.0, y: 0.0) : _units(point);
    final free = _freeCell(proposed, occupied, occupied);
    result[id] = free;
    occupied.add(free);
  }
  return result;
}

ConstellationPathResolution _paths(
  String viewerId,
  Set<String> people,
  ConstellationFieldSnapshot field,
) {
  final all = {viewerId, ...people};
  return resolveConstellationPaths(
    egoId: viewerId,
    visiblePeerIds: all,
    holderIds: all,
    edges: [
      for (final e in field.edges) (src: e.src, dst: e.dst, tier: e.tier),
    ],
  );
}

/// Resolve memberships only against people on this owner's Field. A synthetic
/// group key is local to this layout; it must never become a tag magnet.
FieldArrangement arrangeField({
  required String viewerId,
  required ConstellationFieldSnapshot field,
  required List<FieldGroup> groups,
  required FieldPoints pins,
  required List<ConstellationTagMagnet> magnets,
  required bool gather,
  required bool movePins,
}) {
  final people = {
    for (final p in field.fieldUsers(viewerId)) p.id: p.ownTagIds,
    for (final p in field.phantoms) p.id: p.ownTagIds,
  };
  final rejected = {
    for (final group in groups)
      ...?group.personIds?.where((id) => !people.containsKey(id)),
  };
  if (rejected.isNotEmpty) throw FieldInvalidNodes(rejected.toList());
  final members = <String, Set<String>>{};
  for (final (i, group) in groups.indexed) {
    final key = group.tagId ?? 'group:$i';
    final ids = switch (group) {
      (tagId: final tag?, personIds: null) => {
        for (final e in people.entries)
          if (e.value.contains(tag)) e.key,
      },
      (tagId: null, personIds: final ids?) => ids.toSet(),
      _ => throw const FormatException('Specify either tagId or personIds'),
    };
    if (members.containsKey(key) || ids.isEmpty) {
      throw const FormatException('Expected distinct, non-empty Field groups');
    }
    members[key] = ids;
  }
  final selected = members.values.expand((ids) => ids).toSet();
  final all = {viewerId, ...people.keys};
  final ConstellationPlacedLayoutInput input = (
    egoId: viewerId,
    paths: _paths(viewerId, people.keys.toSet(), field),
    automaticKeptPeerIds: people.keys.toSet(),
    pinnedPersonIds: {},
    pinnedRequestIds: {},
    supportPersonIds: {},
    anchorByNodeId: {},
    priorHints: null,
    nodeSizes: {for (final id in all) id: (width: _body, height: _body)},
    satelliteRequestIdsByAuthor: {},
    requestAuthorById: {},
    egoOwnRequestIds: {},
    spacing: _gap,
    maxHops: 3,
    viewportClass: ConstellationViewportClass.expanded,
    footprints: {},
    rearrangeOwnTagPeopleByTagId: members,
    rearrangeTagMagnetsByTagId: {
      for (final m in magnets)
        m.tagId: constellationV1AnchorToPoint(
          ConstellationAnchorPosition(
            xUnits: m.xUnits,
            yUnits: m.yUnits,
            coordinateSpaceVersion: kConstellationCoordinateSpaceVersionV1,
          ),
        ),
    },
  );
  ConstellationPoint requirePoint(FieldPoints points, String id) =>
      points[id] ?? (throw const FormatException('Group is not on the Field'));

  final proposed = <String, ConstellationPoint>{};
  final centres = <String, ConstellationPoint>{};
  if (gather) {
    final loose = computeConstellationPlacedLayout(input: input);
    for (final MapEntry(:key, value: ids) in members.entries) {
      final current = [
        for (final id in ids)
          (
            id: id,
            position: pins[id] ?? _units(requirePoint(loose.positions, id)),
          ),
      ];
      final centre = (
        x: current.fold<double>(0, (s, e) => s + e.position.x) / ids.length,
        y: current.fold<double>(0, (s, e) => s + e.position.y) / ids.length,
      );
      centres[key] = centre;
      final grid = ids.length == 1
          ? {ids.single: centre}
          : arrangeConstellationGather(members: current, spacing: _spacing);
      proposed.addAll(
        fitConstellationCluster(
          grid,
          centre,
          min: -_limit,
          max: _limit,
          spacing: _spacing,
        ),
      );
    }
  } else {
    final layout = computeConstellationRearrangeAll(input);
    for (final id in selected) {
      proposed[id] = _units(requirePoint(layout.pinned, id));
    }
    for (final e in layout.tagCentres.entries) {
      centres[e.key] = _units(e.value);
    }
  }
  final fixed = {
    for (final e in pins.entries)
      if (!movePins || !selected.contains(e.key)) e.key: e.value,
  };
  final occupied = fixed.values.toSet();
  final positions = <String, ConstellationPoint>{};
  for (final MapEntry(:key, :value) in proposed.entries) {
    final p = fixed[key] ?? _freeCell(value, occupied, fixed.values);
    occupied.add(p);
    positions[key] = p;
  }
  return (
    positions: positions,
    groups: [
      for (final (i, MapEntry(:key, :value)) in members.entries.indexed)
        (
          tagId: groups[i].tagId,
          count: value.length,
          centre: requirePoint(centres, key),
        ),
    ],
  );
}

/// Leave the shared job's writes untouched except for actual collisions or
/// preserved pins. Search successive cell perimeters, never clamp a cell.
ConstellationPoint _freeCell(
  ConstellationPoint p,
  Set<ConstellationPoint> occupied,
  Iterable<ConstellationPoint> fixed,
) {
  for (var r = 0; r <= 2 * _limit / _spacing; r++) {
    for (var dx = -r; dx <= r; dx++) {
      for (var dy = -r; dy <= r; dy++) {
        if (dx.abs() != r && dy.abs() != r) continue;
        final q = (x: p.x + dx * _spacing, y: p.y + dy * _spacing);
        if (q.x.abs() > _limit || q.y.abs() > _limit || occupied.contains(q)) {
          continue;
        }
        if (fixed.every(
          (a) =>
              math.pow(q.x - a.x, 2) + math.pow(q.y - a.y, 2) >=
              _spacing * _spacing - 1e-12,
        )) {
          return q;
        }
      }
    }
  }
  throw const FormatException('No free cell on the Field');
}
