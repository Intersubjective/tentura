import 'package:drift/drift.dart';

import 'beacons.dart';
import 'users.dart';

/// Who took a Request out of their Archived, so the automatic archive of closed
/// Requests leaves it alone. Written only by a database trigger.
class BeaconAutoArchiveExemptions extends Table {
  @ReferenceName('beaconAutoArchiveExemptionUser')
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

  @override
  Set<Column<Object>> get primaryKey => {userId, beaconId};

  @override
  String get tableName => 'beacon_auto_archive_exemption';
}
