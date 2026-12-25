import 'package:drift/drift.dart';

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
