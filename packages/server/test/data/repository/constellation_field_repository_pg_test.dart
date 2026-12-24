@Tags(['pg'])
library;

import 'dart:io';

import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/constellation_field_repository.dart';
import 'package:tentura_server/domain/entity/constellation_field.dart';
import 'package:tentura_server/domain/entity/gql_public/mutual_score_record.dart';
import 'package:tentura_server/domain/entity/gql_public/user_public_record.dart';
import 'package:tentura_server/domain/entity/user_entity.dart';
import 'package:tentura_server/domain/port/user_profile_batch_lookup_port.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_server/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura_server/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura_server/domain/use_case/constellation_field_case.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/constellation_anchor_batch_fixture.dart';
import '../../support/constellation_profiles_from_public_records.dart';
import '../../support/disposable_pg_target.dart' show PgOwnerScopeFixtureSql;

Future<void> main() async {
  final target = _DisposablePgTarget.fromEnvironment();
  final reachable = await _canConnect(target.adminEnv);
  final skipReason = reachable
      ? false
      : 'Postgres admin database not reachable for disposable test target';

  late Connection writer;
  late TenturaDb db;
  late ConstellationFieldRepository repository;
  late ConstellationFieldCase case_;
  late ConstellationAnchorRepositoryPort anchorRepository;

  const egoId = 'Ucfviewer001';
  const ctx = '';

  Future<void> insertUser(String id) => db.customStatement(
    '''
INSERT INTO public."user" (id, display_name, public_key, created_at, updated_at)
VALUES ('$id', '$id', 'pk-$id', '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z')
ON CONFLICT (id) DO NOTHING
''',
  );

  Future<void> reciprocalTrust(String a, String b) async {
    await db.customStatement('''
INSERT INTO public.vote_user (subject, object, amount, created_at, updated_at)
VALUES ('$a', '$b', 1, '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z'),
       ('$b', '$a', 1, '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z')
ON CONFLICT (subject, object) DO UPDATE SET amount = EXCLUDED.amount
''');
  }

  Future<void> insertBlock(String blocker, String blocked) => db.customStatement(
    '''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES ('$blocker', '$blocked', '$blocked')
ON CONFLICT DO NOTHING
''',
  );

  Future<void> insertBeacon({
    required String id,
    required String authorId,
    int status = 0,
    bool isDiscoverable = true,
    bool published = true,
  }) =>
      db.customStatement('''
INSERT INTO public.beacon (
  id, user_id, title, description, status, is_discoverable,
  published_at, created_at, updated_at
) VALUES (
  '$id', '$authorId', 'title-$id', 'desc', $status, $isDiscoverable,
  ${published ? "'2026-01-01T00:00:00Z'" : 'NULL'},
  '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z'
)
ON CONFLICT (id) DO UPDATE SET
  status = EXCLUDED.status,
  is_discoverable = EXCLUDED.is_discoverable,
  published_at = EXCLUDED.published_at
''');

  Future<void> insertHelpOffer({
    required String beaconId,
    required String userId,
  }) =>
      db.customStatement('''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, message, status, created_at, updated_at)
VALUES ('$beaconId', '$userId', 'offer', 0, '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z')
ON CONFLICT (beacon_id, user_id) DO NOTHING
''');

  Future<void> pinBeacon({
    required String beaconId,
    double x = 0,
    double y = 0,
  }) =>
      anchorRepository.applyAnchorUpsert(
        viewerId: egoId,
        context: ctx,
        target: ConstellationAnchorTarget.beacon(beaconId),
        position: ConstellationAnchorPosition(
          xUnits: x,
          yUnits: y,
          coordinateSpaceVersion: 1,
        ),
      );

  Future<void> pinPerson({
    required String personId,
    double x = 0,
    double y = 0,
  }) =>
      anchorRepository.applyAnchorUpsert(
        viewerId: egoId,
        context: ctx,
        target: ConstellationAnchorTarget.person(personId),
        position: ConstellationAnchorPosition(
          xUnits: x,
          yUnits: y,
          coordinateSpaceVersion: 1,
        ),
      );

  Future<void> setBeaconStatus(String id, int status) => db.customStatement(
        "UPDATE public.beacon SET status = $status WHERE id = '$id'",
      );

  Future<int> visibilityCacheCount() async {
    final row = await db.customSelect(
      'SELECT count(*)::int AS c FROM public.person_mutual_visibility_cache',
    ).getSingle();
    return row.read<int>('c');
  }

  Future<ConstellationFieldSnapshot> loadField(String viewerId) =>
      case_.load(viewerId: viewerId, context: ctx);

  Future<ConstellationFieldSnapshot> readField({
    required String viewerId,
    ConstellationFieldMembershipFilters filters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) =>
      repository.readSnapshot(
        viewerId: viewerId,
        context: ctx,
        params: (filters: filters, projection: projection),
      );

  Future<void> assertCurrentDatabase() async {
    final row = await db.customSelect('SELECT current_database() AS name').getSingle();
    expect(row.read<String>('name'), target.databaseName);
  }

  if (skipReason == false) {
    setUpAll(() async {
      await target.recreate();
      writer = await Connection.open(
        target.databaseEnv.pgEndpoint,
        settings: target.databaseEnv.pgEndpointSettings,
      );
      await writer.execute('SET check_function_bodies = false');
      await writer.execute('CREATE EXTENSION IF NOT EXISTS pgmer2');
      await migrateDbSchema(writer);
      db = TenturaDb(target.databaseEnv);
      repository = ConstellationFieldRepository(db, _PgProfileLookup(db));
      anchorRepository = constellationAnchorRepositoryFor(db);
      case_ = ConstellationFieldCase(
        repository,
        env: Env(environment: Environment.test),
        logger: Logger('ConstellationFieldRepositoryPgTest'),
      );
    });

    setUp(() async {
      await db.customStatement('DELETE FROM public.constellation_anchor');
      await db.customStatement('DELETE FROM public.constellation_anchor_cursor');
      await db.customStatement('DELETE FROM public.beacon_help_offer');
      await db.customStatement('DELETE FROM public.beacon_forward_edge');
      await db.customStatement('DELETE FROM public.beacon_participant');
      await db.customStatement('DELETE FROM public.beacon');
      await db.customStatement('DELETE FROM public.user_block');
      await db.customStatement('DELETE FROM public.vote_user');
      await db.customStatement('DELETE FROM public."user"');
      await insertUser(egoId);
    });

    tearDownAll(() async {
      await db.close();
      await writer.close();
      await target.drop();
    });
  }

  group('ConstellationFieldRepository pg plain slice', () {
    test('runs against an isolated disposable database', () async {
      await assertCurrentDatabase();
    }, skip: skipReason);
  });

  group('ConstellationFieldRepository', () {
    test('repository ordering is stable under shuffled fixture insert order',
        () async {
      final peerIds = List.generate(
        5,
        (i) => 'Ucfpeer${(4 - i).toString().padLeft(3, '0')}',
      );
      for (final id in peerIds) {
        await insertUser(id);
      }
      for (final id in peerIds.reversed) {
        await reciprocalTrust(egoId, id);
      }

      final graph = await repository.visibleGraphPeerIds(
        viewerId: egoId,
        context: ctx,
        cap: kConstellationPeerCap,
      );
      expect(graph.ids.toList(), peerIds..sort());
    }, skip: skipReason);

    test('D10 and publication filters on discoverable requests', () async {
      const peerId = 'Ucfpeer001';
      await insertUser(peerId);
      await reciprocalTrust(egoId, peerId);

      await insertBeacon(
        id: 'Bopen001',
        authorId: peerId,
        status: 0,
        isDiscoverable: true,
        published: true,
      );
      await insertBeacon(
        id: 'Bhidden001',
        authorId: peerId,
        isDiscoverable: false,
      );
      await insertBeacon(id: 'Bdraft001', authorId: peerId, status: 3);
      await insertBeacon(id: 'Bcancel001', authorId: peerId, status: 1);
      await insertBeacon(
        id: 'Bunpub001',
        authorId: peerId,
        published: false,
      );

      final rows = await repository.discoverableRequests(
        viewerId: egoId,
        context: ctx,
        cap: kConstellationRequestCap,
      );

      expect(rows.map((r) => r.id), ['Bopen001']);
    }, skip: skipReason);

    test('ego own non-discoverable request is always returned', () async {
      await insertBeacon(
        id: 'Bmine001',
        authorId: egoId,
        isDiscoverable: false,
      );

      final rows = await repository.ownRequests(viewerId: egoId);

      expect(rows.single.id, 'Bmine001');
    }, skip: skipReason);

    test('own request with start_at does not throw FormatException', () async {
      await insertBeacon(
        id: 'Bstartat001',
        authorId: egoId,
        isDiscoverable: false,
      );
      await db.customStatement('''
UPDATE public.beacon
SET start_at = '2026-05-18T00:00:00Z',
    end_at = '2026-05-19T00:00:00Z'
WHERE id = 'Bstartat001'
''');

      final rows = await repository.ownRequests(viewerId: egoId);

      expect(rows.single.id, 'Bstartat001');
      expect(rows.single.startAt, DateTime.utc(2026, 5, 18));
      expect(rows.single.endAt, DateTime.utc(2026, 5, 19));
    }, skip: skipReason);

    test('blocked author outside graph prefix — author blocks viewer', () async {
      for (var i = 0; i < kConstellationPeerCap; i++) {
        final id = 'Ucfgraph${i.toString().padLeft(3, '0')}';
        await insertUser(id);
        await reciprocalTrust(egoId, id);
      }
      const overflowPeer = 'Ucfgraph200';
      await insertUser(overflowPeer);
      await reciprocalTrust(egoId, overflowPeer);
      const blockedAuthor = 'Ucfblocked999';
      await insertUser(blockedAuthor);
      await reciprocalTrust(egoId, blockedAuthor);
      await insertBeacon(id: 'Bblocked999', authorId: blockedAuthor);
      await insertBlock(blockedAuthor, egoId);

      final snapshot = await loadField(egoId);

      // Direct contacts are never capped (#246 Q6); the blocked one is gone.
      expect(snapshot.peersCapped, isFalse);
      expect(snapshot.peers.map((p) => p.id), contains(overflowPeer));
      expect(snapshot.directContactIds, isNot(contains(blockedAuthor)));
      expect(snapshot.peers.map((p) => p.id), isNot(contains(blockedAuthor)));
      expect(snapshot.requests.map((r) => r.authorId), isNot(contains(blockedAuthor)));
    }, skip: skipReason);

    test('blocked author outside graph prefix — viewer blocks author', () async {
      for (var i = 0; i < kConstellationPeerCap; i++) {
        final id = 'Ucfgraph${i.toString().padLeft(3, '0')}';
        await insertUser(id);
        await reciprocalTrust(egoId, id);
      }
      const overflowPeer = 'Ucfgraph200';
      await insertUser(overflowPeer);
      await reciprocalTrust(egoId, overflowPeer);
      const blockedAuthor = 'Ucfblocked888';
      await insertUser(blockedAuthor);
      await reciprocalTrust(egoId, blockedAuthor);
      await insertBeacon(id: 'Bblocked888', authorId: blockedAuthor);
      await insertBlock(egoId, blockedAuthor);

      final snapshot = await loadField(egoId);

      // Direct contacts are never capped (#246 Q6); the blocked one is gone.
      expect(snapshot.peersCapped, isFalse);
      expect(snapshot.peers.map((p) => p.id), contains(overflowPeer));
      expect(snapshot.directContactIds, isNot(contains(blockedAuthor)));
      expect(snapshot.peers.map((p) => p.id), isNot(contains(blockedAuthor)));
      expect(snapshot.requests.map((r) => r.authorId), isNot(contains(blockedAuthor)));
    }, skip: skipReason);

    group('Block filtering', () {
      Future<String> insertPlaceholder(String owner) async {
        final id = generateId('PH');
        await writer.executeWithOwnerScopes(
          [owner],
          Sql.named('''
INSERT INTO public.phantom (id, owner_id, display_name)
VALUES (@id, @owner, 'Anna')
'''),
          parameters: {'id': id, 'owner': owner},
        );
        return id;
      }

      Future<String> insertTie({
        required String author,
        String? fromUser,
        String? fromPhantom,
        String? toUser,
        String? toPhantom,
      }) async {
        final id = generateId('PTI');
        await writer.executeWithOwnerScopes(
          [author],
          Sql.named('''
INSERT INTO public.phantom_tie
  (id, author_id, from_user_id, from_phantom_id, to_user_id, to_phantom_id,
   kind)
VALUES (@id, @author, @fromUser, @fromPhantom, @toUser, @toPhantom,
        'know_each_other')
'''),
          parameters: {
            'id': id,
            'author': author,
            'fromUser': fromUser,
            'fromPhantom': fromPhantom,
            'toUser': toUser,
            'toPhantom': toPhantom,
          },
        );
        return id;
      }

      Iterable<String> tieIds(ConstellationFieldSnapshot snapshot) =>
          snapshot.ties.map((tie) => tie.id);

      // Real-person nodes in the Field response come from peers and the
      // pinned/support peer lists; the server has no separate nodes field.
      Set<String> personNodeIds(ConstellationFieldSnapshot snapshot) => {
        for (final peer in snapshot.peers) peer.id,
        for (final peer in snapshot.anchorProjection.pinnedPeers) peer.id,
        for (final peer in snapshot.anchorProjection.supportPeers) peer.id,
      };

      test(
        'blocking a person hides their node and my tie on load and reload',
        () async {
          const blocked = 'Ucfblkown001';
          await insertUser(blocked);
          await reciprocalTrust(egoId, blocked);
          final tieId = await insertTie(
            author: egoId,
            fromPhantom: await insertPlaceholder(egoId),
            toUser: blocked,
          );
          final before = await loadField(egoId);
          expect(personNodeIds(before), contains(blocked));
          expect(tieIds(before), contains(tieId));

          await insertBlock(egoId, blocked);

          final firstLoad = await loadField(egoId);
          final reload = await loadField(egoId);
          for (final snapshot in [firstLoad, reload]) {
            expect(personNodeIds(snapshot), isNot(contains(blocked)));
            expect(snapshot.directContactIds, isNot(contains(blocked)));
          }
          expect(
            {'first load': tieIds(firstLoad), 'reload': tieIds(reload)},
            {
              'first load': isNot(contains(tieId)),
              'reload': isNot(contains(tieId)),
            },
          );
        },
        skip: skipReason,
      );

      test('my tie to a person who blocked me is hidden', () async {
        const blocker = 'Ucfblkown002';
        await insertUser(blocker);
        await reciprocalTrust(egoId, blocker);
        final tieId = await insertTie(
          author: egoId,
          fromPhantom: await insertPlaceholder(egoId),
          toUser: blocker,
        );
        expect(tieIds(await loadField(egoId)), contains(tieId));

        await insertBlock(blocker, egoId);

        final snapshot = await loadField(egoId);
        expect(personNodeIds(snapshot), isNot(contains(blocker)));
        expect(tieIds(snapshot), isNot(contains(tieId)));
      }, skip: skipReason);

      test(
        'blocking a person filters both my ties and ties shared by contacts',
        () async {
          const contact = 'Ucfblkshr001';
          const blocked = 'Ucfblkshr002';
          await insertUser(contact);
          await insertUser(blocked);
          await reciprocalTrust(egoId, contact);
          await reciprocalTrust(egoId, blocked);
          await reciprocalTrust(contact, blocked);
          final contactEntry = await insertPlaceholder(contact);
          final ownEntry = await insertPlaceholder(egoId);
          final ownTieToBlocked = await insertTie(
            author: egoId,
            fromPhantom: ownEntry,
            toUser: blocked,
          );
          final tieToBlocked = await insertTie(
            author: contact,
            fromPhantom: contactEntry,
            toUser: blocked,
          );
          final tieByBlocked = await insertTie(
            author: blocked,
            fromUser: blocked,
            toPhantom: ownEntry,
          );
          final unaffectedTie = await insertTie(
            author: contact,
            fromPhantom: contactEntry,
            toUser: egoId,
          );
          final before = await loadField(egoId);
          expect(personNodeIds(before), containsAll([contact, blocked]));
          expect(
            tieIds(before),
            unorderedEquals([
              ownTieToBlocked,
              tieToBlocked,
              tieByBlocked,
              unaffectedTie,
            ]),
          );

          await insertBlock(egoId, blocked);

          final snapshot = await loadField(egoId);
          final nodeIds = personNodeIds(snapshot);
          expect(nodeIds, contains(contact));
          expect(nodeIds, isNot(contains(blocked)));
          expect(snapshot.directContactIds, isNot(contains(blocked)));
          expect(tieIds(snapshot), [unaffectedTie]);
        },
        skip: skipReason,
      );

      test('unblocking restores a person and my original tie', () async {
        const blocked = 'Ucfblkundo001';
        await insertUser(blocked);
        await reciprocalTrust(egoId, blocked);
        final tieId = await insertTie(
          author: egoId,
          fromPhantom: await insertPlaceholder(egoId),
          toUser: blocked,
        );
        final before = await loadField(egoId);
        expect(personNodeIds(before), contains(blocked));
        expect(tieIds(before), contains(tieId));

        await insertBlock(egoId, blocked);
        final during = await loadField(egoId);

        await db.customStatement(
          r'''
DELETE FROM public.user_block WHERE blocker_id = $1 AND blocked_id = $2
''',
          [egoId, blocked],
        );
        final after = await loadField(egoId);

        expect(personNodeIds(during), isNot(contains(blocked)));
        expect(personNodeIds(after), contains(blocked));
        expect(
          [tieIds(during), tieIds(after)],
          [isNot(contains(tieId)), contains(tieId)],
        );
      }, skip: skipReason);
    });

    // Without MeritRank every visible peer here is a mutual direct contact,
    // so the cap is not reached here; the peer cap is covered by
    // constellation_field_direct_contacts_mr_pg_test.dart.
    test('direct contacts up to the graph cap are all present, edges inside '
        'the field, authors in peers', () async {
      final graphPeerIds = [
        for (var i = 0; i < kConstellationPeerCap; i++)
          'Ucfpeer${i.toString().padLeft(3, '0')}',
      ];
      for (final id in graphPeerIds) {
        await insertUser(id);
        await reciprocalTrust(egoId, id);
      }
      await insertBeacon(
        id: 'Boutside001',
        authorId: graphPeerIds.last,
      );

      final snapshot = await loadField(egoId);

      expect(snapshot.peersCapped, isFalse);
      final graphSet = graphPeerIds.toSet();
      final edgeAllowed = graphSet.union({egoId});
      expect(snapshot.peers.map((p) => p.id).toSet(), graphSet);
      expect(snapshot.directContactIds, graphPeerIds);
      expect(snapshot.peers.length, kConstellationPeerCap);
      for (final edge in snapshot.edges) {
        expect(edgeAllowed, contains(edge.src));
        expect(edgeAllowed, contains(edge.dst));
      }
      expect(snapshot.requests.single.authorId, graphPeerIds.last);
    }, skip: skipReason);

    test('ego requests survive peer-request cap', () async {
      const lateEgo = 'Ucfegozzz999';
      await insertUser(lateEgo);
      for (var i = 0; i < kConstellationRequestCap + 1; i++) {
        final peerId = 'Ucfreq${i.toString().padLeft(3, '0')}';
        await insertUser(peerId);
        await reciprocalTrust(lateEgo, peerId);
        await insertBeacon(id: 'Bpeer$i', authorId: peerId);
      }
      await insertBeacon(id: 'Bego999', authorId: lateEgo);

      final snapshot = await loadField(lateEgo);

      expect(snapshot.requestsCapped, isTrue);
      expect(snapshot.requests.any((r) => r.id == 'Bego999'), isTrue);
      expect(snapshot.requests, hasLength(kConstellationRequestCap + 1));
    }, skip: skipReason);

    test('whole-call timing on small ad-hoc fixture', () async {
      for (var i = 0; i < 10; i++) {
        final peerId = 'Ucftiming${i.toString().padLeft(2, '0')}';
        await insertUser(peerId);
        await reciprocalTrust(egoId, peerId);
        await insertBeacon(id: 'Btime$i', authorId: peerId);
      }
      await insertBeacon(id: 'Btimeego', authorId: egoId);

      final sw = Stopwatch()..start();
      await loadField(egoId);
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(5000));
    }, skip: skipReason, tags: ['timing']);
  }, tags: ['mr']);

  group('ConstellationFieldSnapshot P03', () {
    test('runs against disposable database name', () async {
      await assertCurrentDatabase();
    }, skip: skipReason);

    test('readSnapshot uses repeatable read readonly including profile reads',
        () async {
      const peer = 'Ucfp03peer01';
      await insertUser(peer);
      await reciprocalTrust(egoId, peer);
      String? isolation;
      String? readOnly;
      late ConstellationFieldRepository probingRepo;
      probingRepo = ConstellationFieldRepository(
        db,
        _PgProfileLookup(db),
        snapshotOpenProbe: (probeDb) async {
          final iso = await probeDb.customSelect(
            "SELECT current_setting('transaction_isolation') AS v",
          ).getSingle();
          final ro = await probeDb.customSelect(
            "SELECT current_setting('transaction_read_only') AS v",
          ).getSingle();
          isolation = iso.read<String>('v');
          readOnly = ro.read<String>('v');
          await probingRepo.peerProfiles(ids: {peer});
        },
      );
      await probingRepo.readSnapshot(
        viewerId: egoId,
        context: ctx,
        params: (filters: ConstellationFieldMembershipFilters.defaults, projection: ConstellationProjection.full),
      );
      expect(isolation, contains('repeatable read'));
      expect(readOnly, 'on');
    }, skip: skipReason);

    test('pinned person without Requests stays in anchor projection', () async {
      const peer = 'Ucfp03lonely';
      await insertUser(peer);
      await reciprocalTrust(egoId, peer);
      await anchorRepository.applyAnchorUpsert(
        viewerId: egoId,
        context: ctx,
        target: ConstellationAnchorTarget.person(peer),
        position: const ConstellationAnchorPosition(
          xUnits: 2,
          yUnits: -1,
          coordinateSpaceVersion: 1,
        ),
      );
      final snapshot = await readField(viewerId: egoId);
      expect(snapshot.anchorProjection.pinnedPeers.map((p) => p.id), [peer]);
      expect(snapshot.anchorProjection.anchors.single.position.xUnits, 2);
    }, skip: skipReason);

    test('readable non-discoverable pinned Beacon appears in pinnedRequests',
        () async {
      const author = 'Ucfp03author';
      await insertUser(author);
      await reciprocalTrust(egoId, author);
      await insertBeacon(
        id: 'Bp03hidden',
        authorId: author,
        isDiscoverable: false,
      );
      await insertHelpOffer(beaconId: 'Bp03hidden', userId: egoId);
      await anchorRepository.applyAnchorUpsert(
        viewerId: egoId,
        context: ctx,
        target: ConstellationAnchorTarget.beacon('Bp03hidden'),
        position: const ConstellationAnchorPosition(
          xUnits: 1,
          yUnits: 1,
          coordinateSpaceVersion: 1,
        ),
      );
      final snapshot = await readField(viewerId: egoId);
      expect(snapshot.anchorProjection.pinnedRequests.single.id, 'Bp03hidden');
      expect(snapshot.requests.any((r) => r.id == 'Bp03hidden'), isFalse);
    }, skip: skipReason);

    test('person who blocked the viewer is omitted; unblocking restores the pin',
        () async {
      const peer = 'Ucfp03block';
      await insertUser(peer);
      await reciprocalTrust(egoId, peer);
      await anchorRepository.applyAnchorUpsert(
        viewerId: egoId,
        context: ctx,
        target: ConstellationAnchorTarget.person(peer),
        position: const ConstellationAnchorPosition(
          xUnits: -3,
          yUnits: 4,
          coordinateSpaceVersion: 1,
        ),
      );
      await insertBlock(peer, egoId);
      final blocked = await readField(viewerId: egoId);
      expect(blocked.anchorProjection.anchors, isEmpty);
      expect(blocked.anchorProjection.pinnedPeers, isEmpty);

      await db.customStatement(
        'DELETE FROM public.user_block WHERE blocker_id = \'$peer\' AND blocked_id = \'$egoId\'',
      );
      final restored = await readField(viewerId: egoId);
      expect(restored.anchorProjection.anchors.single.position.xUnits, -3);
    }, skip: skipReason);

    test('ANCHORS projection skips automatic discovery queries', () async {
      const peer = 'Ucfp03anchors';
      await insertUser(peer);
      await reciprocalTrust(egoId, peer);
      await insertBeacon(id: 'Bp03auto', authorId: peer);
      final snapshot = await readField(
        viewerId: egoId,
        projection: ConstellationProjection.anchors,
      );
      expect(snapshot.peers, isEmpty);
      expect(snapshot.requests, isEmpty);
      expect(snapshot.edges, isEmpty);
    }, skip: skipReason);

    test('wrapping-up pin keeps its content and badge while counted by the filter',
        () async {
      const author = 'Ucfp03wrap';
      await insertUser(author);
      await reciprocalTrust(egoId, author);
      await insertBeacon(id: 'Bp03wrap', authorId: author, status: 5);
      await insertHelpOffer(beaconId: 'Bp03wrap', userId: egoId);
      await anchorRepository.applyAnchorUpsert(
        viewerId: egoId,
        context: ctx,
        target: ConstellationAnchorTarget.beacon('Bp03wrap'),
        position: const ConstellationAnchorPosition(
          xUnits: 0,
          yUnits: 0,
          coordinateSpaceVersion: 1,
        ),
      );
      final snapshot = await readField(viewerId: egoId);
      final record = snapshot.anchorProjection.pinnedRequests.single;
      expect(record.id, 'Bp03wrap');
      expect(record.authorId, author);
      expect(record.status, 5);
      expect(record.pinState, 'wrappingUp');
      expect(snapshot.anchorProjection.serverFilteredBeaconIds, ['Bp03wrap']);
      expect(snapshot.anchorProjection.serverFilteredBeaconCount, 1);
      expect(snapshot.anchorProjection.anchors, isNotEmpty);
    }, skip: skipReason);

    test('readonly visibility cache miss does not write cache rows', () async {
      const peer = 'Ucfp03cache';
      await insertUser(peer);
      await reciprocalTrust(egoId, peer);
      await db.customStatement('TRUNCATE public.person_mutual_visibility_cache');
      await anchorRepository.applyAnchorUpsert(
        viewerId: egoId,
        context: ctx,
        target: ConstellationAnchorTarget.person(peer),
        position: const ConstellationAnchorPosition(
          xUnits: 0,
          yUnits: 0,
          coordinateSpaceVersion: 1,
        ),
      );
      expect(await visibilityCacheCount(), 0);
      await readField(viewerId: egoId);
      expect(await visibilityCacheCount(), 0);
    }, skip: skipReason);

    // m0222: visibility is memoized per transaction; the cross-transaction
    // cache table is no longer written on any path.
    test('read-write visibility lookup answers without cache writes', () async {
      const peer = 'Ucfp03warm';
      await insertUser(peer);
      await reciprocalTrust(egoId, peer);
      await db.customStatement('TRUNCATE public.person_mutual_visibility_cache');
      final row = await db.customSelect(
        "SELECT public.person_are_mutually_visible_cached('$egoId', '$peer', '$ctx') AS v",
      ).getSingle();
      expect(row.read<bool>('v'), isTrue);
      expect(await visibilityCacheCount(), 0);
    }, skip: skipReason);

    test('pinned Beacon author without graph path is residual support peer',
        () async {
      const author = 'Ucfp03orphan';
      await insertUser(author);
      await insertBeacon(
        id: 'Bp03orphan',
        authorId: author,
        isDiscoverable: false,
      );
      await insertHelpOffer(beaconId: 'Bp03orphan', userId: egoId);
      await pinBeacon(beaconId: 'Bp03orphan');
      for (final projection in ConstellationProjection.values) {
        final snapshot = await readField(
          viewerId: egoId,
          projection: projection,
        );
        expect(snapshot.anchorProjection.pinnedRequests.single.id, 'Bp03orphan');
        expect(
          snapshot.anchorProjection.supportPeers.map((p) => p.id),
          [author],
        );
        expect(snapshot.anchorProjection.supportEdges, isEmpty);
        if (projection == ConstellationProjection.anchors) {
          expect(snapshot.requests, isEmpty);
          expect(snapshot.peers, isEmpty);
        }
      }
    }, skip: skipReason);

    test('connected pinned Request author is required support on ANCHORS',
        () async {
      const author = 'Ucfp03conn';
      await insertUser(author);
      await reciprocalTrust(egoId, author);
      await insertBeacon(id: 'Bp03conn', authorId: author);
      await insertHelpOffer(beaconId: 'Bp03conn', userId: egoId);
      await pinBeacon(beaconId: 'Bp03conn', x: 1.5, y: -0.5);
      final anchors = await readField(
        viewerId: egoId,
        projection: ConstellationProjection.anchors,
      );
      expect(anchors.anchorProjection.pinnedRequests.single.id, 'Bp03conn');
      expect(
        anchors.anchorProjection.pinnedPeers.map((p) => p.id),
        isEmpty,
      );
      expect(
        anchors.anchorProjection.supportPeers.map((p) => p.id),
        [author],
      );
      expect(
        anchors.anchorProjection.supportEdges.map((e) => (e.src, e.dst)),
        contains((egoId, author)),
      );
    }, skip: skipReason);

    test('independently pinned author is not duplicated as support', () async {
      const author = 'Ucfp03both';
      await insertUser(author);
      await reciprocalTrust(egoId, author);
      await insertBeacon(id: 'Bp03both', authorId: author);
      await insertHelpOffer(beaconId: 'Bp03both', userId: egoId);
      await pinPerson(personId: author, x: 2);
      await pinBeacon(beaconId: 'Bp03both', x: 3);
      final anchors = await readField(
        viewerId: egoId,
        projection: ConstellationProjection.anchors,
      );
      expect(anchors.anchorProjection.pinnedPeers.map((p) => p.id), [author]);
      expect(anchors.anchorProjection.supportPeers.map((p) => p.id), isEmpty);
    }, skip: skipReason);

    test('pinning a person keeps that person unpinned Requests automatic',
        () async {
      const author = 'Ucfp03sibs';
      await insertUser(author);
      await reciprocalTrust(egoId, author);
      await insertBeacon(id: 'Bp03sibA', authorId: author);
      await insertBeacon(id: 'Bp03sibB', authorId: author);
      await insertHelpOffer(beaconId: 'Bp03sibA', userId: egoId);
      await insertHelpOffer(beaconId: 'Bp03sibB', userId: egoId);
      final before = await readField(viewerId: egoId);
      expect(
        before.requests.map((r) => r.id),
        containsAll(['Bp03sibA', 'Bp03sibB']),
      );
      await pinPerson(personId: author, x: 1);
      final afterPerson = await readField(viewerId: egoId);
      expect(
        afterPerson.requests.map((r) => r.id),
        containsAll(['Bp03sibA', 'Bp03sibB']),
      );
      await pinBeacon(beaconId: 'Bp03sibA', x: 2);
      final afterRequest = await readField(viewerId: egoId);
      expect(
        afterRequest.anchorProjection.pinnedRequests.map((r) => r.id),
        ['Bp03sibA'],
      );
      expect(afterRequest.requests.map((r) => r.id), contains('Bp03sibB'));
      expect(afterRequest.requests.map((r) => r.id), isNot(contains('Bp03sibA')));
    }, skip: skipReason);

    test('cancelled pinned Request retains content and state at its saved position',
        () async {
      const author = 'Ucfp03cancel';
      await insertUser(author);
      await reciprocalTrust(egoId, author);
      await insertBeacon(id: 'Bp03cancel', authorId: author);
      await insertHelpOffer(beaconId: 'Bp03cancel', userId: egoId);
      await pinBeacon(beaconId: 'Bp03cancel', x: -1.25, y: 0.75);
      await setBeaconStatus('Bp03cancel', 1);
      for (final projection in ConstellationProjection.values) {
        final snapshot = await readField(
          viewerId: egoId,
          projection: projection,
        );
        expect(snapshot.anchorProjection.anchors, hasLength(1));
        expect(
          snapshot.anchorProjection.anchors.single.position.xUnits,
          -1.25,
        );
        expect(
          snapshot.anchorProjection.anchors.single.position.yUnits,
          0.75,
        );
        final record = snapshot.anchorProjection.pinnedRequests.single;
        expect(record.id, 'Bp03cancel');
        expect(record.authorId, author);
        expect(record.status, 1);
        expect(record.pinState, 'cancelled');
        expect(snapshot.anchorProjection.serverFilteredBeaconIds, isEmpty);
        expect(snapshot.anchorProjection.serverFilteredBeaconCount, 0);
      }
      await setBeaconStatus('Bp03cancel', 0);
      final restored = await readField(viewerId: egoId);
      expect(restored.anchorProjection.pinnedRequests.single.id, 'Bp03cancel');
      expect(restored.anchorProjection.anchors.single.position.xUnits, -1.25);
      expect(restored.anchorProjection.anchors.single.position.yUnits, 0.75);
    }, skip: skipReason);

    test('Request whose author blocked the viewer returns no anchor', () async {
      const author = 'Ucfp03block';
      await insertUser(author);
      await reciprocalTrust(egoId, author);
      await insertBeacon(id: 'Bp03block', authorId: author);
      await insertHelpOffer(beaconId: 'Bp03block', userId: egoId);
      await pinBeacon(beaconId: 'Bp03block');
      await insertBlock(author, egoId);
      final snapshot = await readField(viewerId: egoId);
      expect(snapshot.anchorProjection.anchors, isEmpty);
      expect(snapshot.anchorProjection.pinnedRequests, isEmpty);
      expect(snapshot.anchorProjection.serverFilteredBeaconCount, 0);
    }, skip: skipReason);

    test('serverFilteredBeaconIds dedupes and sorts lifecycle exclusions only',
        () async {
      const author = 'Ucfp03filter';
      await insertUser(author);
      await reciprocalTrust(egoId, author);
      await insertBeacon(id: 'Bp03wrapA', authorId: author, status: 5);
      await insertBeacon(id: 'Bp03wrapB', authorId: author, status: 5);
      await insertHelpOffer(beaconId: 'Bp03wrapA', userId: egoId);
      await insertHelpOffer(beaconId: 'Bp03wrapB', userId: egoId);
      await pinBeacon(beaconId: 'Bp03wrapA');
      await pinBeacon(beaconId: 'Bp03wrapB', x: 1);
      final snapshot = await readField(viewerId: egoId);
      expect(
        snapshot.anchorProjection.serverFilteredBeaconIds,
        ['Bp03wrapA', 'Bp03wrapB'],
      );
      expect(snapshot.anchorProjection.serverFilteredBeaconCount, 2);
    }, skip: skipReason);

    test('participatedOnly hides pinned Request without participation', () async {
      const author = 'Ucfp03part';
      await insertUser(author);
      await reciprocalTrust(egoId, author);
      await insertBeacon(id: 'Bp03part', authorId: author);
      await pinBeacon(beaconId: 'Bp03part');
      final hidden = await readField(
        viewerId: egoId,
        filters: const ConstellationFieldMembershipFilters(participatedOnly: true),
      );
      expect(hidden.anchorProjection.pinnedRequests, isEmpty);
      expect(hidden.anchorProjection.serverFilteredBeaconIds, ['Bp03part']);

      await insertHelpOffer(beaconId: 'Bp03part', userId: egoId);
      final visible = await readField(
        viewerId: egoId,
        filters: const ConstellationFieldMembershipFilters(participatedOnly: true),
      );
      expect(visible.anchorProjection.pinnedRequests.single.id, 'Bp03part');
      expect(visible.anchorProjection.serverFilteredBeaconIds, isEmpty);
    }, skip: skipReason);

    test('showClosed true reveals wrapping-up pinned Request', () async {
      const author = 'Ucfp03show';
      await insertUser(author);
      await reciprocalTrust(egoId, author);
      await insertBeacon(id: 'Bp03show', authorId: author, status: 5);
      await insertHelpOffer(beaconId: 'Bp03show', userId: egoId);
      await pinBeacon(beaconId: 'Bp03show');
      final snapshot = await readField(
        viewerId: egoId,
        filters: const ConstellationFieldMembershipFilters(showClosed: true),
      );
      expect(snapshot.anchorProjection.pinnedRequests.single.status, 5);
      expect(snapshot.anchorProjection.serverFilteredBeaconIds, isEmpty);
    }, skip: skipReason);
  }, tags: ['mr']);

  group('Posts and member webs', () {
    const author = 'Ucfpostauth1';
    const memberOpened = 'Ucfpostopen1';
    const memberReceived = 'Ucfpostrecv1';
    const memberOutside = 'Ucfpostoutsd1';
    const stranger = 'Ucfpoststrng1';
    const postId = 'Bcfpost0001';

    Future<void> insertPost({
      String id = postId,
      String authorId = author,
      int status = 0,
      bool published = true,
      String rootBody = 'Root text of the post',
    }) async {
      await db.customStatement('''
INSERT INTO public.beacon (
  id, user_id, title, description, status, kind, is_discoverable,
  published_at, created_at, updated_at
) VALUES (
  '$id', '$authorId', '', '', $status, 1, false,
  ${published ? 'now()' : 'NULL'}, now(), now()
)
''');
      await db.customStatement('''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body, created_at)
VALUES ('M$id', '$id', '$authorId', '$rootBody', now())
''');
      await db.customStatement(
        "UPDATE public.beacon SET post_root_message_id = 'M$id' WHERE id = '$id'",
      );
    }

    Future<void> forwardPost({
      required String from,
      required String to,
      String id = postId,
    }) => db.customStatement('''
INSERT INTO public.beacon_forward_edge (id, beacon_id, sender_id, recipient_id)
VALUES ('F$id$to', '$id', '$from', '$to')
''');

    Future<void> cancelForward({
      required String to,
      String id = postId,
    }) => db.customStatement('''
UPDATE public.beacon_forward_edge SET cancelled_at = now()
WHERE id = 'F$id$to'
''');

    Future<void> markRoomSeen(String userId, {String id = postId}) =>
        db.customStatement('''
INSERT INTO public.beacon_room_seen (user_id, beacon_id, thread_item_id, last_seen_at)
VALUES ('$userId', '$id', NULL, now())
''');

    Future<void> setQuietHours(int hours, {String id = postId}) =>
        db.customStatement('''
UPDATE public.beacon SET last_activity_at = now() - interval '$hours hours'
WHERE id = '$id'
''');

    Future<void> pinPostForViewer({String id = postId}) => db.customStatement('''
INSERT INTO public.beacon_pinned (user_id, beacon_id) VALUES ('$egoId', '$id')
''');

    // The author and the viewer trust each other; the Post is forwarded to the
    // viewer, so the viewer is an admitted addressee.
    Future<void> seedAddresseePost() async {
      await insertUser(author);
      await reciprocalTrust(egoId, author);
      await insertPost();
      await forwardPost(from: author, to: egoId);
      await setQuietHours(1);
    }

    Map<String, String> webStates(ConstellationFieldSnapshot snapshot) => {
      for (final web in snapshot.memberWebs)
        if (web.beaconId == postId) web.personId: web.state.name,
    };

    test('addressee sees the Post with author, root excerpt and activity time',
        () async {
      await seedAddresseePost();

      final snapshot = await readField(viewerId: egoId);

      final post = snapshot.posts.single;
      expect(post.id, postId);
      expect(post.authorId, author);
      expect(post.rootExcerpt, 'Root text of the post');
      expect(post.isPinned, isFalse);
      expect(
        DateTime.now().toUtc().difference(post.lastActivityAt).inMinutes,
        inInclusiveRange(59, 61),
      );
    }, skip: skipReason);

    test('author sees their own Post', () async {
      await insertUser(author);
      await insertPost();
      await setQuietHours(1);

      final snapshot = await readField(viewerId: author);

      expect(snapshot.posts.map((p) => p.id), [postId]);
    }, skip: skipReason);

    test('viewer who is neither author nor addressee does not see the Post',
        () async {
      await seedAddresseePost();
      await insertUser(stranger);
      await reciprocalTrust(stranger, author);

      final snapshot = await readField(viewerId: stranger);

      expect(snapshot.posts, isEmpty);
      expect(snapshot.memberWebs, isEmpty);
    }, skip: skipReason);

    test('addressee whose forward edge was cancelled no longer sees the Post',
        () async {
      await seedAddresseePost();
      await cancelForward(to: egoId);

      final snapshot = await readField(viewerId: egoId);

      expect(snapshot.posts, isEmpty);
    }, skip: skipReason);

    test('draft Post of the author is not listed', () async {
      await insertUser(author);
      await insertPost(status: 3, published: false);

      final snapshot = await readField(viewerId: author);

      expect(snapshot.posts, isEmpty);
    }, skip: skipReason);

    // Post→Request budding, plan C5: a Post closed by budding (status 6)
    // leaves the field for its author and its addressees alike.
    test('closed Post is not listed', () async {
      await seedAddresseePost();
      await db.customStatement(
        "UPDATE public.beacon SET status = 6 WHERE id = '$postId'",
      );

      expect((await readField(viewerId: egoId)).posts, isEmpty);
      expect((await readField(viewerId: author)).posts, isEmpty);
    }, skip: skipReason);

    test('Requests never appear among posts', () async {
      await insertBeacon(id: 'Bcfreq0001', authorId: egoId);

      final snapshot = await readField(viewerId: egoId);

      expect(snapshot.posts, isEmpty);
      expect(snapshot.memberWebs, isEmpty);
    }, skip: skipReason);

    test('Post quiet for 71 hours is still listed', () async {
      await seedAddresseePost();
      await setQuietHours(71);

      final snapshot = await readField(viewerId: egoId);

      expect(snapshot.posts.map((p) => p.id), [postId]);
    }, skip: skipReason);

    test('expired Post is absent unless the viewer pinned it',
        () async {
      await seedAddresseePost();
      await db.customStatement('''
UPDATE public.beacon SET expires_at = now() - interval '1 minute'
WHERE id = '$postId'
''');

      final expired = await readField(viewerId: egoId);
      expect(expired.posts, isEmpty);
      expect(expired.memberWebs, isEmpty);

      await pinPostForViewer();
      final pinned = await readField(viewerId: egoId);
      expect(pinned.posts.map((p) => p.id), [postId]);
      expect(pinned.posts.single.isPinned, isTrue);
    }, skip: skipReason);

    test('an expired Field-anchored Post is retained as a pinned Post',
        () async {
      await seedAddresseePost();
      await pinBeacon(beaconId: postId);
      await db.customStatement('''
UPDATE public.beacon SET expires_at = now() - interval '1 minute'
WHERE id = '$postId'
''');

      final snapshot = await readField(viewerId: egoId);
      expect(snapshot.posts.map((p) => p.id), [postId]);
      expect(snapshot.posts.single.isPinned, isTrue);
    }, skip: skipReason);

    test('member web marks a member who opened the Post as inside', () async {
      await seedAddresseePost();
      await insertUser(memberOpened);
      await reciprocalTrust(egoId, memberOpened);
      await forwardPost(from: author, to: memberOpened);
      await markRoomSeen(memberOpened);

      final snapshot = await readField(viewerId: egoId);

      expect(webStates(snapshot)[memberOpened], 'inside');
    }, skip: skipReason);

    test('member web marks a recipient who only received the Post as forwarded',
        () async {
      await seedAddresseePost();
      await insertUser(memberReceived);
      await reciprocalTrust(egoId, memberReceived);
      await forwardPost(from: author, to: memberReceived);

      final snapshot = await readField(viewerId: egoId);

      expect(webStates(snapshot)[memberReceived], 'forwarded');
    }, skip: skipReason);

    test('member web always marks the author inside without a seen row',
        () async {
      await seedAddresseePost();

      final snapshot = await readField(viewerId: egoId);

      expect(webStates(snapshot)[author], 'inside');
    }, skip: skipReason);

    test('member web omits a recipient whose forward edge was cancelled',
        () async {
      await seedAddresseePost();
      await insertUser(memberReceived);
      await reciprocalTrust(egoId, memberReceived);
      await forwardPost(from: author, to: memberReceived);
      await cancelForward(to: memberReceived);

      final snapshot = await readField(viewerId: egoId);

      expect(snapshot.posts, hasLength(1));
      expect(webStates(snapshot), isNot(contains(memberReceived)));
    }, skip: skipReason);

    test('member outside the viewer peer set is not listed but counted',
        () async {
      await seedAddresseePost();
      await insertUser(memberReceived);
      await reciprocalTrust(egoId, memberReceived);
      await forwardPost(from: author, to: memberReceived);
      await insertUser(memberOutside);
      await forwardPost(from: author, to: memberOutside);

      final snapshot = await readField(viewerId: egoId);

      expect(webStates(snapshot), isNot(contains(memberOutside)));
      expect(webStates(snapshot), contains(memberReceived));
      expect(snapshot.posts.single.hiddenReachCount, 1);
    }, skip: skipReason);

    test('hidden reach count is zero when every member is a visible peer',
        () async {
      await seedAddresseePost();
      await insertUser(memberReceived);
      await reciprocalTrust(egoId, memberReceived);
      await forwardPost(from: author, to: memberReceived);

      final snapshot = await readField(viewerId: egoId);

      expect(snapshot.posts.single.hiddenReachCount, 0);
    }, skip: skipReason);

    test('Post is absent when the author blocked the viewer', () async {
      await seedAddresseePost();
      await insertBlock(author, egoId);

      final snapshot = await readField(viewerId: egoId);

      expect(snapshot.posts, isEmpty);
      expect(snapshot.memberWebs, isEmpty);
    }, skip: skipReason);

    test('Post is absent when the viewer blocked the author', () async {
      await seedAddresseePost();
      await insertBlock(egoId, author);

      final snapshot = await readField(viewerId: egoId);

      expect(snapshot.posts, isEmpty);
      expect(snapshot.memberWebs, isEmpty);
    }, skip: skipReason);

    test('pinned anchor record of a Post carries kind 1', () async {
      await seedAddresseePost();
      await pinBeacon(beaconId: postId, x: 1, y: 2);

      final snapshot = await readField(viewerId: egoId);

      final record = snapshot.anchorProjection.pinnedRequests.single;
      expect(record.id, postId);
      expect(record.kind, 1);
    }, skip: skipReason);

    test('pinned anchor record of a Request carries kind 0', () async {
      await insertBeacon(id: 'Bcfreq0002', authorId: egoId);
      await pinBeacon(beaconId: 'Bcfreq0002');

      final snapshot = await readField(viewerId: egoId);

      expect(snapshot.anchorProjection.pinnedRequests.single.kind, 0);
    }, skip: skipReason);
  }, tags: ['mr']);

  group('ConstellationFieldRepository field membership and presence', () {
    Future<void> admitHelper(String beaconId, String userId) =>
        db.customStatement('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES ('$beaconId', '$userId', 1, 3)
''');

    Future<void> oneWayTrust(String from, String to) => db.customStatement('''
INSERT INTO public.vote_user (subject, object, amount, created_at, updated_at)
VALUES ('$from', '$to', 1, '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z')
''');

    Future<void> forwardTo({
      required String beaconId,
      required String senderId,
      required String recipientId,
    }) => db.customStatement('''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES ('$beaconId', '$senderId', '$recipientId')
''');

    test('mutually visible peer with no Requests is in the field as visible',
        () async {
      const peerId = 'Ucfmempeer01';
      await insertUser(peerId);
      await reciprocalTrust(egoId, peerId);

      final snapshot = await readField(viewerId: egoId);

      final peer = snapshot.peers.singleWhere((p) => p.id == peerId);
      expect(peer.presence.name, 'visible');
      expect(snapshot.requests.where((r) => r.authorId == peerId), isEmpty);
    }, skip: skipReason);

    test('bond peer outside the visible set has presence bond and titled '
        'shared contexts', () async {
      const peerId = 'Ucfbondpeer1';
      await insertUser(peerId);
      await insertBeacon(id: 'Bcfbond0001', authorId: egoId);
      await admitHelper('Bcfbond0001', peerId);

      final snapshot = await readField(viewerId: egoId);

      final peer = snapshot.peers.singleWhere((p) => p.id == peerId);
      expect(peer.presence.name, 'bond');
      expect(snapshot.directContactIds, isNot(contains(peerId)));
      expect(peer.contactOnly, isFalse);
      expect(peer.bondContexts.map((c) => (c.beaconId, c.title)), [
        ('Bcfbond0001', 'title-Bcfbond0001'),
      ]);
    }, skip: skipReason);

    test('temporary peer carries presence temporary and the forwarded '
        'Request, and other Requests by the author stay absent', () async {
      const authorId = 'Ucftempauth1';
      await insertUser(authorId);
      await insertBeacon(id: 'Bcftempfwd01', authorId: authorId);
      await insertBeacon(id: 'Bcftempoth01', authorId: authorId);
      await forwardTo(
        beaconId: 'Bcftempfwd01',
        senderId: authorId,
        recipientId: egoId,
      );

      final snapshot = await readField(viewerId: egoId);

      final peer = snapshot.peers.singleWhere((p) => p.id == authorId);
      expect(peer.presence.name, 'temporary');
      expect(peer.temporaryBeaconId, 'Bcftempfwd01');
      final requestIds = snapshot.requests.map((r) => r.id);
      expect(requestIds, contains('Bcftempfwd01'));
      expect(requestIds, isNot(contains('Bcftempoth01')));
    }, skip: skipReason);

    test('rejected forward no longer puts its author in the field', () async {
      const authorId = 'Ucftemprej01';
      await insertUser(authorId);
      await insertBeacon(id: 'Bcftemprej01', authorId: authorId);
      await forwardTo(
        beaconId: 'Bcftemprej01',
        senderId: authorId,
        recipientId: egoId,
      );
      await db.customStatement('''
UPDATE public.inbox_item SET status = 2
WHERE user_id = '$egoId' AND beacon_id = 'Bcftemprej01'
''');

      final snapshot = await readField(viewerId: egoId);

      expect(snapshot.peers.map((p) => p.id), isNot(contains(authorId)));
      expect(snapshot.requests.map((r) => r.id), isNot(contains('Bcftemprej01')));
    }, skip: skipReason);

    test('direct contact who is also a bond peer has presence bond with full '
        'content', () async {
      const peerId = 'Ucfcontbond1';
      await insertUser(peerId);
      await oneWayTrust(egoId, peerId);
      await insertBeacon(id: 'Bcfcontbond1', authorId: egoId);
      await admitHelper('Bcfcontbond1', peerId);

      final snapshot = await readField(viewerId: egoId);

      final peer = snapshot.peers.singleWhere((p) => p.id == peerId);
      expect(snapshot.directContactIds, contains(peerId));
      expect(peer.presence.name, 'bond');
      expect(peer.contactOnly, isFalse);
      expect(peer.visible, isTrue);
      expect(peer.displayName, peerId);
    }, skip: skipReason);
  });
}

final class _DisposablePgTarget {
  _DisposablePgTarget({
    required this.adminEnv,
    required this.databaseEnv,
    required this.databaseName,
  });

  final Env adminEnv;
  final Env databaseEnv;
  final String databaseName;

  factory _DisposablePgTarget.fromEnvironment() {
    final host = Platform.environment['POSTGRES_HOST'] ?? 'localhost';
    final port =
        int.tryParse(Platform.environment['POSTGRES_PORT'] ?? '') ?? 5432;
    final username = Platform.environment['POSTGRES_USERNAME'] ?? 'postgres';
    final password = Platform.environment['POSTGRES_PASSWORD'] ?? 'password';
    final adminDatabase =
        Platform.environment['POSTGRES_ADMIN_DBNAME'] ?? 'postgres';
    final databaseName =
        'tentura_test_cf_${pid}_${DateTime.timestamp().microsecondsSinceEpoch}';

    Env envFor(String database) => Env(
      environment: Environment.test,
      pgHost: host,
      pgPort: port,
      pgDatabase: database,
      pgUsername: username,
      pgPassword: password,
      printEnv: false,
      isDebugModeOn: false,
    );

    return _DisposablePgTarget(
      adminEnv: envFor(adminDatabase),
      databaseEnv: envFor(databaseName),
      databaseName: databaseName,
    );
  }

  Future<void> recreate() async {
    final connection = await Connection.open(
      adminEnv.pgEndpoint,
      settings: adminEnv.pgEndpointSettings,
    );
    try {
      await connection.execute(
        'DROP DATABASE IF EXISTS "$databaseName" WITH (FORCE)',
      );
      await connection.execute('CREATE DATABASE "$databaseName"');
    } finally {
      await connection.close();
    }
  }

  Future<void> drop() async {
    final connection = await Connection.open(
      adminEnv.pgEndpoint,
      settings: adminEnv.pgEndpointSettings,
    );
    try {
      await connection.execute(
        'DROP DATABASE IF EXISTS "$databaseName" WITH (FORCE)',
      );
    } finally {
      await connection.close();
    }
  }
}

Future<bool> _canConnect(Env env) async {
  try {
    final conn = await Connection.open(
      env.pgEndpoint,
      settings: env.pgEndpointSettings,
    );
    await conn.close();
    return true;
  } on Object {
    return false;
  }
}

/// Avoids GetIt-backed presence mapping in pg tests.
final class _PgProfileLookup implements UserProfileBatchLookup {
  @override
  Future<Map<String, ConstellationPeerRecord>> constellationProfilesByIds(
    Iterable<String> ids,
  ) => constellationProfilesFromRecords(this, ids);

  _PgProfileLookup(this._database);

  final TenturaDb _database;

  @override
  Future<Map<String, UserEntity>> userEntitiesByIds(Iterable<String> ids) async {
    final idList = ids.where((id) => id.isNotEmpty).toSet().toList();
    if (idList.isEmpty) {
      return {};
    }
    final users = await _database.managers.users
        .filter((u) => u.id.isIn(idList))
        .get();
    return {
      for (final user in users)
        user.id: UserEntity(id: user.id, displayName: user.displayName),
    };
  }

  @override
  Future<Map<String, UserPublicRecord>> userPublicRecordsByIds({
    required Iterable<String> ids,
    required Set<String> reciprocalPeerIds,
    Set<String> trustsViewerPeerIds = const {},
    Set<String> viewerTrustsPeerIds = const {},
    Map<String, MutualScoreRecord> scoresByPeerId = const {},
  }) async {
    final entities = await userEntitiesByIds(ids);
    return {
      for (final entry in entities.entries)
        entry.key: UserPublicRecord(
          id: entry.value.id,
          displayName: entry.value.displayName,
          description: entry.value.description,
          myVote: null,
          isMutualFriend: reciprocalPeerIds.contains(entry.key),
          subjectExplicitlyTrustsViewer: trustsViewerPeerIds.contains(entry.key),
          scores: const [],
          userAvailability: null,
        ),
    };
  }
}
