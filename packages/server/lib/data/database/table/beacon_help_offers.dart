import 'package:drift/drift.dart';
import 'package:drift_postgres/drift_postgres.dart';

import 'package:tentura_server/consts.dart';

import '../common_fields.dart';
import 'beacons.dart';
import 'users.dart';

class BeaconHelpOffers extends Table with TransactionTimestampsFields {
  late final beaconId = text().references(Beacons, #id)();

  @ReferenceName('helpOfferUser')
  late final userId = text().references(Users, #id)();

  late final message = text()
      .withLength(max: kDescriptionMaxLength)
      .withDefault(const Constant(''))();

  late final helpType = text().nullable()();

  /// Short free-text in-request role label (People tab / chat avatar).
  late final roleLabel = text().nullable()();

  late final withdrawReason = text().nullable()();

  // 0=active, 1=withdrawn
  late final Column<int> status = integer()
      .withDefault(const Constant(0))();

  /// 0=normal, 1=backup (см. план §2.1).
  late final Column<int> offerKind = integer().withDefault(const Constant(0))();

  /// Display-only projection of commitment events (см. план §2.5).
  late final Column<int> stakeState = integer().withDefault(const Constant(0))();

  /// When the helper last changed the text or help types of the active offer;
  /// written by the `beacon_help_offer_mark_edited` trigger only (m0258,
  /// #361). Unlike `updated_at`, accept/admission writes leave it.
  late final editedAt = customType(
    PgTypes.timestampWithTimezone,
  ).nullable()();

  @override
  Set<Column<Object>> get primaryKey => {beaconId, userId};

  @override
  String get tableName => 'beacon_help_offer';
}
