@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/pair_block_query_repository.dart';

import '../../support/disposable_pg_target.dart';

const _userA = 'Ucapb2cusrA1';
const _userB = 'Ucapb2cusrB1';
const _userC = 'Ucapb2cusrC1';
const _allIds = [_userA, _userB, _userC];

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_PAIR_BLOCK_QUERY_TEST_DB',
    defaultNamePrefix: 'tentura_test_cap_read',
  );
  final reachable = await canReachPostgresAdmin(target);
  final skipReason = reachable
      ? false
      : 'Postgres admin database not reachable for disposable test target';

  late DisposablePgWriterSession session;
  late TenturaDb database;
  late PairBlockQueryRepository blockRepo;

  if (skipReason == false) {
    setUpAll(() async {
      session = await setUpDisposablePgWriter(
        target: target,
      );
      database = openDisposablePgDatabase(target);
      blockRepo = PairBlockQueryRepository(database);
    });

    setUp(() async {
      await _cleanup(database);
      for (final id in _allIds) {
        await _insertUser(database, id);
      }
    });

    tearDown(() async {
      await _cleanup(database);
    });

    tearDownAll(() async {
      await tearDownDisposablePgWriter(session: session, drift: database);
    });
  }

  group('PairBlockQueryRepository', () {
    test(
      'blockedPairsAmong returns lexicographic pairs within the batch',
      () async {
        await _insertBlock(database, blockerId: _userA, blockedId: _userB);
        await _insertBlock(database, blockerId: _userC, blockedId: _userA);

        final blocked = await blockRepo.blockedPairsAmong(
          userIds: {_userA, _userB, _userC},
        );

        expect(blocked, {(_userA, _userB), (_userA, _userC)});
      },
      skip: skipReason,
    );

    test(
      'blockedPairsAmong ignores pairs with an endpoint outside the batch',
      () async {
        await _insertBlock(database, blockerId: _userA, blockedId: _userB);

        final blocked = await blockRepo.blockedPairsAmong(userIds: {_userA});

        expect(blocked, isEmpty);
      },
      skip: skipReason,
    );

    test(
      'blockedPairsAmong returns empty for fewer than two userIds',
      () async {
        expect(
          await blockRepo.blockedPairsAmong(userIds: const {}),
          isEmpty,
        );
        expect(
          await blockRepo.blockedPairsAmong(userIds: {_userA}),
          isEmpty,
        );
      },
      skip: skipReason,
    );
  });
}

Future<void> _insertUser(TenturaDb db, String id) => db.customStatement('''
INSERT INTO public."user" (id, display_name, public_key, created_at, updated_at)
VALUES ('$id', '$id', 'pk-$id', '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z')
ON CONFLICT (id) DO NOTHING
''');

Future<void> _insertBlock(
  TenturaDb db, {
  required String blockerId,
  required String blockedId,
}) => db.customStatement('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES ('$blockerId', '$blockedId', '$blockerId')
ON CONFLICT DO NOTHING
''');

Future<void> _cleanup(TenturaDb db) async {
  final idList = _allIds.map((id) => "'$id'").join(', ');
  await db.customStatement(
    'DELETE FROM public.user_block '
    'WHERE blocker_id IN ($idList) OR blocked_id IN ($idList)',
  );
  await db.customStatement(
    'DELETE FROM public."user" WHERE id IN ($idList)',
  );
}
