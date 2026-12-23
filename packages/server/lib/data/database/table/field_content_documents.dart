import 'package:drift/drift.dart';
import 'package:drift_postgres/drift_postgres.dart';

import 'beacons.dart';

/// One searchable document per eligible Request or Post, maintained by SQL.
class FieldContentDocuments extends Table {
  late final beaconId = text().references(
    Beacons,
    #id,
    onDelete: KeyAction.cascade,
  )();
  late final sourceRevision = int64()();
  late final keys = customType(PgTypes.textArray)();

  @override
  Set<Column<Object>> get primaryKey => {beaconId};

  @override
  String get tableName => 'field_content_lexical';
}
