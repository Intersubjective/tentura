@Tags(['pg', 'multi-connection'])
library;

import 'package:test/test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';

import '../../support/dashboard_event_snapshot_pg_fixture.dart';
import '../../support/dashboard_event_source_pg_fixture.dart';
import '../../support/dashboard_read_commands_pg_fixture.dart';
import '../../support/dashboard_read_storage_contract.dart';
import '../../support/field_events_pg_fixture.dart';

const _a = 'Bcommand00001';
const _b = 'Bcommand00002';
const _c = 'Bcommand00003';
const _old = "now() - interval '400 days'";
String _new(String id) => '$id:newRequest';

typedef _Mark = ({String beacon, String operation, DateTime at});
typedef _Refusal = (Type, String);

Future<_Refusal> _refusal(Future<Object?> call) async {
  try {
    await call;
  } on ExceptionBase catch (error) {
    return (error.runtimeType, error.toString());
  }
  fail('Expected an application refusal');
}

String _receipt(CommandResult result) {
  expect(result.receipt, isNotNull, reason: 'Missing undo reference');
  return result.receipt!;
}

void _delta(
  CommandResult result,
  Iterable<String> expected, {
  String? excluded,
}) {
  if (result.receipt case final token?) {
    for (final key in expected) {
      expect(
        token,
        isNot(contains(key.split(':').first)),
        reason: 'Undo references must be opaque',
      );
    }
  }
  if (result.keys case final keys?) {
    expect(keys, unorderedEquals(expected));
  }
  if (excluded != null) {
    expect([
      ?result.receipt,
      ...?result.keys,
    ], everyElement(isNot(contains(excluded))));
  }
}

void _same(CommandResult repeat, CommandResult first) {
  expect(repeat.receipt, first.receipt);
  expect(repeat.revision, first.revision);
  expect(repeat.keys, first.keys);
}

Future<void> main() async {
  final f = FieldEventsPgFixture();
  if (!await f.register('commands')) return;
  late final reader = dashboardReader(f.db);
  late final hints = DashboardHints(f.db);
  late final commands = DashboardCommands();
  setUpAll(() => hints.start());
  setUp(() async {
    await activateDashboard(f);
    await activateDashboard(f, viewer: fieldStranger);
  });

  Future<Map<String, _Mark>> marks([String viewer = fieldViewer]) async {
    final rows = await f.db.execute('''
SELECT event_key, beacon_id, operation_id, read_at FROM public.dashboard_event_read
WHERE viewer_id = '$viewer'
''');
    return {
      for (final row in rows)
        row[0]! as String: (
          beacon: row[1]! as String,
          operation: row[2]! as String,
          at: row[3]! as DateTime,
        ),
    };
  }

  // Compare durable private state without assuming a receipt table name.
  Future<List<String>> durable() async {
    final tables = dashboardPrivateStorageMigrations().values
        .expand((e) => e)
        .toSet();
    return [
      for (final table in tables)
        for (final row in await f.db.execute(
          'SELECT to_jsonb(t)::text FROM "${table.schema}"."${table.name}" t ORDER BY 1',
        ))
          '$table:${row.single}',
    ];
  }

  Future<void> marked(
    Iterable<String> keys,
    String op, {
    String viewer = fieldViewer,
  }) async {
    final stored = await marks(viewer);
    expect(stored.keys, unorderedEquals(keys));
    for (final entry in stored.entries) {
      expect(entry.value.operation, op);
      expect(entry.value.beacon, entry.key.split(':').first);
    }
  }

  Future<String> unread(
    Iterable<String> expected, {
    String viewer = fieldViewer,
  }) async {
    final page = await reader.page(viewer: viewer);
    expect(page.totalUnread, expected.length);
    expect(page.events.map((e) => e.key), unorderedEquals(expected));
    return page.selection!;
  }

  Future<List<String>> three(String id, {String author = fieldAuthor}) async {
    await f.beacon(
      id,
      author: author,
      publicationTime: _old,
      forwarded: author != fieldAuthor,
    );
    final enough = await f.log(id, at: "now() - interval '2 days'");
    final closure = await f.log(id, to: 6, at: "now() - interval '1 day'");
    return [
      _new(id),
      transitionKey(id, 'enoughHelp', enough),
      transitionKey(id, 'closure', closure),
    ];
  }

  Future<void> revoke(String id) async {
    expect(await f.readable(id), isTrue);
    await f.db.execute('''
UPDATE public.beacon_forward_edge SET cancelled_at = now()
WHERE beacon_id = '$id' AND recipient_id = '$fieldViewer'
''');
    expect(await f.readable(id), isFalse);
  }

  Future<void> enough(String id) async {
    await getIt<CoordinationCase>().setBeaconStatus(
      beaconId: id,
      authorUserId: fieldAuthor,
      status: BeaconStatus.enoughHelp.smallintValue,
    );
    expect(await f.readable(id), isTrue);
  }

  Future<void> expire(String ref) async {
    await f.db.execute(
      "UPDATE public.dashboard_event_snapshot SET expires_at = now() - interval '1 day' WHERE selection = '$ref'",
    );
    expect((await _refusal(reader.selection(ref))).$1, IdNotFoundException);
  }

  // Each of 108 joinable Requests has two distinct lifecycle entries. Do
  // not resolve the selection or load its continuation before the mutation.
  Future<List<String>> batch() async {
    final time =
        (await f.db.execute("SELECT now() - interval '1 day'")).single.single!
            as DateTime;
    await f.db.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status,
                           is_discoverable, published_at, created_at)
SELECT 'Bbatch' || lpad(i::text, 7, '0'), '$fieldAuthor', 'Garden ' || i, '',
       0, true, $_old, $_old FROM generate_series(1,108) AS i
''');
    await f.db.execute('''
INSERT INTO public.beacon_activity_event
  (beacon_id, visibility, type, actor_id, diff, created_at)
SELECT id, ${BeaconActivityEventVisibilityBits.public},
       ${BeaconActivityEventTypeBits.beaconLifecycleChanged}, user_id,
       jsonb_build_object('fromStatus', 0, 'toStatus', dest,
         'fromState', 0, 'toState', dest, 'reason',
         CASE dest WHEN 6 THEN 'directClose' ELSE 'enoughHelp' END),
       '${time.toUtc().toIso8601String()}'::timestamptz
FROM public.beacon CROSS JOIN (VALUES (6), (8)) AS transitions(dest)
WHERE id LIKE 'Bbatch%'
''');
    return [
      for (var i = 1; i <= 108; i++)
        for (final id in ['Bbatch${i.toString().padLeft(7, '0')}']) ...[
          _new(id),
          transitionKey(id, 'closure', time),
          transitionKey(id, 'enoughHelp', time),
        ],
    ];
  }

  for (final (index, type) in ['newRequest', 'enoughHelp', 'closure'].indexed) {
    test(
      'dismissing $type consumes only its exact key and notifies only the reader after commit',
      () async {
        final keys = await three(_a);
        await f.forward(_a, fieldAuthor, fieldStranger);
        await unread(keys);
        await unread(keys, viewer: fieldStranger);
        final op = operationId();
        await hints.installCommitGate();
        await hints.reset();
        final result = await hints.committed(
          () => commands.read(keys[index], op),
        );
        _delta(result, [keys[index]]);
        await marked([keys[index]], op);
        await unread([...keys]..removeAt(index));
        expect(await marks(fieldStranger), isEmpty);
        await unread(keys, viewer: fieldStranger);
      },
    );
  }

  for (final (status, type) in [(6, 'closure'), (8, 'enoughHelp')]) {
    test(
      'a $type read distinguishes transitions inside the seven days before first login',
      () async {
        final activated = await activateDashboard(f, daysAgo: 14);
        final bound = activated.subtract(const Duration(days: 7));
        await f.beacon(_a, publicationTime: _old);
        Future<String> logAt(int hoursFromBound) async {
          final at = bound.add(Duration(hours: hoursFromBound));
          final logged = await f.log(
            _a,
            to: status,
            at: "'${at.toIso8601String()}'::timestamptz",
          );
          return transitionKey(_a, type, logged);
        }

        await logAt(-1);
        final inside = await logAt(1);
        final later = await logAt(2);
        await unread([_new(_a), inside, later]);
        final op = operationId();
        _delta(await commands.read(inside, op), [inside]);
        await marked([inside], op);
        await unread([_new(_a), later]);
      },
    );
  }

  test(
    'opening a Request reads its captured events, not its later history or another Request',
    () async {
      final a = await three(_a);
      final b = await three(_b);
      final ref = await unread([...a, ...b]);
      final lateKey = transitionKey(
        _a,
        'enoughHelp',
        await f.log(_a, at: "now() - interval '3 days'"),
      );
      final op = operationId();
      await hints.installCommitGate();
      await hints.reset();
      final result = await hints.committed(() => commands.open(_a, ref, op));
      _delta(result, a);
      await marked(a, op);
      await unread([...b, lateKey]);
      final undo = await hints.committed(
        () => commands.undo(_receipt(result), operationId()),
      );
      _delta(undo, a);
      expect(undo.revision, greaterThan(result.revision));
      expect(await marks(), isEmpty);
      await unread([...a, ...b, lateKey]);
    },
  );

  test(
    'mark-all covers 324 events from one 150-row page with a bounded receipt and leaves a concurrent arrival unread',
    () async {
      final keys = await batch();
      await f.forward('Bbatch0000001', fieldAuthor, fieldStranger);
      final page = await reader.page();
      expect(page.totalUnread, 324);
      expect(page.events, hasLength(150));
      expect(page.continuation, isNotNull);
      await f.beacon(_b, publicationTime: 'now()');
      await f.forward(_b, fieldAuthor, fieldStranger);
      final op = operationId();
      await hints.installCommitGate();
      await hints.reset();
      final result = await hints.committed(
        () => commands.all(page.selection!, op),
      );
      await marked(keys, op);
      expect(_receipt(result).length, lessThanOrEqualTo(1024));
      expect(_receipt(result), isNot(contains('Bbatch')));
      expect(await marks(fieldStranger), isEmpty);
      final lateRef = await unread([_new(_b)]);
      final singleOp = operationId();
      final small = await hints.committed(
        () => commands.all(lateRef, singleOp),
      );
      expect(small.revision, greaterThan(result.revision));
      expect(_receipt(small).length, lessThanOrEqualTo(1024));
      _delta(small, [_new(_b)]);
      expect((await marks())[_new(_b)]?.operation, singleOp);
      expect(
        _receipt(result).length,
        lessThanOrEqualTo(_receipt(small).length),
        reason: 'An undo reference must not grow with the number of events',
      );
      expect(
        result.keys ?? const <String>[],
        isEmpty,
        reason: 'No unbounded inline mark-all list',
      );
      final undoSmall = await hints.committed(
        () => commands.undo(_receipt(small), operationId()),
      );
      _delta(undoSmall, [_new(_b)]);
      expect(undoSmall.revision, greaterThan(small.revision));
      await marked(keys, op);
      final undo = await hints.committed(
        () => commands.undo(_receipt(result), operationId()),
      );
      _delta(undo, keys);
      expect(undo.revision, greaterThan(undoSmall.revision));
      expect(await marks(), isEmpty);
      expect((await reader.page()).totalUnread, 325);
    },
  );

  test(
    'mark-all includes ancient open and needs-more-help Requests but skips newly full or joined ones',
    () async {
      const joined = 'Bcommand00004';
      await f.beacon(_a, publicationTime: _old);
      await f.beacon(_b, publicationTime: _old, status: 7);
      await f.beacon(_c, publicationTime: _old, forwarded: true);
      await f.beacon(joined, publicationTime: _old, forwarded: true);
      final ref = await unread([_a, _b, _c, joined].map(_new));
      await enough(_c);
      await getIt<HelpOfferCase>().offerHelp(
        beaconId: joined,
        userId: fieldViewer,
      );
      final op = operationId();
      final result = await commands.all(ref, op);
      final eligible = [_new(_a), _new(_b)];
      _delta(result, eligible);
      await marked(eligible, op);
      final after = await reader.page();
      expect(after.openNew, 0);
      expect(after.events.single.key, startsWith('$_c:enoughHelp:'));
    },
  );

  group('Viewer-scoped operation delivery', () {
    for (final kind in ['read', 'open', 'mark-all']) {
      for (final overlap in [false, true]) {
        test(
          '$kind ${overlap ? 'overlapping deliveries' : 'lost response retries'} preserve the first result and never reapply after undo',
          () async {
            final a = await three(_a);
            await f.beacon(_b);
            final all = [...a, _new(_b)];
            final ref = await unread(all);
            final op = operationId();
            Future<CommandResult> send() => switch (kind) {
              'read' => commands.read(a.last, op),
              'open' => commands.open(_a, ref, op),
              _ => commands.all(ref, op),
            };
            final delta = switch (kind) {
              'read' => [a.last],
              'open' => a,
              _ => all,
            };
            // Capture the original committed insert even if both responses
            // arrive only after a racing duplicate has already overwritten it.
            await f.db.execute('''
CREATE TABLE test_inserted_marks AS SELECT event_key, operation_id, read_at
FROM public.dashboard_event_read WITH NO DATA
''');
            addTearDown(() async {
              await f.db.execute(
                'DROP TRIGGER IF EXISTS test_capture_mark ON public.dashboard_event_read',
              );
              await f.db.execute('DROP TABLE test_inserted_marks');
            });
            await f.db.execute(r'''
CREATE OR REPLACE FUNCTION test_capture_insert() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO test_inserted_marks VALUES (NEW.event_key, NEW.operation_id, NEW.read_at);
  RETURN NULL;
END; $$
''');
            await f.db.execute('''
CREATE TRIGGER test_capture_mark AFTER INSERT ON public.dashboard_event_read
FOR EACH ROW EXECUTE FUNCTION test_capture_insert()
''');
            await hints.reset();
            final results = await Future.wait([send(), if (overlap) send()]);
            final first = results.first;
            _delta(first, delta);
            if (overlap) _same(results.last, first);
            await hints.check(recipient: fieldViewer);
            await marked(delta, op);
            final original = await marks();
            final captured = await f.db.execute(
              'SELECT event_key, operation_id, read_at FROM test_inserted_marks',
            );
            expect(
              captured.map((r) => (r[0], r[1], r[2])),
              unorderedEquals([
                for (final e in original.entries)
                  (e.key, e.value.operation, e.value.at),
              ]),
            );
            _same(await send(), first);
            expect(await marks(), original);
            if (kind != 'read' && !overlap) {
              await expire(ref);
              _same(await send(), first);
              expect(await marks(), original);
            }
            await hints.check();
            final undone = await commands.undo(_receipt(first), operationId());
            _delta(undone, delta);
            expect(undone.revision, greaterThan(first.revision));
            await hints.check(recipient: fieldViewer);
            expect(await marks(), isEmpty);
            _same(await send(), first);
            await hints.check();
            expect(await marks(), isEmpty);
            await unread(all);
          },
        );
      }

      test(
        '$kind advances the viewer revision only on change, not on another account or an empty delta',
        () async {
          await f.beacon(_b);
          final initial = await commands.read(_new(_b), operationId());
          await f.beacon(_a);
          await f.forward(_a, fieldAuthor, fieldStranger);
          final key = _new(_a);
          final ref = await unread([key]);
          Future<CommandResult> send() => switch (kind) {
            'read' => commands.read(key, operationId()),
            'open' => commands.open(_a, ref, operationId()),
            _ => commands.all(ref, operationId()),
          };
          final change = await send();
          _delta(change, [key]);
          expect(change.revision, greaterThan(initial.revision));
          final before = await marks();
          expect(before.keys, unorderedEquals([_new(_b), key]));
          final other = operationId();
          await commands.read(key, other, viewer: fieldStranger);
          await marked([key], other, viewer: fieldStranger);
          await hints.reset();
          final unchanged = await send();
          _delta(unchanged, []);
          expect(unchanged.revision, change.revision);
          expect(await marks(), before);
          await hints.check();
        },
      );

      test(
        '$kind operation IDs are independent across two readable accounts',
        () async {
          final a = await three(_a);
          await f.forward(_a, fieldAuthor, fieldStranger);
          final op = operationId();
          final delta = kind == 'read' ? [a.first] : a;
          Future<CommandResult> send(String viewer) async {
            final ref = await unread(a, viewer: viewer);
            return switch (kind) {
              'read' => commands.read(a.first, op, viewer: viewer),
              'open' => commands.open(_a, ref, op, viewer: viewer),
              _ => commands.all(ref, op, viewer: viewer),
            };
          }

          await hints.reset();
          final first = await send(fieldViewer);
          _delta(first, delta);
          await hints.check(recipient: fieldViewer);
          await marked(delta, op);
          expect(await marks(fieldStranger), isEmpty);
          final before = await marks();
          final second = await send(fieldStranger);
          _delta(second, delta);
          await hints.check(recipient: fieldStranger);
          await marked(delta, op, viewer: fieldStranger);
          expect(await marks(), before);
          final other = await marks(fieldStranger);
          final undo = await commands.undo(_receipt(first), operationId());
          _delta(undo, delta);
          expect(await marks(), isEmpty);
          expect(await marks(fieldStranger), other);
          await hints.check(recipient: fieldViewer);
        },
      );
    }
  });

  test(
    'undo restores the actual mark-all delta, not the previously read member of its selection',
    () async {
      final keys = await three(_a);
      final ref = await unread(keys);
      final op = operationId();
      final first = await commands.read(keys.first, op);
      await marked([keys.first], op);
      final original = await marks();
      final bulk = operationId();
      final result = await commands.all(ref, bulk);
      expect(result.revision, greaterThan(first.revision));
      _delta(result, keys.skip(1));
      final stored = await marks();
      expect(stored.remove(keys.first), original[keys.first]);
      expect(stored.keys, unorderedEquals(keys.skip(1)));
      expect(stored.values.map((m) => m.operation), everyElement(bulk));
      await unread([]);
      await hints.reset();
      final undoId = operationId();
      final undo = await commands.undo(_receipt(result), undoId);
      _delta(undo, keys.skip(1));
      expect(undo.revision, greaterThan(result.revision));
      expect(await marks(), original);
      await unread(keys.skip(1));
      await hints.check(recipient: fieldViewer);
      final repeat = await commands.undo(_receipt(result), undoId);
      expect(repeat.revision, undo.revision);
      expect(await marks(), original);
      await unread(keys.skip(1));
      await hints.check();
    },
  );

  test(
    'an already-read key has no new delta but a second session protects it from the first undo',
    () async {
      await f.beacon(_a);
      final key = _new(_a);
      final op = operationId();
      final first = await commands.read(key, op);
      await marked([key], op);
      final original = await marks();
      await hints.reset();
      final second = await commands.read(key, operationId());
      _delta(second, []);
      expect(second.revision, first.revision);
      expect(await marks(), original);
      final undo = await commands.undo(_receipt(first), operationId());
      _delta(undo, []);
      expect(undo.revision, first.revision);
      expect(await marks(), original);
      if (second.receipt case final receipt?) {
        final emptyUndo = await commands.undo(receipt, operationId());
        _delta(emptyUndo, []);
        expect(emptyUndo.revision, first.revision);
        expect(await marks(), original);
      }
      await unread([]);
      await hints.check();
    },
  );

  test(
    'an old undo replay cannot clear a re-read from another session',
    () async {
      await f.beacon(_a);
      final key = _new(_a);
      final first = await commands.read(key, operationId());
      final undoId = operationId();
      final undo = await commands.undo(_receipt(first), undoId);
      expect(undo.revision, greaterThan(first.revision));
      await unread([key]);
      final op = operationId();
      final newer = await commands.read(key, op);
      expect(newer.revision, greaterThan(undo.revision));
      await marked([key], op);
      final before = await marks();
      await hints.reset();
      await commands.undo(_receipt(first), undoId);
      expect(await marks(), before);
      await unread([]);
      await hints.check();
    },
  );

  test(
    'foreign, altered and unknown receipts have one refusal and leave both viewers untouched',
    () async {
      await f.beacon(_a);
      await f.forward(_a, fieldAuthor, fieldStranger);
      final key = _new(_a);
      final first = await commands.read(key, operationId());
      final other = await commands.read(
        key,
        operationId(),
        viewer: fieldStranger,
      );
      final receipt = _receipt(first);
      final altered = receipt.replaceRange(
        0,
        1,
        receipt.startsWith('a') ? 'b' : 'a',
      );
      final before = await marks();
      final theirs = await marks(fieldStranger);
      expect(before.keys, [key]);
      expect(theirs.keys, [key]);
      await hints.reset();
      _Refusal? expected;
      for (final token in [_receipt(other), altered, operationId()]) {
        final rejection = await _refusal(commands.undo(token, operationId()));
        expected ??= rejection;
        expect(rejection, expected);
        expect(await marks(), before);
        expect(await marks(fieldStranger), theirs);
        await hints.check();
      }
      await commands.undo(receipt, operationId());
      expect(await marks(), isEmpty);
      expect(await marks(fieldStranger), theirs);
    },
  );

  for (final kind in ['read', 'open', 'mark-all', 'undo']) {
    test(
      '$kind requires an authenticated actor even with a valid target',
      () async {
        await f.beacon(_a);
        await f.beacon(_b);
        final ref = await unread([_new(_a), _new(_b)]);
        final first = await commands.read(_new(_b), operationId());
        final before = await marks();
        expect(before.keys, [_new(_b)]);
        await hints.reset();
        final op = operationId();
        final state = await durable();
        final attempt = switch (kind) {
          'read' => commands.read(_new(_a), op, viewer: null),
          'open' => commands.open(_a, ref, op, viewer: null),
          'mark-all' => commands.all(ref, op, viewer: null),
          _ => commands.undo(_receipt(first), op, viewer: null),
        };
        await expectLater(attempt, throwsA(isA<UnauthorizedException>()));
        expect(await durable(), state);
        expect(await marks(), before);
        expect(
          (await f.db.execute(
            'SELECT viewer_id FROM public.dashboard_event_read',
          )).single.single,
          fieldViewer,
        );
        await hints.check();
      },
    );
  }

  group('Current eligibility', () {
    for (final kind in ['open', 'mark-all']) {
      test(
        '$kind skips a revoked Request without disclosing any of its keys',
        () async {
          final a = await three(_a, author: fieldOther);
          final b = await three(_b);
          final ref = await unread([...a, ...b]);
          await revoke(_a);
          await hints.reset();
          final op = operationId();
          final open = kind == 'open';
          final allowed = open ? <String>[] : b;
          if (open) {
            try {
              _delta(await commands.open(_a, ref, op), allowed, excluded: _a);
            } on ExceptionBase catch (refusal) {
              // A revoked target may be refused, but not disclosed.
              expect(refusal.toString(), isNot(contains(_a)));
            }
          } else {
            _delta(await commands.all(ref, op), allowed, excluded: _a);
          }
          await marked(allowed, op);
          await unread(open ? b : []);
          await hints.check(recipient: open ? null : fieldViewer);
        },
      );
    }

    test(
      'an exact read cannot distinguish revoked, ineligible, old transition and absent keys',
      () async {
        await f.beacon(_a, author: fieldOther, forwarded: true);
        await f.beacon(_b, forwarded: true);
        await f.beacon(_c, publicationTime: _old);
        final oldClosure = await f.log(
          _c,
          to: 6,
          at: "now() - interval '8 days'",
        );
        final oldHelp = await f.log(_c, at: "now() - interval '8 days'");
        await unread([_new(_a), _new(_b), _new(_c)]);
        await revoke(_a);
        await enough(_b);
        const mine = 'Bcommand00005';
        await f.beacon(mine, author: fieldViewer);
        await hints.reset();
        Future<Object> answer(String key) async {
          try {
            final result = await commands.read(key, operationId());
            _delta(result, [], excluded: key.split(':').first);
            return (
              result.revision,
              result.keys?.length,
              result.receipt != null,
            );
          } on ExceptionBase catch (error) {
            return (error.runtimeType, error.toString());
          }
        }

        final missing = await answer(_new('Bcommand99999'));
        expect(await marks(), isEmpty);
        for (final key in [
          _new(_a),
          _new(_b),
          _new(mine),
          transitionKey(_c, 'closure', oldClosure),
          transitionKey(_c, 'enoughHelp', oldHelp),
          transitionKey(_c, 'closure', oldClosure.add(const Duration(days: 6))),
        ]) {
          expect(await answer(key), missing, reason: key);
          expect(await marks(), isEmpty);
        }
        await hints.check();
      },
    );

    for (final lostAccess in [true, false]) {
      test(
        'undo keeps marks for ${lostAccess ? 'revoked events' : 'a publication that stopped being joinable'} and restores eligible siblings',
        () async {
          final a = await three(
            _a,
            author: lostAccess ? fieldOther : fieldAuthor,
          );
          final b = await three(_b);
          final ref = await unread([...a, ...b]);
          final op = operationId();
          final result = await commands.all(ref, op);
          await marked([...a, ...b], op);
          final before = await marks();
          String? newEnoughHelp;
          if (lostAccess) {
            await revoke(_a);
          } else {
            await enough(_a);
            newEnoughHelp = (await reader.page()).events.single.key;
            expect(newEnoughHelp, startsWith('$_a:enoughHelp:'));
          }
          final keep = lostAccess ? a : [a.first];
          final eligible = [...b, if (!lostAccess) ...a.skip(1)];
          await hints.reset();
          final undo = await commands.undo(_receipt(result), operationId());
          expect(undo.revision, greaterThan(result.revision));
          _delta(undo, eligible, excluded: lostAccess ? _a : a.first);
          expect(await marks(), {for (final k in keep) k: before[k]});
          await hints.check(recipient: fieldViewer);
          await unread([...eligible, ?newEnoughHelp]);
        },
      );
    }
  });

  for (final kind in ['open', 'mark-all']) {
    for (final invalid in ['malformed', 'unknown', 'foreign', 'expired']) {
      test(
        '$kind refuses a $invalid selection instead of falling back to unread events',
        () async {
          await f.beacon(_a);
          await f.forward(_a, fieldAuthor, fieldStranger);
          final keys = [_new(_a)];
          final live = await unread(keys);
          final foreign = await unread(keys, viewer: fieldStranger);
          final ref = switch (invalid) {
            'malformed' => 'not-a-selection!',
            'unknown' => operationId(),
            'foreign' => foreign,
            _ => live,
          };
          if (invalid == 'expired') await expire(live);
          final expected = await _refusal(
            reader.selection('unknown-reference'),
          );
          expect(await _refusal(reader.selection(ref)), expected);
          expect(expected.$1, IdNotFoundException);
          await hints.reset();
          final op = operationId();
          final rejection = await _refusal(
            kind == 'open' ? commands.open(_a, ref, op) : commands.all(ref, op),
          );
          expect(rejection, expected);
          expect(await marks(), isEmpty);
          expect(await marks(fieldStranger), isEmpty);
          await hints.check();
          await unread(keys);
        },
      );
    }
  }

  test(
    'a second-row failure rolls back the marks, receipt and hint; the same operation can then commit',
    () async {
      final keys = await three(_a);
      final ref = await unread(keys);
      // nextval is not transactional: prove we reached row two even though
      // PostgreSQL rolled back all the marks. Do not prescribe insertion order.
      await f.db.execute('CREATE SEQUENCE test_command_attempt');
      addTearDown(() async {
        await f.db.execute('DROP SEQUENCE IF EXISTS test_command_attempt');
      });
      await f.db.execute(r'''
CREATE FUNCTION test_fail_later_mark() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF nextval('test_command_attempt') >= 2 THEN
    RAISE EXCEPTION 'injected dashboard mark failure';
  END IF;
  RETURN NEW;
END; $$
''');
      addTearDown(() async {
        await f.db.execute('DROP FUNCTION IF EXISTS test_fail_later_mark()');
      });
      await f.db.execute('''
CREATE TRIGGER test_fail_mark BEFORE INSERT ON public.dashboard_event_read
FOR EACH ROW EXECUTE FUNCTION test_fail_later_mark()
''');
      addTearDown(() async {
        await f.db.execute(
          'DROP TRIGGER IF EXISTS test_fail_mark ON public.dashboard_event_read',
        );
      });
      final op = operationId();
      final before = await durable();
      await hints.reset();
      await expectLater(commands.all(ref, op), throwsA(isA<Exception>()));
      final attempts = await f.db.execute(
        'SELECT last_value FROM test_command_attempt',
      );
      expect(attempts.single.single, greaterThanOrEqualTo(2));
      expect(await marks(), isEmpty);
      expect(
        await durable(),
        before,
        reason: 'No persisted operation or revision from a failed transaction',
      );
      await hints.check();
      await f.db.execute(
        'DROP TRIGGER test_fail_mark ON public.dashboard_event_read',
      );
      final retry = await commands.all(ref, op);
      _delta(retry, keys);
      await marked(keys, op);
      await hints.check(recipient: fieldViewer);
      final undo = await commands.undo(_receipt(retry), operationId());
      _delta(undo, keys);
      expect(await marks(), isEmpty);
      await unread(keys);
    },
  );
}
