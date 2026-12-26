import 'package:drift/drift.dart';
import 'package:drift_postgres/drift_postgres.dart';

import 'users.dart';

// What a viewer decided, or is asked, about one sender's forwards (m0431).
// Private to the viewer: Hasura must never track any of these tables.

/// A pending question whether to quiet the sender for one kind.
@DataClassName('QuietForwardOfferRow')
class QuietForwardOffers extends Table {
  @ReferenceName('quietForwardOffersViewer')
  late final viewerId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();

  @ReferenceName('quietForwardOffersSender')
  late final senderId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();

  late final kind = integer()();

  late final id = text().unique()();

  @override
  Set<Column<Object>> get primaryKey => {viewerId, senderId, kind};

  @override
  String get tableName => 'quiet_forward_offer';
}

/// A quiet of one kind that ends by itself: accepted when it has an offer, else
/// automatic.
@DataClassName('QuietForwardTimedQuietRow')
class QuietForwardTimedQuiets extends Table {
  @ReferenceName('quietForwardTimedQuietsViewer')
  late final viewerId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();

  @ReferenceName('quietForwardTimedQuietsSender')
  late final senderId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();

  late final kind = integer()();

  late final offerId = text().nullable().unique()();

  late final startedAt = customType(PgTypes.timestampWithTimezone)();

  late final endsAt = customType(PgTypes.timestampWithTimezone)();

  @override
  Set<Column<Object>> get primaryKey => {viewerId, senderId, kind};

  @override
  String get tableName => 'quiet_forward_timed';
}

/// The viewer's own quiet, for every kind and without an end.
@DataClassName('QuietForwardManualQuietRow')
class QuietForwardManualQuiets extends Table {
  @ReferenceName('quietForwardManualQuietsViewer')
  late final viewerId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();

  @ReferenceName('quietForwardManualQuietsSender')
  late final senderId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();

  late final changeId = text().unique()();

  late final startedAt = customType(PgTypes.timestampWithTimezone)();

  @override
  Set<Column<Object>> get primaryKey => {viewerId, senderId};

  @override
  String get tableName => 'quiet_forward_manual';
}

/// The viewer must not be asked about the sender again.
@DataClassName('QuietForwardRefusalRow')
class QuietForwardRefusals extends Table {
  @ReferenceName('quietForwardRefusalsViewer')
  late final viewerId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();

  @ReferenceName('quietForwardRefusalsSender')
  late final senderId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();

  @override
  Set<Column<Object>> get primaryKey => {viewerId, senderId};

  @override
  String get tableName => 'quiet_forward_refusal';
}

/// Nothing up to `resetAt` counts any more.
@DataClassName('QuietForwardResetRow')
class QuietForwardResets extends Table {
  @ReferenceName('quietForwardResetsViewer')
  late final viewerId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();

  @ReferenceName('quietForwardResetsSender')
  late final senderId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();

  late final kind = integer()();

  late final resetAt = customType(PgTypes.timestampWithTimezone)();

  @override
  Set<Column<Object>> get primaryKey => {viewerId, senderId, kind};

  @override
  String get tableName => 'quiet_forward_reset';
}
