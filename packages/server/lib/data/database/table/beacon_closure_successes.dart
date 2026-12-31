import 'package:drift/drift.dart';

import 'beacons.dart';

/// The author's opt-in for the current closure attempt (m0442).
class BeaconClosureSuccesses extends Table {
  late final beaconId = text().references(
    Beacons,
    #id,
    onDelete: KeyAction.cascade,
  )();

  @override
  Set<Column<Object>> get primaryKey => {beaconId};

  @override
  String get tableName => 'beacon_closure_success';
}
