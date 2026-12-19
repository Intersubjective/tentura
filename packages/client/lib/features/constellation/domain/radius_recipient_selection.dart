import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'package:tentura_root/domain/constellation/layout/layout_geometry.dart';

/// Initial scene-space radius when no eligible person has a position.
const double kComposerMinRadius = 40;

/// Radius-based recipients with persistent manual selection overrides.
@immutable
final class RadiusRecipientSelection {
  /// Takes immutable snapshots of positions, eligibility and overrides.
  RadiusRecipientSelection({
    required this.center,
    required this.radius,
    required Map<String, LPoint> positions,
    required Set<String> eligible,
    Set<String> manualAdded = const {},
    Set<String> manualRemoved = const {},
    Map<String, Set<String>> tagMembers = const {},
    this.manualSelectionEnabled = false,
  }) : positions = Map<String, LPoint>.unmodifiable(positions),
       eligible = Set<String>.unmodifiable(eligible),
       manualAdded = Set<String>.unmodifiable(manualAdded),
       manualRemoved = Set<String>.unmodifiable(manualRemoved),
       tagMembers = Map<String, Set<String>>.unmodifiable({
         for (final e in tagMembers.entries)
           e.key: Set<String>.unmodifiable(e.value),
       });

  /// Center of the selection circle in scene coordinates.
  final LPoint center;

  /// Inclusive distance from [center] for automatic selection.
  final double radius;

  /// Scene positions keyed by person id.
  final Map<String, LPoint> positions;

  /// People who may be selected, including those without a position.
  final Set<String> eligible;

  /// People selected independently of the radius.
  final Set<String> manualAdded;

  /// People excluded independently of the radius; removal wins over addition.
  final Set<String> manualRemoved;

  /// Tag id → members of each picked tag; they are selected independently of
  /// the radius, so dropping a tag leaves everyone else as they were.
  final Map<String, Set<String>> tagMembers;

  /// Person taps toggle explicit selection while this mode is enabled.
  final bool manualSelectionEnabled;

  /// Eligible recipients inside the circle, manually added or picked by a
  /// tag, minus removals.
  Set<String> get selected {
    final tagged = {for (final ids in tagMembers.values) ...ids};
    return Set<String>.unmodifiable({
      for (final id in eligible)
        if (!manualRemoved.contains(id) &&
            (manualAdded.contains(id) ||
                tagged.contains(id) ||
                (positions.containsKey(id) &&
                    _distance(positions[id]!, center) <= radius)))
          id,
    });
  }

  /// Whether [id] has a position inside the circle.
  bool isInCircle(String id) {
    final position = positions[id];
    return position != null && _distance(position, center) <= radius;
  }

  /// Toggles effective membership and clears the opposite manual override.
  RadiusRecipientSelection toggle(String id) {
    final added = {...manualAdded};
    final removed = {...manualRemoved};
    if (selected.contains(id)) {
      final inRadius =
          positions.containsKey(id) &&
          _distance(positions[id]!, center) <= radius;
      // Outside the circle, dropping the manual addition is the whole undo,
      // unless a tag also holds the person.
      if (inRadius || tagMembers.values.any((ids) => ids.contains(id))) {
        removed.add(id);
      }
      added.remove(id);
    } else {
      added.add(id);
      removed.remove(id);
    }
    return _copyWith(manualAdded: added, manualRemoved: removed);
  }

  /// Picks [members] of tag [tagId]; a manual removal still wins.
  RadiusRecipientSelection addByTag(String tagId, Iterable<String> members) =>
      _copyWith(tagMembers: {...tagMembers, tagId: members.toSet()});

  /// Drops tag [tagId]; people inside the circle or added by hand stay.
  RadiusRecipientSelection removeByTag(String tagId) =>
      _copyWith(tagMembers: {...tagMembers}..remove(tagId));

  /// Changes the circle radius while preserving all manual overrides.
  RadiusRecipientSelection withRadius(double radius) =>
      _copyWith(radius: radius);

  RadiusRecipientSelection withManualSelectionEnabled(bool enabled) =>
      _copyWith(manualSelectionEnabled: enabled);

  /// Explicit addition persists even when the circle moves away.
  RadiusRecipientSelection addManually(String id) => _copyWith(
    manualAdded: {...manualAdded, id},
    manualRemoved: {...manualRemoved}..remove(id),
  );

  /// Moves the circle while preserving all manual overrides.
  RadiusRecipientSelection withCenter(LPoint center) =>
      _copyWith(center: center);

  /// Replaces who may be selected; overrides for others stay but select no one.
  RadiusRecipientSelection withEligible(Set<String> eligible) =>
      _copyWith(eligible: eligible);

  RadiusRecipientSelection withPersonPositions(Map<String, LPoint> updated) =>
      RadiusRecipientSelection(
        center: center,
        radius: radius,
        positions: {...positions, ...updated},
        eligible: eligible,
        manualAdded: manualAdded,
        manualRemoved: manualRemoved,
        tagMembers: tagMembers,
        manualSelectionEnabled: manualSelectionEnabled,
      );

  RadiusRecipientSelection _copyWith({
    LPoint? center,
    double? radius,
    Set<String>? manualAdded,
    Set<String>? manualRemoved,
    Map<String, Set<String>>? tagMembers,
    bool? manualSelectionEnabled,
    Set<String>? eligible,
  }) => RadiusRecipientSelection(
    center: center ?? this.center,
    radius: radius ?? this.radius,
    positions: positions,
    eligible: eligible ?? this.eligible,
    manualAdded: manualAdded ?? this.manualAdded,
    manualRemoved: manualRemoved ?? this.manualRemoved,
    tagMembers: tagMembers ?? this.tagMembers,
    manualSelectionEnabled:
        manualSelectionEnabled ?? this.manualSelectionEnabled,
  );

  /// Covers the third-nearest eligible position with ten percent extra room.
  ///
  /// With fewer than three positions, uses the farthest. Without eligible
  /// positions, returns [kComposerMinRadius].
  static double startRadius(
    LPoint center,
    Map<String, LPoint> positions,
    Set<String> eligible,
  ) {
    final distances = [
      for (final entry in positions.entries)
        if (eligible.contains(entry.key)) _distance(entry.value, center),
    ]..sort();
    if (distances.isEmpty) {
      return kComposerMinRadius;
    }
    return distances[distances.length < 3 ? distances.length - 1 : 2] * 1.1;
  }
}

double _distance(LPoint a, LPoint b) {
  final dx = a.x - b.x;
  final dy = a.y - b.y;
  return math.sqrt(dx * dx + dy * dy);
}
