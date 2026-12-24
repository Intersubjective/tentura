import 'package:drift/drift.dart';
import 'package:drift_postgres/drift_postgres.dart';

import 'users.dart';

// The composite reference to the closure epoch is enforced in SQL, as is a
// snooze that ends after it began.
class FeedbackPrompts extends Table {
  late final id = text().withDefault(
    const CustomExpression('gen_random_uuid()::text'),
  )();
  late final accountId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();
  late final beaconId = text()();
  late final epoch = integer()();
  late final createdAt = customType(
    PgTypes.timestampWithTimezone,
  ).withDefault(const FunctionCallExpression('now', []))();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {accountId, beaconId, epoch},
  ];

  @override
  String get tableName => 'feedback_prompt';
}

class FeedbackPromptActions extends Table {
  late final id = text().withDefault(
    const CustomExpression('gen_random_uuid()::text'),
  )();
  late final promptId = text().references(
    FeedbackPrompts,
    #id,
    onDelete: KeyAction.cascade,
  )();
  late final actionKey = text()();
  late final snoozedUntil = customType(
    PgTypes.timestampWithTimezone,
  ).nullable()();
  late final createdAt = customType(PgTypes.timestampWithTimezone)();
  late final undoneAt = customType(
    PgTypes.timestampWithTimezone,
  ).nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {promptId, actionKey},
  ];

  @override
  String get tableName => 'feedback_prompt_action';
}
