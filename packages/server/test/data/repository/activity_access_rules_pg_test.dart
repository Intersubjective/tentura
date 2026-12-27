@Tags(['pg'])
@Timeout(Duration(minutes: 3))
library;

import 'package:drift_postgres/drift_postgres.dart';
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/beacon_access_repository.dart';
import 'package:tentura_server/data/repository/beacon_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_repository.dart';
import 'package:tentura_server/data/repository/forward_edge_repository.dart';
import 'package:tentura_server/data/repository/help_offer_repository.dart';
import 'package:tentura_server/data/repository/user_block_repository.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/policy/room_access_policy.dart';
import 'package:tentura_server/domain/use_case/beacon_forward_graph_case.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/query_counter.dart';

/// Every rule is read for this one person.
const _viewer = 'Uaarviewer';

/// Has no relation with the viewer beyond the fixture's own rows.
const _author = 'Uaarauthor';

/// Trusts the viewer and is trusted back. A discoverable Request by this
/// author gives the viewer involvement access without any row on the Request.
const _friend = 'Uaarfriend';
const _blocksViewer = 'Uaarblocksviewer';
const _blockedByViewer = 'Uaarblockedbyviewer';

/// Recipient of the live branch that has nothing to do with the viewer:
/// neither a help offerer nor an admitted member, so partial views omit it.
const _branchEnd = 'Uaarbranchend';

/// Active offerer (Request) or admitted member (Post).
const _insider = 'Uaarinsider';
const _bystander = 'Uaarbystander';

const _people = [
  _viewer,
  _author,
  _friend,
  _blocksViewer,
  _blockedByViewer,
  _branchEnd,
  _insider,
  _bystander,
];

const _request = BeaconKind.request;
const _post = BeaconKind.post;
const _unknownId = 'Baarnosuchbeacon';

/// 49 seeded ids and one unknown id make a batch of 50.
const _seededPerRule = 49;

const _admittedPostMember = 'admitted Post member';
const _admittedRequestParticipant =
    'admitted Request participant without an offer';
const _roleOneOnly = 'participant with role = 1, no steward row, no access';

/// What the viewer is to one Request or Post, and what they must get.
final class _Case {
  const _Case(
    this.label, {
    required this.granted,
    this.kind = _request,
    this.author = _author,
    this.discoverable = false,
    this.viewerInParent = false,
    this.content = true,
    this.involvement = true,
    this.relate,
  });

  final String label;
  final BeaconKind kind;
  final String author;
  final bool discoverable;

  /// The Request has a parent Request whose room admits the viewer.
  final bool viewerInParent;

  /// What the fixture's SQL access predicates must say about the viewer.
  final bool content;
  final bool involvement;

  /// Expected answer of the rule under test.
  final bool granted;
  final Future<void> Function(_Seeder seeder, String beaconId)? relate;
}

final _forwardCases = <_Case>[
  const _Case('author', author: _viewer, granted: true),
  _Case(
    'sender of a live forward',
    author: _friend,
    discoverable: true,
    granted: true,
    relate: (s, b) => s.forward(b, _viewer, _bystander),
  ),
  _Case(
    'recipient of a live forward',
    granted: true,
    relate: (s, b) => s.forward(b, _author, _viewer),
  ),
  _Case(
    'recipient who left the Post',
    kind: _post,
    granted: true,
    relate: (s, b) async {
      await s.forward(b, _author, _viewer);
      await s.participant(b, _viewer, access: RoomAccessBits.left);
    },
  ),
  _Case(
    'recipient of a cancelled forward with involvement access',
    author: _friend,
    discoverable: true,
    granted: false,
    relate: (s, b) => s.forward(b, _friend, _viewer, cancelled: true),
  ),
  _Case(
    'recipient of a cancelled forward without access',
    content: false,
    involvement: false,
    granted: false,
    relate: (s, b) => s.forward(b, _author, _viewer, cancelled: true),
  ),
  _Case(
    'active offerer',
    granted: true,
    relate: (s, b) => s.offer(b, _viewer),
  ),
  _Case(
    'withdrawn offerer with involvement access',
    author: _friend,
    discoverable: true,
    granted: true,
    relate: (s, b) => s.offer(b, _viewer, status: 1),
  ),
  _Case(
    'declined offerer with involvement access',
    author: _friend,
    discoverable: true,
    granted: true,
    relate: (s, b) => s.declinedOffer(b, _viewer, by: _friend),
  ),
  _Case(
    'declined offerer who reads content only through the hierarchy',
    viewerInParent: true,
    involvement: false,
    granted: false,
    relate: (s, b) => s.declinedOffer(b, _viewer, by: _author),
  ),
  _Case(
    'withdrawn offerer without access',
    content: false,
    involvement: false,
    granted: false,
    relate: (s, b) => s.offer(b, _viewer, status: 1),
  ),
  _Case(
    'declined offerer without access',
    content: false,
    involvement: false,
    granted: false,
    relate: (s, b) => s.declinedOffer(b, _viewer, by: _author),
  ),
  _Case(
    'active offerer blocked by the author',
    author: _blocksViewer,
    content: false,
    involvement: false,
    granted: false,
    relate: (s, b) => s.offer(b, _viewer),
  ),
  _Case(
    'sender without access to the content',
    content: false,
    involvement: false,
    granted: false,
    relate: (s, b) => s.forward(b, _viewer, _bystander),
  ),
  _Case(
    _admittedRequestParticipant,
    granted: false,
    relate: (s, b) =>
        s.participant(b, _viewer, access: RoomAccessBits.admitted),
  ),
  _Case(
    'Request steward without an offer',
    granted: false,
    relate: (s, b) => s.steward(b, _viewer),
  ),
  _Case(
    _admittedPostMember,
    kind: _post,
    granted: true,
    relate: (s, b) =>
        s.participant(b, _viewer, access: RoomAccessBits.admitted),
  ),
  _Case(
    'Post steward who is not a member',
    kind: _post,
    granted: false,
    relate: (s, b) => s.steward(b, _viewer),
  ),
  _Case(
    'Post participant with role = 1 who is not admitted',
    kind: _post,
    granted: false,
    relate: (s, b) => s.participant(
      b,
      _viewer,
      role: BeaconParticipantRoleBits.steward,
      access: RoomAccessBits.none,
    ),
  ),
  _Case(
    'admitted Post member blocked by the author',
    kind: _post,
    author: _blocksViewer,
    content: false,
    involvement: false,
    granted: false,
    relate: (s, b) =>
        s.participant(b, _viewer, access: RoomAccessBits.admitted),
  ),
  const _Case(
    'stranger with content access only',
    viewerInParent: true,
    involvement: false,
    granted: false,
  ),
  const _Case(
    'stranger with involvement access',
    author: _friend,
    discoverable: true,
    granted: false,
  ),
  const _Case(
    'stranger without access',
    content: false,
    involvement: false,
    granted: false,
  ),
];

final _roomCases = <_Case>[
  for (final (kind, name) in [(_request, 'Request'), (_post, 'Post')]) ...[
    _Case('$name author', kind: kind, author: _viewer, granted: true),
    _Case(
      '$name steward without a participant row',
      kind: kind,
      granted: true,
      relate: (s, b) => s.steward(b, _viewer),
    ),
    _Case(
      '$name participant who is admitted',
      kind: kind,
      granted: true,
      relate: (s, b) =>
          s.participant(b, _viewer, access: RoomAccessBits.admitted),
    ),
    _Case(
      '$name participant removed from the room',
      kind: kind,
      granted: false,
      relate: (s, b) => s.participant(b, _viewer, access: RoomAccessBits.none),
    ),
    for (final (author, who) in [
      (_blocksViewer, 'the author blocks the viewer'),
      (_blockedByViewer, 'the viewer blocks the author'),
    ]) ...[
      _Case(
        '$name participant who is admitted, but $who',
        kind: kind,
        author: author,
        granted: false,
        relate: (s, b) =>
            s.participant(b, _viewer, access: RoomAccessBits.admitted),
      ),
      _Case(
        '$name steward, but $who',
        kind: kind,
        author: author,
        granted: false,
        relate: (s, b) => s.steward(b, _viewer),
      ),
    ],
  ],
  _Case(
    'participant who left the room',
    granted: false,
    relate: (s, b) => s.participant(b, _viewer, access: RoomAccessBits.left),
  ),
  _Case(
    _roleOneOnly,
    granted: false,
    relate: (s, b) => s.participant(
      b,
      _viewer,
      role: BeaconParticipantRoleBits.steward,
      access: RoomAccessBits.none,
    ),
  ),
  _Case(
    'addressee of a Request converted from a Post',
    granted: true,
    // Conversion in place no longer exists (m0247); this is the row it left:
    // the Post's forward had admitted the addressee, on what is now a Request.
    relate: (s, b) async {
      await s.forward(b, _author, _viewer);
      await s.participant(
        b,
        _viewer,
        role: BeaconParticipantRoleBits.addressee,
        access: RoomAccessBits.admitted,
      );
    },
  ),
  _Case(
    'active offerer who was not admitted',
    granted: false,
    relate: (s, b) => s.offer(b, _viewer),
  ),
  const _Case('viewer without any row', granted: false),
];

String _forwardId(int index) => 'Baarfwd$index';
String _roomId(int index) => 'Baarroom$index';
String _branchEdge(String beaconId) => 'F${beaconId}branch';
String _insiderEdge(String beaconId) => 'F${beaconId}insider';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_ACTIVITY_ACCESS_RULES_TEST_DB',
    defaultNamePrefix: 'tentura_test_activity_access_rules',
  );
  final unavailable = await pgSkipReason(target);
  if (unavailable != null) {
    test('set-wise access rules require reachable Postgres', () {
      fail(unavailable);
    });
    return;
  }

  late DisposablePgWriterSession session;
  late TenturaDb db;
  late QueryCounter counter;
  late ForwardEdgeRepository forwardEdges;
  late BeaconRoomRepository rooms;
  late BeaconRepository beacons;
  late UserBlockRepository blocks;
  late BeaconForwardGraphCase graphCase;

  final forwardIds = [for (var i = 0; i < _seededPerRule; i++) _forwardId(i)];
  final roomIds = [for (var i = 0; i < _seededPerRule; i++) _roomId(i)];

  // The cases repeat until the batch is full.
  Set<String> expectedOf(List<String> ids, List<_Case> cases) => {
    for (final (i, id) in ids.indexed)
      if (cases[i % cases.length].granted) id,
  };

  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    counter = QueryCounter();
    db = TenturaDb.forTest(
      database: PgDatabase.opened(
        Pool<dynamic>.withEndpoints(
          [target.databaseEnv.pgEndpoint],
          settings: target.databaseEnv.pgPoolSettings,
        ),
        enableMigrations: false,
      ).interceptWith(counter),
    );
    forwardEdges = ForwardEdgeRepository(db);
    rooms = BeaconRoomRepository(db);
    beacons = BeaconRepository(db);
    blocks = UserBlockRepository(target.databaseEnv, db);
    graphCase = BeaconForwardGraphCase(
      beacons,
      forwardEdges,
      HelpOfferRepository(db),
      BeaconAccessRepository(db),
      rooms,
      env: target.databaseEnv,
      logger: Logger('ActivityAccessRulesPgTest'),
    );

    final seeder = _Seeder(session.writer);
    await seeder.people();
    for (final (i, id) in forwardIds.indexed) {
      final c = _forwardCases[i % _forwardCases.length];
      await seeder.beacon(id, c);
      await seeder.unrelatedForwards(id, c);
      await c.relate?.call(seeder, id);
    }
    for (final (i, id) in roomIds.indexed) {
      final c = _roomCases[i % _roomCases.length];
      await seeder.beacon(id, c);
      await c.relate?.call(seeder, id);
    }
  });

  tearDownAll(() async {
    await tearDownDisposablePgWriter(session: session, drift: db);
  });

  Future<Set<String>> fullChain(List<String> ids) =>
      forwardEdges.fetchFullChainBeaconIds(viewerId: _viewer, beaconIds: ids);

  Future<Set<String>> usableRooms(List<String> ids) =>
      rooms.fetchUsableRoomBeaconIds(viewerId: _viewer, beaconIds: ids);

  Future<bool> sqlAllows(String function, String beaconId) async {
    final rows = await session.writer.execute(
      Sql.named('SELECT public.$function(@beacon, @viewer)'),
      parameters: {'beacon': beaconId, 'viewer': _viewer},
    );
    return rows.single.single! as bool;
  }

  /// Ids of the edges the forward graph gives the viewer; null when the graph
  /// refuses them.
  Future<Set<String>?> graphEdges(String beaconId) async {
    try {
      final graph = await graphCase.asMap(
        beaconId: beaconId,
        currentUserId: _viewer,
      );
      return {for (final edge in graph.edges) edge.id};
    } on UnauthorizedException {
      return null;
    }
  }

  // Wired as BeaconRoomCase wires it.
  Future<bool> policyAllows(String beaconId) => RoomAccessPolicy.canUseRoom(
    isAuthor: () => rooms.isBeaconAuthor(beaconId: beaconId, userId: _viewer),
    isBlockedFromPost: () async {
      final beacon = await beacons.getBeaconById(beaconId: beaconId);
      return beacon.kind == BeaconKind.post &&
          await blocks.isBlockedPair(a: beacon.author.id, b: _viewer);
    },
    isSteward: () => rooms.isBeaconSteward(beaconId: beaconId, userId: _viewer),
    roomAccess: () async => (await rooms.findParticipant(
      beaconId: beaconId,
      userId: _viewer,
    ))?.roomAccess,
  );

  group('who sees every live forward', () {
    for (final (i, c) in _forwardCases.indexed) {
      test(
        '${c.label}: the set-wise rule and the forward graph both '
        '${c.granted ? 'include' : 'withhold'} an unrelated branch',
        () async {
          final id = _forwardId(i);
          expect(await sqlAllows('beacon_can_read_content', id), c.content);
          expect(
            await sqlAllows('beacon_can_read_involvement', id),
            c.involvement,
          );

          final edges = await graphEdges(id);
          expect(edges != null, c.involvement, reason: 'graph is readable');
          if (edges != null && c.kind == _request) {
            expect(
              edges,
              contains(_insiderEdge(id)),
              reason: 'everyone involved sees the chain to an active offerer',
            );
          }
          expect(edges?.contains(_branchEdge(id)) ?? false, c.granted);

          expect(await fullChain([id]), c.granted ? {id} : isEmpty);
        },
      );
    }

    test('nobody without involvement access is returned, even with an active, '
        'withdrawn or declined offer', () async {
      final ids = [
        for (final (i, c) in _forwardCases.indexed)
          if (!c.involvement && c.label.contains('offerer')) _forwardId(i),
      ];
      final offers = await session.writer.execute(
        Sql.named('''
SELECT beacon_id FROM public.beacon_help_offer
WHERE user_id = @viewer AND beacon_id = ANY(@ids)
'''),
        parameters: {
          'viewer': _viewer,
          'ids': TypedValue(Type.textArray, ids),
        },
      );
      expect(offers.map((r) => r.single).toSet(), ids.toSet());
      expect(ids, hasLength(4));
      expect(await fullChain(ids), isEmpty);
    });

    test('an admitted member counts for a Post but not for a Request read in '
        'the same call', () async {
      String idOf(String label) =>
          _forwardId(_forwardCases.indexWhere((c) => c.label == label));
      final postId = idOf(_admittedPostMember);
      expect(
        await fullChain([idOf(_admittedRequestParticipant), postId]),
        {postId},
      );
    });

    test('a batch of 50 gives the same ids as asking one by one', () async {
      final batch = [...forwardIds, _unknownId];
      expect(batch, hasLength(50));
      final oneByOne = {
        for (final id in batch) ...await fullChain([id]),
      };
      final together = await fullChain(batch);
      expect(together, oneByOne);
      expect(together, expectedOf(forwardIds, _forwardCases));
      expect(together, isNot(contains(_unknownId)));
    });

    test('no ids in, no ids out', () async {
      expect(await fullChain([]), isEmpty);
    });

    test('one statement reads 1 id and 50 ids', () async {
      for (final ids in [
        [forwardIds.first],
        [...forwardIds, _unknownId],
      ]) {
        counter.reset();
        final granted = await fullChain(ids);
        expect(counter.count, 1, reason: '${ids.length} ids');
        expect(granted, isNotEmpty);
      }
    });
  });

  group('who may use a room', () {
    for (final (i, c) in _roomCases.indexed) {
      test('${c.label}: ${c.granted ? 'returned' : 'not returned'}', () async {
        final id = _roomId(i);
        expect(await usableRooms([id]), c.granted ? {id} : isEmpty);
      });
    }

    test('role = 1 alone passes the SQL admission function but not the room '
        'rule', () async {
      final id = _roomId(
        _roomCases.indexWhere((c) => c.label == _roleOneOnly),
      );
      expect(await sqlAllows('beacon_effective_admission', id), isTrue);
      expect(await policyAllows(id), isFalse);
      expect(await usableRooms([id]), isEmpty);
    });

    test('never returns a room that the room access policy refuses', () async {
      final ids = [for (var i = 0; i < _roomCases.length; i++) _roomId(i)];
      final refused = <String>{
        for (final id in ids)
          if (!await policyAllows(id)) id,
      };
      // Of the rooms the rule withholds, the policy alone would open only a
      // Request whose author and viewer have a block between them.
      expect(refused, {
        for (final (i, c) in _roomCases.indexed)
          if (!c.granted &&
              !(c.kind == _request &&
                  {_blocksViewer, _blockedByViewer}.contains(c.author)))
            _roomId(i),
      });
      final returned = await usableRooms(ids);
      expect(returned, isNotEmpty);
      expect(returned.intersection(refused), isEmpty);
    });

    test('a batch of 50 gives the same ids as asking one by one', () async {
      final batch = [...roomIds, _unknownId];
      expect(batch, hasLength(50));
      final oneByOne = {
        for (final id in batch) ...await usableRooms([id]),
      };
      final together = await usableRooms(batch);
      expect(together, oneByOne);
      expect(together, expectedOf(roomIds, _roomCases));
      expect(together, isNot(contains(_unknownId)));
    });

    test('no ids in, no ids out', () async {
      expect(await usableRooms([]), isEmpty);
    });

    test('one statement reads 1 id and 50 ids', () async {
      for (final ids in [
        [roomIds.first],
        [...roomIds, _unknownId],
      ]) {
        counter.reset();
        final granted = await usableRooms(ids);
        expect(counter.count, 1, reason: '${ids.length} ids');
        expect(granted, isNotEmpty);
      }
    });
  });
}

/// Writes the rows behind the cases.
final class _Seeder {
  _Seeder(this._writer);

  final Connection _writer;
  int _edges = 0;

  Future<void> _run(String sql, Map<String, Object?> parameters) =>
      _writer.execute(Sql.named(sql), parameters: parameters);

  Future<void> people() async {
    for (final (i, id) in _people.indexed) {
      await _run(
        '''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
''',
        {'id': id, 'key': pgTestPublicKey('ar', i + 1)},
      );
    }
    await _run(
      '''
INSERT INTO public.vote_user (subject, object, amount)
VALUES (@viewer, @friend, 1), (@friend, @viewer, 1)
''',
      {'viewer': _viewer, 'friend': _friend},
    );
    for (final (blocker, blocked) in [
      (_blocksViewer, _viewer),
      (_viewer, _blockedByViewer),
    ]) {
      await _run(
        '''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@blocker, @blocked, @blocker)
''',
        {'blocker': blocker, 'blocked': blocked},
      );
    }
  }

  Future<void> beacon(String id, _Case c) async {
    String? parentId;
    if (c.viewerInParent) {
      parentId = '${id}parent';
      await _insertBeacon(parentId, author: c.author);
      await participant(parentId, _viewer, access: RoomAccessBits.admitted);
    }
    await _insertBeacon(
      id,
      author: c.author,
      kind: c.kind,
      discoverable: c.discoverable,
      parentId: parentId,
    );
  }

  Future<void> _insertBeacon(
    String id, {
    required String author,
    BeaconKind kind = _request,
    bool discoverable = false,
    String? parentId,
  }) => _run(
    '''
INSERT INTO public.beacon
  (id, user_id, title, description, status, published_at, is_discoverable, kind,
   parent_beacon_id)
VALUES (@id, @author, @title, '', 0, now(), @discoverable, @kind, @parent)
''',
    {
      'id': id,
      'author': author,
      'title': kind == _post ? '' : 'Access rules',
      'discoverable': discoverable,
      'kind': kind == _post ? 1 : 0,
      'parent': parentId,
    },
  );

  /// The branch to [_branchEnd] and a chain to [_insider], whom every partial
  /// view of the graph starts from.
  Future<void> unrelatedForwards(String beaconId, _Case c) async {
    await forward(
      beaconId,
      c.author,
      _branchEnd,
      edgeId: _branchEdge(beaconId),
    );
    await forward(
      beaconId,
      c.author,
      _insider,
      edgeId: _insiderEdge(beaconId),
    );
    if (c.kind == _post) {
      // A forward admits its recipient to a Post, so this one has to leave.
      await participant(beaconId, _branchEnd, access: RoomAccessBits.left);
    } else {
      await offer(beaconId, _insider);
    }
  }

  Future<void> forward(
    String beaconId,
    String sender,
    String recipient, {
    String? edgeId,
    bool cancelled = false,
  }) => _run(
    '''
INSERT INTO public.beacon_forward_edge
  (id, beacon_id, sender_id, recipient_id, cancelled_at)
VALUES (@id, @beacon, @sender, @recipient,
        CASE WHEN @cancelled::boolean THEN now() END)
''',
    {
      'id': edgeId ?? 'Faarviewer${_edges++}',
      'beacon': beaconId,
      'sender': sender,
      'recipient': recipient,
      'cancelled': cancelled,
    },
  );

  Future<void> offer(String beaconId, String user, {int status = 0}) => _run(
    '''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, status)
VALUES (@beacon, @user, @status)
''',
    {'beacon': beaconId, 'user': user, 'status': status},
  );

  Future<void> declinedOffer(
    String beaconId,
    String user, {
    required String by,
  }) async {
    await offer(beaconId, user, status: 1);
    await _run(
      '''
INSERT INTO public.beacon_help_offer_admission_event
  (id, beacon_id, offer_user_id, actor_user_id, action, reason)
VALUES (@id, @beacon, @user, @by, 2, 'Different help needed')
''',
      {'id': 'E$beaconId', 'beacon': beaconId, 'user': user, 'by': by},
    );
  }

  Future<void> participant(
    String beaconId,
    String user, {
    required int access,
    int role = BeaconParticipantRoleBits.helper,
  }) => _run(
    '''
INSERT INTO public.beacon_participant
  (beacon_id, user_id, role, status, room_access)
VALUES (@beacon, @user, @role, 1, @access)
ON CONFLICT (beacon_id, user_id) DO UPDATE SET room_access = EXCLUDED.room_access
''',
    {'beacon': beaconId, 'user': user, 'role': role, 'access': access},
  );

  Future<void> steward(String beaconId, String user) => _run(
    '''
INSERT INTO public.beacon_steward (beacon_id, user_id)
VALUES (@beacon, @user)
''',
    {'beacon': beaconId, 'user': user},
  );
}
