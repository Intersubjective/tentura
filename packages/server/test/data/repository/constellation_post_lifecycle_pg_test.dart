@Tags(['pg'])
library;

import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/custom_types.dart';
import 'package:tentura_server/api/controllers/graphql/mappers/constellation_gql_maps.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/constellation_field_repository.dart';
import 'package:tentura_server/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura_server/domain/entity/constellation_field.dart';
import 'package:tentura_server/domain/port/user_profile_batch_lookup_port.dart';

import '../../support/disposable_pg_target.dart';

const _author = 'Ufieldttl01';
const _post = 'Bfieldttl01';
const _member = 'Ufieldttl02';

/// Post presence follows its expiry, while a personal pin keeps a closed Post
/// on the field. The snapshot must carry the lifecycle through the V2 mapper.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CONSTELLATION_POST_LIFECYCLE_TEST_DB',
    defaultNamePrefix: 'tentura_test_field_post_ttl',
  );
  final pgSkip = await pgSkipReason(target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }

  late DisposablePgWriterSession session;
  late Connection writer;
  late TenturaDb database;
  late ConstellationFieldRepository repository;

  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    writer = session.writer;
    database = openDisposablePgDatabase(target);
    repository = ConstellationFieldRepository(database, _Profiles());
  });

  tearDownAll(() async {
    await tearDownDisposablePgWriter(session: session, drift: database);
  });

  setUp(() async {
    await writer.execute('''
TRUNCATE public.beacon, public."user" CASCADE
''');
    await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$_author', 'Author', 'key-$_author')
''');
    await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, published_at,
   last_activity_at, expires_at, is_discoverable)
VALUES ('$_post', '$_author', '', '', 1, 0, now(), now(),
        now() + interval '2 hours', false)
''');
  });

  Future<ConstellationFieldSnapshot> read([String viewer = _author]) =>
      repository.readSnapshot(
        viewerId: viewer,
        context: '',
        params: (
          filters: ConstellationFieldMembershipFilters.defaults,
          projection: ConstellationProjection.full,
        ),
      );

  Future<DateTime> expiry() async =>
      (await writer.execute(
            "SELECT expires_at FROM public.beacon WHERE id = '$_post'",
          )).single.single!
          as DateTime;

  Map<String, dynamic> wirePost(ConstellationFieldSnapshot snapshot) =>
      (constellationFieldToGqlMap(snapshot)['posts'] as List).single
          as Map<String, dynamic>;

  void expectRecordLifecycle(
    ConstellationPostRecord record, {
    required DateTime expiresAt,
    required int status,
  }) {
    // Dynamic access keeps this contract test executable before the record
    // gains its lifecycle getters; the assertions must exercise the record,
    // independently of the GraphQL schema and mapper.
    final dynamic post = record;
    expect(
      // The required getter is absent before the lifecycle record is implemented.
      // ignore: avoid_dynamic_calls
      () => post.expiresAt,
      returnsNormally,
      reason: 'ConstellationPostRecord must expose expiresAt',
    );
    // Read the required getter checked by the preceding contract assertion.
    // ignore: avoid_dynamic_calls
    expect(post.expiresAt, expiresAt);
    expect(
      // The required getter is absent before the lifecycle record is implemented.
      // ignore: avoid_dynamic_calls
      () => post.status,
      returnsNormally,
      reason: 'ConstellationPostRecord must expose status',
    );
    // Read the required getter checked by the preceding contract assertion.
    // ignore: avoid_dynamic_calls
    expect(post.status, status);
  }

  group('constellation Post lifecycle', () {
    test('an open unexpired Post exposes its expiry and open status', () async {
      final expectedExpiry = await expiry();
      final snapshot = await read();
      expect(snapshot.posts.map((p) => p.id), [_post]);

      expectRecordLifecycle(
        snapshot.posts.single,
        expiresAt: expectedExpiry,
        status: 0,
      );
      final mapped = wirePost(snapshot);
      expect(mapped['expiresAt'], expectedExpiry.toUtc().toIso8601String());
      expect(mapped['status'], 0);
    });

    test('the V2 Post type exposes expiry and lifecycle status', () {
      final fields = {
        for (final field in gqlTypeConstellationPost.fields)
          field.name: field.type.toString(),
      };
      expect(fields['expiresAt'], anyOf('String', 'String!'));
      expect(fields['status'], anyOf('Int', 'Int!'));
    });

    test('an expired open Post leaves the field before closure', () async {
      expect((await read()).posts.map((p) => p.id), [_post]);
      await writer.execute('''
UPDATE public.beacon SET expires_at = now() - interval '1 minute'
WHERE id = '$_post'
''');
      expect(
        (await writer.execute(
          "SELECT status FROM public.beacon WHERE id = '$_post'",
        )).single.single,
        0,
        reason: 'expiry alone must remove the Post without a closing sweep',
      );

      final snapshot = await read();
      expect(snapshot.posts, isEmpty);
      expect(snapshot.memberWebs, isEmpty);
    });

    test(
      'a closed Post returns only when pinned and carries status 6',
      () async {
        await writer.execute('''
UPDATE public.beacon SET status = 6 WHERE id = '$_post'
''');
        expect((await read()).posts, isEmpty);

        await writer.execute('''
INSERT INTO public.beacon_pinned (user_id, beacon_id)
VALUES ('$_author', '$_post')
''');
        final snapshot = await read();
        expect(snapshot.posts.map((p) => p.id), [_post]);
        expect(snapshot.posts.single.isPinned, isTrue);
        expectRecordLifecycle(
          snapshot.posts.single,
          expiresAt: await expiry(),
          status: 6,
        );
        expect(wirePost(snapshot)['status'], 6);
        expect(
          wirePost(snapshot)['expiresAt'],
          (await expiry()).toUtc().toIso8601String(),
        );
      },
    );

    test(
      'future expiry keeps a Post whose last activity was over 72 hours ago',
      () async {
        await writer.execute('''
UPDATE public.beacon SET last_activity_at = now() - interval '100 hours'
WHERE id = '$_post'
''');

        final snapshot = await read();
        expect(snapshot.posts.map((p) => p.id), [_post]);
        expect(snapshot.posts.single.isPinned, isFalse);
      },
    );
  });

  group('constellation Post membership', () {
    setUp(() async {
      await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$_member', 'Member', 'key-$_member')
''');
      await writer.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES ('$_post', '$_member', 6, 3)
''');
    });

    /// Post ids as the client receives them through the V2 mapper.
    Future<List<String>> postIds(String viewer) async => [
      for (final post
          in constellationFieldToGqlMap(await read(viewer))['posts'] as List)
        (post as Map<String, dynamic>)['id'] as String,
    ];

    Future<void> block(String blocker, String blocked) => writer.execute('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES ('$blocker', '$blocked', '$blocker')
''');

    Future<void> pin(String viewer) => writer.execute('''
INSERT INTO public.beacon_pinned (user_id, beacon_id)
VALUES ('$viewer', '$_post')
''');

    /// The position of a Post the viewer placed on their Field.
    Future<void> anchor(String viewer) async {
      await writer.executeWithOwnerScopes(
        [viewer],
        '''
INSERT INTO public.constellation_anchor_cursor (viewer_id)
VALUES ('$viewer') ON CONFLICT (viewer_id) DO NOTHING
''',
      );
      await writer.executeWithOwnerScopes(
        [viewer],
        '''
INSERT INTO public.constellation_anchor (
  id, viewer_id, beacon_id, x_units, y_units,
  coordinate_space_version, revision, placed_at
) VALUES (
  'CAfieldttl01', '$viewer', '$_post', 1, 1, 1, 0, 'epoch'::timestamptz
)
''',
      );
    }

    Future<void> close() => writer.execute(
      "UPDATE public.beacon SET status = 6 WHERE id = '$_post'",
    );

    test('the author and an admitted member see the Post', () async {
      expect(await postIds(_author), [_post]);
      expect(await postIds(_member), [_post]);
    });

    test('an author who is also an addressee gets the Post once', () async {
      await writer.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES ('$_post', '$_author', 6, 3)
''');
      expect(await postIds(_author), [_post]);
    });

    test('a former member no longer sees the Post', () async {
      for (final access in [0, 5]) {
        await writer.execute('''
UPDATE public.beacon_participant SET room_access = 3
WHERE user_id = '$_member'
''');
        expect(await postIds(_member), [_post]);
        await writer.execute('''
UPDATE public.beacon_participant SET room_access = $access
WHERE user_id = '$_member'
''');
        expect(await postIds(_member), isEmpty, reason: 'access $access');
      }
    });

    test('room access without the addressee role does not list it', () async {
      await writer.execute('''
UPDATE public.beacon_participant SET role = 2 WHERE user_id = '$_member'
''');
      expect(await postIds(_member), isEmpty);
    });

    test('a block in either direction hides the Post', () async {
      for (final (blocker, blocked) in [
        (_author, _member),
        (_member, _author),
      ]) {
        await writer.execute('TRUNCATE public.user_block');
        expect(await postIds(_member), [_post]);
        await block(blocker, blocked);
        expect(await postIds(_member), isEmpty, reason: 'by $blocker');
      }
    });

    test('a Post the viewer hid from their Field stays hidden', () async {
      await writer.execute('''
INSERT INTO public.field_hidden (viewer_id, target_kind, target_id)
VALUES ('$_member', 1, '$_post')
''');
      expect(await postIds(_member), isEmpty);
      expect(await postIds(_author), [_post]);
    });

    test(
      "an unpublished draft is not on the Field, even its author's",
      () async {
        expect(await postIds(_author), [_post]);
        await writer.execute('''
UPDATE public.beacon SET status = 3, published_at = NULL WHERE id = '$_post'
''');
        expect(await postIds(_author), isEmpty);
        expect(await postIds(_member), isEmpty);
      },
    );

    test('a member keeps a closed Post only when pinned or placed', () async {
      await close();
      expect(await postIds(_member), isEmpty);

      await pin(_member);
      expect(await postIds(_member), [_post]);

      await writer.execute('TRUNCATE public.beacon_pinned');
      await anchor(_member);
      expect(await postIds(_member), [_post]);
    });

    test("an expired Post leaves a member's Field", () async {
      expect(await postIds(_member), [_post]);
      await writer.execute('''
UPDATE public.beacon SET expires_at = now() - interval '1 minute'
WHERE id = '$_post'
''');
      expect(await postIds(_member), isEmpty);
    });

    test('a pin or placement does not reveal an unreadable Post', () async {
      await close();
      await pin(_member);
      await anchor(_member);
      expect(await postIds(_member), [_post]);

      await block(_author, _member);
      expect(await postIds(_member), isEmpty);
    });
  });
}

final class _Profiles extends Fake implements UserProfileBatchLookup {
  @override
  Future<Map<String, ConstellationPeerRecord>> constellationProfilesByIds(
    Iterable<String> ids,
  ) async => {
    for (final id in ids) id: ConstellationPeerRecord(id: id, displayName: id),
  };
}
