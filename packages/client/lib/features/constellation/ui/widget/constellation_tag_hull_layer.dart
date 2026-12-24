import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';

import 'package:tentura/design_system/tentura_tag_colors.dart';
import 'package:tentura/design_system/tentura_tokens.dart';
import 'package:tentura/features/constellation/domain/constellation_field_map_person.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../util/constellation_magnet_label_clearance.dart';
import '../util/constellation_tap_resolver.dart';

/// Scene-space margin the hull keeps around the nodes it encloses.
const kConstellationTagHullPadding = 56.0;

const _hullAlphaUnselected = 0.18;
const _hullAlphaSelected = 0.32;
const _hullOutlineWidth = 1.0;

/// Own-tag hull paint order: unselected tags first, then selected (on top).
List<PersonTag> constellationTagHullPaintOrder(
  List<PersonTag> tags,
  Set<String> selectedTagIds,
) => [
  for (final tag in tags)
    if (!selectedTagIds.contains(tag.id)) tag,
  for (final tag in tags)
    if (selectedTagIds.contains(tag.id)) tag,
];

/// Scene-space hull path around member node centres (same geometry as the layer).
Path buildConstellationTagHullPath(List<Offset> centres) {
  var hull = Path();
  for (final centre in centres) {
    hull = Path.combine(
      PathOperation.union,
      hull,
      Path()..addOval(
        Rect.fromCircle(center: centre, radius: kConstellationTagHullPadding),
      ),
    );
  }
  final ring = _convexHull(centres);
  if (ring.length > 2) {
    hull = Path.combine(
      PathOperation.union,
      hull,
      Path()..addPolygon(ring, true),
    );
  }
  return hull;
}

/// Scene-space hit test for own-tag hulls. Call `update` when tags, selection,
/// or member positions change; `tagHullAt` is cheap on repeated pointer moves.
///
/// Returns null when the point hits a map node (people, Requests, Posts) or
/// lies outside every hull. Topmost hull matches `constellationTagHullPaintOrder`.
class ConstellationTagHullHitTester {
  ConstellationTagHullHitTester({required this.hitsMapNode});

  /// Whether the point hits any Field node body (not hull empty space).
  final bool Function(Offset scenePoint) hitsMapNode;

  late GraphController<NodeDetails, EdgeDetails> _controller;
  late List<PersonTag> _tags;
  late Set<String> _selectedTagIds;
  late Set<String> Function(String tagId) _peopleOf;

  final Map<String, _CachedTagHullPath> _pathsByTagId = {};

  /// How many times [buildConstellationTagHullPath] ran since construction or
  /// [clearPathBuildCountForTesting].
  @visibleForTesting
  int pathBuildCount = 0;

  @visibleForTesting
  void clearPathBuildCountForTesting() => pathBuildCount = 0;

  void update({
    required GraphController<NodeDetails, EdgeDetails> controller,
    required List<PersonTag> tags,
    required Set<String> selectedTagIds,
    required Set<String> Function(String tagId) peopleOf,
  }) {
    _controller = controller;
    _tags = tags;
    _selectedTagIds = selectedTagIds;
    _peopleOf = peopleOf;

    final liveIds = <String>{};
    for (final tag in tags) {
      liveIds.add(tag.id);
      final centres = _memberCentres(tag.id);
      if (centres.isEmpty) {
        _pathsByTagId.remove(tag.id);
        continue;
      }
      final cached = _pathsByTagId[tag.id];
      if (cached != null && _sameCentres(cached.centres, centres)) {
        continue;
      }
      pathBuildCount++;
      _pathsByTagId[tag.id] = _CachedTagHullPath(
        centres: centres,
        path: buildConstellationTagHullPath(centres),
      );
    }
    _pathsByTagId.removeWhere((id, _) => !liveIds.contains(id));
  }

  /// Own-tag id whose hull contains [scenePoint], or null.
  /// A dragged person covers the pointer and carries their own hulls with
  /// them. Only a different tag can be a membership drop target.
  String? tagHullAt(Offset scenePoint, {String? droppingPersonId}) {
    if (droppingPersonId == null && hitsMapNode(scenePoint)) {
      return null;
    }
    final paintOrder = constellationTagHullPaintOrder(_tags, _selectedTagIds);
    for (var i = paintOrder.length - 1; i >= 0; i--) {
      final tag = paintOrder[i];
      if (droppingPersonId != null &&
          _peopleOf(tag.id).contains(droppingPersonId)) {
        continue;
      }
      final cached = _pathsByTagId[tag.id];
      if (cached != null && cached.path.contains(scenePoint)) {
        return tag.id;
      }
    }
    return null;
  }

  List<Offset> _memberCentres(String tagId) => [
    for (final id in _peopleOf(tagId))
      ?_controller.getPositionOrNullForId(
        constellationFieldMapPersonGraphId(id),
      ),
  ];
}

final class _CachedTagHullPath {
  const _CachedTagHullPath({required this.centres, required this.path});

  final List<Offset> centres;
  final Path path;
}

bool _sameCentres(List<Offset> a, List<Offset> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

/// A soft hull around the Field people of every own tag that has someone on
/// the map: the padded convex hull of their nodes in the tag's colour.
/// Selected tags are drawn brighter with a thin outline and on top; the tag a
/// press and hold lifted is outlined and casts a shadow. Sits in the scene
/// beneath the nodes; reads positions only and never moves a node.
/// Automatic tags never get a hull (callers pass own tags only).
class ConstellationTagHullLayer extends StatelessWidget {
  const ConstellationTagHullLayer({
    required this.controller,
    required this.tags,
    required this.selectedTagIds,
    required this.peopleOf,
    this.liftedTagId,
    super.key,
  });

  /// The key of the hull of tag [tagId].
  static Key hullKey(String tagId) => ValueKey('constellation-tag-hull-$tagId');

  final GraphController<NodeDetails, EdgeDetails> controller;

  /// Own tags that have at least one person on the Field, in tag order.
  final List<PersonTag> tags;

  /// Own tags currently selected in the lens; hulls for these ids highlight.
  final Set<String> selectedTagIds;

  /// Ids of the people in the own tag with the given id.
  final Set<String> Function(String tagId) peopleOf;

  /// The own tag a press and hold on its hull lifted into a drag, if any.
  final String? liftedTagId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final swatches = theme.extension<TenturaTagColors>()!.swatches;
    final l10n = L10n.of(context)!;
    final paintOrder = constellationTagHullPaintOrder(tags, selectedTagIds);
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: controller,
        builder: (_, _) => Stack(
          fit: StackFit.expand,
          children: [
            for (final tag in paintOrder)
              if (_centres(tag.id) case final centres when centres.isNotEmpty)
                CustomPaint(
                  key: hullKey(tag.id),
                  painter: _HullPainter(
                    centres: centres,
                    fillColor: swatches[tag.color % swatches.length].accent
                        .withValues(
                          alpha: selectedTagIds.contains(tag.id)
                              ? _hullAlphaSelected
                              : _hullAlphaUnselected,
                        ),
                    outlineColor:
                        selectedTagIds.contains(tag.id) || liftedTagId == tag.id
                        ? swatches[tag.color % swatches.length].accent
                        : null,
                    lift: liftedTagId == tag.id
                        ? (
                            color: theme.colorScheme.shadow,
                            elevation: context.tt.fieldTagHullLiftElevation,
                          )
                        : null,
                    semanticsLabel: l10n.peopleTagsPersonChipSemantics(
                      tag.name,
                    ),
                    semanticsHint: l10n.constellationTagHullDragHint,
                    textDirection: Directionality.of(context),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  List<Offset> _centres(String tagId) => [
    for (final id in peopleOf(tagId))
      ?controller.getPositionOrNullForId(
        constellationFieldMapPersonGraphId(id),
      ),
  ];
}

/// Keep labels at reading size as the map zooms. Place each above its
/// uppermost visible member, clear of markers, names and earlier labels.
class ConstellationTagLabelLayout extends MultiChildLayoutDelegate {
  ConstellationTagLabelLayout({
    required this.controller,
    required this.members,
    required this.cameraInsets,
    required this.frameHolder,
  }) : super(
         relayout: Listenable.merge([controller, controller.cameraRevision]),
       );

  final GraphController<NodeDetails, EdgeDetails> controller;
  final Map<String, Set<String>> members;
  final EdgeInsets cameraInsets;
  final ConstellationPresentationFrameHolder frameHolder;

  @override
  void performLayout(Size size) {
    final viewport = Offset.zero & size;
    final safe = cameraInsets.deflateRect(viewport);
    final bounds = safe.isEmpty ? viewport : safe;
    final frame = frameHolder.frame;
    final occupied = [
      ...?frame?.bodies.values,
      ...?frame?.labels.values,
      ...?frame?.chips.values,
    ];
    final radius = kConstellationTagHullPadding * controller.cameraScale;
    // Leave room beside the hull for another tag sharing its members.
    final constraints = BoxConstraints(
      maxWidth: bounds.width / 2,
      maxHeight: bounds.height,
    );
    for (final entry in members.entries) {
      final label = layoutChild(entry.key, constraints);
      Offset? top;
      for (final id in entry.value) {
        final scene = controller.getPositionOrNullForId(
          constellationFieldMapPersonGraphId(id),
        );
        if (scene == null) continue;
        final point = controller.sceneToViewportLocal(scene);
        if (!viewport.contains(point)) continue;
        // Keep the first of two equally central members on the top row.
        // A zoom round trip can change their distances by a rounding error.
        if (top == null ||
            point.dy < top.dy ||
            (point.dy == top.dy &&
                (point.dx - bounds.center.dx).abs() + precisionErrorTolerance <
                    (top.dx - bounds.center.dx).abs())) {
          top = point;
        }
      }
      if (top == null) {
        positionChild(entry.key, size.bottomRight(Offset.zero));
        continue;
      }
      final wanted = fitFieldControlWithin(
        Rect.fromCenter(
          center: top - Offset(0, radius + label.height / 2),
          width: label.width,
          height: label.height,
        ),
        bounds,
      );
      final placed = clearMagnetOfLabels(
        wanted,
        // Fitting a label against the top edge must not push it back
        // over the member's disc and steal empty-space drag gestures.
        [...occupied, Rect.fromCircle(center: top, radius: radius)],
        bounds: bounds,
        fittedViewport: bounds,
        gap: 0,
        allowDiagonal: true,
      );
      positionChild(entry.key, placed.topLeft);
      occupied.add(placed);
    }
  }

  @override
  bool shouldRelayout(ConstellationTagLabelLayout oldDelegate) => true;
}

class _HullPainter extends CustomPainter {
  const _HullPainter({
    required this.centres,
    required this.fillColor,
    required this.semanticsLabel,
    required this.semanticsHint,
    required this.textDirection,
    this.outlineColor,
    this.lift,
  });

  final List<Offset> centres;
  final Color fillColor;
  final Color? outlineColor;

  /// Set while the hull is lifted: the shadow it casts.
  final ({Color color, double elevation})? lift;
  final String semanticsLabel;
  final String semanticsHint;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    final hull = buildConstellationTagHullPath(centres);
    if (lift case (:final color, :final elevation)) {
      canvas.drawShadow(hull, color, elevation, false);
    }
    canvas.drawPath(hull, Paint()..color = fillColor);
    final stroke = outlineColor;
    if (stroke != null) {
      canvas.drawPath(
        hull,
        Paint()
          ..color = stroke
          ..style = PaintingStyle.stroke
          ..strokeWidth = _hullOutlineWidth,
      );
    }
  }

  @override
  SemanticsBuilderCallback get semanticsBuilder =>
      (_) => [
        CustomPainterSemantics(
          rect: buildConstellationTagHullPath(centres).getBounds(),
          properties: SemanticsProperties(
            label: semanticsLabel,
            hint: semanticsHint,
            textDirection: textDirection,
          ),
        ),
      ];

  @override
  bool shouldRepaint(_HullPainter old) =>
      old.fillColor != fillColor ||
      old.outlineColor != outlineColor ||
      old.lift != lift ||
      !_sameCentres(old.centres, centres);

  @override
  bool shouldRebuildSemantics(_HullPainter old) =>
      old.semanticsLabel != semanticsLabel ||
      old.semanticsHint != semanticsHint ||
      old.textDirection != textDirection ||
      !_sameCentres(old.centres, centres);
}

/// Andrew's monotone chain; the points of the convex hull in order.
List<Offset> _convexHull(List<Offset> points) {
  if (points.length < 3) return points;
  final sorted = [
    ...points,
  ]..sort((a, b) => a.dx != b.dx ? a.dx.compareTo(b.dx) : a.dy.compareTo(b.dy));
  double cross(Offset o, Offset a, Offset b) =>
      (a.dx - o.dx) * (b.dy - o.dy) - (a.dy - o.dy) * (b.dx - o.dx);
  List<Offset> half(Iterable<Offset> input) {
    final chain = <Offset>[];
    for (final p in input) {
      while (chain.length >= 2 &&
          cross(chain[chain.length - 2], chain.last, p) <= 0) {
        chain.removeLast();
      }
      chain.add(p);
    }
    return chain..removeLast();
  }

  return [...half(sorted), ...half(sorted.reversed)];
}
