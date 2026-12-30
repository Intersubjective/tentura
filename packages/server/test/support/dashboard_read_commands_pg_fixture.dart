import 'dart:convert';

import 'package:postgres/postgres.dart' show Connection, Sql;
import 'package:test/test.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/request_context.dart';
import 'package:tentura_server/env.dart';
import 'package:uuid/uuid.dart';

import 'dashboard_read_command_bindings.dart';
import 'field_events_pg_fixture.dart';
import 'pg_notification_recorder.dart';
import 'pg_wait.dart';

export 'dashboard_read_command_bindings.dart' show CommandResult;

String operationId() => const Uuid().v4();

final class DashboardCommands {
  final _api = DashboardCommandBindings();

  Future<CommandResult> read(
    String key,
    String op, {
    String? viewer = fieldViewer,
  }) => _as(viewer, () => _api.read(key, op));

  Future<CommandResult> open(
    String id,
    String selection,
    String op, {
    String? viewer = fieldViewer,
  }) => _as(
    viewer,
    () => _api.open(id, selection, op),
  );

  Future<CommandResult> all(
    String selection,
    String op, {
    String? viewer = fieldViewer,
  }) => _as(viewer, () => _api.all(selection, op));

  Future<CommandResult> undo(
    String receipt,
    String op, {
    String? viewer = fieldViewer,
  }) => _as(viewer, () => _api.undo(receipt, op));

  Future<CommandResult> _as(
    String? viewer,
    Future<CommandResult> Function() send,
  ) async {
    final context = RequestContext(requestId: operationId())..actor = viewer;
    try {
      return await context.run(() async {
        final response = await send();
        final receipt = response.receipt;
        expect(
          receipt != null || response.keys != null,
          isTrue,
          reason: 'Return the affected identities or an opaque reference',
        );
        if (receipt != null) {
          expect(receipt.trim(), isNotEmpty);
          expect(receipt.length, lessThanOrEqualTo(1024));
          expect(receipt, isNot(matches(':(newRequest|closure|enoughHelp)')));
        }
        return response;
      });
    } finally {
      context.dispose();
    }
  }
}

/// Observe real notifications from outside the application connection pool.
final class DashboardHints {
  DashboardHints(this.db);
  final Connection db;
  late final PgNotificationRecorder recorder;

  Future<void> start() async {
    final env = getIt<Env>();
    final listener = await Connection.open(
      env.pgEndpoint,
      settings: env.pgEndpointSettings,
    );
    addTearDown(listener.close);
    await listener.execute('LISTEN entity_changes');
    recorder = PgNotificationRecorder(listener.channels['entity_changes']);
    addTearDown(recorder.cancel);
  }

  Future<void> _barrier(String token) => db.execute(
    Sql.named("SELECT pg_notify('entity_changes', @payload)"),
    parameters: {
      'payload': jsonEncode({'entity': 'barrier', 'id': token}),
    },
  );

  Future<void> reset() => recorder.drain(sendBarrier: _barrier);

  Future<void> check({String? recipient}) async {
    await recorder.flush(sendBarrier: _barrier);
    expect(recorder.messages, hasLength(recipient == null ? 0 : 1));
    if (recipient != null) {
      final hint = {...recorder.messages.single};
      expect(hint.remove('actor_user_id'), anyOf(isNull, recipient));
      expect(hint, {
        'entity': 'constellation_field',
        'event': 'update',
        'id': 'global',
        'user_ids': [recipient],
      });
    }
    recorder.messages.clear();
  }

  /// Pause at PostgreSQL's commit boundary, not around an artificial outer
  /// transaction. The command must supply its own transaction. The writer
  /// connection holds the gate and remains free to send notification fences.
  Future<void> installCommitGate() async {
    await db.execute(r'''
CREATE OR REPLACE FUNCTION test_pause_dashboard_commit() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  PERFORM pg_advisory_xact_lock(617036);
  RETURN NULL;
END; $$
''');
    await db.execute('''
CREATE CONSTRAINT TRIGGER test_dashboard_commit
AFTER INSERT OR UPDATE OR DELETE ON public.dashboard_event_read
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW
EXECUTE FUNCTION test_pause_dashboard_commit()
''');
    addTearDown(() async {
      await db.execute(
        'DROP TRIGGER test_dashboard_commit ON public.dashboard_event_read',
      );
    });
  }

  Future<CommandResult> committed(Future<CommandResult> Function() send) async {
    await db.execute('SELECT pg_advisory_lock(617036)');
    late Future<CommandResult> pending;
    var done = false;
    try {
      pending = send();
      // A failure before the first mark should surface immediately rather
      // than timing out while waiting for a trigger which will never fire.
      Future<void> waitForCommit() async {
        while (!done) {
          final rows = await db.execute('''
SELECT 1 FROM pg_locks WHERE database = (SELECT oid FROM pg_database
  WHERE datname = current_database()) AND locktype = 'advisory'
  AND NOT granted AND classid = 0 AND objid = 617036 AND objsubid = 1
''');
          if (rows.isNotEmpty) return;
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }

      final waiting = await Future.any<bool>([
        waitForCommit().then((_) => true),
        pending.then((_) => false),
      ]).timeout(kStableStateWait);
      expect(
        waiting,
        isTrue,
        reason: 'Command returned without committing marks',
      );
      await check();
    } finally {
      done = true;
      await db.execute('SELECT pg_advisory_unlock(617036)');
    }
    final response = await pending.timeout(kCompletionWait);
    await check(recipient: fieldViewer);
    return response;
  }
}
