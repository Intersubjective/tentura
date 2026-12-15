import 'package:drift/drift.dart';
import 'package:drift_postgres/drift_postgres.dart';

import '../custom_types/mentions_text_array_type.dart';
import 'agent_auth_tables.dart';
import 'beacons.dart';
import 'coordination_items.dart';
import 'pollings.dart';
import 'users.dart';

class BeaconRoomMessages extends Table {
  late final id = text()();

  late final beaconId = text().references(Beacons, #id)();

  late final authorId = text().nullable().references(Users, #id)();

  late final viaAgent = boolean().withDefault(const Constant(false))();

  late final viaAgentGrantId = customType(PgTypes.uuid).nullable().references(
    AgentGrants,
    #id,
    onDelete: KeyAction.setNull,
  )();

  late final body = text().withDefault(const Constant(''))();

  late final replyToMessageId = text().nullable()();

  late final linkedNextMoveId = text().nullable()();

  late final linkedFactCardId = text().nullable()();

  /// Quoted fact revision: `(quotedFactCardId, quotedFactRevisionSeq)` is one
  /// composite FK onto `beacon_fact_card_revision` (see `m0199`).
  late final quotedFactCardId = text().nullable()();

  late final quotedFactRevisionSeq = integer().nullable()();

  late final linkedPollingId = text().nullable().references(Pollings, #id)();

  late final linkedItemId = text().nullable().references(
    CoordinationItems,
    #id,
  )();

  late final linkedEventKind = integer().nullable()();

  late final semanticMarker = integer().nullable()();

  late final systemPayload = customType(
    PgTypes.jsonb,
  ).nullable()();

  /// Ordered id-anchored mention ranges for handle-less participants.
  late final mentionSpans = customType(
    PgTypes.jsonb,
  ).nullable()();

  late final createdAt = customType(
    PgTypes.timestampWithTimezone,
  ).withDefault(const CustomExpression('now()'))();

  late final editedAt = customType(
    PgTypes.timestampWithTimezone,
  ).nullable()();

  /// Mentioned user ids (server-resolved from @handle in body).
  late final mentions = customType(kMentionsTextArrayType).withDefault(
    const Constant(<String>[], kMentionsTextArrayType),
  )();

  /// Non-null for system-authored notices (see [BeaconRoomSystemMessageKind]).
  late final systemMessageKind = integer().nullable()();

  /// Stable identity for hierarchy/creation notices (`child_created:…`, `hierarchy:…`).
  late final hierarchyNoticeIdentity = text().nullable()();

  /// The sender's idempotency key, unique per author (m0260, #654).
  late final clientMessageId = text().nullable()();

  // DORMANT(item-threads): nullable column for item-thread scope (never written in production).
  // See docs/adr/0013-item-thread-plumbing-kept-dormant.md.
  // Rooms are General-only (guard: beacon_room_message_general_only_guard, DiscussionScopeDisabledException); thread_item_id is always NULL for new rows. Do not design for this path. See #192.
  /// NULL = main beacon room; non-null = coordination item thread.
  late final threadItemId = text().nullable().references(
    CoordinationItems,
    #id,
    onDelete: KeyAction.cascade,
  )();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  String get tableName => 'beacon_room_message';
}
