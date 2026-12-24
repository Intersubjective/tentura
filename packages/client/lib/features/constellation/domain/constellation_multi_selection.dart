import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_formation_arrangement.dart';

import 'package:tentura_root/domain/constellation/constellation_sector_arrangement.dart';
import 'package:tentura_root/domain/constellation/layout/layout_geometry.dart';

/// Most nodes one arrangement can move. The writes go to the outbox in
/// batches of `kConstellationPlacementBatchCap`.
const int kConstellationSectorMaxItems = 256;

/// How a rubber-band box changes the selection (#642).
enum ConstellationBoxMerge {
  /// The box's nodes become the selection.
  replace,

  /// The box's nodes join the selection (Shift, or a touch box).
  add,

  /// Each of the box's nodes flips in or out (Ctrl/Cmd).
  toggle,
}

/// Which part of the sector the user is dragging (#644).
enum ConstellationSectorEdge {
  /// The edge the sector starts from (counterclockwise on screen).
  start,

  /// The edge it ends at (clockwise on screen).
  end,
}

/// The selected nodes «Arrange in a sector» can place (drawn on the map and
/// draggable), by graph node id with where they were drawn, and how many
/// selected ones it cannot.
typedef ConstellationSectorItems = ({
  Map<String, ConstellationAnchorTarget> targets,
  List<ConstellationSectorMember> members,
  int skipped,
});

/// What a shape preview arranges, captured when it opens: the nodes, where
/// each was drawn then, and the room each takes. Later moves of those nodes
/// show on the map but do not change the preview or what Apply writes.
@immutable
final class ConstellationShapeInputs {
  const ConstellationShapeInputs({
    required this.items,
    required this.minSpacing,
  });

  /// Nothing to arrange.
  static const none = ConstellationShapeInputs(
    items: (targets: {}, members: [], skipped: 0),
    minSpacing: 0,
  );

  final ConstellationSectorItems items;
  final double minSpacing;
}

/// The arrangement the user is editing before it is written (#644): its
/// [formation], a centre anywhere on the field, the inner and outer radius of
/// the band a sector fills, the direction it faces, the sector's width, the
/// [spread] of a row, grid or circle, and the [inputs] it arranges, frozen
/// when it opened.
@immutable
final class ConstellationSectorDraft {
  const ConstellationSectorDraft({
    required this.centre,
    required this.radius,
    required this.direction,
    this.span = kConstellationSectorDefaultSpan,
    this.inputs = ConstellationShapeInputs.none,
    this.formation = ConstellationFormation.sector,
    this.spread = 1,
    double outerRadius = 0,
    // A private field cannot be a named initializing formal.
    // ignore: prefer_initializing_formals
  }) : _outerRadius = outerRadius;

  final ConstellationShapeInputs inputs;

  final ConstellationFormation formation;

  /// Neighbour spacing of a row, grid or circle in footprints
  /// ([ConstellationShapeInputs.minSpacing]): 1 when it opens, scaled by
  /// Size.
  final double spread;

  /// Neighbour spacing of a row, grid or circle, in scene units.
  double get spacing => inputs.minSpacing * spread;

  /// A row, grid or circle sized down so far that neighbours are closer
  /// than the room a node takes.
  bool get crowded =>
      formation != ConstellationFormation.sector &&
      inputs.items.members.length >= 2 &&
      spread < 1 - 1e-9;

  /// Scene coordinates.
  final LPoint centre;

  /// Inner radius of the band: the first ring, in scene units.
  final double radius;

  final double _outerRadius;

  /// Outer radius of the band: the last ring, in scene units; never less
  /// than [radius] (one ring when they are equal).
  double get outerRadius => math.max(_outerRadius, radius);

  /// The sector's bisector: radians, scene coordinates (y down; 0 points
  /// right).
  final double direction;

  /// Sector width in radians, up to the whole circle.
  final double span;

  /// The angle the sector starts at (its [ConstellationSectorEdge.start]).
  double get start => direction - span / 2;

  /// The angle the sector ends at (its [ConstellationSectorEdge.end]).
  double get end => direction + span / 2;

  bool get isFullCircle => span >= kConstellationSectorMaxSpan - 1e-9;

  ConstellationSectorDraft copyWith({
    ConstellationShapeInputs? inputs,
    ConstellationFormation? formation,
    double? spread,
    LPoint? centre,
    double? radius,
    double? outerRadius,
    double? direction,
    double? span,
  }) {
    final inner = math.max(0, radius ?? this.radius).toDouble();
    return ConstellationSectorDraft(
      centre: centre ?? this.centre,
      inputs: inputs ?? this.inputs,
      formation: formation ?? this.formation,
      spread: spread ?? this.spread,
      radius: inner,
      // An inner radius dragged past the outer one pushes it along.
      outerRadius: math.max(outerRadius ?? this.outerRadius, inner),
      direction: _normalize(direction ?? this.direction),
      span: (span ?? this.span).clamp(
        kConstellationSectorMinSpan,
        kConstellationSectorMaxSpan,
      ),
    );
  }

  /// Size: the inner and outer radius and the [spread] all scaled by
  /// [factor]; the centre, heading and width stay.
  ConstellationSectorDraft scaled(double factor) => copyWith(
    radius: radius * factor,
    outerRadius: outerRadius * factor,
    spread: spread * factor,
  );

  /// [edge] turned by [delta] radians while the other edge stays put, as
  /// when dragging one side of a pie slice. The width stops at its limits.
  ConstellationSectorDraft withEdgeMoved(
    ConstellationSectorEdge edge,
    double delta,
  ) {
    switch (edge) {
      case ConstellationSectorEdge.end:
        final width = _clampSpan(span + delta);
        return copyWith(direction: start + width / 2, span: width);
      case ConstellationSectorEdge.start:
        final width = _clampSpan(span - delta);
        return copyWith(direction: end - width / 2, span: width);
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ConstellationSectorDraft &&
      other.inputs == inputs &&
      other.formation == formation &&
      other.spread == spread &&
      other.centre == centre &&
      other.radius == radius &&
      other.outerRadius == outerRadius &&
      other.direction == direction &&
      other.span == span;

  @override
  int get hashCode => Object.hash(
    inputs,
    formation,
    spread,
    centre,
    radius,
    outerRadius,
    direction,
    span,
  );
}

double _clampSpan(double span) =>
    span.clamp(kConstellationSectorMinSpan, kConstellationSectorMaxSpan);

/// The foremost interaction owns taps and dismissal. Choose can cover any
/// existing selection without changing its tools or targets.
enum ConstellationSelectionMode { inspect, select, arrange, sector, choose }

enum SectorSubmission { idle, preparing, failed }

/// Field multi-selection (#642): people and Requests/Posts picked for a bulk
/// action. Selecting never changes the person panel or the focus spotlight.
@immutable
final class ConstellationMultiSelection {
  const ConstellationMultiSelection({
    this.arranging = false,
    this.selecting = false,
    this.targets = const {},
    this.sector,
    this.submission = SectorSubmission.idle,
    this.chooseTargets,
  });

  static const empty = ConstellationMultiSelection();

  /// Field «Arranging» mode (#938): touch may move saved nodes; pan elsewhere.
  final bool arranging;

  /// Box-select and tap-to-toggle inside [arranging]; legacy «Select several».
  final bool selecting;

  /// Selected nodes in the order they were picked.
  final Set<ConstellationAnchorTarget> targets;

  /// Set while the user edits an «Arrange in sector».
  final ConstellationSectorDraft? sector;
  final SectorSubmission submission;

  /// A caller's unconfirmed picks. Null means no Choose is in progress;
  /// an empty set is still a pending choice.
  final Set<ConstellationAnchorTarget>? chooseTargets;

  bool get choosing => chooseTargets != null;
  bool get handlesBack => choosing || arranging;
  Set<ConstellationAnchorTarget> get activeTargets => chooseTargets ?? targets;

  ConstellationSelectionMode get mode {
    if (choosing) return ConstellationSelectionMode.choose;
    if (sector != null) return ConstellationSelectionMode.sector;
    if (arranging) return ConstellationSelectionMode.arrange;
    if (isActive) return ConstellationSelectionMode.select;
    return ConstellationSelectionMode.inspect;
  }

  ConstellationMultiSelection withChooseTargets(
    Set<ConstellationAnchorTarget>? picks,
  ) => ConstellationMultiSelection(
    arranging: arranging,
    selecting: selecting,
    targets: targets,
    sector: sector,
    submission: submission,
    chooseTargets: picks == null ? null : Set.unmodifiable(picks),
  );

  int get count => targets.length;

  bool get isEmpty => targets.isEmpty;

  /// The selection bar or arranging chrome is shown.
  bool get isActive => arranging || selecting || targets.isNotEmpty;

  bool contains(ConstellationAnchorTarget target) => targets.contains(target);

  /// The other selected nodes that move with [grabbed] when it is dragged,
  /// as in a graphics editor: the rest of the selection when [grabbed] is
  /// part of it, nothing when it is not (it then moves alone and the
  /// selection stays as it is) or while a sector is being aimed.
  Set<ConstellationAnchorTarget> dragGroupFor(
    ConstellationAnchorTarget grabbed,
  ) => choosing || sector != null || !targets.contains(grabbed)
      ? const {}
      : {
          for (final target in targets)
            if (target != grabbed) target,
        };

  /// Whether the selection can be arranged in a sector: people, Requests
  /// and Posts alike, at least two of them.
  bool get canArrange => canArrangeCount(count);

  static bool canArrangeCount(int count) => count >= 2 && count <= kConstellationSectorMaxItems;

  ConstellationMultiSelection toggle(ConstellationAnchorTarget target) {
    final next = {...activeTargets};
    if (!next.remove(target)) next.add(target);
    return _with(targets: next);
  }

  ConstellationMultiSelection addAll(
    Iterable<ConstellationAnchorTarget> added,
  ) => _with(targets: {...activeTargets, ...added});

  ConstellationMultiSelection removeAll(
    Iterable<ConstellationAnchorTarget> removed,
  ) => _with(targets: {...activeTargets}..removeAll(removed));

  /// The nodes of a rubber-band box, merged as [merge] says.
  ConstellationMultiSelection applyBox(
    Iterable<ConstellationAnchorTarget> inside,
    ConstellationBoxMerge merge,
  ) => switch (merge) {
    ConstellationBoxMerge.replace => _with(targets: {...inside}),
    ConstellationBoxMerge.add => addAll(inside),
    ConstellationBoxMerge.toggle => _with(
      targets: {
        for (final target in activeTargets)
          if (!inside.contains(target)) target,
        for (final target in inside)
          if (!activeTargets.contains(target)) target,
      },
    ),
  };

  /// The select tool on or off; the selection itself stays.
  ConstellationMultiSelection withSelecting(bool selecting) =>
      _with(selecting: selecting);

  ConstellationMultiSelection withArranging(bool arranging) =>
      _with(arranging: arranging);

  /// Drops selected nodes and any sector draft; keeps [arranging] / [selecting].
  ConstellationMultiSelection clearedTargets() => ConstellationMultiSelection(
    arranging: arranging,
    selecting: selecting,
  );

  ConstellationMultiSelection withSector(ConstellationSectorDraft? sector, {
    SectorSubmission submission = SectorSubmission.idle,
  }) =>
      choosing
      ? this
      : ConstellationMultiSelection(
          arranging: arranging,
          selecting: selecting,
          targets: targets,
          sector: sector,
          submission: submission,
        );

  /// A changed selection drops a sector being aimed at the old one.
  ConstellationMultiSelection _with({
    bool? arranging,
    bool? selecting,
    Set<ConstellationAnchorTarget>? targets,
  }) {
    if (choosing) return targets == null ? this : withChooseTargets(targets);
    final nextTargets = targets ?? this.targets;
    if (!this.arranging && this.targets.isNotEmpty && nextTargets.isEmpty) {
      return empty;
    }
    return ConstellationMultiSelection(
      arranging: arranging ?? this.arranging,
      selecting: selecting ?? this.selecting,
      targets: Set.unmodifiable(nextTargets),
      sector: _sameTargets(nextTargets) ? sector : null,
    );
  }

  bool _sameTargets(Set<ConstellationAnchorTarget> other) =>
      const SetEquality<ConstellationAnchorTarget>().equals(targets, other);

  @override
  bool operator ==(Object other) =>
      other is ConstellationMultiSelection &&
      other.arranging == arranging &&
      other.selecting == selecting &&
      other.sector == sector &&
      other.submission == submission &&
      const SetEquality<ConstellationAnchorTarget>().equals(
        other.chooseTargets,
        chooseTargets,
      ) &&
      const ListEquality<ConstellationAnchorTarget>().equals(
        other.targets.toList(),
        targets.toList(),
      );

  @override
  int get hashCode => Object.hash(
    arranging,
    selecting,
    sector,
    submission,
    Object.hashAll(targets),
    const SetEquality<ConstellationAnchorTarget>().hash(chooseTargets),
  );
}

double _normalize(double angle) {
  var result = angle % (2 * math.pi);
  if (result > math.pi) result -= 2 * math.pi;
  return result;
}
