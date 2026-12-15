import 'package:meta/meta.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

/// Stored as the column value: 0 is the viewer's single favourite, 1 the
/// rolling history.
enum ConstellationLayoutSnapshotKind { favourite, history }

/// Why a snapshot was written; stored as the enum index.
enum ConstellationLayoutSnapshotReason { manual, restore, reset, rebuild }

/// A saved tag position, independent of the live magnet revision.
typedef ConstellationLayoutSnapshotMagnet = ({
  String tagId,
  double xUnits,
  double yUnits,
});

/// A saved Field layout of one viewer.
@immutable
final class ConstellationLayoutSnapshot {
  const ConstellationLayoutSnapshot({
    required this.id,
    required this.kind,
    required this.reason,
    required this.anchorCount,
    required this.createdAt,
    this.anchors = const [],
    this.magnets,
  });

  final List<ConstellationLayoutSnapshotAnchor> anchors;

  /// Null for anchors-only snapshots. An empty list clears all live magnets.
  final List<ConstellationLayoutSnapshotMagnet>? magnets;
  final String id;
  final ConstellationLayoutSnapshotKind kind;
  final ConstellationLayoutSnapshotReason reason;
  final int anchorCount;
  final DateTime createdAt;
}

/// A snapshot coordinate, independent of the live anchor revision.
@immutable
final class ConstellationLayoutSnapshotAnchor {
  const ConstellationLayoutSnapshotAnchor({
    required this.targetKind,
    required this.targetId,
    required this.x,
    required this.y,
    required this.coordinateSpaceVersion,
  });

  final ConstellationAnchorTargetKind targetKind;
  final String targetId;
  final double x;
  final double y;
  final int coordinateSpaceVersion;
}
