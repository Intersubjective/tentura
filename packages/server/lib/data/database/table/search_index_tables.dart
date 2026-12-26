import 'package:drift/drift.dart';
import 'package:drift_postgres/drift_postgres.dart';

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

/// Unfinished work only: completing a job replaces it with its vector.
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
