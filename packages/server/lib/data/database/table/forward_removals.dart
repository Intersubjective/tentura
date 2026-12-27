import 'package:drift/drift.dart';
import 'package:drift_postgres/drift_postgres.dart';

import 'beacon_forward_edges.dart';
import 'beacons.dart';
import 'users.dart';

/// One removal of a forwarded item from its recipient's Activity, with what an
/// Undo puts back. Private to the recipient's own operations: Hasura must never
/// track it.
@DataClassName('ForwardRemovalRow')
class ForwardRemovals extends Table {
  late final id = text()();

  @ReferenceName('forwardRemovalUser')
  late final userId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();

  late final beaconId = text().references(
    Beacons,
    #id,
    onDelete: KeyAction.cascade,
  )();

  late final state = text().withDefault(const Constant('current'))();

  late final decisionRevision = integer()();

  late final removedAt = customType(PgTypes.timestampWithTimezone)();

  late final priorStatus = integer()();

  late final priorDismissedAt = customType(
    PgTypes.timestampWithTimezone,
  ).nullable()();

  late final priorNote = text()();

  late final writtenNote = text()();

  late final clearedReceiptIds = customType(PgTypes.textArray)();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  String get tableName => 'forward_removal';
}

/// A contact that a removal marked, as it was before.
@DataClassName('ForwardRemovalContactRow')
class ForwardRemovalContacts extends Table {
  late final removalId = text().references(
    ForwardRemovals,
    #id,
    onDelete: KeyAction.cascade,
  )();

  late final forwardEdgeId = text().references(
    BeaconForwardEdges,
    #id,
    onDelete: KeyAction.cascade,
  )();

  late final priorOutcome = integer().nullable()();

  late final priorResolvedAt = customType(
    PgTypes.timestampWithTimezone,
  ).nullable()();

  @override
  Set<Column<Object>> get primaryKey => {removalId, forwardEdgeId};

  @override
  String get tableName => 'forward_removal_contact';
}
