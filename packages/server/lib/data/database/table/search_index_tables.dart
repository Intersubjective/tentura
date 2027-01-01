import 'package:drift/drift.dart';
import 'package:drift_postgres/drift_postgres.dart';
import 'package:postgres/postgres.dart' as pg;

/// Model and background pairs. SQL keeps at most one per state.
class SearchIndexGenerations extends Table {
  late final encoderVersion = text()();
  late final backgroundVersion = text()();
  late final state = text()();

  @override
  Set<Column<Object>> get primaryKey => {encoderVersion, backgroundVersion};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {state},
  ];

  @override
  String get tableName => 'search_index_generation';
}

/// The current revision of one source in one generation. SQL owns the foreign
/// key to the generation and replaces the revision with its source.
mixin _SourceInGeneration on Table {
  late final sourceType = text()();
  late final sourceId = text()();
  late final encoderVersion = text()();
  late final backgroundVersion = text()();
  late final sourceRevision = text()();

  @override
  Set<Column<Object>> get primaryKey => {
    sourceType,
    sourceId,
    encoderVersion,
    backgroundVersion,
  };
}

/// Unfinished work. During passage backfill a job can coexist with a vector.
class SearchIndexJobs extends Table with _SourceInGeneration {
  late final state = text().withDefault(const Constant('queued'))();
  late final runId = integer().nullable()();
  late final attempts = integer().withDefault(const Constant(0))();
  late final availableAt = customType(
    PgTypes.timestampWithTimezone,
  ).withDefault(now())();

  @override
  String get tableName => 'search_index_job';
}

class SearchIndexVectors extends Table with _SourceInGeneration {
  late final dimension = integer()();
  late final format = text()();
  late final digest = blob()();
  late final vector = blob()();
  late final mean = real().nullable()();
  late final passageVectors = customType(kPassageVectorsType).nullable()();
  late final passageMeans = customType(PgTypes.doubleArray).nullable()();

  @override
  String get tableName => 'search_index_vector';
}

/// Server processes that have the native encoder. SQL numbers them and
/// recognises a crashed one.
class SemanticEncoderRuns extends Table {
  late final id = integer().autoIncrement()();
  late final nativeSince = customType(
    PgTypes.timestampWithTimezone,
  ).nullable()();

  @override
  String get tableName => 'semantic_encoder_run';
}

/// Recent native crashes: only that they happened, and when.
class SemanticEncoderCrashes extends Table {
  late final id = integer().autoIncrement()();
  late final crashedAt = customType(PgTypes.timestampWithTimezone)();

  @override
  String get tableName => 'semantic_encoder_crash';
}

/// At most one row, and the encoder stays off while it exists.
class SemanticSafeModes extends Table {
  late final id = boolean().withDefault(const Constant(true))();
  late final since = customType(
    PgTypes.timestampWithTimezone,
  ).withDefault(now())();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  String get tableName => 'semantic_safe_mode';
}

/// Drift has no built-in bytea[] type. Like the original vector, these
/// private embeddings are bound as binary parameters, never SQL literals.
final class PassageVectorsType implements CustomSqlType<List<List<int>>> {
  const PassageVectorsType();

  @override
  List<List<int>> read(Object fromSql) => (fromSql as List).cast<List<int>>();

  @override
  Object mapToSqlParameter(List<List<int>> dartValue) =>
      pg.TypedValue(pg.Type.byteArrayArray, dartValue);

  @override
  String mapToSqlLiteral(List<List<int>> dartValue) =>
      throw UnsupportedError('Bind passage vectors as a parameter');

  @override
  String sqlTypeName(GenerationContext context) => 'bytea[]';
}

const kPassageVectorsType = PassageVectorsType();
