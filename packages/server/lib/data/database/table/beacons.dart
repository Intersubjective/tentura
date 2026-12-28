import 'package:drift/drift.dart';
import 'package:drift_postgres/drift_postgres.dart';

import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/entity/beacon_entity.dart';

import '../common_fields.dart';
import 'users.dart';

class Beacons extends Table
    with BeaconTitleDescriptionFields, TimestampsFields, TickerFields {
  late final id = text().clientDefault(() => BeaconEntity.newId)();

  @ReferenceName('author')
  late final userId = text().nullable().references(Users, #id)();

  late final context = text().nullable().withLength(
    min: kTitleMinLength,
    max: kTitleMaxLength,
  )();

  late final lat = real().nullable()();

  late final long = real().nullable()();

  late final addressLabel = text().nullable()();

  late final startAt = customType(PgTypes.timestampWithTimezone).nullable()();

  late final endAt = customType(PgTypes.timestampWithTimezone).nullable()();

  late final deadlineDate = customType(PgTypes.date).nullable()();

  late final tags = text().withDefault(const Constant(''))();

  late final needs = text().withDefault(const Constant(''))();

  // 0=open, 1=cancelled, 2=deleted, 3=draft, 5=reviewOpen, 6=closed,
  // 7=needsMoreHelp, 8=enoughHelp
  late final Column<int> status = integer().withDefault(const Constant(0))();

  late final statusChangedAt = customType(
    PgTypes.timestampWithTimezone,
  ).nullable()();

  /// Canonical primary capability slug; null iff [needs] is empty.
  late final primaryNeedSlug = text().nullable()();

  late final heroIconId = text().nullable()();
  late final heroColorId = text().nullable()();

  /// Selected cover image id (may remain set while cover_source is symbol).
  late final coverImageId = customType(PgTypes.uuid).nullable()();

  /// 0 = photo, 1 = symbol. Membership FK is enforced in SQL (m0130).
  late final Column<int> coverSource = integer().withDefault(
    const Constant(0),
  )();

  /// Cropped square used only for card identity; not in beacon_image gallery.
  late final coverThumbImageId = customType(PgTypes.uuid).nullable()();

  /// Immediate source beacon when this row was created via lineage fork.
  late final lineageParentBeaconId = text()
      .named('stored_lineage_parent_beacon_id')
      .nullable()
      .references(Beacons, #id)();

  /// Root of the lineage tree (self when this beacon is the original).
  late final lineageRootBeaconId = text()
      .named('stored_lineage_root_beacon_id')
      .nullable()
      .references(Beacons, #id)();

  late final Column<int> reviewReopenCount = integer().withDefault(
    const Constant(0),
  )();

  /// Immutable nesting parent (distinct from [lineageParentBeaconId]).
  late final parentBeaconId = text().nullable().references(Beacons, #id)();

  /// Set once at publication; null for drafts.
  late final publishedAt = customType(
    PgTypes.timestampWithTimezone,
  ).nullable()();

  /// Post lifetime end (m0269); null for Requests and draft Posts.
  late final expiresAt = customType(
    PgTypes.timestampWithTimezone,
  ).nullable()();

  /// Whether the author may still get the Post expiry warning (m0269).
  late final expiryWarningEligible = boolean().withDefault(
    const Constant(false),
  )();

  /// Content version maintained by the Field indexing triggers.
  late final fieldContentRevision = int64().withDefault(Constant(BigInt.one))();

  /// Monotonic hierarchy lifecycle event sequence for this source beacon.
  late final hierarchyEventSequence = integer().withDefault(
    const Constant(0),
  )();

  /// Author opt-out for field discovery (D4). Backfilled true (D12).
  late final isDiscoverable = boolean().withDefault(const Constant(true))();

  /// 0 = request, 1 = post (m0209).
  late final Column<int> kind = integer().withDefault(const Constant(0))();

  /// 0 = closed, 1 = open; closed is valid only for posts (m0209).
  late final Column<int> forwardPolicy = integer().withDefault(
    const Constant(1),
  )();

  /// Newest non-system message, reaction or forward edge (m0209).
  late final lastActivityAt = customType(
    PgTypes.timestampWithTimezone,
  ).nullable()();

  /// Author's first room message of a post; cleared if the message is deleted.
  ///
  /// The FK onto `beacon_room_message` lives in SQL only (m0209); a Drift
  /// reference would make `beacon` and `beacon_room_message` cyclic.
  late final postRootMessageId = text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  String get tableName => 'beacon';
}
