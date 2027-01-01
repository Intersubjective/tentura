import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:postgres/postgres.dart';

import 'package:tentura_server/consts/semantic_index_consts.dart';
import 'package:tentura_server/data/service/server_session.dart';
import 'package:tentura_server/domain/port/search_index_port.dart';

/// The jobs as seen by the encoder run [_runId] (m0424, m0425).
final class SearchIndexRepository implements SearchIndexPort {
  SearchIndexRepository(
    this._session,
    this._runId, {
    required this._retryDelay,
  });

  static const _maxAttempts = 3;
  static const _backfillBatch = 100;

  static const _ofJob = '''
WHERE source_type = @type AND source_id = @id AND source_revision = @revision
  AND encoder_version = @encoder AND background_version = @background
  AND run_id = @run
''';

  static const _model = {
    'encoder': kEncoderVersion,
    'background': kBackgroundVersion,
  };

  final ServerSession _session;
  final int _runId;

  /// Before the second attempt; it doubles for the next.
  final Duration _retryDelay;

  Map<String, Object?> _job(SearchIndexJob job) => {
    ..._model,
    'run': _runId,
    'type': job.sourceType,
    'id': job.sourceId,
    'revision': job.sourceRevision,
  };

  @override
  Future<void> stage() => _session.execute(
    'SELECT public.stage_search_index(@encoder::text, @background::text)',
    _model,
  );

  @override
  Future<bool> backfill() async {
    final result = await _session.execute(
      'SELECT public.backfill_search_index(@batch::integer)',
      {'batch': _backfillBatch},
    );
    return result.single.single == 0;
  }

  /// Without work left, quarantined work included, the switch needs its full
  /// check only once.
  @override
  Future<bool> activate() async {
    final result = await _session.execute(
      '''
SELECT CASE WHEN NOT EXISTS (
  SELECT FROM public.search_index_job
  WHERE encoder_version = @encoder AND background_version = @background
) THEN public.activate_search_index(@encoder::text, @background::text) ELSE false END
''',
      _model,
    );
    return result.single.single! as bool;
  }

  @override
  Future<SearchIndexJob?> claim() async {
    final result = await _session.execute(
      'SELECT source_type, source_id, source_revision, passage '
      'FROM public.claim_search_index_job(@run::integer, @encoder::text, @background::text)',
      {..._model, 'run': _runId},
    );
    return switch (result.firstOrNull) {
      null => null,
      final row => (
        sourceType: row[0]! as String,
        sourceId: row[1]! as String,
        sourceRevision: row[2]! as String,
        passage: row[3] as String?,
      ),
    };
  }

  @override
  Future<bool> begin(SearchIndexJob job) async {
    final result = await _session.execute(
      "UPDATE public.search_index_job SET state = 'encoding' "
      '$_ofJob AND available_at > now()',
      _job(job),
    );
    return result.affectedRows == 1;
  }

  @override
  Future<bool> store(
    SearchIndexJob job,
    Float32List vector,
    double? mean, {
    List<StatementPassage> passages = const [],
  }) async {
    Uint8List pack(Float32List vector) {
      final bytes = ByteData(vector.length * Float32List.bytesPerElement);
      for (final (i, value) in vector.indexed) {
        bytes.setFloat32(i * Float32List.bytesPerElement, value, Endian.little);
      }
      return bytes.buffer.asUint8List();
    }

    final stored = pack(vector);
    final result = await _session.execute(
      '''
SELECT public.finish_search_index_passages(
  @run::integer, @encoder::text, @background::text, @type::text, @id::text,
  @revision::text, @dimension::integer, @digest::bytea,
  @vector::bytea, @mean::double precision, @passages::bytea[], @means::double precision[])
''',
      {
        ..._job(job),
        'dimension': vector.length,
        'digest': Uint8List.fromList(sha256.convert(stored).bytes),
        'vector': stored,
        'mean': TypedValue(Type.double, mean),
        'passages': TypedValue(Type.byteArrayArray, [
          for (final p in passages) pack(p.vector),
        ]),
        'means': TypedValue(Type.doubleArray, [
          for (final p in passages) p.mean,
        ]),
      },
    );
    return result.single.single! as bool;
  }

  @override
  Future<void> fail(SearchIndexJob job) => _session.execute(
    '''
UPDATE public.search_index_job
SET attempts = attempts + 1, run_id = NULL,
  state = CASE WHEN attempts + 1 < @limit::integer THEN 'queued' ELSE 'quarantined' END,
  available_at = now() + make_interval(secs => @delay::double precision * 2 ^ attempts)
$_ofJob
''',
    {
      ..._job(job),
      'limit': _maxAttempts,
      'delay': _retryDelay.inMilliseconds / 1000,
    },
  );

  @override
  Future<void> release(SearchIndexJob job) => _session.execute(
    "UPDATE public.search_index_job SET state = 'queued', run_id = NULL, "
    'available_at = now() $_ofJob',
    _job(job),
  );
}
