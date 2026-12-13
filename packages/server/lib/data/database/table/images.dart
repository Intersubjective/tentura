import 'package:drift/drift.dart';
import 'package:drift_postgres/drift_postgres.dart';

class Images extends Table {
  late final id = customType(PgTypes.uuid).withDefault(genRandomUuid())();

  /// The original storage prefix, even after the uploader is erased.
  late final authorId = text()();

  late final retainedAfterErasure = boolean().withDefault(
    const Constant(false),
  )();

  late final ownerId = text().nullable().generatedAs(
    const CustomExpression<String>(
      'CASE WHEN NOT retained_after_erasure THEN author_id END',
    ),
    stored: true,
  )();

  late final Column<int> height = integer()
      .check(height.isBiggerOrEqualValue(0))
      .clientDefault(() => 0)();

  late final Column<int> width = integer()
      .check(width.isBiggerOrEqualValue(0))
      .clientDefault(() => 0)();

  late final hash = text().clientDefault(() => '')();

  late final createdAt = customType(
    PgTypes.timestampWithTimezone,
  ).clientDefault(() => PgDateTime(DateTime.timestamp()))();

  // Drift's inline references render the reserved PostgreSQL name user
  // unquoted. Keep the generated column and quote its FK at table level.
  @override
  List<String> get customConstraints => const [
    '''
FOREIGN KEY (owner_id) REFERENCES "user" (id)
  ON UPDATE RESTRICT ON DELETE CASCADE
''',
  ];

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  String get tableName => 'image';
}
