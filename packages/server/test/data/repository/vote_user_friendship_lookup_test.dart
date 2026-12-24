import 'dart:io';

import 'package:injectable/injectable.dart' show Environment;
import 'package:test/test.dart';

import 'package:tentura_server/data/repository/vote_user_friendship_lookup.dart';
import 'package:tentura_server/data/database/tentura_db.dart';
import 'package:tentura_server/env.dart';

/// Directional `vote_user` batch lookup against live Postgres.
Future<void> main() async {
  // Skipped when the shared local database is unreachable or has not been
  // migrated to a schema that has public.vote_user (CI migrates a fresh one).
  final skipReason = await _localPostgresSkipReason() ?? false;

  late TenturaDb db;
  late VoteUserFriendshipLookup lookup;

  // Process-unique fixture ids: the landing-gate acceptance tests nest full
  // non-pg suite runs, so several instances of this file can execute
  // concurrently against the same shared Postgres database; with fixed ids
  // one instance's tearDown deletes another instance's rows mid-test.
  final runSuffix = '_$pid';
  final viewerId = 'Uvfviewer01$runSuffix';
  final peerA = 'Uvfpeera001$runSuffix';
  final peerB = 'Uvfpeerb001$runSuffix';
  final peerC = 'Uvfpeerc001$runSuffix';
  final allIds = [viewerId, peerA, peerB, peerC];

  Future<void> insertUser(String id) => db.customStatement(
    '''
INSERT INTO public."user" (id, display_name, public_key, created_at, updated_at)
VALUES ('$id', '$id', 'pk-$id', '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z')
ON CONFLICT (id) DO NOTHING
''',
  );

  Future<void> trustEdge(String subject, String object) => db.customStatement(
    '''
INSERT INTO public.vote_user (subject, object, amount, created_at, updated_at)
VALUES ('$subject', '$object', 1, '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z')
ON CONFLICT (subject, object) DO UPDATE SET amount = EXCLUDED.amount
''',
  );

  Future<void> cleanup() async {
    final idList = allIds.map((id) => "'$id'").join(', ');
    await db.customStatement(
      'DELETE FROM public.vote_user WHERE subject IN ($idList) OR object IN ($idList)',
    );
    await db.customStatement(
      '''DELETE FROM public."user" WHERE id IN ($idList)''',
    );
  }

  if (skipReason == false) {
    setUp(() async {
      db = TenturaDb(_testEnv());
      lookup = VoteUserFriendshipLookup(db);
      await cleanup();
      for (final id in allIds) {
        await insertUser(id);
      }
    });

    tearDown(() async {
      await cleanup();
      await db.close();
    });
  }

  test(
    'directionalPositiveTrustPeerIds returns independent viewer/outgoing sets',
    () async {
      await trustEdge(viewerId, peerA);
      await trustEdge(peerB, viewerId);

      final directional = await lookup.directionalPositiveTrustPeerIds(
        viewerId: viewerId,
        peerIds: [peerA, peerB, peerC],
      );

      expect(directional.viewerTrusts, {peerA});
      expect(directional.trustsViewer, {peerB});
    },
    skip: skipReason,
  );

  test(
    'reciprocalPositivePeerIds is intersection of directional sets',
    () async {
      await trustEdge(viewerId, peerA);
      await trustEdge(peerA, viewerId);
      await trustEdge(viewerId, peerB);

      final reciprocal = await lookup.reciprocalPositivePeerIds(
        viewerId: viewerId,
        peerIds: [peerA, peerB, peerC],
      );

      expect(reciprocal, {peerA});
    },
    skip: skipReason,
  );

  test(
    'isSubscribedTo and isReciprocalSubscribe derive from directional lookup',
    () async {
      await trustEdge(viewerId, peerA);
      await trustEdge(peerA, viewerId);
      await trustEdge(peerB, viewerId);

      expect(
        await lookup.isSubscribedTo(viewerId: viewerId, peerId: peerA),
        isTrue,
      );
      expect(
        await lookup.isSubscribedTo(viewerId: viewerId, peerId: peerB),
        isFalse,
      );
      expect(
        await lookup.isReciprocalSubscribe(viewerId: viewerId, peerId: peerA),
        isTrue,
      );
      expect(
        await lookup.isReciprocalSubscribe(viewerId: viewerId, peerId: peerB),
        isFalse,
      );
    },
    skip: skipReason,
  );

  test('blank viewer yields empty directional result', () async {
    final directional = await lookup.directionalPositiveTrustPeerIds(
      viewerId: '',
      peerIds: [peerA],
    );
    expect(directional.viewerTrusts, isEmpty);
    expect(directional.trustsViewer, isEmpty);
  }, skip: skipReason);
}

Env _testEnv() => Env(
  environment: Environment.test,
  pgHost: Platform.environment['POSTGRES_HOST'] ?? 'localhost',
  pgPort: int.tryParse(Platform.environment['POSTGRES_PORT'] ?? '') ?? 5432,
  pgDatabase: Platform.environment['POSTGRES_DBNAME'] ?? 'postgres',
  pgUsername: Platform.environment['POSTGRES_USERNAME'] ?? 'postgres',
  pgPassword: Platform.environment['POSTGRES_PASSWORD'] ?? 'password',
  genealogyNodeKeySecret: 'test-genealogy-secret',
);

Future<String?> _localPostgresSkipReason() async {
  try {
    final db = TenturaDb(_testEnv());
    try {
      await db.customSelect('SELECT 1').getSingle();
      final migrated = await db
          .customSelect(
            "SELECT to_regclass('public.vote_user') IS NOT NULL AS ok",
          )
          .getSingle();
      if (!migrated.read<bool>('ok')) {
        return 'public.vote_user is not migrated in the local database';
      }
    } finally {
      await db.close();
    }
    return null;
  } catch (_) {
    return 'local Postgres not reachable';
  }
}
