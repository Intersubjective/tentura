@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/data/database/migration/_migrations.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/forward_contact_probe.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/quiet_forwards_probe.dart';

/// The last schema without quiet forwards.
const _before = '0430';

/// Contacts that ended before the server kept quiet forwards. The upgrade asks
/// and quiets nothing by itself. What an old «Can't help» row really was
/// cannot be told, so it counts for nothing; every other outcome is as clear
/// as a new one.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_FORWARDS_MIGRATION_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_migr',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  // Each old history belongs to a sender of its own. The outcomes were
  // recorded a day apart, the last of them two days before the upgrade.
  const histories = <String, List<int>>{
    'Uquietold0001': [4, 2, 4],
    'Uquietold0002': [4, 4, 4],
    'Uquietold0003': [5, 5],
    'Uquietold0004': [4, 4, 1],
    'Uquietold0005': [4, 3, 8, 4],
    'Uquietold0006': [6, 7],
    'Uquietold0007': [2, 2, 2],
    'Uquietold0008': [5, 2],
  };
  // Whether one more removal after the upgrade reaches the threshold.
  const reachedByOneMore = {
    'Uquietold0001',
    'Uquietold0002',
    'Uquietold0003',
    'Uquietold0005',
    'Uquietold0006',
  };

  late DisposablePgWriterSession session;
  late QuietForwardsHarness app;
  late List<String> oldEdges;
  late List<List<Object?>> oldRows;

  Future<List<List<Object?>>> outcomes() async => [
    for (final row in await session.writer.execute(
      'SELECT id, contact_outcome, contact_resolved_at, contact_deadline_at, '
      'created_at FROM public.beacon_forward_edge ORDER BY id',
    ))
      row.toList(),
  ];

  setUpAll(() async {
    session = await setUpDisposablePgWriter(
      target: target,
      lastInclusiveVersion: _before,
    );
    final db = session.writer;
    for (final id in [
      quietAuthor,
      quietViewer,
      quietHelper,
      ...histories.keys,
    ]) {
      await db.execute(
        'INSERT INTO public."user" (id, display_name, public_key) '
        "VALUES ('$id', '$id', 'key-$id')",
      );
    }
    for (final (s, MapEntry(key: sender, value: steps))
        in histories.entries.indexed) {
      for (final (i, outcome) in steps.indexed) {
        final key = '${s}x$i';
        final ended = '${steps.length - i + 1} days';
        await db.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status,
  published_at)
VALUES ('Bquietold$key', '$quietAuthor', 'Old Request', '', 0, now())
''');
        await db.execute('''
INSERT INTO public.beacon_forward_edge
  (id, beacon_id, sender_id, recipient_id, created_at)
VALUES ('Fquietold$key', 'Bquietold$key', '$sender', '$quietViewer',
  now() - interval '$ended' - interval '7 days')
''');
        await db.execute('''
UPDATE public.beacon_forward_edge
SET contact_outcome = $outcome,
    contact_deadline_at = now() - interval '$ended',
    contact_resolved_at = now() - interval '$ended' + interval '1 minute'
WHERE id = 'Fquietold$key'
''');
      }
    }
    oldRows = await outcomes();
    await migrateDbSchema(db);
    app = await QuietForwardsHarness.start(target, session: session);
    oldEdges = [for (final row in oldRows) row.first! as String];
  });

  tearDownAll(() async {
    await app.stop();
    await tearDownDisposablePgWriter(session: session);
  });

  test('the upgrade creates no question and no quiet, stamps no forward as '
      'quiet and changes no recorded outcome', () async {
    expect(oldEdges, isNotEmpty);
    await expectDeliveryStamp(app.db);
    final state = await app.state();
    expect(state.offers, isEmpty);
    expect(state.quiets, isEmpty);
    expect(await outcomes(), oldRows);
    final stamped = await app.db.execute(
      'SELECT 1 FROM public.beacon_forward_edge '
      'WHERE ${QuietSpelling.deliveryColumn} IS NOT FALSE',
    );
    expect(stamped, isEmpty);
  });

  for (final MapEntry(key: sender, value: steps) in histories.entries) {
    final reached = reachedByOneMore.contains(sender);
    test('$steps from before the upgrade and one removal after it: '
        '${reached ? 'one offer' : 'no offer'}', () async {
      await app.remove(await app.forward(sender: sender));
      expect(
        (await app.state()).offers.where((o) => o.sender == sender),
        hasLength(reached ? 1 : 0),
      );
    });
  }

  test("a «Can't help» made after the upgrade is an answer where an old one "
      'was not', () async {
    // 4, old 2, 4, 4 has just reached the threshold; the new answer clears it.
    const sender = 'Uquietold0001';
    await app.quietAutomatically(enabled: false);
    final item = await app.forward(sender: sender);
    await app.cantHelp(item);
    expect(await app.outcome(item), outcomeCantHelp);
    await app.remove(await app.forward(sender: sender));
    expect(
      (await app.state()).offers.where((o) => o.sender == sender),
      isEmpty,
    );
  });

  test("the call of the previous release still records a «Can't help», without "
      'an answer', () async {
    final item = await app.forward(sender: quietHelper);
    await app.db.execute(
      "SELECT public.contact_record_cant_help('${item.beacon}', "
      "'$quietViewer')",
    );
    expect(await app.outcome(item), outcomeCantHelp);
    expect(
      await app.db.execute(
        'SELECT 1 FROM public.contact_cant_help_answer '
        "WHERE forward_edge_id = '${item.edge}'",
      ),
      isEmpty,
    );
  });
}
