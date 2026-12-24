@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import 'arrange_by_circles_test_support.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_EVAL_CIRCLES_SEED_TEST_DB',
    defaultNamePrefix: 'tentura_test_eval_circles_seed',
  );
  final skip = await pgSkipReason(target);

  late DisposablePgWriterSession session;
  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    addTearDown(() => tearDownDisposablePgWriter(session: session));
  });

  test(
    'the arrange seed prints its owner and stores each live phantom and pin exactly once',
    () async {
      final owner = await seedCircleOwner(target.databaseEnv);
      final people = readCirclePeople();
      final db = session.writer;
      Future<Result> account() => db.execute(
        Sql.named('SELECT id FROM public."user" WHERE id = @owner'),
        parameters: {'owner': owner},
      );
      expect(await account(), hasLength(1));
      final phantoms = await liveCirclePhantoms(db, owner);
      expect(
        phantoms.map((p) => p.name),
        unorderedEquals(people.map((p) => p.name)),
      );
      final anchors = await liveCircleAnchors(db, owner);
      final names = {for (final p in phantoms) p.id: p.name};
      expect(
        anchors.keys.map((id) => names[id]),
        unorderedEquals([
          for (final p in people)
            if (p.pinned) p.name,
        ]),
      );

      expect(await seedCircleOwner(target.databaseEnv), owner);
      expect(await account(), hasLength(1));
      expect(await liveCirclePhantoms(db, owner), phantoms);
      expect(await liveCircleAnchors(db, owner), anchors);
    },
    skip: skip,
  );
}
