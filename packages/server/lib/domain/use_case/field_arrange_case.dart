import 'dart:convert';
import 'dart:math' show max;

import 'package:crypto/crypto.dart';
import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/env.dart';
import 'package:uuid/uuid.dart';

import '../constellation/field_arrangement.dart';
import '../entity/constellation_anchor_projection.dart';
import '../entity/constellation_field.dart';
import '../entity/constellation_layout_snapshot.dart';
import '../entity/constellation_tag_magnet.dart';
import '../port/constellation_anchor_repository_port.dart';
import '../port/constellation_field_repository_port.dart';
import '../port/owner_graph_transaction_port.dart';
import 'constellation_anchor_case.dart';
import 'constellation_layout_snapshot_case.dart';
import 'constellation_tag_magnet_case.dart';

enum FieldAction { arrange, pin, unpin }

typedef FieldPreview = ({
  FieldPoints positions,
  List<FieldGroupSummary> groups,
  int pinsThatWouldMove,
  List<String> pinIdsThatWouldMove,
  int overPopulation,
  String previewToken,
});

final class FieldConflict implements Exception {
  const FieldConflict(this.changedNodes);
  final List<String> changedNodes;
}

@Singleton(order: 3)
final class FieldArrangeCase {
  FieldArrangeCase(
    this._field,
    this._anchors,
    this._write,
    this._magnets,
    this._snapshots,
    this._owner,
    Env env,
  ) : _mac = Hmac(sha256, env.privateKey.seed);

  final ConstellationFieldRepositoryPort _field;
  final ScopedConstellationAnchorRepositoryPort _anchors;
  final ConstellationAnchorCase _write;
  final ConstellationTagMagnetCase _magnets;
  final ConstellationLayoutSnapshotCase _snapshots;
  final OwnerGraphTransactionPort _owner;
  final Hmac _mac;
  static const _uuid = Uuid();

  Future<FieldPreview> preview({
    required String viewerId,
    required List<FieldGroup> groups,
    String mode = 'by_tags',
    String scope = 'unpinned_only',
  }) async {
    if (groups.isEmpty ||
        !const {'by_tags', 'gather'}.contains(mode) ||
        !const {'unpinned_only', 'all'}.contains(scope)) {
      throw const FormatException('Invalid arrangement groups, mode or scope');
    }
    final field = await _read(viewerId);
    final anchors = await _anchors.layoutAnchors(viewerId, {
      for (final p in field.peers) p.id,
      for (final p in field.phantoms) p.id,
    });
    final magnets = await _magnets.list(viewerId: viewerId);
    final pins = anchors.pins.map(
      (id, p) => MapEntry(id, (x: p.xUnits, y: p.yUnits)),
    );
    final layout = arrangeField(
      viewerId: viewerId,
      field: field,
      groups: groups,
      pins: pins,
      magnets: magnets,
      gather: mode == 'gather',
      movePins: scope == 'all',
    );
    final writes = {
      for (final e in layout.positions.entries)
        if (pins[e.key] != e.value) e.key: e.value,
    };
    final moved = writes.keys.where(pins.containsKey).toList();
    return (
      positions: layout.positions,
      groups: layout.groups,
      pinsThatWouldMove: moved.length,
      pinIdsThatWouldMove: moved,
      overPopulation: max(
        0,
        field.peerPopulation + field.phantoms.length - kConstellationPeerCap,
      ),
      previewToken: _token(
        viewerId,
        FieldAction.arrange,
        _sources(anchors, magnets),
        writes,
        layout.groups,
      ),
    );
  }

  Future<ConstellationFieldSnapshot> _read(String viewerId) =>
      _field.readSnapshot(
        viewerId: viewerId,
        context: kConstellationContext,
        params: (
          filters: ConstellationFieldMembershipFilters.defaults,
          projection: ConstellationProjection.people,
        ),
      );

  Future<({FieldPoints positions, String previewToken})> previewPins({
    required String viewerId,
    required Set<String> ids,
    required FieldPoints positions,
    required FieldAction action,
  }) async {
    final field = await _read(viewerId);
    final targets = field.fieldTargets(viewerId);
    final rejected = ids.where((id) => !targets.containsKey(id)).toList();
    if (rejected.isNotEmpty) throw FieldInvalidNodes(rejected);
    final anchors = await _anchors.layoutAnchors(viewerId, ids);
    final points = action == FieldAction.pin
        ? fieldPinPositions(
            viewerId: viewerId,
            field: field,
            ids: ids,
            positions: positions,
            pins: anchors.pins,
          )
        : <String, ConstellationPoint>{};
    return (
      positions: points,
      previewToken: _token(
        viewerId,
        action,
        _pinSources(anchors, ids),
        points,
        const [],
      ),
    );
  }

  // Sign exact writes and bind them to the viewer and requested action.
  String _token(
    String viewerId,
    FieldAction action,
    Map<String, String> sources,
    FieldPoints writes,
    List<FieldGroupSummary> groups,
  ) {
    final payload = base64Url.encode(
      utf8.encode(
        jsonEncode({
          'sources': sources,
          'anchors': {
            for (final MapEntry(:key, :value) in writes.entries)
              key: [value.x, value.y],
          },
          'magnets': {
            for (final g in groups) ?g.tagId: [g.centre.x, g.centre.y],
          },
        }),
      ),
    );
    return '$payload.${_sign(viewerId, action, payload)}';
  }

  // Zero also guards against a first manual pin after the preview. Unrelated
  // moves do not invalidate a targeted pin or release.
  Map<String, String> _pinSources(
    LayoutAnchors anchors,
    Iterable<String> ids,
  ) => {
    for (final id in ids) id: anchors.revisions[id]?.toDecimalString() ?? '0',
  };

  // A magnet can be removed and re-created with revision 1.
  Map<String, String> _sources(
    LayoutAnchors anchors,
    List<ConstellationTagMagnet> magnets,
  ) => {
    for (final e in anchors.revisions.entries) e.key: e.value.toDecimalString(),
    for (final m in magnets) m.tagId: '${m.revision}:${m.xUnits}:${m.yUnits}',
  };

  String _sign(String owner, FieldAction action, String payload) => _mac
      .convert(utf8.encode('field-${action.name}-v1:$owner:$payload'))
      .toString();

  /// Read the same cursor as Field get before releasing the owner lock, so
  /// the fenced pin result records this write's revision even on replay.
  Future<T> applyPins<T>({
    required String viewerId,
    required String previewToken,
    required FieldAction action,
    required Future<T> Function(String snapshotId, String revision) complete,
  }) => apply(
    viewerId: viewerId,
    previewToken: previewToken,
    action: action,
    complete: (id) async {
      final revision = await _anchors.readWatermark(viewerId);
      return complete(id, revision.toDecimalString());
    },
  );

  Future<T> apply<T>({
    required String viewerId,
    required String previewToken,
    required Future<T> Function(String snapshotId) complete,
    FieldAction action = FieldAction.arrange,
  }) async {
    final parts = previewToken.split('.');
    if (parts.length != 2 ||
        parts.last != _sign(viewerId, action, parts.first)) {
      throw const FormatException('Invalid Field preview token');
    }
    final data = jsonDecode(utf8.decode(base64Url.decode(parts.first)));
    if (data case {
      'sources': final Map<String, Object?> sources,
      'anchors': final Map<String, Object?> anchors,
      'magnets': final Map<String, Object?> magnets,
    }) {
      return _owner.runRepeatableRead(viewerId, viewerId, (scope) async {
        final current = await _anchors.layoutAnchors(viewerId, {
          ...sources.keys,
          ...anchors.keys,
        });
        final arrange = action == FieldAction.arrange;
        final targets = arrange
            ? null
            : (await _read(viewerId)).fieldTargets(viewerId);
        final actual = arrange
            ? _sources(current, await _magnets.list(viewerId: viewerId))
            : _pinSources(current, sources.keys);
        final changed = [
          for (final id in {...sources.keys, ...actual.keys})
            if (actual[id] != sources[id] ||
                (targets != null && !targets.containsKey(id)))
              id,
        ];
        if (changed.isNotEmpty) throw FieldConflict(changed);
        final unpin = action == FieldAction.unpin;
        final ops = <AnchorApplyOp>[
          for (final key in unpin ? sources.keys : anchors.keys)
            AnchorApplyOp(
              clientOpId: _uuid.v4(),
              kind: unpin ? AnchorOpKind.unpin : AnchorOpKind.upsert,
              target:
                  targets?[key] ??
                  (key.startsWith('PH')
                      ? ConstellationAnchorPhantomTarget(key)
                      : ConstellationAnchorTarget.person(key)),
              position: unpin ? null : _position(anchors[key]),
              ifRevision:
                  current.revisions[key] ?? ConstellationAnchorRevision.zero,
            ),
        ];
        await _anchors.lockLayout(scope, viewerId, ops);
        final snapshot = await _snapshots.save(
          viewerId: viewerId,
          kind: ConstellationLayoutSnapshotKind.history.index,
          reason: ConstellationLayoutSnapshotReason.rebuild.index,
          clientOpId: _uuid.v4(),
        );
        for (var i = 0; i < ops.length; i += kConstellationAnchorBatchCap) {
          final batch = ops.skip(i).take(kConstellationAnchorBatchCap).toList();
          final result = await _write.apply(viewerId: viewerId, ops: batch);
          final rejected = [
            for (final (j, r) in result.results.indexed)
              if (r.status != AnchorOpStatus.ok) batch[j].target.id,
          ];
          if (rejected.isNotEmpty) throw FieldConflict(rejected);
        }
        for (final MapEntry(:key, :value) in magnets.entries) {
          final p = _position(value);
          await _magnets.upsert(
            viewerId: viewerId,
            tagId: key,
            xUnits: p.xUnits,
            yUnits: p.yUnits,
            clientOpId: _uuid.v4(),
          );
        }
        return complete(snapshot.id);
      });
    }
    throw const FormatException('Malformed preview');
  }

  ConstellationAnchorPosition _position(Object? pair) => switch (pair) {
    [final double x, final double y] => ConstellationAnchorPosition(
      xUnits: x,
      yUnits: y,
      coordinateSpaceVersion: kConstellationCoordinateSpaceVersionV1,
    ),
    _ => throw const FormatException('Malformed preview point'),
  };

  Future<T> restore<T>({
    required String viewerId,
    required String snapshotId,
    required Future<T> Function(String snapshotId, List<String> skipped)
    complete,
    bool favourite = false,
  }) => _owner.runRepeatableRead(viewerId, viewerId, (_) async {
    final saved = await _snapshots.restore(
      viewerId: viewerId,
      snapshotId: snapshotId,
      clientOpId: _uuid.v4(),
    );
    if (favourite) {
      await _snapshots.restoreFavourite(
        viewerId: viewerId,
        snapshotId: snapshotId,
        clientOpId: _uuid.v4(),
      );
    }
    final ids = {for (final anchor in saved.anchors) anchor.targetId};
    final live = await _anchors.layoutAnchors(viewerId, ids);
    return complete(
      snapshotId,
      ids.where((id) => !live.pins.containsKey(id)).toList(),
    );
  });
}
