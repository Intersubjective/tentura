import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

/// One model and background pair. Vectors of two generations never mix.
typedef IndexGeneration = ({String encoder, String background});

/// The same shape for every type: 'statement', 'request' or 'post'. A
/// statement's revision is its revision ID, and a Request's or Post's is
/// beacon.field_content_revision as text.
typedef IndexSource = ({String type, String id, String revision});

typedef IndexKey = (IndexGeneration, IndexSource);

const kEmbeddingDimension = 768;
const kEmbeddingFormat = 'float32le';

/// What an encoder hands over for one job. Every field can be made wrong.
final class Embedding {
  Embedding(
    this.bytes, {
    this.mean,
    this.dimension = kEmbeddingDimension,
    this.format = kEmbeddingFormat,
    List<int>? digest,
  }) : digest = digest ?? sha256Of(bytes);

  /// A made-up unit vector, stable for one generation and source.
  factory Embedding.of(IndexGeneration generation, IndexSource source) =>
      Embedding(
        float32Bytes(unitVector('$generation $source')),
        mean: source.type == 'statement' ? 0.25 : null,
      );

  final Uint8List bytes;
  final double? mean;
  final int dimension;
  final String format;
  final List<int> digest;
}

List<int> sha256Of(List<int> bytes) => sha256.convert(bytes).bytes;

Float32List unitVector(String seed, {int length = kEmbeddingDimension}) {
  final random = Random(
    seed.codeUnits.fold<int>(7, (h, c) => (h * 31 + c) % 1000003),
  );
  final raw = [for (var i = 0; i < length; i++) random.nextDouble() - 0.5];
  final norm = sqrt(raw.fold<double>(0, (sum, x) => sum + x * x));
  return Float32List.fromList([for (final x in raw) x / norm]);
}

Uint8List float32Bytes(List<double> values) {
  final data = ByteData(values.length * 4);
  for (final (i, value) in values.indexed) {
    data.setFloat32(i * 4, value, Endian.little);
  }
  return data.buffer.asUint8List();
}

typedef StoredVector = ({
  IndexKey key,
  int dimension,
  String format,
  List<int> digest,
  double? mean,
  List<int> bytes,
});

/// Contract to implement, and the only place that binds the tests to it. A
/// different name or signature needs a change here alone. The indexing worker
/// and the semantic reader use the same entry points.
///
/// Tables, all private to the server:
///  * public.search_index_generation: the active, staged and retained pairs;
///  * public.search_index_job: one row per unfinished job;
///  * public.search_index_vector: one row per finished job.
/// Jobs and vectors carry the text columns encoder_version, background_version,
/// source_type, source_id and source_revision. A vector also has dimension,
/// format, digest (bytea, SHA-256), mean and vector (bytea).
///
/// Functions:
///  * stage_search_index(encoder, background): start or resume filling a pair
///    next to the active one. It queues nothing itself. The retained pair can
///    be staged again, which is how a rollback starts, and keeps its vectors.
///    Staging another pair discards an unfinished staged one.
///  * backfill_search_index(limit) -> integer: repair at most limit sources in
///    the active and staged generations and return how many. It queues current
///    revisions without a vector or job and deletes rows of any other
///    revision. Zero means there is nothing left to repair.
///  * complete_search_index_job(encoder, background, type, id, revision,
///    dimension, format, digest, vector, mean) -> boolean: store the vector and
///    delete the job. False, or an error of SQLSTATE class 22 or 23, is a
///    rejection.
///  * activate_search_index(encoder, background) -> boolean: make a complete
///    staged pair active and retain the previous one. False if incomplete.
///  * current_search_index_vectors(): the active generation's vectors, with the
///    columns of search_index_vector.
final class SearchIndexMaintenance {
  const SearchIndexMaintenance(this.db, {this.rejections});

  final Session db;

  /// Collects everything a rejected completion reported.
  final List<String>? rejections;

  static const _tables = [
    'search_index_job',
    'search_index_vector',
    'search_index_generation',
  ];

  Future<Result> _run(
    String operation,
    String sql, [
    Map<String, Object?> parameters = const {},
  ]) async {
    try {
      return await db.execute(Sql.named(sql), parameters: parameters);
    } on ServerException catch (error) {
      if (!const {'42883', '42P01'}.contains(error.code) ||
          !error.message.contains('search_index')) {
        rethrow;
      }
      fail(
        'Cannot $operation: the migrated database has no search index work '
        '(${error.message})',
      );
    }
  }

  static Map<String, Object?> _pair(IndexGeneration generation) => {
    'encoder': generation.encoder,
    'background': generation.background,
  };

  Future<void> stage(IndexGeneration generation) => _run(
    'stage a generation',
    'SELECT public.stage_search_index(@encoder::text, @background::text)',
    _pair(generation),
  );

  Future<int> backfill(int limit) async {
    final result = await _run(
      'backfill $limit sources',
      'SELECT public.backfill_search_index(@limit::int)',
      {'limit': limit},
    );
    final count = result.single.single;
    expect(
      count,
      isA<int>().having((n) => n, 'sources', inInclusiveRange(0, limit)),
    );
    return count! as int;
  }

  Future<bool> activate(IndexGeneration generation) async =>
      (await _run(
            'activate a generation',
            'SELECT public.activate_search_index(@encoder::text, @background::text)',
            _pair(generation),
          )).single.single!
          as bool;

  /// Whether the vector was stored.
  Future<bool> complete(
    IndexGeneration generation,
    IndexSource source,
    Embedding embedding,
  ) async {
    try {
      final result = await _run(
        'complete a job',
        '''
SELECT public.complete_search_index_job(
  @encoder::text, @background::text, @type::text, @id::text, @revision::text,
  @dimension::int, @format::text, @digest::bytea, @vector::bytea,
  @mean::double precision)
''',
        {
          ..._pair(generation),
          'type': source.type,
          'id': source.id,
          'revision': source.revision,
          'dimension': embedding.dimension,
          'format': embedding.format,
          'digest': TypedValue(
            Type.byteArray,
            Uint8List.fromList(embedding.digest),
          ),
          'vector': TypedValue(Type.byteArray, embedding.bytes),
          'mean': TypedValue(Type.double, embedding.mean),
        },
      );
      return result.single.single! as bool;
    } on ServerException catch (error) {
      if (!(error.code ?? '').startsWith(RegExp('2[23]'))) rethrow;
      rejections?.addAll([
        error.message,
        ?error.detail,
        ?error.hint,
        ?error.trace,
      ]);
      return false;
    }
  }

  /// Unfinished jobs with the transaction that wrote each row, so that
  /// rewriting an unchanged row is visible.
  Future<Map<IndexKey, String>> jobs() => _keys('search_index_job');

  Future<Map<IndexKey, String>> vectors() => _keys('search_index_vector');

  Future<Map<IndexKey, String>> _keys(String table) async {
    final rows = await _run('read $table', '''
SELECT encoder_version, background_version, source_type, source_id,
       source_revision, xmin::text
FROM public.$table
''');
    final result = <IndexKey, String>{};
    for (final row in rows) {
      final key = _key(row);
      expect(result, isNot(contains(key)), reason: 'duplicate row in $table');
      result[key] = row[5]! as String;
    }
    return result;
  }

  static IndexKey _key(ResultRow row) => (
    (encoder: row[0]! as String, background: row[1]! as String),
    (
      type: row[2]! as String,
      id: row[3]! as String,
      revision: row[4]! as String,
    ),
  );

  /// What a semantic search may use, in one statement.
  Future<List<StoredVector>> current() async => [
    for (final row in await _run('read the current vectors', '''
SELECT encoder_version, background_version, source_type, source_id,
       source_revision, dimension, format, digest, mean::double precision, vector
FROM public.current_search_index_vectors()
'''))
      (
        key: _key(row),
        dimension: row[5]! as int,
        format: row[6]! as String,
        digest: row[7]! as List<int>,
        mean: row[8] as double?,
        bytes: row[9]! as List<int>,
      ),
  ];

  /// Every stored row as text, whatever columns were added besides the keys.
  Future<List<String>> rowsAsText() async => [
    for (final table in _tables)
      for (final row in await _run(
        'read $table',
        'SELECT to_jsonb(t)::text FROM public.$table t',
      ))
        row.single! as String,
  ];

  /// Empties the storage between tests. A database without it is already empty.
  Future<void> clear() async {
    for (final table in _tables) {
      final found = await db.execute(
        "SELECT to_regclass('public.$table') IS NOT NULL",
      );
      if (found.single.single! as bool) {
        await db.execute('TRUNCATE public.$table CASCADE');
      }
    }
  }
}

/// Leaves the jobs and vectors exactly as they were before [changes], like a
/// server that recorded no indexing work while its people kept writing.
Future<void> withoutIndexingWork(
  Connection db,
  Future<void> Function() changes,
) async {
  const tables = ['search_index_job', 'search_index_vector'];
  for (final table in tables) {
    await db.execute('CREATE TEMP TABLE saved_$table AS TABLE public.$table');
  }
  await changes();
  await db.runTx((tx) async {
    // Put back even rows whose source has gone, without firing any trigger.
    await tx.execute('SET LOCAL session_replication_role = replica');
    for (final table in tables) {
      final columns =
          (await tx.execute('''
SELECT string_agg(quote_ident(attname), ', ' ORDER BY attnum) FROM pg_attribute
WHERE attrelid = 'public.$table'::regclass AND attnum > 0
  AND NOT attisdropped AND attgenerated = ''
''')).single.single!
              as String;
      await tx.execute('DELETE FROM public.$table');
      await tx.execute(
        'INSERT INTO public.$table ($columns) OVERRIDING SYSTEM VALUE '
        'SELECT $columns FROM saved_$table',
      );
    }
  });
  for (final table in tables) {
    await db.execute('DROP TABLE saved_$table');
  }
}
