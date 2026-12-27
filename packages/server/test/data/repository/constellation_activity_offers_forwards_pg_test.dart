@Tags(['pg'])
@Timeout(Duration(minutes: 3))
library;

import 'package:drift_postgres/drift_postgres.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/attention_dispatch_repository.dart';
import 'package:tentura_server/data/repository/attention_system_settlement_repository.dart';
import 'package:tentura_server/data/repository/beacon_access_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_repository.dart';
import 'package:tentura_server/data/repository/beacon_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_notification_context_repository.dart';
import 'package:tentura_server/data/repository/beacon_room_repository.dart';
import 'package:tentura_server/data/repository/capability_evidence_repository.dart';
import 'package:tentura_server/data/repository/commitment_repository.dart';
import 'package:tentura_server/data/repository/coordination_repository.dart';
import 'package:tentura_server/data/repository/forward_edge_repository.dart';
import 'package:tentura_server/data/repository/forward_removal_repository.dart';
import 'package:tentura_server/data/repository/help_offer_repository.dart';
import 'package:tentura_server/data/repository/inbox_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/person_capability_event_repository.dart';
import 'package:tentura_server/data/repository/user_availability_repository.dart';
import 'package:tentura_server/data/repository/user_block_repository.dart';
import 'package:tentura_server/data/repository/user_profile_batch_lookup.dart';
import 'package:tentura_server/data/repository/user_repository.dart';
import 'package:tentura_server/data/repository/vote_user_friendship_lookup.dart';
import 'package:tentura_server/domain/commitment/commitment_event_kind.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/forward_attribution_repository_port.dart';
import 'package:tentura_server/domain/port/invite_genealogy_repository_port.dart';
import 'package:tentura_server/domain/port/person_visibility_repository_port.dart';
import 'package:tentura_server/domain/use_case/attention_intent_case.dart';
import 'package:tentura_server/domain/use_case/capability_case.dart';
import 'package:tentura_server/domain/use_case/commitment_query_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/forward_removal_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/constellation_activity_bindings.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/mocks/invite_seed_prompt_repository_mock.dart';
import '../../support/query_counter.dart';

const _viewer = 'Ucafviewer';

/// Receives a live forward to every object, so always sees its whole chain.
const _chainMember = 'Ucafchainmember';

// Visible to every reader.
const _author = 'Ucafauthor';

/// Author of the discoverable Requests: whoever sees this person may read
/// their involvement without any row on them.
const _friend = 'Ucaffriend';
const _publisher = 'Ucafpublisher';
const _sender = 'Ucafsender';
const _helper = 'Ucafhelper';
const _bystander = 'Ucafbystander';

// Visible, but with a block between them and the viewer.
const _blocksViewer = 'Ucafblocksviewer';
const _blockedByViewer = 'Ucafblockedbyviewer';

/// Outside the symmetric visible set.
const _stranger = 'Ucafstranger';

const _visible = [
  _author,
  _friend,
  _publisher,
  _sender,
  _helper,
  _bystander,
  _blocksViewer,
  _blockedByViewer,
];

const _live = Duration(seconds: 10);
const _replay = Duration(minutes: 15);
const _tick = Duration(milliseconds: 100);

const _offered = CommitmentEventKind.offered;
const _acknowledged = CommitmentEventKind.acknowledged;

/// The coordination answer that hides an offer.
const _declinedAnswer = 4;

/// What the viewer is to one Request or Post.
final class _Role {
  const _Role(
    this.label, {
    required this.granted,
    this.post = false,
    this.author = _author,
    this.discoverable = false,
    this.viewerInParent = false,
    this.content = true,
    this.involvement = true,
    this.onField = true,
    this.relate,
  });

  final String label;

  /// Whether the shared rule "sees every forward" accepts the viewer.
  final bool granted;
  final bool post;
  final String author;
  final bool discoverable;

  /// The Request has a parent Request whose room admits the viewer.
  final bool viewerInParent;

  // Fixture checks: what the existing access rules say about the viewer.
  final bool content;
  final bool involvement;

  /// False for a Post that is not on the viewer's Field, which takes its author
  /// or an admitted addressee (`fieldPostOnMapSql`). The activity read answers
  /// only for objects on the Field, so such a Post shows no activity at all,
  /// not even to a viewer who may open its whole forward graph.
  final bool onField;
  final Future<void> Function(_Seeder seed, String id)? relate;
}

/// The roles of the rule "sees every forward". Rows of the viewer's own are
/// older than the window, so that they only give access.
final _roles = <_Role>[
  const _Role('author', author: _viewer, granted: true),
  _Role(
    'sender of a live forward',
    author: _friend,
    discoverable: true,
    granted: true,
    relate: (s, id) => s.forward(id, _viewer, _bystander),
  ),
  _Role(
    'recipient of a live forward',
    granted: true,
    relate: (s, id) => s.forward(id, _author, _viewer),
  ),
  _Role(
    'recipient of a cancelled forward with involvement access',
    author: _friend,
    discoverable: true,
    granted: false,
    relate: (s, id) => s.forward(id, _friend, _viewer, cancelled: true),
  ),
  _Role(
    'recipient of a cancelled forward without access',
    content: false,
    involvement: false,
    granted: false,
    relate: (s, id) => s.forward(id, _author, _viewer, cancelled: true),
  ),
  _Role(
    'active offerer',
    granted: true,
    relate: (s, id) => s.offer(id, _viewer),
  ),
  for (final by in [_viewer, _friend])
    _Role(
      '${by == _viewer ? 'withdrawn' : 'declined'} offerer with involvement '
      'access',
      author: _friend,
      discoverable: true,
      granted: true,
      relate: (s, id) => s.endedOffer(id, _viewer, by: by),
    ),
  _Role(
    'declined offerer who reads content only through the hierarchy',
    viewerInParent: true,
    involvement: false,
    granted: false,
    relate: (s, id) => s.endedOffer(id, _viewer, by: _author),
  ),
  for (final by in [_viewer, _author])
    _Role(
      '${by == _viewer ? 'withdrawn' : 'declined'} offerer without access',
      content: false,
      involvement: false,
      granted: false,
      relate: (s, id) => s.endedOffer(id, _viewer, by: by),
    ),
  _Role(
    'active offerer blocked by the author',
    author: _blocksViewer,
    content: false,
    involvement: false,
    granted: false,
    relate: (s, id) => s.offer(id, _viewer),
  ),
  _Role(
    'sender without access to the content',
    content: false,
    involvement: false,
    granted: false,
    relate: (s, id) => s.forward(id, _viewer, _bystander),
  ),
  _Role(
    'admitted Request participant without an offer',
    granted: false,
    relate: (s, id) => s.participant(id, _viewer),
  ),
  _Role(
    'Request steward without an offer',
    granted: false,
    relate: (s, id) => s.steward(id, _viewer),
  ),
  const _Role('Post author', post: true, author: _viewer, granted: true),
  _Role(
    'recipient of a live forward of a Post',
    post: true,
    granted: true,
    relate: (s, id) => s.forward(id, _author, _viewer),
  ),
  _Role(
    'recipient who left the Post',
    post: true,
    granted: true,
    onField: false,
    relate: (s, id) async {
      await s.forward(id, _author, _viewer);
      await s.participant(id, _viewer, access: RoomAccessBits.left);
    },
  ),
  _Role(
    'admitted Post member without a forward',
    post: true,
    granted: true,
    relate: (s, id) => s.participant(
      id,
      _viewer,
      role: BeaconParticipantRoleBits.addressee,
    ),
  ),
  _Role(
    'Post steward who is not a member',
    post: true,
    granted: false,
    onField: false,
    relate: (s, id) => s.steward(id, _viewer),
  ),
  _Role(
    'Post participant with role = 1 who is not admitted',
    post: true,
    granted: false,
    onField: false,
    relate: (s, id) => s.participant(
      id,
      _viewer,
      role: BeaconParticipantRoleBits.steward,
      access: RoomAccessBits.none,
    ),
  ),
  _Role(
    'admitted Post member blocked by the author',
    post: true,
    author: _blocksViewer,
    content: false,
    involvement: false,
    granted: false,
    relate: (s, id) => s.participant(
      id,
      _viewer,
      role: BeaconParticipantRoleBits.addressee,
    ),
  ),
  const _Role(
    'stranger with content access only',
    viewerInParent: true,
    involvement: false,
    granted: false,
  ),
  const _Role(
    'stranger with involvement access',
    author: _friend,
    discoverable: true,
    granted: false,
  ),
  const _Role(
    'stranger without access',
    content: false,
    involvement: false,
    granted: false,
  ),
];

/// Visibility is stubbed (`person_visible_peers_symmetric` returns a fixed
/// list), so the suite needs no MeritRank. Both that function and
/// `beacon_can_read_involvement` count their calls in a sequence.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_ACTIVITY_OFFERS_FORWARDS_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_activity_offers_forwards',
  );
  final pgSkip = await pgSkipReason(target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }

  late DisposablePgWriterSession session;
  late TenturaDb db;
  late QueryCounter counter;
  late _Seeder seed;
  late _Actions actions;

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
    seed = _Seeder(session.writer);
    actions = _Actions.build(
      db,
      target.databaseEnv,
      Logger('ActivityOffersForwardsPgTest'),
    );
    await seed.people();
    await seed.countingStubs();
  });

  tearDownAll(() => tearDownDisposablePgWriter(session: session, drift: db));

  ReadActivity? bound;
  Future<List<ActivityRow>> read(
    Iterable<String> ids, {
    String viewer = _viewer,
    bool replay = true,
  }) async {
    final activity = bound ??= await bindActivityRepository(db);
    // The stub ignores trust, so a change of its list outdates no stored set.
    await session.writer.execute('DELETE FROM public.person_visible_set_cache');
    return activity(viewer: viewer, ids: ids, replay: replay);
  }

  /// Start of the current slot by the database clock. At least five seconds of
  /// the slot are left, so that a read made next still falls into it.
  Future<DateTime> currentSlot(Duration length) async {
    while (true) {
      final now =
          (await session.writer.execute(
                'SELECT clock_timestamp()',
              )).single.single!
              as DateTime;
      final passed = Duration(
        microseconds: now.microsecondsSinceEpoch % length.inMicroseconds,
      );
      final left = length - passed;
      if (passed > Duration.zero && left >= const Duration(seconds: 5)) {
        return now.toUtc().subtract(passed);
      }
      await Future<void>.delayed(left + const Duration(milliseconds: 50));
    }
  }

  Future<({bool content, bool involvement})> access(
    String id,
    String viewer,
  ) async {
    final row = (await session.writer.execute(
      Sql.named('''
SELECT EXISTS (SELECT 1 FROM public.beacon_readable_ids(@viewer, ARRAY[@id])),
       public.beacon_can_read_involvement(@id, @viewer)
'''),
      parameters: {
        'id': TypedValue(Type.text, id),
        'viewer': TypedValue(Type.text, viewer),
      },
    )).single;
    return (content: row[0]! as bool, involvement: row[1]! as bool);
  }

  /// A moment in the slot that started [ago] slots before [now].
  DateTime within(DateTime now, int ago) =>
      now.subtract(_replay * ago).add(const Duration(minutes: 2));

  group('who gets forwards and help offers', () {
    /// A publication, a forward and (on a Request) an offer of three visible
    /// people, none of whom is the viewer.
    Future<(String, {List<ActivityRow> open, List<ActivityRow> chain})> seeded(
      _Role role,
      DateTime now,
    ) async {
      String? parent;
      if (role.viewerInParent) {
        parent = await seed.beacon(author: role.author);
        await seed.participant(parent, _viewer);
      }
      final id = await seed.beacon(
        author: role.author,
        post: role.post,
        discoverable: role.discoverable,
        parent: parent,
      );
      await seed.forward(id, _sender, _chainMember);
      await role.relate?.call(seed, id);
      await seed.published(id, _publisher, within(now, 2));
      await seed.forward(id, _sender, _bystander, at: within(now, 3));
      if (!role.post) await seed.offer(id, _helper, at: within(now, 4));
      expect(
        await access(id, _viewer),
        (content: role.content, involvement: role.involvement),
        reason: 'fixture: ${role.label}',
      );
      expect(
        await actions.forwardEdges.fetchFullChainBeaconIds(
          viewerId: _viewer,
          beaconIds: [id],
        ),
        role.granted ? {id} : isEmpty,
        reason: 'fixture: the shared rule about ${role.label}',
      );
      return (
        id,
        open: [(_publisher, id, now.subtract(_replay * 2))],
        chain: [
          (_sender, id, now.subtract(_replay * 3)),
          if (!role.post) (_helper, id, now.subtract(_replay * 4)),
        ],
      );
    }

    for (final role in _roles) {
      final outcome = !role.onField
          ? 'neither, the Post is not on their Field'
          : role.granted
          ? 'both'
          : 'neither';
      test('${role.label}: $outcome', () async {
        final now = await currentSlot(_replay);
        final (id, :open, :chain) = await seeded(role, now);
        expect(
          await read([id], viewer: _chainMember),
          unorderedEquals([...open, ...chain]),
          reason: 'a recipient of a live forward gets everything',
        );
        expect(
          await read([id]),
          unorderedEquals([
            if (role.content && role.onField) ...open,
            if (role.granted && role.onField) ...chain,
          ]),
        );
      });
    }

    test('one read of objects with different roles decides about each '
        'one', () async {
      final now = await currentSlot(_replay);
      final ids = <String>[];
      final expected = <ActivityRow>[];
      for (final role in _roles) {
        final (id, :open, :chain) = await seeded(role, now);
        ids.add(id);
        if (role.content && role.onField) expected.addAll(open);
        if (role.granted && role.onField) expected.addAll(chain);
      }
      expect(await read(ids), unorderedEquals(expected));
    });
  });

  group('forwards', () {
    test('give the sender, never the recipient', () async {
      final now = await currentSlot(_replay);
      final id = await seed.sharedRequest();
      await seed.forward(id, _sender, _bystander, at: within(now, 3));
      final rows = await read([id]);
      expect(rows, [(_sender, id, now.subtract(_replay * 3))]);
      expect(rows.map((row) => row.$1), isNot(contains(_bystander)));
    });

    test('that were cancelled give no row, and sent again give one at the '
        'time of the new forward', () async {
      final now = await currentSlot(_replay);
      final id = await seed.sharedRequest();
      final edge = await seed.forward(
        id,
        _sender,
        _bystander,
        at: within(now, 6),
      );
      await seed.forward(id, _publisher, _bystander, at: within(now, 5));
      final control = (_publisher, id, now.subtract(_replay * 5));
      expect(
        await read([id]),
        unorderedEquals([(_sender, id, now.subtract(_replay * 6)), control]),
      );

      await actions.forwardEdges.cancel(edge, _sender);
      expect(await read([id]), [control]);

      await actions.forwardEdges.create(
        beaconId: id,
        senderId: _sender,
        recipientId: _bystander,
        note: '',
      );
      await seed.moveNewRows(id, since: now, to: within(now, 3));
      expect(
        await read([id]),
        unorderedEquals([(_sender, id, now.subtract(_replay * 3)), control]),
      );
    });

    for (final (label, reject) in <(String, Future<void> Function(String))>[
      (
        'removed it from their Activity',
        (id) => actions.removals.remove(userId: _bystander, beaconId: id),
      ),
      (
        'marked it as not for them',
        (id) => actions.removals.removeAsNotForMe(
          userId: _bystander,
          beaconId: id,
        ),
      ),
      (
        'answered that they cannot help',
        (id) => actions.forwards.cantHelp(
          userId: _bystander,
          beaconId: id,
          message: 'No time',
        ),
      ),
    ]) {
      test('give the same row after the recipient $label', () async {
        final now = await currentSlot(_replay);
        final id = await seed.sharedRequest();
        await seed.forward(id, _sender, _bystander, at: within(now, 3));
        final before = await read([id]);
        expect(before, [(_sender, id, now.subtract(_replay * 3))]);

        await reject(id);
        expect(await seed.inboxStatus(_bystander, id), 2, reason: 'rejected');
        expect(await read([id]), before);
        expect(await read([id], viewer: _chainMember), before);
      });
    }
  });

  group('help offers', () {
    /// A Request whose viewer sees the whole chain, and the helper's offer
    /// made [ago] slots ago through the real use case.
    Future<String> offered(DateTime now, int ago) async {
      final id = await seed.sharedRequest();
      await seed.forward(id, _author, _helper);
      await actions.offers.offerHelp(beaconId: id, userId: _helper);
      await seed.moveNewRows(id, since: now, to: within(now, ago));
      expect(
        await read([id]),
        [(_helper, id, now.subtract(_replay * ago))],
        reason: 'the active offer is shown',
      );
      return id;
    }

    Future<List<ActivityRow>> helperRows(String id) async => [
      for (final row in await read([id]))
        if (row.$1 == _helper) row,
    ];

    Future<void> accept(String id) => actions.coordination.acceptHelpOffer(
      beaconId: id,
      offerUserId: _helper,
      actorUserId: _author,
    );
    Future<void> decline(String id) => actions.coordination.declineHelpOffer(
      beaconId: id,
      offerUserId: _helper,
      actorUserId: _author,
      reason: 'Someone else is closer',
    );
    Future<void> remove(String id) => actions.coordination.removeFromRoom(
      beaconId: id,
      offerUserId: _helper,
      actorUserId: _author,
      reason: 'Not needed any more',
    );
    Future<void> release(String id) => actions.coordination.releaseCommitment(
      beaconId: id,
      offerUserId: _helper,
      authorUserId: _author,
      reason: 'Thanks, done',
    );
    Future<void> withdraw(String id) => actions.offers.withdraw(
      beaconId: id,
      userId: _helper,
      withdrawReason: 'timing',
    );

    for (final (label, steps) in <(String, List<Future<void> Function(String)>)>[
      ('was declined', [decline]),
      ('was withdrawn', [withdraw]),
      ('was accepted and its helper removed', [accept, remove]),
      (
        'was never accepted, of a helper already in the room who is removed',
        [(id) => seed.participant(id, _helper), remove],
      ),
      ('was accepted and its helper released', [accept, release]),
    ]) {
      test('that $label gives no row', () async {
        final now = await currentSlot(_replay);
        final id = await offered(now, 12);
        var ago = 12;
        for (final step in steps) {
          await step(id);
          await seed.moveNewRows(id, since: now, to: within(now, ago -= 3));
        }
        expect(await helperRows(id), isEmpty);
      });
    }

    // Removal is about the room: an offer that was not accepted is declined.
    test('stay when removal is refused, as their helper is not in the '
        'room', () async {
      final now = await currentSlot(_replay);
      final id = await offered(now, 6);
      await expectLater(
        remove(id),
        throwsA(isA<HelpOfferCoordinationException>()),
      );
      expect(await helperRows(id), [(_helper, id, now.subtract(_replay * 6))]);
    });

    for (final (label, step) in [
      ('a decline', decline),
      ('a withdrawal', withdraw),
    ]) {
      test('made again after $label give a row at the time of the second '
          'offer', () async {
        final now = await currentSlot(_replay);
        final id = await offered(now, 12);
        await step(id);
        await seed.moveNewRows(id, since: now, to: within(now, 9));
        await actions.offers.offerHelp(beaconId: id, userId: _helper);
        await seed.moveNewRows(id, since: now, to: within(now, 6));
        expect(await helperRows(id), [
          (_helper, id, now.subtract(_replay * 6)),
        ]);
      });
    }

    test('of a removed helper who is admitted again keep their old time: only '
        'the admission is new', () async {
      final now = await currentSlot(_replay);
      final id = await offered(now, 12);
      for (final (step, ago) in [(accept, 9), (remove, 6), (accept, 3)]) {
        await step(id);
        await seed.moveNewRows(id, since: now, to: within(now, ago));
      }
      expect(await seed.offerStatus(id, _helper), 0, reason: 'active again');
      expect(await seed.offersMade(id, _helper), 1);
      expect(
        (await helperRows(id)).toSet().difference({
          (_helper, id, now.subtract(_replay * 12)),
        }),
        {(_helper, id, now.subtract(_replay * 3))},
      );
    });

    test('that are edited give no new row', () async {
      final now = await currentSlot(_replay);
      final id = await offered(now, 6);
      final before = await read([id]);
      await actions.offers.offerHelp(
        beaconId: id,
        userId: _helper,
        message: 'I can also bring tools',
      );
      expect(await seed.offerMessage(id, _helper), 'I can also bring tools');
      expect(await read([id]), before);
    });

    // A declined answer left on an active offer cannot be written today.
    for (final viewer in [_viewer, _chainMember, _helper]) {
      final who = switch (viewer) {
        _viewer => 'the author',
        _helper => 'the offerer',
        _ => 'another person in the chain',
      };
      test('that are active but carry a declined answer are hidden from $who, '
          'with any other answer or none they are shown', () async {
        final now = await currentSlot(_replay);
        for (final answer in [null, 0, 1, 2, 3, _declinedAnswer]) {
          final id = await seed.beacon(author: _viewer);
          await seed.forward(id, _viewer, _chainMember);
          await seed.offer(id, _helper, at: within(now, 3));
          await seed.offer(id, _publisher, at: within(now, 4));
          if (answer != null) await seed.answer(id, _helper, _viewer, answer);
          expect(
            await access(id, viewer),
            (content: true, involvement: true),
            reason: 'fixture',
          );
          expect(
            await read([id], viewer: viewer),
            unorderedEquals([
              (_publisher, id, now.subtract(_replay * 4)),
              if (answer != _declinedAnswer)
                (_helper, id, now.subtract(_replay * 3)),
            ]),
            reason: 'answer $answer',
          );
        }
      });
    }

    test('kept as a backup count like the others', () async {
      final now = await currentSlot(_replay);
      final id = await seed.sharedRequest();
      await seed.offer(id, _helper, at: within(now, 3), backup: true);
      expect(await read([id]), [(_helper, id, now.subtract(_replay * 3))]);
    });

    // Events of one offer in the order they are stored, and how many slots ago
    // each one happened.
    for (final (label, events, slot) in [
      ('the second of two', [(_offered, 6), (_offered, 3)], 3),
      (
        'the one stored last, against the clock',
        [(_offered, 3), (_offered, 6)],
        6,
      ),
      (
        'the offer, not a later event of another kind',
        [(_offered, 6), (_acknowledged, 3)],
        6,
      ),
      (
        'the offer, not the later return of its helper to the room',
        [(_offered, 6), (CommitmentEventKind.readmittedToChat, 3)],
        6,
      ),
      (
        'none when the one stored last is older than the window',
        [(_offered, 3), (_offered, 100)],
        null,
      ),
    ]) {
      test('are placed by the latest "offered" event: $label', () async {
        final now = await currentSlot(_replay);
        final id = await seed.sharedRequest();
        await seed.offer(id, _publisher, at: within(now, 4));
        await seed.offerRow(id, _helper);
        for (final (kind, ago) in events) {
          await seed.commitment(id, _helper, within(now, ago), kind: kind);
        }
        expect(
          await read([id]),
          unorderedEquals([
            (_publisher, id, now.subtract(_replay * 4)),
            if (slot != null) (_helper, id, now.subtract(_replay * slot)),
          ]),
        );
      });
    }
  });

  group('slots and windows', () {
    test('a forward is placed by its own time and an offer by the time it was '
        'made, not by its last update', () async {
      final now = await currentSlot(_replay);
      final id = await seed.sharedRequest();
      await seed.forward(
        id,
        _sender,
        _bystander,
        at: now.subtract(const Duration(minutes: 23)),
      );
      // The offer row itself is created and updated now.
      await seed.offer(
        id,
        _helper,
        at: now.subtract(const Duration(minutes: 61)),
      );
      expect(
        await read([id]),
        unorderedEquals([
          (_sender, id, now.subtract(const Duration(minutes: 30))),
          (_helper, id, now.subtract(const Duration(minutes: 75))),
        ]),
      );
    });

    for (final (source, person) in [
      ('forwards', _sender),
      ('help offers', _helper),
    ]) {
      for (final (name, length, slots) in [
        ('live', _live, 5),
        ('replayed', _replay, 95),
      ]) {
        test('$name $source count from the start of the oldest slot', () async {
          final inside = await seed.sharedRequest();
          final outside = await seed.sharedRequest();
          final oldest = (await currentSlot(length)).subtract(length * slots);
          for (final (id, at) in [
            (inside, oldest.add(_tick)),
            (outside, oldest.subtract(_tick)),
          ]) {
            if (person == _sender) {
              await seed.forward(id, person, _bystander, at: at);
            } else {
              await seed.offer(id, person, at: at);
            }
          }
          expect(await read([inside, outside], replay: length == _replay), [
            (person, inside, oldest),
          ]);
        });
      }
    }

    test('two forwards, an offer and a status change of one person in one slot '
        'give one row, in two slots two', () async {
      final now = await currentSlot(_replay);
      final together = await seed.sharedRequest();
      final apart = await seed.sharedRequest();
      final slot = now.subtract(_replay * 3);
      for (final (i, recipient) in [_bystander, _publisher].indexed) {
        await seed.forward(
          together,
          _helper,
          recipient,
          at: slot.add(Duration(minutes: i + 1)),
        );
      }
      await seed.offer(
        together,
        _helper,
        at: slot.add(const Duration(minutes: 5)),
      );
      await seed.published(
        together,
        _helper,
        slot.add(const Duration(minutes: 9)),
        type: BeaconActivityEventTypeBits.beaconLifecycleChanged,
      );
      await seed.forward(apart, _helper, _bystander, at: within(now, 3));
      await seed.offer(apart, _helper, at: within(now, 4));
      expect(
        await read([together, apart]),
        unorderedEquals([
          (_helper, together, slot),
          (_helper, apart, slot),
          (_helper, apart, now.subtract(_replay * 4)),
        ]),
      );
    });
  });

  group('whose forwards and offers are shown', () {
    test("the viewer's own", () async {
      final now = await currentSlot(_replay);
      final id = await seed.sharedRequest();
      await seed.forward(id, _viewer, _bystander, at: within(now, 3));
      await seed.offer(id, _viewer, at: within(now, 4));
      expect(
        await read([id]),
        unorderedEquals([
          (_viewer, id, now.subtract(_replay * 3)),
          (_viewer, id, now.subtract(_replay * 4)),
        ]),
      );
    });

    for (final (label, person) in [
      ('who blocks the viewer', _blocksViewer),
      ('whom the viewer blocks', _blockedByViewer),
      ('outside the visible set', _stranger),
    ]) {
      test('not those of a person $label', () async {
        final now = await currentSlot(_replay);
        final id = await seed.sharedRequest();
        await seed.forward(id, person, _bystander, at: within(now, 3));
        await seed.offer(id, person, at: within(now, 4));
        await seed.forward(id, _sender, _bystander, at: within(now, 5));
        await seed.offer(id, _helper, at: within(now, 6));
        expect(
          await read([id]),
          unorderedEquals([
            (_sender, id, now.subtract(_replay * 5)),
            (_helper, id, now.subtract(_replay * 6)),
          ]),
        );
      });
    }

    for (final sends in [true, false]) {
      test(
        'not those of ${sends ? 'a sender' : 'an offerer'} whose account was deleted',
        () async {
          final person = 'Ucafdeleted${sends ? 'sender' : 'offerer'}';
          await seed.person(person);
          await seed.makeVisible([person]);
          final now = await currentSlot(_replay);
          final id = await seed.sharedRequest();
          if (sends) {
            await seed.forward(id, person, _bystander, at: within(now, 3));
            await seed.forward(id, _sender, _bystander, at: within(now, 5));
          } else {
            await seed.offer(id, person, at: within(now, 3));
            await seed.offer(id, _sender, at: within(now, 5));
          }
          final control = (_sender, id, now.subtract(_replay * 5));
          expect(
            await read([id]),
            unorderedEquals([(person, id, now.subtract(_replay * 3)), control]),
          );
          await session.writer.execute(
            '''DELETE FROM public."user" WHERE id = '$person' ''',
          );
          expect(await read([id]), [control]);
        },
      );
    }
  });

  group('two successive reads', () {
    test('differ by exactly the rows that a cancellation, a decline, a '
        'withdrawal, a removal, a rejection or a block changes', () async {
      const people = [
        'Ucafcancels',
        'Ucafrejected',
        'Ucafdeclined',
        'Ucafwithdraws',
        'Ucafremoved',
        'Ucafgetsblocked',
        'Ucafblocks',
      ];
      for (final person in people) {
        await seed.person(person);
      }
      await seed.makeVisible(people);
      final [
        cancels,
        rejected,
        declined,
        withdraws,
        removed,
        getsBlocked,
        blocks,
      ] = people;

      final now = await currentSlot(_replay);
      final id = await seed.sharedRequest();
      final edges = {
        for (final (i, person) in [
          cancels,
          rejected,
          getsBlocked,
          blocks,
        ].indexed)
          person: await seed.forward(
            id,
            person,
            person == rejected ? _bystander : _publisher,
            at: within(now, 20 + i),
          ),
      };
      for (final (i, person) in [
        declined,
        withdraws,
        removed,
        getsBlocked,
        blocks,
      ].indexed) {
        await seed.forward(id, _author, person);
        await actions.offers.offerHelp(beaconId: id, userId: person);
        await seed.moveNewRows(id, since: now, to: within(now, 30 + i));
      }
      ActivityRow row(String person, int ago) =>
          (person, id, now.subtract(_replay * ago));

      var last = (await read([id])).toSet();
      expect(last, {
        row(cancels, 20),
        row(rejected, 21),
        row(getsBlocked, 22),
        row(blocks, 23),
        row(declined, 30),
        row(withdraws, 31),
        row(removed, 32),
        row(getsBlocked, 33),
        row(blocks, 34),
      });

      Future<void> changes(
        String label,
        Future<void> Function() act, {
        Set<ActivityRow> gone = const {},
        Set<ActivityRow> added = const {},
      }) async {
        await act();
        await seed.moveNewRows(id, since: now, to: within(now, 10));
        final next = (await read([id])).toSet();
        expect(last.difference(next), gone, reason: '$label: gone');
        expect(next.difference(last), added, reason: '$label: added');
        last = next;
      }

      await changes(
        'cancellation',
        () => actions.forwardEdges.cancel(edges[cancels]!, cancels),
        gone: {row(cancels, 20)},
      );
      await changes(
        'rejection',
        () => actions.removals.remove(userId: _bystander, beaconId: id),
      );
      expect(await seed.inboxStatus(_bystander, id), 2, reason: 'rejected');
      await changes(
        'decline',
        () => actions.coordination.declineHelpOffer(
          beaconId: id,
          offerUserId: declined,
          actorUserId: _author,
          reason: 'Someone else is closer',
        ),
        gone: {row(declined, 30)},
      );
      await changes(
        'withdrawal',
        () => actions.offers.withdraw(
          beaconId: id,
          userId: withdraws,
          withdrawReason: 'timing',
        ),
        gone: {row(withdraws, 31)},
      );
      await changes(
        'acceptance',
        () => actions.coordination.acceptHelpOffer(
          beaconId: id,
          offerUserId: removed,
          actorUserId: _author,
        ),
        added: {row(removed, 10)},
      );
      await changes(
        'removal',
        () => actions.coordination.removeFromRoom(
          beaconId: id,
          offerUserId: removed,
          actorUserId: _author,
          reason: 'Not needed any more',
        ),
        gone: {row(removed, 32), row(removed, 10)},
      );
      await changes(
        'block by the viewer',
        () => actions.blocks.block(
          blockerId: _viewer,
          blockedId: getsBlocked,
          cascadeMode: 0,
        ),
        gone: {row(getsBlocked, 22), row(getsBlocked, 33)},
      );
      await changes(
        'block of the viewer',
        () => actions.blocks.block(
          blockerId: blocks,
          blockedId: _viewer,
          cascadeMode: 0,
        ),
        gone: {row(blocks, 23), row(blocks, 34)},
      );
      expect(last, {row(rejected, 21)});
    });

    test('lose every forward and offer of a Request that the viewer may no '
        'longer read, and nothing of another one', () async {
      final now = await currentSlot(_replay);
      final lost = await seed.beacon();
      final kept = await seed.beacon();
      final edges = <String, String>{};
      for (final id in [lost, kept]) {
        edges[id] = await seed.forward(
          id,
          _author,
          _viewer,
          at: within(now, 3),
        );
        await seed.forward(id, _sender, _bystander, at: within(now, 4));
        await seed.offer(id, _helper, at: within(now, 5));
      }
      List<ActivityRow> rowsOf(String id) => [
        (_author, id, now.subtract(_replay * 3)),
        (_sender, id, now.subtract(_replay * 4)),
        (_helper, id, now.subtract(_replay * 5)),
      ];
      expect(
        await read([lost, kept]),
        unorderedEquals([...rowsOf(lost), ...rowsOf(kept)]),
      );

      await actions.forwardEdges.cancel(edges[lost]!, _author);
      expect(await access(lost, _viewer), (content: false, involvement: false));
      expect(await read([lost, kept]), unorderedEquals(rowsOf(kept)));
    });
  });

  group('the work of one read', () {
    // The viewer wrote these Requests, so reads their involvement and chain.
    Future<({List<ActivityRow> rows, int visibility, int involvement})> measure(
      Iterable<String> ids,
    ) async {
      await seed.resetCalls();
      final rows = await read(ids);
      return (
        rows: rows,
        visibility: await seed.calls('visibility'),
        involvement: await seed.calls('involvement'),
      );
    }

    test('rows that do not count ask neither for visibility nor for '
        'involvement', () async {
      final now = await currentSlot(_replay);
      final ids = [
        for (var i = 0; i < 5; i++) await seed.beacon(author: _viewer),
      ];
      final [cancelled, withdrawn, hidden, oldForward, oldOffer] = ids;
      await seed.forward(
        cancelled,
        _sender,
        _bystander,
        at: within(now, 3),
        cancelled: true,
      );
      await seed.offer(withdrawn, _helper, at: within(now, 3), status: 1);
      await seed.offer(hidden, _helper, at: within(now, 3));
      await seed.answer(hidden, _helper, _viewer, _declinedAnswer);
      await seed.forward(oldForward, _sender, _bystander, at: within(now, 100));
      await seed.offer(oldOffer, _helper, at: within(now, 100));

      final quiet = await measure(ids);
      expect(quiet.rows, isEmpty);
      expect(quiet.visibility, 0);
      expect(quiet.involvement, 0);

      // The same objects do ask once one of them has something to show.
      await seed.forward(cancelled, _sender, _bystander, at: within(now, 2));
      final busy = await measure(ids);
      expect(busy.rows, [(_sender, cancelled, now.subtract(_replay * 2))]);
      expect(busy.visibility, 1);
      expect(busy.involvement, 1);
    });

    test('50 forwards of one person and offers of several people on one object '
        'ask once for each', () async {
      final now = await currentSlot(_replay);
      final id = await seed.beacon(author: _viewer);
      await seed.forwardsInSlots(id, _sender, now, 50);
      const helpers = [_helper, _publisher, _bystander];
      for (final person in helpers) {
        await seed.offer(id, person, at: within(now, 60));
      }
      final result = await measure([id]);
      expect(
        result.rows,
        unorderedEquals([
          for (var ago = 1; ago <= 50; ago++)
            (_sender, id, now.subtract(_replay * ago)),
          for (final person in helpers)
            (person, id, now.subtract(_replay * 60)),
        ]),
      );
      expect(result.visibility, 1);
      expect(result.involvement, 1);
    });

    test('involvement is asked only for objects with a forward, an offer or an '
        'admission', () async {
      final now = await currentSlot(_replay);
      final forwarded = await seed.beacon(author: _viewer);
      final offered = await seed.beacon(author: _viewer);
      final both = await seed.beacon(author: _viewer);
      final publishedOnly = [
        for (var i = 0; i < 10; i++) await seed.beacon(author: _viewer),
      ];
      for (final id in [forwarded, both]) {
        await seed.forward(id, _sender, _bystander, at: within(now, 3));
      }
      for (final id in [offered, both]) {
        await seed.offer(id, _helper, at: within(now, 4));
      }
      for (final id in publishedOnly) {
        await seed.published(id, _publisher, within(now, 5));
      }
      final expected = [
        for (final id in [forwarded, both])
          (_sender, id, now.subtract(_replay * 3)),
        for (final id in [offered, both])
          (_helper, id, now.subtract(_replay * 4)),
        for (final id in publishedOnly)
          (_publisher, id, now.subtract(_replay * 5)),
      ];
      final ids = [forwarded, offered, both, ...publishedOnly];
      final result = await measure(ids);
      expect(result.rows, unorderedEquals(expected));
      expect(result.visibility, 1);
      expect(result.involvement, 3);

      // The admission rule and the chain rule may each ask about one object.
      final admitted = await seed.beacon(author: _viewer);
      await seed.offer(admitted, _helper, at: within(now, 4));
      await seed.admission(admitted, _helper, by: _viewer, at: within(now, 6));
      final more = await measure([...ids, admitted]);
      expect(
        more.rows,
        unorderedEquals([
          ...expected,
          (_helper, admitted, now.subtract(_replay * 4)),
          (_helper, admitted, now.subtract(_replay * 6)),
        ]),
      );
      expect(more.involvement, inInclusiveRange(4, 5));
    });

    // The counter also sees BEGIN and COMMIT. One statement needs neither: it
    // is a transaction of its own, in which the visible set is kept.
    test('one statement reads the forwards and offers of 1 id and of 400 '
        'ids', () async {
      final now = await currentSlot(_replay);
      final batch = await seed.busyRequests(400, _viewer, within(now, 3));
      final slot = now.subtract(_replay * 3);
      for (final ids in [
        [batch.first],
        batch,
      ]) {
        counter.reset();
        final rows = await read(ids);
        expect(counter.count, 1, reason: '${ids.length} ids');
        expect(
          rows,
          unorderedEquals([
            for (final id in ids) ...[(_sender, id, slot), (_helper, id, slot)],
          ]),
        );
      }
    });
  });
}

/// The real write paths over the test database.
final class _Actions {
  const _Actions({
    required this.offers,
    required this.coordination,
    required this.forwards,
    required this.removals,
    required this.forwardEdges,
    required this.blocks,
  });

  factory _Actions.build(TenturaDb db, Env env, Logger logger) {
    final attention = TransactionalAttentionCase(
      MutatingUnitOfWork(db),
      AttentionDispatchRepository(db, logger),
    );
    final settlement = AttentionSystemSettlementRepository(db);
    final guard = BeaconAccessRepository(db);
    final blocks = UserBlockRepository(env, db);
    final room = BeaconRoomRepository(db);
    final helpOffers = HelpOfferRepository(db);
    final commitments = CommitmentRepository(db);
    final beacons = BeaconRepository(db);
    final forwardEdges = ForwardEdgeRepository(db);
    final inbox = InboxRepository(db);
    final intents = AttentionIntentCase(
      BeaconRoomNotificationContextRepository(
        room,
        db,
        helpOffers,
        commitments,
      ),
      UserRepository(
        env,
        db,
        _UnusedInviteGenealogy(),
        InviteSeedPromptRepositoryMock(),
      ),
      guard,
      blocks,
    );
    return _Actions(
      forwardEdges: forwardEdges,
      blocks: blocks,
      removals: ForwardRemovalCase(
        ForwardRemovalRepository(db),
        env: env,
        logger: logger,
      ),
      forwards: ForwardCase(
        forwardEdges,
        _UnusedForwardAttribution(),
        helpOffers,
        inbox,
        CapabilityEvidenceRepository(db),
        beacons,
        blocks,
        _UnusedPersonVisibility(),
        guard,
        attentionIntents: intents,
        attention: attention,
        env: env,
        logger: logger,
      ),
      offers: HelpOfferCase(
        helpOffers,
        beacons,
        commitments,
        inbox,
        CapabilityCase(
          PersonCapabilityEventRepository(db),
          env: env,
          logger: logger,
        ),
        guard,
        roomRepository: room,
        attentionIntents: intents,
        attention: attention,
        attentionSystemSettlement: settlement,
        env: env,
        logger: logger,
      ),
      coordination: CoordinationCase(
        beacons,
        helpOffers,
        CoordinationRepository(
          db,
          DriftUserProfileBatchLookup(db, UserAvailabilityRepository(db)),
          VoteUserFriendshipLookup(db),
          room,
        ),
        room,
        blocks,
        commitments,
        CommitmentQueryCase(commitments, helpOffers, env: env, logger: logger),
        BeaconHierarchyRepository(db),
        attentionIntents: intents,
        attention: attention,
        attentionSystemSettlement: settlement,
        guard: guard,
        env: env,
        logger: logger,
      ),
    );
  }

  final HelpOfferCase offers;
  final CoordinationCase coordination;
  final ForwardCase forwards;
  final ForwardRemovalCase removals;
  final ForwardEdgeRepository forwardEdges;
  final UserBlockRepository blocks;
}

final class _UnusedInviteGenealogy extends Fake
    implements InviteGenealogyRepositoryPort {}

final class _UnusedForwardAttribution extends Fake
    implements ForwardAttributionRepositoryPort {}

final class _UnusedPersonVisibility extends Fake
    implements PersonVisibilityRepositoryPort {}

/// Writes the rows behind the cases.
final class _Seeder {
  _Seeder(this._writer);

  final Connection _writer;
  int _ids = 0;

  Future<Result> _run(String sql, Map<String, Object?> parameters) =>
      _writer.execute(Sql.named(sql), parameters: parameters);

  TypedValue<DateTime> _time(DateTime? at) => TypedValue(
    Type.timestampTz,
    // Before every window, for rows that only give access.
    at ?? DateTime.timestamp().subtract(const Duration(days: 2)),
  );

  Future<void> person(String id) => _run(
    '''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, 'pk-' || @id::text)
''',
    {'id': id},
  );

  Future<void> people() async {
    for (final id in [_viewer, _chainMember, ..._visible, _stranger]) {
      await person(id);
    }
    for (final (blocker, blocked) in [
      (_blocksViewer, _viewer),
      (_viewer, _blockedByViewer),
    ]) {
      await _run(
        '''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@blocker, @blocked, @blocked)
''',
        {'blocker': blocker, 'blocked': blocked},
      );
    }
  }

  Future<void> countingStubs() async {
    await _writer.execute(
      'CREATE TABLE public._caf_visible (peer_id text PRIMARY KEY)',
    );
    await makeVisible(_visible);
    await _writer.execute('CREATE SEQUENCE public._caf_visibility_calls');
    await _writer.execute('CREATE SEQUENCE public._caf_involvement_calls');
    await _writer.execute('''
ALTER FUNCTION public.person_visible_peers_symmetric(text, text)
  RENAME TO _caf_symmetric_impl
''');
    await _writer.execute(r'''
CREATE FUNCTION public.person_visible_peers_symmetric(viewer_id text, ctx text)
RETURNS TABLE(peer_id text) LANGUAGE plpgsql STABLE AS $$
BEGIN
  PERFORM nextval('public._caf_visibility_calls');
  RETURN QUERY SELECT v.peer_id FROM public._caf_visible v;
END;
$$
''');
    await _writer.execute('''
ALTER FUNCTION public.beacon_can_read_involvement(text, text)
  RENAME TO _caf_involvement_impl
''');
    await _writer.execute(r'''
CREATE FUNCTION public.beacon_can_read_involvement(
  p_beacon_id text, p_viewer_id text
) RETURNS boolean LANGUAGE plpgsql STABLE COST 1000 AS $$
BEGIN
  PERFORM nextval('public._caf_involvement_calls');
  RETURN public._caf_involvement_impl(p_beacon_id, p_viewer_id);
END;
$$
''');
  }

  Future<void> resetCalls() async {
    for (final name in ['visibility', 'involvement']) {
      await _writer.execute(
        "SELECT setval('public._caf_${name}_calls', 1, false)",
      );
    }
  }

  Future<int> calls(String name) async =>
      (await _writer.execute(
            'SELECT CASE WHEN is_called THEN last_value ELSE 0 END '
            'FROM public._caf_${name}_calls',
          )).single.single!
          as int;

  Future<void> makeVisible(List<String> people) => _run(
    'INSERT INTO public._caf_visible SELECT unnest(@ids::text[])',
    {'ids': TypedValue(Type.textArray, people)},
  );

  Future<String> beacon({
    String author = _author,
    bool post = false,
    bool discoverable = false,
    String? parent,
  }) async {
    final id = 'Bcaf${_ids++}';
    await _run(
      '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable,
   published_at, expires_at, parent_beacon_id)
VALUES (@id, @author, @title, '', @kind, 0, @discoverable,
        now() - interval '2 days',
        now() + @expiresIn::text::interval, @parent)
''',
      {
        'id': id,
        'author': author,
        'title': post ? '' : 'Activity',
        'kind': post ? 1 : 0,
        'expiresIn': post ? '1 day' : null,
        'discoverable': discoverable,
        'parent': parent,
      },
    );
    return id;
  }

  /// A Request of [_author] that was forwarded, before every window, to the
  /// viewer and to [_chainMember].
  Future<String> sharedRequest() async {
    final id = await beacon();
    await forward(id, _author, _viewer);
    await forward(id, _author, _chainMember);
    return id;
  }

  /// Requests of [author], each with a forward and an offer made at [at].
  Future<List<String>> busyRequests(
    int count,
    String author,
    DateTime at,
  ) async {
    final ids = [for (var i = 0; i < count; i++) 'Bcafbatch$i'];
    final values = {
      'ids': TypedValue(Type.textArray, ids),
      'at': _time(at),
    };
    await _run(
      '''
INSERT INTO public.beacon
  (id, user_id, title, description, status, is_discoverable, published_at)
SELECT id, @author, 'Activity', '', 0, false, now() - interval '2 days'
FROM unnest(@ids::text[]) AS id
''',
      {'ids': values['ids'], 'author': author},
    );
    await _run('''
INSERT INTO public.beacon_forward_edge
  (beacon_id, sender_id, recipient_id, created_at)
SELECT id, '$_sender', '$_bystander', @at FROM unnest(@ids::text[]) AS id
''', values);
    await _run(
      '''
INSERT INTO public.beacon_help_offer (beacon_id, user_id)
SELECT id, '$_helper' FROM unnest(@ids::text[]) AS id
''',
      {'ids': values['ids']},
    );
    await _run('''
INSERT INTO public.beacon_commitment_event
  (id, beacon_id, user_id, actor_user_id, kind, created_at)
SELECT 'C' || id, id, '$_helper', '$_helper', 0, @at
FROM unnest(@ids::text[]) AS id
''', values);
    return ids;
  }

  /// A forward made at [at], or before every window. Returns its id.
  Future<String> forward(
    String beaconId,
    String sender,
    String recipient, {
    DateTime? at,
    bool cancelled = false,
  }) async {
    final id = 'Fcaf${_ids++}';
    await _run(
      '''
INSERT INTO public.beacon_forward_edge
  (id, beacon_id, sender_id, recipient_id, created_at, cancelled_at)
VALUES (@id, @beacon, @sender, @recipient, @at,
        CASE WHEN @cancelled::boolean THEN now() END)
''',
      {
        'id': id,
        'beacon': beaconId,
        'sender': sender,
        'recipient': recipient,
        'at': _time(at),
        'cancelled': cancelled,
      },
    );
    return id;
  }

  /// One forward of [sender] in each of the [count] slots before [now], each
  /// to a person of its own.
  Future<void> forwardsInSlots(
    String beaconId,
    String sender,
    DateTime now,
    int count,
  ) async {
    await _run(
      '''
INSERT INTO public."user" (id, display_name, public_key)
SELECT 'Ucafcrowd' || i, 'Crowd', 'pk-Ucafcrowd' || i
FROM generate_series(1, @count::int) AS i
''',
      {'count': count},
    );
    await _run(
      '''
INSERT INTO public.beacon_forward_edge
  (beacon_id, sender_id, recipient_id, created_at)
SELECT @beacon, @sender, 'Ucafcrowd' || ago,
       @now::timestamptz - ago * interval '15 minutes' + interval '1 minute'
FROM generate_series(1, @count::int) AS ago
''',
      {
        'beacon': beaconId,
        'sender': sender,
        'now': _time(now),
        'count': count,
      },
    );
  }

  Future<void> offerRow(
    String beaconId,
    String person, {
    int status = 0,
    bool backup = false,
  }) => _run(
    '''
INSERT INTO public.beacon_help_offer
  (beacon_id, user_id, status, offer_kind, created_at, updated_at)
VALUES (@beacon, @person, @status, @kind, now(), now())
''',
    {
      'beacon': beaconId,
      'person': person,
      'status': status,
      'kind': backup ? 1 : 0,
    },
  );

  Future<void> commitment(
    String beaconId,
    String person,
    DateTime? at, {
    CommitmentEventKind kind = _offered,
  }) => _run(
    '''
INSERT INTO public.beacon_commitment_event
  (id, beacon_id, user_id, actor_user_id, kind, created_at)
VALUES (@id, @beacon, @person, @person, @kind, @at)
''',
    {
      // Descending, so that the id never stands in for the sequence.
      'id': 'Ccaf${100000 - _ids++}',
      'beacon': beaconId,
      'person': person,
      'kind': kind.smallintValue,
      'at': _time(at),
    },
  );

  /// An offer made at [at], or before every window. Its own row is written now.
  Future<void> offer(
    String beaconId,
    String person, {
    DateTime? at,
    int status = 0,
    bool backup = false,
  }) async {
    await offerRow(beaconId, person, status: status, backup: backup);
    await commitment(beaconId, person, at);
  }

  /// An offer that [person] withdrew or that the author declined.
  Future<void> endedOffer(
    String beaconId,
    String person, {
    required String by,
  }) async {
    await offer(beaconId, person, status: 1);
    if (by == person) return;
    await _admissionEvent(beaconId, person, by: by, action: 2);
  }

  Future<void> admission(
    String beaconId,
    String person, {
    required String by,
    required DateTime at,
  }) async {
    await participant(beaconId, person);
    await _admissionEvent(beaconId, person, by: by, action: 1, at: at);
  }

  Future<void> _admissionEvent(
    String beaconId,
    String person, {
    required String by,
    required int action,
    DateTime? at,
  }) => _run(
    '''
INSERT INTO public.beacon_help_offer_admission_event
  (id, beacon_id, offer_user_id, actor_user_id, action, reason, created_at)
VALUES (@id, @beacon, @person, @by, @action, @reason, @at)
''',
    {
      'id': 'Ecaf${_ids++}',
      'beacon': beaconId,
      'person': person,
      'by': by,
      'action': action,
      'reason': action == 2 ? 'Different help needed' : null,
      'at': _time(at),
    },
  );

  Future<void> answer(
    String beaconId,
    String person,
    String by,
    int responseType,
  ) => _run(
    '''
INSERT INTO public.beacon_help_offer_coordination
  (offer_beacon_id, offer_user_id, author_user_id, response_type)
VALUES (@beacon, @person, @by, @type)
''',
    {'beacon': beaconId, 'person': person, 'by': by, 'type': responseType},
  );

  Future<void> published(
    String beaconId,
    String actor,
    DateTime at, {
    int type = BeaconActivityEventTypeBits.beaconPublished,
  }) => _run(
    '''
INSERT INTO public.beacon_activity_event
  (beacon_id, visibility, type, actor_id, created_at)
VALUES (@beacon, ${BeaconActivityEventVisibilityBits.public}, @type, @actor, @at)
''',
    {'beacon': beaconId, 'type': type, 'actor': actor, 'at': _time(at)},
  );

  Future<void> participant(
    String beaconId,
    String person, {
    int role = BeaconParticipantRoleBits.helper,
    int access = RoomAccessBits.admitted,
  }) => _run(
    '''
INSERT INTO public.beacon_participant
  (beacon_id, user_id, role, status, room_access)
VALUES (@beacon, @person, @role, 1, @access)
ON CONFLICT (beacon_id, user_id) DO UPDATE SET room_access = EXCLUDED.room_access
''',
    {'beacon': beaconId, 'person': person, 'role': role, 'access': access},
  );

  Future<void> steward(String beaconId, String person) => _run(
    '''
INSERT INTO public.beacon_steward (beacon_id, user_id)
VALUES (@beacon, @person)
''',
    {'beacon': beaconId, 'person': person},
  );

  /// Moves what the real write paths stamped after [since], the start of the
  /// current slot, to [to], so that each step happens in a slot of its own.
  Future<void> moveNewRows(
    String beaconId, {
    required DateTime since,
    required DateTime to,
  }) async {
    for (final table in [
      'beacon_commitment_event',
      'beacon_help_offer_admission_event',
      'beacon_forward_edge',
    ]) {
      await _run(
        '''
UPDATE public.$table SET created_at = @to
WHERE beacon_id = @beacon AND created_at >= @since
''',
        {'beacon': beaconId, 'to': _time(to), 'since': _time(since)},
      );
    }
  }

  Future<Object?> _one(String sql, String beaconId, String person) async =>
      (await _run(sql, {'beacon': beaconId, 'person': person})).single.single;

  Future<Object?> inboxStatus(String person, String beaconId) => _one(
    'SELECT status FROM public.inbox_item '
    'WHERE beacon_id = @beacon AND user_id = @person',
    beaconId,
    person,
  );

  Future<Object?> offerStatus(String beaconId, String person) => _one(
    'SELECT status FROM public.beacon_help_offer '
    'WHERE beacon_id = @beacon AND user_id = @person',
    beaconId,
    person,
  );

  Future<Object?> offerMessage(String beaconId, String person) => _one(
    'SELECT message FROM public.beacon_help_offer '
    'WHERE beacon_id = @beacon AND user_id = @person',
    beaconId,
    person,
  );

  /// How many times [person] offered help.
  Future<Object?> offersMade(String beaconId, String person) => _one(
    'SELECT count(*)::int FROM public.beacon_commitment_event '
    'WHERE beacon_id = @beacon AND user_id = @person AND kind = 0',
    beaconId,
    person,
  );
}
