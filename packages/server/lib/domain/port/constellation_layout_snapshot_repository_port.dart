import 'package:tentura_server/domain/entity/constellation_layout_snapshot.dart';

/// A viewer's saved Field layouts. Every write is one transaction and
/// idempotent by `(viewerId, clientOpId)`.
abstract interface class ConstellationLayoutSnapshotRepositoryPort {
  /// Favourite first, then history newest first.
  Future<List<ConstellationLayoutSnapshot>> list(String viewerId);

  /// Captures the viewer's anchors and tag magnets. History keeps the newest
  /// 20; a favourite replaces the previous one.
  Future<ConstellationLayoutSnapshot> save({
    required String viewerId,
    required ConstellationLayoutSnapshotKind kind,
    required ConstellationLayoutSnapshotReason reason,
    required String clientOpId,
  });

  /// Writes a `restore` history snapshot of the current layout, then makes the
  /// anchors and captured magnets match the surviving targets. Older layouts
  /// leave magnets alone. Throws snapshotNotFound for an id not owned by the viewer.
  Future<ConstellationLayoutSnapshot> restore({
    required String viewerId,
    required String snapshotId,
    required String clientOpId,
  });

  /// A history snapshot replaces the favourite for undo, and an empty ID
  /// clears the favourite. The current favourite's ID is a no-op.
  Future<void> restoreFavourite({
    required String viewerId,
    required String snapshotId,
    required String clientOpId,
  });
}
