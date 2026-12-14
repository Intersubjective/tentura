import 'dart:convert';
import 'dart:math' show max;

import 'package:crypto/crypto.dart';
import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/env.dart';
import 'package:uuid/uuid.dart';

import '../constellation/field_arrangement.dart';
import '../entity/constellation_anchor_projection.dart';
import '../entity/constellation_layout_snapshot.dart';
import '../entity/constellation_tag_magnet.dart';
import '../port/constellation_anchor_repository_port.dart';
import '../port/constellation_field_repository_port.dart';
import '../port/owner_graph_transaction_port.dart';
import 'constellation_anchor_case.dart';
import 'constellation_layout_snapshot_case.dart';
import 'constellation_tag_magnet_case.dart';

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
    final field = await _field.readSnapshot(
      viewerId: viewerId,
      context: kConstellationContext,
      params: (
        filters: ConstellationFieldMembershipFilters.defaults,
        projection: ConstellationProjection.people,
      ),
    );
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
    // Sign the exact writes, not a recipe that could produce different points
    // if memberships or the layout algorithm change between calls.
    final payload = base64Url.encode(
      utf8.encode(
        jsonEncode({
          'sources': _sources(anchors, magnets),
          'anchors': {
            for (final MapEntry(:key, :value) in writes.entries)
              key: [value.x, value.y],
          },
          'magnets': {
            for (final g in layout.groups) ?g.tagId: [g.centre.x, g.centre.y],
          },
        }),
      ),
    );
    return (
      positions: layout.positions,
      groups: layout.groups,
      pinsThatWouldMove: moved.length,
      pinIdsThatWouldMove: moved,
      overPopulation: max(
        0,
        field.peerPopulation + field.phantoms.length - kConstellationPeerCap,
      ),
      previewToken: '$payload.${_sign(viewerId, payload)}',
    );
  }

  // A magnet can be removed and re-created with revision 1.
  Map<String, String> _sources(
    LayoutAnchors anchors,
    List<ConstellationTagMagnet> magnets,
  ) => {
    for (final e in anchors.revisions.entries) e.key: e.value.toDecimalString(),
    for (final m in magnets) m.tagId: '${m.revision}:${m.xUnits}:${m.yUnits}',
  };

  String _sign(String owner, String payload) =>
      _mac.convert(utf8.encode('field-arrange-v1:$owner:$payload')).toString();

  Future<T> apply<T>({
    required String viewerId,
    required String previewToken,
    required Future<T> Function(String snapshotId) complete,
  }) async {
    final parts = previewToken.split('.');
    if (parts.length != 2 || parts.last != _sign(viewerId, parts.first)) {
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
        final actual = _sources(
          current,
          await _magnets.list(viewerId: viewerId),
        );
        final changed = [
          for (final id in {...sources.keys, ...actual.keys})
            if (actual[id] != sources[id]) id,
        ];
        if (changed.isNotEmpty) throw FieldConflict(changed);
        final ops = <AnchorApplyOp>[];
        for (final MapEntry(:key, :value) in anchors.entries) {
          final p = _position(value);
          ops.add(
            AnchorApplyOp(
              clientOpId: _uuid.v4(),
              kind: AnchorOpKind.upsert,
              target: key.startsWith('PH')
                  ? ConstellationAnchorPhantomTarget(key)
                  : ConstellationAnchorTarget.person(key),
              position: p,
              ifRevision:
                  current.revisions[key] ?? ConstellationAnchorRevision.zero,
            ),
          );
        }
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
    required Future<T> Function(String snapshotId) complete,
  }) => _owner.runRepeatableRead(viewerId, viewerId, (_) async {
    await _snapshots.restore(
      viewerId: viewerId,
      snapshotId: snapshotId,
      clientOpId: _uuid.v4(),
    );
    return complete(snapshotId);
  });
}
