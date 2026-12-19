import 'dart:async';

import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import 'package:tentura_root/domain/constellation/layout/layout_geometry.dart';
import '../port/constellation_anchor_repository_port.dart';

/// Most entries the viewer’s history keeps; the oldest falls off.
const int kConstellationArrangementHistoryLimit = 50;

/// One undoable arrangement action.
sealed class ArrangementEntry {
  const ArrangementEntry();
}

/// Anchor placements / unpins sent as one logical step (possibly several
/// server batches).
final class AnchorBatchEntry extends ArrangementEntry {
  /// [changes] maps each target to its anchor before and after the action;
  /// `null` means unpinned.
  AnchorBatchEntry.placement({
    required this.changes,
    required this.newOpId,
    this.readConfirmed,
    this.tagMagnetsBefore,
    this.tagMagnetsAfter,
  });

  final Map<
    ConstellationAnchorTarget,
    ({
      ConstellationAnchorPosition? before,
      ConstellationAnchorPosition? after,
    })
  >
  changes;
  final String Function() newOpId;

  /// Settled placements replay only where the expected position still holds.
  /// Guard the write with that row's revision in case it moves after the read.
  final Map<ConstellationAnchorTarget, ConstellationAnchor> Function()?
  readConfirmed;

  /// Optional tag-magnet scene positions paired with this anchor batch (e.g.
  /// tag-area drag). Undo restores [tagMagnetsBefore]; redo applies
  /// [tagMagnetsAfter]. When null, magnet state is not part of this entry.
  final Map<String, LPoint>? tagMagnetsBefore;
  final Map<String, LPoint>? tagMagnetsAfter;

  // An absent anchor has no row in the projection. Keep the revision of the
  // deletion this entry performed, not the latest Field-wide revision.
  final _deletionRevisions =
      <ConstellationAnchorTarget, ConstellationAnchorRevision>{};

  List<ConstellationAnchorApplyOp> _ops({required bool undo}) {
    final current = readConfirmed?.call();
    final ops = <ConstellationAnchorApplyOp>[];
    for (final entry in changes.entries) {
      final (:before, :after) = entry.value;
      final anchor = current?[entry.key];
      final expected = undo ? after : before;
      if (current != null && anchor?.position != expected) {
        continue;
      }
      final position = undo ? before : after;
      ops.add(
        ConstellationAnchorApplyOp(
          clientOpId: newOpId(),
          kind: position == null
              ? ConstellationAnchorOpKind.delete
              : ConstellationAnchorOpKind.upsert,
          target: entry.key,
          position: position,
          ifRevision:
              anchor?.revision ??
              (expected == null ? _deletionRevisions[entry.key] : null),
        ),
      );
    }
    return ops;
  }
}

/// A local-only layout move.
final class LocalLayoutEntry extends ArrangementEntry {
  LocalLayoutEntry({required this.before, required this.after});

  final Map<String, ConstellationAnchorPosition> before;
  final Map<String, ConstellationAnchorPosition> after;
}

/// A server snapshot restore; [snapshotId] is the snapshot that undoes it.
final class SnapshotRestoreEntry extends ArrangementEntry {
  const SnapshotRestoreEntry({required this.snapshotId});

  final String snapshotId;
}

/// Replacing a favourite changes no live anchors. [beforeId] and [afterId]
/// are the favourite before and after the step ('' when there was none);
/// each is also the snapshot that brings that favourite back, because the
/// server keeps a replaced favourite's id when it moves it to history.
final class FavouriteSnapshotEntry extends ArrangementEntry {
  const FavouriteSnapshotEntry({required this.beforeId, required this.afterId});
  final String beforeId;
  final String afterId;
}

/// A «Tidy up»: the post-layout offsets before and after it.
final class TidyOffsetEntry extends ArrangementEntry {
  const TidyOffsetEntry({required this.before, required this.after});

  final Map<String, LPoint> before;
  final Map<String, LPoint> after;
}

/// Bounded undo / redo stack of Field arrangement for one viewer.
final class ConstellationArrangementHistory {
  ConstellationArrangementHistory({
    required this.applyOps,
    required this.restoreSnapshot,
    required this.applyLocalLayout,
    required this.flushPlacementOutbox,
    required this.saveSnapshot,
    required this.newOpId,
    this.applyTidyOffsets,
    this.restoreFavourite,
    this.applyTagMagnets,
  });

  /// Sends one batch; false if it was abandoned before settling.
  /// Individual outcomes are delivered through [acknowledgeOperation].
  final Future<bool> Function(List<ConstellationAnchorApplyOp> ops) applyOps;

  /// Restores a snapshot; returns the id of the snapshot written before it.
  final Future<String?> Function(String snapshotId) restoreSnapshot;
  final Future<void> Function(Map<String, ConstellationAnchorPosition> layout)
  applyLocalLayout;
  final Future<void> Function() flushPlacementOutbox;
  final Future<String> Function(String reason) saveSnapshot;
  final String Function() newOpId;
  Future<void> Function(Map<String, LPoint> offsets)? applyTidyOffsets;

  /// Makes `snapshotId` the favourite ('' clears it) only while `expectedId`
  /// is still the favourite. Returns the favourite afterwards, or null when
  /// the favourite changed, so another session's favourite is never replaced.
  final Future<String?> Function({
    required String expectedId,
    required String snapshotId,
  })?
  restoreFavourite;

  /// Applies local tag-magnet positions for undo/redo of [AnchorBatchEntry].
  final Future<void> Function(Map<String, LPoint> positions)? applyTagMagnets;

  static const _batchCap = 400;

  final _undo = <ArrangementEntry>[];
  final _redo = <ArrangementEntry>[];
  int _generation = 0;
  final _pendingOps = <String, void Function(ConstellationAnchorOpResult)>{};

  /// Apply the outbox result to the replay that issued this operation.
  void acknowledgeOperation(ConstellationAnchorOpResult outcome) =>
      _pendingOps.remove(outcome.clientOpId)?.call(outcome);

  // Outbox settlement can precede the inverse reaching the other stack.
  final _changes = StreamController<void>.broadcast();
  Stream<void> get changes => _changes.stream;

  Future<void> dispose() {
    clear();
    return _changes.close();
  }

  /// Invalidate in-flight replays as well as the entries still on the stacks.
  void clear() {
    _generation++;
    _undo.clear();
    _redo.clear();
    _pendingOps.clear();
    _changes.add(null);
  }

  int get length => _undo.length;
  ArrangementEntry? get nextUndo => _undo.lastOrNull;
  ArrangementEntry? get nextRedo => _redo.lastOrNull;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// Pushes [entry] and clears redo; the result is the handle for [markFailed].
  ArrangementEntry record(ArrangementEntry entry) {
    _redo.clear();
    _undo.add(entry);
    if (_undo.length > kConstellationArrangementHistoryLimit) {
      _undo.removeAt(0);
    }
    _changes.add(null);
    return entry;
  }

  /// The entry's write failed: it can be neither undone nor redone.
  void markFailed(ArrangementEntry handle) {
    if (_undo.remove(handle) || _redo.remove(handle)) _changes.add(null);
  }

  /// Flushes the placement outbox so the snapshot sees every pending write.
  Future<String?> saveSnapshotBeforeBulkAction(
    String reason, {
    Future<String> Function(String reason)? prepare,
  }) async {
    final generation = _generation;
    await flushPlacementOutbox();
    if (generation != _generation) return null;
    final id = await (prepare ?? saveSnapshot)(reason);
    return generation == _generation ? id : null;
  }

  Future<bool> undo() => _replay(undo: true);

  Future<bool> redo() => _replay(undo: false);

  Future<bool> _replay({required bool undo}) async {
    final source = undo ? _undo : _redo;
    if (source.isEmpty) return false;
    final generation = _generation;
    final entry = source.removeLast();
    _changes.add(null);
    final inverse = await _run(
      entry,
      undo: undo,
      generation: generation,
    );
    if (inverse == null || generation != _generation) return false;
    (undo ? _redo : _undo).add(inverse);
    _changes.add(null);
    return true;
  }

  /// The entry to keep for the opposite direction, or null on failure.
  Future<ArrangementEntry?> _run(
    ArrangementEntry entry, {
    required bool undo,
    required int generation,
  }) async {
    switch (entry) {
      case final AnchorBatchEntry e:
        final ops = e._ops(undo: undo);
        // Start with eligible targets, then subtract individual rejections.
        final applied = {for (final op in ops) op.target};
        for (var i = 0; i < ops.length; i += _batchCap) {
          final end = i + _batchCap < ops.length ? i + _batchCap : ops.length;
          final batch = ops.sublist(i, end);
          for (final op in batch) {
            _pendingOps[op.clientOpId] = (outcome) {
              if (outcome.status == ConstellationAnchorOpStatus.rejected) {
                applied.remove(op.target);
              } else if (op.kind == ConstellationAnchorOpKind.delete) {
                final revision = outcome.resultingTargetRevision;
                if (revision != null) {
                  e._deletionRevisions[op.target] = revision;
                }
              }
            };
          }
          try {
            if (!await applyOps(batch) || generation != _generation) {
              return null;
            }
          } finally {
            for (final op in batch) {
              _pendingOps.remove(op.clientOpId);
            }
          }
        }
        if (applied.isEmpty && e.changes.isNotEmpty) return null;
        final before = e.tagMagnetsBefore;
        final after = e.tagMagnetsAfter;
        final apply = applyTagMagnets;
        if (before != null && after != null && apply != null) {
          await apply(undo ? before : after);
        }
        if (applied.length == e.changes.length) return e;
        return AnchorBatchEntry.placement(
          changes: {
            for (final change in e.changes.entries)
              if (applied.contains(change.key)) change.key: change.value,
          },
          newOpId: e.newOpId,
          readConfirmed: e.readConfirmed,
          tagMagnetsBefore: before,
          tagMagnetsAfter: after,
        ).._deletionRevisions.addAll(e._deletionRevisions);
      case final LocalLayoutEntry e:
        await applyLocalLayout(undo ? e.before : e.after);
        return e;
      case final TidyOffsetEntry e:
        await applyTidyOffsets?.call(undo ? e.before : e.after);
        return e;
      case final FavouriteSnapshotEntry e:
        final restore = restoreFavourite;
        if (restore == null) return e;
        final current = await restore(
          expectedId: undo ? e.afterId : e.beforeId,
          snapshotId: undo ? e.beforeId : e.afterId,
        );
        if (current == null) return null;
        // A restored favourite is a new copy with its own id.
        return undo
            ? FavouriteSnapshotEntry(beforeId: current, afterId: e.afterId)
            : FavouriteSnapshotEntry(beforeId: e.beforeId, afterId: current);
      case final SnapshotRestoreEntry e:
        final written = await restoreSnapshot(e.snapshotId);
        return written == null
            ? null
            : SnapshotRestoreEntry(snapshotId: written);
    }
  }
}
