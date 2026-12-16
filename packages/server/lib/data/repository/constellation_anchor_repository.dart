import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:injectable/injectable.dart';
import 'package:postgres/postgres.dart' show ServerException, Type, TypedValue;
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/constellation_layout_snapshot.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura_server/domain/port/constellation_db_admission_port.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/utils/id.dart';

import '../database/postgres_serialization_retry.dart';
import '../database/tentura_db.dart' hide ConstellationAnchor;
import '../mapper/constellation_anchor_mapper.dart';
import 'constellation_layout_snapshot_repository.dart'
    show insertConstellationLayoutSnapshot;
import 'constellation_viewer_tx.dart';
import 'owner_graph_unit_of_work.dart';

@LazySingleton(as: ScopedConstellationAnchorRepositoryPort)
class ConstellationAnchorRepository
    implements ScopedConstellationAnchorRepositoryPort {
  /// Attempts within the existing five-second transaction retry budget.
  static const int applyBatchMaxAttempts = 10;

  ConstellationAnchorRepository(
    TenturaDb db, [
    @ignoreParam ConstellationDbAdmissionPort? _,
  ]) : this.withOwnerGraph(db, OwnerGraphUnitOfWork(db));

  ConstellationAnchorRepository.injected(
    TenturaDb db, [
    @ignoreParam ConstellationDbAdmissionPort? _,
  ]) : this(db);

  @FactoryMethod()
  ConstellationAnchorRepository.withOwnerGraph(
    this._db,
    this._ownerGraph, {
    this._lockStepHook,
  });

  final TenturaDb _db;
  final OwnerGraphTransactionPort _ownerGraph;
  final LockStepHook? _lockStepHook;

  @override
  Future<LayoutAnchors> layoutAnchors(
    String viewerId,
    Set<String> selected,
  ) async {
    final rows = await _db
        .customSelect(
          r'''
SELECT w.target_id, w.revision, a.x_units, a.y_units, a.coordinate_space_version
FROM public.constellation_anchor_target_watermark w
LEFT JOIN public.constellation_anchor a
  ON (a.viewer_id, a.target_kind, a.target_id) = (w.viewer_id, w.target_kind, w.target_id)
 AND a.tombstone_at IS NULL
WHERE w.viewer_id = $1 AND (w.target_id = ANY($2::text[]) OR a.target_id IS NOT NULL)
''',
          variables: [
            Variable.withString(viewerId),
            Variable(TypedValue(Type.textArray, selected.toList())),
          ],
        )
        .get();
    return (
      revisions: {
        for (final row in rows)
          row.read<String>('target_id'): ConstellationAnchorRevision(
            row.read<BigInt>('revision'),
          ),
      },
      pins: {
        for (final row in rows)
          if (row.readNullable<double>('x_units') case final x?)
            row.read<String>('target_id'): ConstellationAnchorPosition(
              xUnits: x,
              yUnits: row.read<double>('y_units'),
              coordinateSpaceVersion: row.read<int>('coordinate_space_version'),
            ),
      },
    );
  }

  @override
  Future<void> lockLayout(
    OwnerGraphScope scope,
    String viewerId,
    List<AnchorApplyOp> ops,
  ) async {
    requireOwnerGraphScope(_db, scope, viewerId);
    await _resolveBatchTargets(viewerId, ops);
    await lockConstellationViewerCursor(_db, viewerId);
    await _db
        .customSelect(
          r'SELECT tag_id FROM public.constellation_tag_magnet WHERE viewer_id = $1 ORDER BY tag_id FOR UPDATE',
          variables: [Variable.withString(viewerId)],
        )
        .get();
  }

  @override
  Future<void> advanceScopedWatermarks({
    required OwnerGraphScope scope,
    required String viewerId,
    required Set<ConstellationAnchorTarget> targets,
  }) async {
    requireOwnerGraphScope(_db, scope, viewerId);
    await lockConstellationViewerCursor(_db, viewerId);
    await _db.customStatement(
      r'''
WITH advanced AS (
  UPDATE public.constellation_anchor_cursor
  SET revision = revision + 1 WHERE viewer_id = $1
  RETURNING revision
)
INSERT INTO public.constellation_anchor_target_watermark
  (viewer_id, target_kind, target_id, revision)
SELECT $1, t.kind, t.id, advanced.revision
FROM unnest($2::text[], $3::text[]) AS t(kind, id) CROSS JOIN advanced
ON CONFLICT (viewer_id, target_kind, target_id)
DO UPDATE SET revision = EXCLUDED.revision
''',
      [
        viewerId,
        TypedValue(Type.textArray, [for (final t in targets) t.kind.wireValue]),
        TypedValue(Type.textArray, [for (final t in targets) t.id]),
      ],
    );
  }

  @override
  Future<AnchorApplyBatchResult> applyBatch({
    required String viewerId,
    required List<AnchorApplyOp> ops,
  }) => _ownerGraph.runRepeatableRead(
    viewerId,
    viewerId,
    maxAttempts: applyBatchMaxAttempts,
    beforeScopeAttempt: _lockStepHook == null
        ? null
        : () => _lockStepHook.pause(LockStepHook.anchorBeforeScopeAttempt),
    afterScopeWait: _lockStepHook == null
        ? null
        : () => _lockStepHook.pause(LockStepHook.anchorAfterScopeWait),
    (_) async {
      final (:existingTargets, :requestAuthors) = await _resolveBatchTargets(
        viewerId,
        ops,
      );
      final (
        watermark: before,
        :resetRevision,
      ) = await lockConstellationViewerCursor(
        _db,
        viewerId,
      );
      await _lockStepHook?.pause(LockStepHook.anchorAfterCursor);
      final recordedRows = await _db
          .customSelect(
            r'''
SELECT client_op_id, encode(fingerprint, 'hex') AS fingerprint,
       result::text AS result
FROM public.constellation_anchor_op_log
WHERE viewer_id = $1 AND client_op_id = ANY($2::text[])
''',
            variables: [
              Variable<String>(viewerId),
              Variable(
                TypedValue(
                  Type.textArray,
                  ops.map((op) => op.clientOpId).toList(),
                ),
              ),
            ],
          )
          .get();
      final recordedById = {
        for (final row in recordedRows) row.read<String>('client_op_id'): row,
      };
      final watermarkRows = await _db
          .customSelect(
            r'''
SELECT target_kind, target_id, revision
FROM public.constellation_anchor_target_watermark
WHERE viewer_id = $1 AND (target_kind, target_id) IN (
  SELECT * FROM unnest($2::text[], $3::text[])
)
''',
            variables: [
              Variable<String>(viewerId),
              Variable(
                TypedValue(
                  Type.textArray,
                  ops.map((op) => op.target.kind.wireValue).toList(),
                ),
              ),
              Variable(
                TypedValue(
                  Type.textArray,
                  ops.map((op) => op.target.id).toList(),
                ),
              ),
            ],
          )
          .get();
      final watermarks = {
        for (final row in watermarkRows)
          (row.read<String>('target_kind'), row.read<String>('target_id')):
              ConstellationAnchorRevision(row.read<BigInt>('revision')),
      };
      // Decide every operation in input order under the cursor lock. The
      // writes, watermarks and op-log rows go to the server in one round trip.
      final results = <AnchorApplyOpResult>[];
      final writes = _BatchWrites(viewerId);
      var revision = before.revision.value;
      for (final op in ops) {
        final fingerprint = _opFingerprint(op);
        final recorded = recordedById[op.clientOpId];
        if (recorded != null) {
          results.add(
            recorded.read<String>('fingerprint') == fingerprint
                ? _recordedResult(
                    op.clientOpId,
                    recorded.read<String>('result'),
                  )
                : _rejected(op, 'op_id_reused'),
          );
          continue;
        }
        final rejection = _batchOpRejection(
          viewerId,
          op,
          resetRevision: resetRevision,
          targetExists: existingTargets.contains(op.target),
          targetRevision:
              watermarks[(op.target.kind.wireValue, op.target.id)] ??
              ConstellationAnchorRevision.zero,
        );
        final AnchorApplyOpResult result;
        if (rejection != null) {
          result = rejection;
        } else {
          // A fresh pin of a Request followed by unpinning the author is one
          // replacement. Its two per-target results share the same revision.
          final sharesRequestRevision = switch ((ops, results)) {
            (
              [
                AnchorApplyOp(
                  kind: AnchorOpKind.upsert,
                  target: ConstellationAnchorBeaconTarget(id: final request),
                ),
                AnchorApplyOp(
                  kind: AnchorOpKind.delete,
                  target: ConstellationAnchorPersonTarget(id: final author),
                ),
              ],
              [AnchorApplyOpResult(status: AnchorOpStatus.ok, replayed: false)],
            ) =>
              requestAuthors[request] == author,
            _ => false,
          };
          if (!sharesRequestRevision) revision += BigInt.one;
          result = AnchorApplyOpResult(
            clientOpId: op.clientOpId,
            status: AnchorOpStatus.ok,
            resultingTargetRevision: ConstellationAnchorRevision(revision),
            position: op.kind == AnchorOpKind.upsert ? op.position : null,
          );
        }
        writes.add(
          op,
          fingerprint: fingerprint,
          result: result,
          payload: _resultPayload(result),
          revision: revision,
          anchorId: rejection == null && op.kind == AnchorOpKind.upsert
              ? generateId('CA')
              : '',
        );
        results.add(result);
      }
      try {
        await writes.flush(_db);
      } on ServerException catch (error) {
        // A target deleted after our snapshot may fail the FK check. Roll
        // back the whole batch and recheck existence in a fresh snapshot.
        if (error.code != '23503' ||
            !const {
              'constellation_anchor_person_id_fkey',
              'constellation_anchor_beacon_id_fkey',
              'constellation_anchor_phantom_id_fkey',
            }.contains(error.constraintName)) {
          rethrow;
        }
        throw PostgresSnapshotUnavailableException(error);
      }
      final anchors = await _storedAnchors(viewerId, [
        for (final (i, result) in results.indexed)
          if (result.status == AnchorOpStatus.ok &&
              ops[i].kind == AnchorOpKind.upsert)
            ops[i].target,
      ]);
      return AnchorApplyBatchResult(
        beforeRevision: before.revision,
        afterRevision: ConstellationAnchorRevision(revision),
        results: [
          for (final (i, result) in results.indexed)
            AnchorApplyOpResult(
              clientOpId: result.clientOpId,
              status: result.status,
              reason: result.reason,
              resultingTargetRevision: result.resultingTargetRevision,
              position: result.position,
              replayed: result.replayed,
              anchor:
                  result.status == AnchorOpStatus.ok &&
                      ops[i].kind == AnchorOpKind.upsert
                  ? anchors[ops[i].target]
                  : null,
            ),
        ],
      );
    },
  );

  Future<
    ({
      Set<ConstellationAnchorTarget> existingTargets,
      Map<String, String> requestAuthors,
    })
  >
  _resolveBatchTargets(
    String viewerId,
    List<AnchorApplyOp> ops,
  ) async {
    final targets = [
      for (final op in ops)
        if (op.target.kind == ConstellationAnchorTargetKind.person ||
            (op.kind != AnchorOpKind.delete &&
                op.target.kind == ConstellationAnchorTargetKind.phantom))
          op.target,
    ];
    final beaconIds = [
      for (final op in ops)
        if (op.kind != AnchorOpKind.delete &&
            op.target.kind == ConstellationAnchorTargetKind.beacon)
          op.target.id,
    ];
    // Erasure takes the owned Request row before the account row, then
    // advances affected viewer cursors. Acquire the same locks in that order.
    final beacons = beaconIds.isEmpty
        ? const <QueryRow>[]
        : await _db
              .customSelect(
                r'''
SELECT id, kind, user_id FROM public.beacon
WHERE id = ANY($1::text[]) AND (status <> $2 OR user_id IS NOT NULL)
ORDER BY id
FOR KEY SHARE
''',
                variables: [
                  Variable(TypedValue(Type.textArray, beaconIds)),
                  Variable<int>(BeaconStatus.deleted.smallintValue),
                ],
              )
              .get();
    final existingTargets = <ConstellationAnchorTarget>{};
    final requestAuthors = <String, String>{};
    for (final row in beacons) {
      final id = row.read<String>('id');
      final author = row.readNullable<String>('user_id');
      existingTargets.add(ConstellationAnchorTarget.beacon(id));
      if (author != null && row.read<int>('kind') == BeaconKind.request.value) {
        requestAuthors[id] = author;
      }
    }
    if (targets.isEmpty) {
      return (existingTargets: existingTargets, requestAuthors: requestAuthors);
    }
    final rows = await _db
        .customSelect(
          r'''
        WITH targets AS (
          SELECT * FROM unnest($1::text[], $2::text[]) AS t(kind, id)
        ), people AS (
          SELECT u.id FROM public."user" u
          WHERE u.id IN (SELECT id FROM targets WHERE kind = 'PERSON')
          ORDER BY u.id
          FOR KEY SHARE OF u
        )
        SELECT 'PERSON' AS target_kind, id AS target_id FROM people
        UNION ALL
        SELECT t.kind, t.id FROM targets t
        JOIN public.phantom p ON p.id = t.id
        WHERE t.kind = 'PHANTOM' AND p.owner_id = $3 AND p.merged_at IS NULL
      ''',
          variables: [
            Variable(
              TypedValue(
                Type.textArray,
                targets.map((t) => t.kind.wireValue).toList(),
              ),
            ),
            Variable(
              TypedValue(Type.textArray, targets.map((t) => t.id).toList()),
            ),
            Variable<String>(viewerId),
          ],
        )
        .get();
    existingTargets.addAll(rows.map(readConstellationAnchorTarget));
    return (existingTargets: existingTargets, requestAuthors: requestAuthors);
  }

  Future<Map<ConstellationAnchorTarget, ConstellationAnchor>> _storedAnchors(
    String viewerId,
    List<ConstellationAnchorTarget> targets,
  ) async {
    if (targets.isEmpty) return {};
    final rows = await _db
        .customSelect(
          r'''
        SELECT target_kind, target_id, x_units, y_units,
               coordinate_space_version, revision::text AS revision,
               placed_at::text AS placed_at
        FROM public.constellation_anchor
        WHERE viewer_id = $1
          AND tombstone_at IS NULL
          AND (target_kind, target_id) IN (
            SELECT * FROM unnest($2::text[], $3::text[])
          )
      ''',
          variables: [
            Variable<String>(viewerId),
            Variable(
              TypedValue(Type.textArray, [
                for (final t in targets) t.kind.wireValue,
              ]),
            ),
            Variable(
              TypedValue(Type.textArray, [for (final t in targets) t.id]),
            ),
          ],
        )
        .get();
    return {
      for (final anchor in rows.map(readConstellationAnchor))
        anchor.target: anchor,
    };
  }

  String _opFingerprint(AnchorApplyOp op) {
    final position = op.position;
    return sha256
        .convert(
          utf8.encode(
            jsonEncode([
              op.kind.wireValue,
              op.target.kind.wireValue,
              op.target.id,
              if (position == null)
                null
              else
                [
                  position.xUnits.toString(),
                  position.yUnits.toString(),
                  position.coordinateSpaceVersion,
                ],
              op.ifRevision?.toDecimalString(),
            ]),
          ),
        )
        .toString();
  }

  AnchorApplyOpResult _rejected(AnchorApplyOp op, String reason) =>
      AnchorApplyOpResult(
        clientOpId: op.clientOpId,
        status: AnchorOpStatus.rejected,
        reason: reason,
      );

  /// The rejection of [op], or null when it is accepted and must be written.
  AnchorApplyOpResult? _batchOpRejection(
    String viewerId,
    AnchorApplyOp op, {
    required ConstellationAnchorRevision resetRevision,
    required bool targetExists,
    required ConstellationAnchorRevision targetRevision,
  }) {
    if (validateConstellationAnchorTarget(target: op.target, viewerId: viewerId)
        is! ConstellationAnchorTargetValid) {
      return _rejected(op, 'invalid_target');
    }
    // Made before a reset the client had not seen yet (#251): a late or
    // replayed placement must not bring a reset position back.
    final base = op.baseRevision;
    if (base != null && base.compareTo(resetRevision) < 0) {
      return _rejected(op, 'reset');
    }
    final position = op.position;
    if (op.kind == AnchorOpKind.upsert) {
      if (position == null) return _rejected(op, 'invalid_coordinates');
      final validation = ConstellationAnchorPosition.validate(
        xUnits: position.xUnits,
        yUnits: position.yUnits,
        coordinateSpaceVersion: position.coordinateSpaceVersion,
      );
      if (validation is ConstellationAnchorPositionInvalid) {
        final reason = switch (validation.reason) {
          ConstellationAnchorPositionInvalidReason.unsupportedCoordinateSpace =>
            'unsupported_coordinate_space',
          ConstellationAnchorPositionInvalidReason.nonFinite ||
          ConstellationAnchorPositionInvalidReason.outOfRange =>
            'invalid_coordinates',
        };
        return _rejected(op, reason);
      }
      if (!targetExists) {
        return _rejected(op, 'target_not_found');
      }
    }
    if (op.ifRevision != null && op.ifRevision != targetRevision) {
      return _rejected(op, 'conflict');
    }
    return null;
  }

  /// The minimal op-log result: status, reason, revision and position.
  String _resultPayload(AnchorApplyOpResult result) {
    final position = result.position;
    final revision = result.resultingTargetRevision;
    return jsonEncode({
      'status': result.status.wireValue,
      if (result.reason != null) 'reason': result.reason,
      if (revision != null) 'revision': revision.toDecimalString(),
      if (position != null)
        'position': [
          position.xUnits,
          position.yUnits,
          position.coordinateSpaceVersion,
        ],
    });
  }

  AnchorApplyOpResult _recordedResult(String clientOpId, String payload) {
    final result = jsonDecode(payload) as Map<String, dynamic>;
    final position = result['position'] as List<dynamic>?;
    final revision = result['revision'] as String?;
    return AnchorApplyOpResult(
      clientOpId: clientOpId,
      replayed: true,
      status: result['status'] == AnchorOpStatus.ok.wireValue
          ? AnchorOpStatus.ok
          : AnchorOpStatus.rejected,
      reason: result['reason'] as String?,
      resultingTargetRevision: revision == null
          ? null
          : ConstellationAnchorRevision(BigInt.parse(revision)),
      position: position == null
          ? null
          : ConstellationAnchorPosition(
              xUnits: (position[0] as num).toDouble(),
              yUnits: (position[1] as num).toDouble(),
              coordinateSpaceVersion: position[2] as int,
            ),
    );
  }

  @override
  Future<ConstellationAnchorRevision> readWatermark(String viewerId) async {
    final row = await _db
        .customSelect(
          r'''
SELECT revision
FROM public.constellation_anchor_cursor
WHERE viewer_id = $1
''',
          variables: [Variable<String>(viewerId)],
        )
        .getSingleOrNull();
    if (row == null) {
      return ConstellationAnchorRevision.zero;
    }
    final revision = row.read<BigInt>('revision');
    return ConstellationAnchorRevision(revision);
  }

  /// Fingerprint of a reset in the op log; a reset carries no arguments.
  static final _resetFingerprint = sha256
      .convert(utf8.encode(jsonEncode(['RESET'])))
      .toString();

  @override
  Future<AnchorResetResult> resetAll({
    required String viewerId,
    required String clientOpId,
    bool saveHistory = false,
  }) => _ownerGraph.runRepeatableRead(
    viewerId,
    viewerId,
    maxAttempts: applyBatchMaxAttempts,
    (_) async {
      final (
        watermark: before,
        resetRevision: _,
      ) = await lockConstellationViewerCursor(
        _db,
        viewerId,
      );
      final recorded = await _db
          .customSelect(
            r'''
SELECT encode(fingerprint, 'hex') AS fingerprint, result::text AS result
FROM public.constellation_anchor_op_log
WHERE viewer_id = $1 AND client_op_id = $2
''',
            variables: [
              Variable<String>(viewerId),
              Variable<String>(clientOpId),
            ],
          )
          .getSingleOrNull();
      if (recorded != null) {
        if (recorded.read<String>('fingerprint') != _resetFingerprint) {
          throw ConstellationException(
            constellationCode: ConstellationExceptionCode.invalidTarget,
            description: 'The reset operation id was used for another write',
          );
        }
        final result =
            jsonDecode(recorded.read<String>('result')) as Map<String, dynamic>;
        return AnchorResetResult(
          beforeRevision: before.revision,
          afterRevision: ConstellationAnchorRevision(
            BigInt.parse(result['revision']! as String),
          ),
          clearedCount: result['cleared']! as int,
          replayed: true,
        );
      }

      if (saveHistory) {
        await insertConstellationLayoutSnapshot(
          _db,
          viewerId: viewerId,
          kind: ConstellationLayoutSnapshotKind.history,
          reason: ConstellationLayoutSnapshotReason.reset,
          clientOpId: clientOpId,
        );
      }

      // Every anchor, tombstones and filter-hidden or off-screen ones
      // included. The revision trigger advances the locked cursor per row.
      final cleared = await _db
          .customSelect(
            r'''
DELETE FROM public.constellation_anchor
WHERE viewer_id = $1
RETURNING target_kind, target_id
''',
            variables: [Variable<String>(viewerId)],
          )
          .get();
      // One more step for the reset itself, so even an empty reset moves
      // the cursor (and fires its hint) and the watermark is a fresh value.
      final afterRow = await _db
          .customSelect(
            r'''
UPDATE public.constellation_anchor_cursor
SET revision = revision + 1, reset_revision = revision + 1
WHERE viewer_id = $1
RETURNING revision
''',
            variables: [Variable<String>(viewerId)],
          )
          .getSingle();
      final after = ConstellationAnchorRevision(
        afterRow.read<BigInt>('revision'),
      );
      // A conditional write (ifRevision) based on any earlier target
      // revision conflicts from now on.
      await _db
          .customSelect(
            r'''
INSERT INTO public.constellation_anchor_target_watermark
  (viewer_id, target_kind, target_id, revision)
SELECT $1, t.kind, t.id, $4::text::bigint
FROM unnest($2::text[], $3::text[]) AS t(kind, id)
ON CONFLICT (viewer_id, target_kind, target_id)
DO UPDATE SET revision = EXCLUDED.revision
RETURNING 1
''',
            variables: [
              Variable<String>(viewerId),
              Variable(
                TypedValue(Type.textArray, [
                  for (final row in cleared) row.read<String>('target_kind'),
                ]),
              ),
              Variable(
                TypedValue(Type.textArray, [
                  for (final row in cleared) row.read<String>('target_id'),
                ]),
              ),
              Variable<String>(after.toDecimalString()),
            ],
          )
          .get();
      await _db
          .customSelect(
            r'''
UPDATE public.constellation_anchor_target_watermark
SET revision = $2::text::bigint
WHERE viewer_id = $1 AND revision < $2::text::bigint
RETURNING 1
''',
            variables: [
              Variable<String>(viewerId),
              Variable<String>(after.toDecimalString()),
            ],
          )
          .get();
      await _db
          .customSelect(
            r'''
INSERT INTO public.constellation_anchor_op_log
  (viewer_id, client_op_id, fingerprint, result, revision)
VALUES ($1, $2, decode($3, 'hex'), $4::text::jsonb, $5::text::bigint)
RETURNING 1
''',
            variables: [
              Variable<String>(viewerId),
              Variable<String>(clientOpId),
              Variable<String>(_resetFingerprint),
              Variable<String>(
                jsonEncode({
                  'status': AnchorOpStatus.ok.wireValue,
                  'revision': after.toDecimalString(),
                  'cleared': cleared.length,
                }),
              ),
              Variable<String>(after.toDecimalString()),
            ],
          )
          .get();
      return AnchorResetResult(
        beforeRevision: before.revision,
        afterRevision: after,
        clearedCount: cleared.length,
      );
    },
  );
}

/// The decided operations of one batch, sent to
/// `constellation_anchor_apply_ops` (m0231) in input order.
final class _BatchWrites {
  _BatchWrites(this.viewerId);

  final String viewerId;
  final _write = <bool>[];
  final _delete = <bool>[];
  final _unpin = <bool>[];
  final _targetKinds = <String>[];
  final _targetIds = <String>[];
  final _anchorIds = <String>[];
  final _x = <double>[];
  final _y = <double>[];
  final _coordinateSpaceVersions = <int>[];
  final _clientOpIds = <String>[];
  final _fingerprints = <String>[];
  final _payloads = <String>[];
  final _revisions = <String>[];

  void add(
    AnchorApplyOp op, {
    required String fingerprint,
    required AnchorApplyOpResult result,
    required String payload,
    required BigInt revision,
    required String anchorId,
  }) {
    final position = op.position;
    _write.add(result.status == AnchorOpStatus.ok);
    _delete.add(op.kind != AnchorOpKind.upsert);
    _unpin.add(op.kind == AnchorOpKind.unpin);
    _targetKinds.add(op.target.kind.wireValue);
    _targetIds.add(op.target.id);
    _anchorIds.add(anchorId);
    _x.add(position?.xUnits ?? 0);
    _y.add(position?.yUnits ?? 0);
    _coordinateSpaceVersions.add(position?.coordinateSpaceVersion ?? 0);
    _clientOpIds.add(op.clientOpId);
    _fingerprints.add(fingerprint);
    _payloads.add(payload);
    _revisions.add(revision.toString());
  }

  Future<void> flush(TenturaDb db) async {
    if (_clientOpIds.isEmpty) return;
    await db
        .customSelect(
          r'''
SELECT public.constellation_anchor_apply_ops(
  $1, $2::boolean[], $3::boolean[], $4::text[], $5::text[], $6::text[],
  $7::double precision[], $8::double precision[], $9::integer[],
  $10::text[], $11::text[], $12::text[]::jsonb[], $13::text[]::bigint[], $14::boolean[]
)
''',
          variables: [
            Variable<String>(viewerId),
            Variable(TypedValue(Type.booleanArray, _write)),
            Variable(TypedValue(Type.booleanArray, _delete)),
            Variable(TypedValue(Type.textArray, _targetKinds)),
            Variable(TypedValue(Type.textArray, _targetIds)),
            Variable(TypedValue(Type.textArray, _anchorIds)),
            Variable(TypedValue(Type.doubleArray, _x)),
            Variable(TypedValue(Type.doubleArray, _y)),
            Variable(TypedValue(Type.integerArray, _coordinateSpaceVersions)),
            Variable(TypedValue(Type.textArray, _clientOpIds)),
            Variable(TypedValue(Type.textArray, _fingerprints)),
            Variable(TypedValue(Type.textArray, _payloads)),
            Variable(TypedValue(Type.textArray, _revisions)),
            Variable(TypedValue(Type.booleanArray, _unpin)),
          ],
        )
        .get();
  }
}
