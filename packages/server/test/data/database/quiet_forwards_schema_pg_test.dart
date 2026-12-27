@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/quiet_forwards_probe.dart';

/// Whether a forward was delivered quietly is a fact of its delivery: it is
/// written with the forward and never changes.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_FORWARDS_SCHEMA_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_schema',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late QuietForwardsHarness app;

  setUpAll(() async => app = await QuietForwardsHarness.start(target));
  setUp(() => app.reset());
  tearDownAll(() => app.stop());

  Future<Map<String, dynamic>> edge(Forwarded item) async =>
      (await app.db.execute(
        "SELECT * FROM public.beacon_forward_edge WHERE id = '${item.edge}'",
      )).single.toColumnMap();

  test('a forward is not quiet unless it says so when it is made', () async {
    final ordinary = await app.forward();
    await expectDeliveryStamp(app.db);
    expect((await edge(ordinary))[QuietSpelling.deliveryColumn], isFalse);

    final quiet = await app.forward(quietly: true);
    expect((await edge(quiet))[QuietSpelling.deliveryColumn], isTrue);
  });

  test('forwards made by the app carry the stamp too', () async {
    await app.forwardOn(await app.forward());
    await expectDeliveryStamp(app.db);
    final rows = await app.db.execute(
      'SELECT ${QuietSpelling.deliveryColumn} FROM public.beacon_forward_edge',
    );
    expect(rows, hasLength(2));
    expect(rows.map((row) => row.single), everyElement(isFalse));
  });

  test('the stamp cannot be unknown', () async {
    final item = await app.publish();
    await expectDeliveryStamp(app.db);
    await expectLater(
      app.db.execute('''
INSERT INTO public.beacon_forward_edge
  (beacon_id, sender_id, recipient_id, ${QuietSpelling.deliveryColumn})
VALUES ('$item', '$quietSender', '$quietViewer', NULL)
'''),
      throwsA(isA<ServerException>()),
    );
  });

  for (final quietly in [false, true]) {
    test('an update that would change ${quietly ? 'a quiet' : 'an ordinary'} '
        'stamp is refused and changes nothing else', () async {
      final item = await app.forward(quietly: quietly);
      final before = await edge(item);
      await expectLater(
        app.db.execute('''
UPDATE public.beacon_forward_edge
SET ${QuietSpelling.deliveryColumn} = ${!quietly}, note = 'Changed'
WHERE id = '${item.edge}'
'''),
        throwsA(isA<ServerException>()),
      );
      expect(await edge(item), before);

      await app.db.execute('''
UPDATE public.beacon_forward_edge
SET ${QuietSpelling.deliveryColumn} = $quietly, note = 'Changed'
WHERE id = '${item.edge}'
''');
      expect((await edge(item))['note'], 'Changed');
    });
  }
}
