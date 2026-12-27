@Tags(['pg'])
library;

// affected-tests-input: packages/server/lib/

import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/consts/coordination_item_consts.dart';
import 'package:tentura_server/domain/commitment/commitment_event_kind.dart';
import 'package:tentura_server/domain/coordination/coordination_response_type.dart';
import 'package:tentura_server/domain/entity/author_invite.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/contact_outcome.dart';
import 'package:tentura_server/domain/entity/field_hidden_item.dart';
import 'package:tentura_server/domain/entity/forward_tree_edge.dart';
import 'package:tentura_server/domain/entity/help_offer_admission_event.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/raw_sql_literals.dart';

/// Calls whose SQL text only exists at runtime. This check cannot see them, so
/// the number may only go down: write new SQL as one literal (named constants
/// may be interpolated) instead of raising it.
const _maxRuntimeText = 148;

/// Database codes that statements interpolate from enums and sets.
final _enumValues = <String, Object>{
  for (final e in AuthorInviteStatus.values)
    'AuthorInviteStatus.${e.name}.code': e.code,
  for (final e in BeaconKind.values) 'BeaconKind.${e.name}.value': e.value,
  for (final e in BeaconStatus.values)
    'BeaconStatus.${e.name}.smallintValue': e.smallintValue,
  for (final e in CommitmentEventKind.values)
    'CommitmentEventKind.${e.name}.smallintValue': e.smallintValue,
  for (final e in ContactOutcome.values)
    'ContactOutcome.${e.name}.code': e.code,
  for (final e in CoordinationItemKind.values)
    'CoordinationItemKind.${e.name}.smallintValue': e.smallintValue,
  for (final e in CoordinationItemStatus.values)
    'CoordinationItemStatus.${e.name}.smallintValue': e.smallintValue,
  for (final e in CoordinationResponseType.values)
    'CoordinationResponseType.${e.name}.smallintValue': e.smallintValue,
  for (final e in FieldTargetKind.values)
    'FieldTargetKind.${e.name}.value': e.value,
  for (final e in ForwardRecipientOfferStatus.values)
    'ForwardRecipientOfferStatus.${e.name}.name': e.name,
  for (final e in HelpOfferAdmissionAction.values)
    'HelpOfferAdmissionAction.${e.name}.smallintValue': e.smallintValue,
  "kBeaconRoomMembershipLineMarkers.join(', ')":
      kBeaconRoomMembershipLineMarkers.join(', '),
};

/// Type-checks every static raw SQL statement of the server against the head
/// schema. PREPARE parses and resolves names and types; it executes nothing.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'RAW_SQL_PREPARE_TEST_DB',
    defaultNamePrefix: 'tentura_test_raw_sql_prepare',
  );
  final skipReason = await pgSkipReason(target);
  final calls = readServerRawSql(
    Directory('lib'),
    values: _enumValues,
  );
  final checked = [
    for (final call in calls)
      if (call.skipReason == null) call,
  ];
  late DisposablePgWriterSession session;
  late Connection connection;

  setUpAll(() async {
    if (skipReason != null) return;
    session = await setUpDisposablePgWriter(
      target: target,
      createPgmer2Extension: true,
    );
    connection = session.writer;
  });
  tearDownAll(() async {
    if (skipReason != null) return;
    await tearDownDisposablePgWriter(session: session);
  });

  test('every static raw SQL statement prepares on the head schema', () async {
    final skipped = {
      for (final reason in RawSqlSkip.values)
        reason: [
          for (final call in calls)
            if (call.skipReason == reason) call.location,
        ],
    };
    printOnFailure(
      [
        'checked: ${checked.length}',
        for (final MapEntry(:key, :value) in skipped.entries)
          'skipped, ${key.description}: ${value.length}\n  ${value.join('\n  ')}',
      ].join('\n'),
    );
    // Guards against a reader that silently finds nothing.
    expect(checked.length, greaterThan(800));

    final failures = await _prepareFailures(connection, checked);
    expect(
      [
        for (final MapEntry(:key, :value) in failures.entries)
          '${key.location}: $value',
      ],
      isEmpty,
    );
    expect(
      skipped[RawSqlSkip.runtimeText]!.length,
      lessThanOrEqualTo(_maxRuntimeText),
      reason: 'write new SQL as a literal so that this test can check it',
    );
  }, skip: skipReason);

  test('a dropped function or column fails the statements using it', () async {
    const calls = [
      RawSqlCall(location: 'function', sql: 'SELECT raw_sql_probe_fn()'),
      RawSqlCall(location: 'column', sql: 'SELECT gone FROM raw_sql_probe'),
      RawSqlCall(location: 'intact', sql: 'SELECT kept FROM raw_sql_probe'),
    ];
    await connection.execute(
      'CREATE TABLE raw_sql_probe (kept integer, gone integer)',
    );
    await connection.execute(
      'CREATE FUNCTION raw_sql_probe_fn() RETURNS integer '
      "LANGUAGE sql AS 'SELECT 1'",
    );
    expect(await _prepareFailures(connection, calls), isEmpty);

    await connection.execute('DROP FUNCTION raw_sql_probe_fn()');
    await connection.execute('ALTER TABLE raw_sql_probe DROP COLUMN gone');
    final failures = await _prepareFailures(connection, calls);
    expect(failures.keys.map((call) => call.location), ['function', 'column']);
  }, skip: skipReason);

  test('a bind of the wrong type or a missing bind is a failure', () async {
    const calls = [
      RawSqlCall(
        location: 'type',
        sql: r'SELECT now() > $1',
        parameterTypes: ['bigint'],
        bindCount: 1,
      ),
      RawSqlCall(
        location: 'count',
        sql: r'SELECT $1::text, $2::text',
        parameterTypes: ['text'],
        bindCount: 1,
      ),
    ];
    final failures = await _prepareFailures(connection, calls);
    expect(failures.keys, calls);
  }, skip: skipReason);
}

/// Prepares each call on its own and returns why the others did not make it.
/// Success needs positive proof: the statement's row in
/// `pg_prepared_statements`, not the absence of an error.
Future<Map<RawSqlCall, String>> _prepareFailures(
  Connection connection,
  List<RawSqlCall> calls,
) async {
  final errors = <int, String>{};
  for (final (index, call) in calls.indexed) {
    final types = call.parameterTypes.isEmpty
        ? ''
        : '(${call.parameterTypes.join(', ')})';
    try {
      await connection.execute(
        'PREPARE raw_sql_$index$types AS ${call.sql}',
        queryMode: QueryMode.simple,
      );
    } on ServerException catch (error) {
      errors[index] = error.message;
    }
  }
  final prepared = {
    for (final row in await connection.execute(
      'SELECT name, coalesce(array_length(parameter_types, 1), 0) '
      'FROM pg_prepared_statements',
    ))
      row[0]! as String: row[1]! as int,
  };
  final failures = <RawSqlCall, String>{};
  for (final (index, call) in calls.indexed) {
    final parameters = prepared['raw_sql_$index'];
    if (parameters == null) {
      failures[call] = errors[index] ?? 'not prepared';
    } else if (call.bindCount != null && parameters != call.bindCount) {
      failures[call] =
          'takes $parameters binds, the call passes '
          '${call.bindCount}';
    }
  }
  await connection.execute('DEALLOCATE ALL', queryMode: QueryMode.simple);
  return failures;
}
