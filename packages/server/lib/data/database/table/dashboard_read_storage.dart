import 'package:drift/drift.dart';
import 'package:drift_postgres/drift_postgres.dart';

import 'beacons.dart';
import 'users.dart';

/// Private Dashboard activation, initialized by the shared PostgreSQL function.
class DashboardActivations extends Table {
  late final viewerId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();

  late final revision = int64().withDefault(const CustomExpression('0'))();

  late final activatedAt = customType(
    PgTypes.timestampWithTimezone,
  ).withDefault(const CustomExpression('clock_timestamp()'))();

  @override
  Set<Column<Object>> get primaryKey => {viewerId};

  @override
  String get tableName => 'dashboard_activation';
}

@DataClassName('DashboardEventReadRow')
class DashboardEventReads extends Table {
  late final viewerId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();

  late final beaconId = text().references(
    Beacons,
    #id,
    onDelete: KeyAction.cascade,
  )();

  late final eventKey = text()();
  late final operationId = text()();

  late final undoable = boolean().withDefault(const Constant(false))();

  late final readAt = customType(
    PgTypes.timestampWithTimezone,
  ).withDefault(const CustomExpression('clock_timestamp()'))();

  @override
  Set<Column<Object>> get primaryKey => {viewerId, eventKey};

  @override
  String get tableName => 'dashboard_event_read';
}

@DataClassName('DashboardEventSnapshotRow')
class DashboardEventSnapshots extends Table {
  late final selection = text().withDefault(
    const CustomExpression('gen_random_uuid()::text'),
  )();
  late final viewerId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();
  late final expiresAt = customType(PgTypes.timestampWithTimezone)();

  @override
  Set<Column<Object>> get primaryKey => {selection};

  @override
  String get tableName => 'dashboard_event_snapshot';
}

class DashboardEventSnapshotItems extends Table {
  late final selection = text().references(
    DashboardEventSnapshots,
    #selection,
    onDelete: KeyAction.cascade,
  )();
  late final position = int64()();
  late final cursorId = text().unique().withDefault(
    const CustomExpression('gen_random_uuid()::text'),
  )();
  late final beaconId = text()();
  late final createdAt = customType(PgTypes.timestampWithTimezone)();
  late final destination = text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {selection, position};

  @override
  String get tableName => 'dashboard_event_snapshot_item';
}

class DashboardReadOperations extends Table {
  late final viewerId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();
  late final operationId = text()();
  late final receipt = text().unique().withDefault(
    const CustomExpression('gen_random_uuid()::text'),
  )();
  late final revision = int64()();
  late final undone = boolean().withDefault(const Constant(false))();
  late final sourceSelection = text().nullable()();
  late final undoExpiresAt = customType(
    PgTypes.timestampWithTimezone,
  ).withDefault(const CustomExpression("'-infinity'::timestamptz"))();

  @override
  Set<Column<Object>> get primaryKey => {viewerId, operationId};

  @override
  String get tableName => 'dashboard_read_operation';
}
