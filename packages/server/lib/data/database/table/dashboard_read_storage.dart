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

  late final readAt = customType(
    PgTypes.timestampWithTimezone,
  ).withDefault(const CustomExpression('clock_timestamp()'))();

  @override
  Set<Column<Object>> get primaryKey => {viewerId, eventKey};

  @override
  String get tableName => 'dashboard_event_read';
}
