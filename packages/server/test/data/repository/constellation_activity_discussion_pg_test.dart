@Tags(['pg'])
@Timeout(Duration(minutes: 3))
library;

import 'package:drift_postgres/drift_postgres.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/consts/beacon_hierarchy_consts.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/consts/coordination_item_consts.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/beacon_room_repository.dart';

import '../../support/constellation_activity_bindings.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/query_counter.dart';

const _viewer = 'Ucadviewer';

/// Admitted to the room of every object whose viewer is under test, so gets
/// what the viewer may be refused.
const _member = 'Ucadmember';

// Visible to every reader.
const _author = 'Ucadauthor';
const _publisher = 'Ucadpublisher';
const _talker = 'Ucadtalker';
const _reactor = 'Ucadreactor';

// Visible, but with a block between them and the viewer.
const _blocksViewer = 'Ucadblocksviewer';
const _blockedByViewer = 'Ucadblockedbyviewer';

/// Outside the symmetric visible set, without a block.
const _stranger = 'Ucadstranger';

const _visible = [
  _author,
  _publisher,
  _talker,
  _reactor,
  _blocksViewer,
  _blockedByViewer,
];

const _live = Duration(seconds: 10);
const _replay = Duration(minutes: 15);

/// The smallest step of a Postgres timestamp.
const _instant = Duration(microseconds: 1);

/// What the viewer is to one Request or Post.
final class _Role {
  const _Role(
    this.label, {
    required this.granted,
    this.post = false,
    this.author = _author,
    this.viewerInParent = false,
    this.content = true,
    bool? admission,
    this.onField = true,
    this.relate,
  }) : admission = admission ?? granted;

  final String label;

  /// Whether the viewer may use the room.
  final bool granted;
  final bool post;
  final String author;

  /// The Request has a parent Request whose room admits the viewer.
  final bool viewerInParent;

  // Fixture checks: what the existing SQL access functions say.
  final bool content;
  final bool admission;

  /// False for a Post that is not on the viewer's Field, which shows no
  /// activity at all.
  final bool onField;
  final Future<void> Function(_Seeder seed, String id)? relate;
}

final _roles = <_Role>[
  const _Role('author', author: _viewer, granted: true),
  _Role(
    'steward',
    granted: true,
    relate: (s, id) => s.steward(id, _viewer),
  ),
  _Role(
    'admitted member',
    granted: true,
    relate: (s, id) => s.participant(id, _viewer),
  ),
  const _Role('content reader', viewerInParent: true, granted: false),
  _Role(
    'recipient of a forward who is not in the room',
    granted: false,
    relate: (s, id) => s.forward(id, _author, _viewer),
  ),
  for (final (label, access) in [
    ('removed member', RoomAccessBits.none),
    ('member who left', RoomAccessBits.left),
    ('muted participant', RoomAccessBits.muted),
    ('invited participant', RoomAccessBits.invited),
    ('participant who asked to join', RoomAccessBits.requested),
  ])
    _Role(
      '$label who still reads the content',
      viewerInParent: true,
      granted: false,
      relate: (s, id) => s.participant(id, _viewer, access: access),
    ),
  _Role(
    'participant with role = 1 only',
    granted: false,
    admission: true,
    relate: (s, id) => s.participant(
      id,
      _viewer,
      role: BeaconParticipantRoleBits.steward,
      access: RoomAccessBits.none,
    ),
  ),
  _Role(
    'admitted member blocked by the author',
    author: _blocksViewer,
    content: false,
    granted: false,
    relate: (s, id) => s.participant(id, _viewer),
  ),
  const _Role('Post author', post: true, author: _viewer, granted: true),
  _Role(
    'admitted Post member',
    post: true,
    granted: true,
    relate: (s, id) => s.addressee(id, _viewer),
  ),
  _Role(
    'Post steward who is not a member',
    post: true,
    granted: false,
    admission: true,
    onField: false,
    relate: (s, id) => s.steward(id, _viewer),
  ),
];

Future<void> main() async {
  await _activityReadTests();
  await _reactionIndexMigrationTests();
}

/// Visibility is stubbed (`person_visible_peers_symmetric` returns a fixed
/// list), so the suite needs no MeritRank. Both that function and
/// `beacon_effective_admission` count their calls in a sequence.
Future<void> _activityReadTests() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_ACTIVITY_DISCUSSION_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_activity_discussion',
  );
  final pgSkip = await pgSkipReason(target);

  group('discussion activity', skip: pgSkip, () {
    late DisposablePgWriterSession session;
    late TenturaDb db;
    late QueryCounter counter;
    late _Seeder seed;
    late BeaconRoomRepository room;
    late ReadActivity activity;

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
      room = BeaconRoomRepository(db);
      activity = await bindActivityRepository(db);
      await seed.people();
      await seed.countingStubs();
    });

    tearDownAll(() => tearDownDisposablePgWriter(session: session, drift: db));

    Future<List<ActivityRow>> read(
      Iterable<String> ids, {
      String viewer = _viewer,
      bool replay = true,
    }) async {
      await session.writer.execute(
        'DELETE FROM public.person_visible_set_cache',
      );
      return activity(viewer: viewer, ids: ids, replay: replay);
    }

    /// Start of the current slot by the database clock. At least five seconds
    /// of the slot are left, so that a read made next still falls into it.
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

    /// A moment in the slot that started [ago] slots before [now].
    DateTime within(DateTime now, int ago) =>
        now.subtract(_replay * ago).add(const Duration(minutes: 2));

    /// A row in the slot that started [ago] slots before [now].
    ActivityRow row(String person, String id, DateTime now, int ago) =>
        (person, id, now.subtract(_replay * ago));

    group('who gets messages and reactions', () {
      /// A publication, a message and a reaction on it, by three visible
      /// people, none of whom is the viewer.
      Future<(String, {ActivityRow open, List<ActivityRow> discussion})> seeded(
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
          parent: parent,
        );
        await seed.member(id, _member, post: role.post);
        await role.relate?.call(seed, id);
        await seed.event(id, _publisher, within(now, 2));
        final message = await seed.message(id, _talker, at: within(now, 4));
        await seed.reaction(message, _reactor, at: within(now, 3));
        expect(
          await seed.access(id, _viewer),
          (content: role.content, admission: role.admission),
          reason: 'fixture: ${role.label}',
        );
        return (
          id,
          open: row(_publisher, id, now, 2),
          discussion: [row(_reactor, id, now, 3), row(_talker, id, now, 4)],
        );
      }

      for (final role in _roles) {
        final outcome = role.granted
            ? 'the message author and the person who reacted'
            : 'neither the message author nor the person who reacted';
        test('${role.label}: $outcome', () async {
          final now = await currentSlot(_replay);
          final (id, :open, :discussion) = await seeded(role, now);
          expect(
            await read([id], viewer: _member),
            [open, ...discussion],
            reason: 'a member of the room gets everything',
          );
          expect(await read([id]), [
            if (role.content && role.onField) open,
            if (role.granted) ...discussion,
          ]);
        });
      }

      test(
        'a member of a Post gets its messages until they leave it',
        () async {
          final now = await currentSlot(_replay);
          final id = await seed.beacon(post: true);
          for (final person in [_viewer, _member]) {
            await seed.addressee(id, person);
          }
          await seed.message(id, _talker, at: within(now, 3));
          final rows = [row(_talker, id, now, 3)];
          expect(await read([id]), rows);

          await seed.addressee(id, _viewer, access: RoomAccessBits.left);
          expect(await read([id]), isEmpty);
          expect(await read([id], viewer: _member), rows);
        },
      );

      test('one read decides about each object on its own', () async {
        final now = await currentSlot(_replay);
        final joined = await seed.beacon();
        await seed.participant(joined, _viewer);
        final parent = await seed.beacon();
        await seed.participant(parent, _viewer);
        final readOnly = await seed.beacon(parent: parent);
        for (final (id, offset) in [(joined, 0), (readOnly, 1)]) {
          final message = await seed.message(
            id,
            _talker,
            at: within(now, 8 + offset),
          );
          await seed.reaction(message, _reactor, at: within(now, 5 + offset));
          await seed.event(id, _publisher, within(now, 2 + offset));
        }
        expect(await read([readOnly, joined]), [
          row(_publisher, joined, now, 2),
          row(_publisher, readOnly, now, 3),
          row(_reactor, joined, now, 5),
          row(_talker, joined, now, 8),
        ]);
      });
    });

    group('only ordinary messages of the General discussion count', () {
      // Each case holds what the message is stored with.
      for (final (label, post)
          in <(String, Future<String> Function(_Seeder, String, DateTime))>[
            (
              'a Questions message',
              (s, id, at) async => s.message(
                id,
                _publisher,
                at: at,
                thread: await s.item(id, CoordinationItemKind.lobby),
              ),
            ),
            (
              'a message in the thread of an item',
              (s, id, at) async => s.message(
                id,
                _publisher,
                at: at,
                thread: await s.item(id, CoordinationItemKind.ask),
              ),
            ),
            (
              'a system message with an actor',
              (s, id, at) => s.message(
                id,
                _publisher,
                at: at,
                systemKind: BeaconRoomSystemMessageKind.statusChanged,
              ),
            ),
            (
              'a system message without an author',
              (s, id, at) => s.message(
                id,
                null,
                at: at,
                systemKind: BeaconRoomSystemMessageKind.closureStory,
              ),
            ),
            for (final (line, marker) in [
              ('joined', BeaconRoomSemanticMarker.participantJoined),
              ('left', BeaconRoomSemanticMarker.participantLeft),
              ('was removed', BeaconRoomSemanticMarker.participantRemoved),
            ])
              (
                'a line that somebody $line',
                (s, id, at) =>
                    s.message(id, _publisher, at: at, marker: marker),
              ),
          ]) {
        test('$label gives no row, nor does a reaction on it', () async {
          final now = await currentSlot(_replay);
          final id = await seed.beacon(author: _viewer);
          final excluded = await post(seed, id, within(now, 6));
          await seed.reaction(excluded, _reactor, at: within(now, 5));
          final ordinary = await seed.message(id, _talker, at: within(now, 4));
          await seed.reaction(ordinary, _reactor, at: within(now, 3));
          expect(await read([id]), [
            row(_reactor, id, now, 3),
            row(_talker, id, now, 4),
          ]);
        });
      }

      test('a poll and a baton are messages of their author', () async {
        final now = await currentSlot(_replay);
        final id = await seed.beacon(author: _viewer);
        final poll = await seed.message(
          id,
          _talker,
          at: within(now, 6),
          marker: BeaconRoomSemanticMarker.poll,
        );
        final baton = await seed.message(
          id,
          _publisher,
          at: within(now, 5),
          marker: BeaconRoomSemanticMarker.baton,
        );
        await seed.reaction(poll, _reactor, at: within(now, 4));
        await seed.reaction(baton, _reactor, at: within(now, 3));
        expect(await read([id]), [
          row(_reactor, id, now, 3),
          row(_reactor, id, now, 4),
          row(_publisher, id, now, 5),
          row(_talker, id, now, 6),
        ]);
      });
    });

    group('slots and windows', () {
      for (final (name, length) in [('live', _live), ('replayed', _replay)]) {
        final replay = length == _replay;

        test('a $name message is in the slot it was written in, also after an '
            'edit', () async {
          final id = await seed.beacon(author: _viewer);
          final now = await currentSlot(length);
          final slot = now.subtract(length * 3);
          final message = await seed.message(
            id,
            _talker,
            at: slot.add(length * 0.7),
          );
          expect(await read([id], replay: replay), [(_talker, id, slot)]);

          await room.updateMessage(
            messageId: message,
            newBody: 'Edited',
            mentions: const [],
            mentionSpans: const [],
          );
          expect(await seed.isEdited(message), isTrue, reason: 'fixture');
          expect(await read([id], replay: replay), [(_talker, id, slot)]);
        });

        for (final reacts in [false, true]) {
          final source = reacts ? 'reactions' : 'messages';
          test('$name $source count from the first instant of the oldest '
              'slot', () async {
            final inside = await seed.beacon(author: _viewer);
            final outside = await seed.beacon(author: _viewer);
            final old = {
              for (final id in [inside, outside])
                id: await seed.message(id, _talker),
            };
            // The current slot has begun already, so the one that began a
            // whole span before it is too old.
            final slots = replay ? 95 : 5;
            final oldest = (await currentSlot(length)).subtract(length * slots);
            for (final (id, at) in [
              (inside, oldest),
              (outside, oldest.subtract(_instant)),
            ]) {
              if (reacts) {
                await seed.reaction(old[id]!, _reactor, at: at);
              } else {
                await seed.message(id, _reactor, at: at);
              }
            }
            expect(await read([inside, outside], replay: replay), [
              (_reactor, inside, oldest),
            ]);
          });
        }

        test('a $name reaction on a message older than a day is in the slot of '
            'the reaction', () async {
          final id = await seed.beacon(author: _viewer);
          final now = await currentSlot(length);
          final message = await seed.message(
            id,
            _talker,
            at: now.subtract(const Duration(hours: 40)),
          );
          final slot = now.subtract(length * 2);
          await seed.reaction(message, _reactor, at: slot.add(length * 0.5));
          expect(await read([id], replay: replay), [(_reactor, id, slot)]);
        });
      }

      test('what people send now is returned live', () async {
        final id = await seed.beacon(author: _viewer);
        for (final person in [_talker, _reactor]) {
          await seed.participant(id, person);
        }
        final now = await currentSlot(_live);
        final message = await room.insertRoomMessage(
          beaconId: id,
          authorId: _talker,
          body: 'Hello',
        );
        await room.toggleReaction(
          messageId: message.id,
          userId: _reactor,
          emoji: '👍',
        );
        expect(
          await read([id], replay: false),
          unorderedEquals([(_talker, id, now), (_reactor, id, now)]),
        );
      });

      test('messages, reactions and a status change of one person in one slot '
          'give one row, in two slots two, newest first', () async {
        final now = await currentSlot(_replay);
        final together = await seed.beacon(author: _viewer);
        final apart = await seed.beacon(author: _viewer);
        final slot = now.subtract(_replay * 3);
        DateTime minute(int n) => slot.add(Duration(minutes: n));

        final targets = [
          for (var i = 0; i < 2; i++) await seed.message(together, _author),
        ];
        await seed.message(together, _talker, at: minute(1));
        await seed.message(together, _talker, at: minute(2));
        await seed.reaction(targets[0], _talker, at: minute(3));
        await seed.reaction(targets[0], _talker, at: minute(4), emoji: '🎉');
        await seed.reaction(targets[1], _talker, at: minute(5));
        await seed.statusChanged(together, _talker, minute(6));
        expect(await read([together]), [(_talker, together, slot)]);

        final target = await seed.message(apart, _author);
        await seed.message(apart, _talker, at: within(now, 5));
        await seed.reaction(target, _talker, at: within(now, 5));
        await seed.message(apart, _talker, at: within(now, 3));
        await seed.statusChanged(apart, _talker, within(now, 3));
        expect(await read([apart]), [
          row(_talker, apart, now, 3),
          row(_talker, apart, now, 5),
        ]);
      });
    });

    group('whose messages and reactions are shown', () {
      test(
        "the viewer's own, and a reaction on the viewer's message",
        () async {
          final now = await currentSlot(_replay);
          final id = await seed.beacon();
          await seed.participant(id, _viewer);
          final own = await seed.message(id, _viewer, at: within(now, 6));
          final other = await seed.message(id, _talker, at: within(now, 5));
          await seed.reaction(other, _viewer, at: within(now, 4));
          await seed.reaction(own, _reactor, at: within(now, 3));
          expect(await read([id]), [
            row(_reactor, id, now, 3),
            row(_viewer, id, now, 4),
            row(_talker, id, now, 5),
            row(_viewer, id, now, 6),
          ]);
        },
      );

      test('a person outside the visible set is not shown, but a visible '
          "person's reaction on their message is", () async {
        final now = await currentSlot(_replay);
        final id = await seed.beacon(author: _viewer);
        final unseen = await seed.message(id, _stranger, at: within(now, 6));
        final seen = await seed.message(id, _talker, at: within(now, 5));
        await seed.reaction(seen, _stranger, at: within(now, 4));
        await seed.reaction(unseen, _reactor, at: within(now, 3));
        expect(await read([id]), [
          row(_reactor, id, now, 3),
          row(_talker, id, now, 5),
        ]);
      });

      for (final (label, blocked) in [
        ('who blocks the viewer', _blocksViewer),
        ('whom the viewer blocks', _blockedByViewer),
      ]) {
        test('no message of a person $label', () async {
          final now = await currentSlot(_replay);
          final id = await seed.beacon(author: _viewer);
          await seed.message(id, blocked, at: within(now, 4));
          await seed.message(id, _talker, at: within(now, 3));
          expect(await read([id]), [row(_talker, id, now, 3)]);
        });

        test("no visible person's reaction on a message of a person "
            '$label', () async {
          final now = await currentSlot(_replay);
          final id = await seed.beacon(author: _viewer);
          final hidden = await seed.message(id, blocked);
          final shown = await seed.message(id, _talker);
          await seed.reaction(hidden, _reactor, at: within(now, 4));
          await seed.reaction(shown, _reactor, at: within(now, 3));
          expect(await read([id]), [row(_reactor, id, now, 3)]);
        });

        test("no reaction of a person $label on a visible person's "
            'message', () async {
          final now = await currentSlot(_replay);
          final id = await seed.beacon(author: _viewer);
          final message = await seed.message(id, _talker, at: within(now, 5));
          await seed.reaction(message, blocked, at: within(now, 4));
          await seed.reaction(message, _reactor, at: within(now, 3));
          expect(await read([id]), [
            row(_reactor, id, now, 3),
            row(_talker, id, now, 5),
          ]);
        });
      }
    });

    test('a removed reaction is gone from the next read, its message '
        'stays', () async {
      final now = await currentSlot(_replay);
      final id = await seed.beacon(author: _viewer);
      await seed.participant(id, _reactor);
      final message = await seed.message(id, _talker, at: within(now, 4));
      Future<bool> toggle() => room.toggleReaction(
        messageId: message,
        userId: _reactor,
        emoji: '👍',
      );
      expect(await toggle(), isTrue, reason: 'added');
      expect(await read([id]), [
        row(_reactor, id, now, 0),
        row(_talker, id, now, 4),
      ]);
      expect(await toggle(), isFalse, reason: 'removed');
      expect(await read([id]), [row(_talker, id, now, 4)]);
    });

    group('objects that do not count for the viewer', () {
      Future<List<ActivityRow>> discuss(String id, DateTime now) async {
        final message = await seed.message(id, _talker, at: within(now, 4));
        await seed.reaction(message, _reactor, at: within(now, 3));
        return [row(_reactor, id, now, 3), row(_talker, id, now, 4)];
      }

      for (final (viewer, author) in [
        ('author', _viewer),
        ('admitted member', _author),
      ]) {
        Future<String> request({bool draft = false}) async {
          final id = await seed.beacon(author: author, draft: draft);
          if (author != _viewer) await seed.participant(id, _viewer);
          return id;
        }

        for (final (label, change)
            in <(String, Future<void> Function(_Seeder, String))>[
              ('mutes', (s, id) => s.mute(id)),
              ('hides from their Field', (s, id) => s.hide(id)),
            ]) {
          test('a Request that its $viewer $label gives no more rows, another '
              'one still does', () async {
            final now = await currentSlot(_replay);
            final [changed, kept] = [await request(), await request()];
            final changedRows = await discuss(changed, now);
            final keptRows = await discuss(kept, now);
            expect(
              await read([changed, kept]),
              unorderedEquals([...changedRows, ...keptRows]),
            );
            await change(seed, changed);
            expect(await read([changed, kept]), keptRows);
          });
        }

        test('a draft and a Request that was not asked about give no rows to '
            'their $viewer', () async {
          final now = await currentSlot(_replay);
          final draft = await request(draft: true);
          final unasked = await request();
          final asked = await request();
          for (final id in [draft, unasked]) {
            await discuss(id, now);
          }
          expect(await read([draft, asked]), isEmpty, reason: 'still quiet');
          final rows = await discuss(asked, now);
          expect(await read([draft, asked]), rows);
        });
      }
    });

    group('the work of one read', () {
      Future<({List<ActivityRow> rows, int visibility, int room})> measure(
        Iterable<String> ids,
      ) async {
        await seed.resetCalls();
        final rows = await read(ids);
        return (
          rows: rows,
          visibility: await seed.calls('visibility'),
          room: await seed.calls('room'),
        );
      }

      test('100 messages and their reactions in one object ask once about the '
          'room', () async {
        final now = await currentSlot(_replay);
        final id = await seed.beacon();
        await seed.participant(id, _viewer);
        const people = [_talker, _publisher, _author];
        final expected = <ActivityRow>{};
        for (var i = 0; i < 100; i++) {
          final (person, ago) = (people[i % 3], 1 + i % 40);
          final message = await seed.message(id, person, at: within(now, ago));
          expected.add(row(person, id, now, ago));
          if (i.isEven) {
            await seed.reaction(message, _reactor, at: within(now, ago));
            expected.add(row(_reactor, id, now, ago));
          }
        }
        final result = await measure([id]);
        expect(result.rows, unorderedEquals(expected));
        expect(result.room, 1);
        expect(result.visibility, 1);
      });

      test('the room is asked about only for objects with a message or a '
          'reaction that counts', () async {
        final now = await currentSlot(_replay);
        final quiet = [
          for (var i = 0; i < 5; i++) await seed.beacon(author: _viewer),
        ];
        final [published, old, system, joined, questions] = quiet;
        await seed.event(published, _publisher, within(now, 2));
        await seed.reaction(await seed.message(old, _talker), _reactor);
        await seed.message(
          system,
          _talker,
          at: within(now, 3),
          systemKind: BeaconRoomSystemMessageKind.statusChanged,
        );
        await seed.message(
          joined,
          _talker,
          at: within(now, 3),
          marker: BeaconRoomSemanticMarker.participantJoined,
        );
        await seed.message(
          questions,
          _talker,
          at: within(now, 3),
          thread: await seed.item(questions, CoordinationItemKind.lobby),
        );
        final before = await measure(quiet);
        expect(before.rows, [row(_publisher, published, now, 2)]);
        expect(before.room, 0);
        final nothing = await measure(quiet.skip(1));
        expect(nothing.rows, isEmpty);
        expect(nothing.room, 0);
        expect(nothing.visibility, 0);

        final written = await seed.beacon(author: _viewer);
        await seed.message(written, _talker, at: within(now, 4));
        final reacted = await seed.beacon(author: _viewer);
        final target = await seed.message(reacted, _talker);
        await seed.reaction(target, _reactor, at: within(now, 5));
        final after = await measure([...quiet, written, reacted]);
        expect(after.rows, [
          row(_publisher, published, now, 2),
          row(_talker, written, now, 4),
          row(_reactor, reacted, now, 5),
        ]);
        expect(after.room, 2);
        expect(after.visibility, 1);
      });

      // The counter also sees BEGIN and COMMIT. One statement needs neither.
      test('one statement reads the messages and reactions of 1 id and of 400 '
          'ids', () async {
        final now = await currentSlot(_replay);
        final batch = await seed.busyRequests(400, _viewer, within(now, 3));
        for (final ids in [
          [batch.first],
          batch,
        ]) {
          await seed.resetCalls();
          counter.reset();
          final rows = await read(ids);
          expect(counter.count, 1, reason: '${ids.length} ids');
          expect(
            rows,
            unorderedEquals([
              for (final id in ids)
                for (final person in [_talker, _reactor])
                  row(person, id, now, 3),
            ]),
          );
          expect(await seed.calls('room'), ids.length);
          expect(await seed.calls('visibility'), 1);
        }
      });
    });
  });
}

/// An index on reactions whose first key is their time.
final _reactionTimeIndex = RegExp(
  r'CREATE\s+INDEX\b[^;]*?\bON\s+(ONLY\s+)?(public\.)?'
  r'"?beacon_room_message_reaction"?\s*(USING\s+btree\s*)?\(\s*"?created_at\b',
  caseSensitive: false,
);

Future<void> _reactionIndexMigrationTests() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_REACTION_TIME_INDEX_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_reaction_time_index',
  );
  final pgSkip = await pgSkipReason(target);

  group('upgrading a database with reactions', skip: pgSkip, () {
    // The registry says which version adds the index, so that migrations
    // added later change nothing here. Until one does, the head is upgraded.
    final registry = migrationsForTesting;
    final position = registry.indexWhere(
      (migration) => migration.statements.any(_reactionTimeIndex.hasMatch),
    );
    final previous =
        registry[position < 0 ? registry.length - 1 : position - 1].version;
    final upgraded =
        registry[position < 0 ? registry.length - 1 : position].version;

    late DisposablePgWriterSession session;

    setUpAll(() async {
      session = await setUpDisposablePgWriter(
        target: target,
        createPgmer2Extension: true,
        lastInclusiveVersion: previous,
      );
    });
    tearDownAll(() => tearDownDisposablePgWriter(session: session));

    /// Whether each plain index led by the time of a reaction can be used.
    Future<List<bool>> indexes() async => [
      for (final row in await session.writer.execute('''
SELECT i.indisvalid AND i.indisready
FROM pg_index i
JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = i.indkey[0]
WHERE i.indrelid = 'public.beacon_room_message_reaction'::regclass
  AND a.attname = 'created_at' AND i.indpred IS NULL
'''))
        row.single! as bool,
    ];

    Future<List<List<Object?>>> rows(String sql) async => [
      for (final row in await session.writer.execute(sql)) [...row],
    ];
    Future<List<List<Object?>>> reactions() => rows(
      'SELECT * FROM public.beacon_room_message_reaction ORDER BY id',
    );
    Future<List<List<Object?>>> columns() => rows('''
SELECT column_name, data_type, is_nullable, column_default, ordinal_position
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'beacon_room_message_reaction'
ORDER BY ordinal_position
''');

    test('indexes them by time and changes neither rows nor columns', () async {
      final seed = _Seeder(session.writer);
      for (final person in [_author, _reactor]) {
        await seed.person(person);
      }
      final message = await seed.message(await seed.beacon(), _author);
      await seed.reaction(message, _reactor);
      await seed.reaction(message, _author, at: DateTime.utc(2026, 1, 2));
      final rowsBefore = await reactions();
      final columnsBefore = await columns();
      expect(rowsBefore, hasLength(2));
      expect(await indexes(), isEmpty, reason: 'not there before the upgrade');

      await migrateDbSchemaThrough(session.writer, upgraded);

      expect(await indexes(), [true], reason: 'one valid index after it');
      expect(await reactions(), rowsBefore);
      expect(await columns(), columnsBefore);
    });
  });
}

/// Writes the rows behind the cases.
final class _Seeder {
  _Seeder(this._writer);

  final Connection _writer;
  int _ids = 0;

  Future<Result> _run(String sql, Map<String, Object?> parameters) =>
      _writer.execute(Sql.named(sql), parameters: parameters);

  TypedValue<DateTime> _time(DateTime? at) => TypedValue(
    Type.timestampTz,
    // Before every window.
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
    for (final id in [_viewer, _member, ..._visible, _stranger]) {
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
      'CREATE TABLE public._cad_visible (peer_id text PRIMARY KEY)',
    );
    await _run(
      'INSERT INTO public._cad_visible SELECT unnest(@ids::text[])',
      {'ids': TypedValue(Type.textArray, _visible)},
    );
    await _writer.execute('CREATE SEQUENCE public._cad_visibility_calls');
    await _writer.execute('CREATE SEQUENCE public._cad_room_calls');
    await _writer.execute('''
ALTER FUNCTION public.person_visible_peers_symmetric(text, text)
  RENAME TO _cad_symmetric_impl
''');
    await _writer.execute(r'''
CREATE FUNCTION public.person_visible_peers_symmetric(viewer_id text, ctx text)
RETURNS TABLE(peer_id text) LANGUAGE plpgsql STABLE AS $$
BEGIN
  PERFORM nextval('public._cad_visibility_calls');
  RETURN QUERY SELECT v.peer_id FROM public._cad_visible v;
END;
$$
''');
    await _writer.execute('''
ALTER FUNCTION public.beacon_effective_admission(text, text)
  RENAME TO _cad_admission_impl
''');
    await _writer.execute(r'''
CREATE FUNCTION public.beacon_effective_admission(
  p_beacon_id text, p_viewer_id text
) RETURNS boolean LANGUAGE plpgsql STABLE COST 1000 AS $$
BEGIN
  PERFORM nextval('public._cad_room_calls');
  RETURN public._cad_admission_impl(p_beacon_id, p_viewer_id);
END;
$$
''');
  }

  Future<void> resetCalls() async {
    for (final name in ['visibility', 'room']) {
      await _writer.execute(
        "SELECT setval('public._cad_${name}_calls', 1, false)",
      );
    }
  }

  Future<int> calls(String name) async =>
      (await _writer.execute(
            'SELECT CASE WHEN is_called THEN last_value ELSE 0 END '
            'FROM public._cad_${name}_calls',
          )).single.single!
          as int;

  /// What the existing access functions say about [viewer].
  Future<({bool content, bool admission})> access(
    String id,
    String viewer,
  ) async {
    final row = (await _run(
      '''
SELECT EXISTS (SELECT 1 FROM public.beacon_readable_ids(@viewer, ARRAY[@id])),
       public.beacon_effective_admission(@id, @viewer)
''',
      {
        'id': TypedValue(Type.text, id),
        'viewer': TypedValue(Type.text, viewer),
      },
    )).single;
    return (content: row[0]! as bool, admission: row[1]! as bool);
  }

  Future<String> beacon({
    String author = _author,
    bool post = false,
    bool draft = false,
    String? parent,
  }) async {
    final id = 'Bcad${_ids++}';
    await _run(
      '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable,
   published_at, expires_at, parent_beacon_id)
VALUES (@id, @author, @title, '', @kind, @status, false,
        CASE WHEN @published::boolean THEN now() - interval '3 days' END,
        now() + @expiresIn::text::interval, @parent)
''',
      {
        'id': id,
        'author': author,
        'title': post ? '' : 'Activity',
        'kind': post ? 1 : 0,
        'status': draft ? 3 : 0,
        'published': !draft,
        'expiresIn': post ? '1 day' : null,
        'parent': parent,
      },
    );
    return id;
  }

  /// Requests of [author], each with a message and a reaction made at [at].
  Future<List<String>> busyRequests(
    int count,
    String author,
    DateTime at,
  ) async {
    final ids = [for (var i = 0; i < count; i++) 'Bcadbatch$i'];
    final values = {
      'ids': TypedValue(Type.textArray, ids),
      'at': _time(at),
    };
    await _run(
      '''
INSERT INTO public.beacon
  (id, user_id, title, description, status, is_discoverable, published_at)
SELECT id, @author, 'Activity', '', 0, false, now() - interval '3 days'
FROM unnest(@ids::text[]) AS id
''',
      {'ids': values['ids'], 'author': author},
    );
    await _run('''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body, created_at)
SELECT 'R' || id, id, '$_talker', 'Hello', @at FROM unnest(@ids::text[]) AS id
''', values);
    await _run('''
INSERT INTO public.beacon_room_message_reaction
  (id, message_id, user_id, emoji, created_at)
SELECT 'E' || id, 'R' || id, '$_reactor', '👍', @at
FROM unnest(@ids::text[]) AS id
''', values);
    return ids;
  }

  /// A message written at [at], or before every window. Returns its id.
  Future<String> message(
    String beaconId,
    String? author, {
    DateTime? at,
    String? thread,
    int? marker,
    int? systemKind,
  }) async {
    final id = 'Rcad${_ids++}';
    await _writer.runTx((tx) async {
      // Threads of items other than Questions are no longer written, but old
      // rows may exist.
      if (thread != null) {
        await tx.execute(
          "SELECT set_config('tentura.discussion_internal_fixture', "
          "'allow_non_general', true)",
        );
      }
      await tx.execute(
        Sql.named('''
INSERT INTO public.beacon_room_message
  (id, beacon_id, author_id, body, created_at, thread_item_id,
   semantic_marker, system_message_kind)
VALUES (@id, @beacon, @author, 'Hello', @at, @thread, @marker, @kind)
'''),
        parameters: {
          'id': id,
          'beacon': beaconId,
          'author': author,
          'at': _time(at),
          'thread': thread,
          'marker': marker,
          'kind': systemKind,
        },
      );
    });
    return id;
  }

  Future<bool> isEdited(String message) async =>
      (await _run(
            'SELECT edited_at IS NOT NULL FROM public.beacon_room_message '
            'WHERE id = @id',
            {'id': message},
          )).single.single!
          as bool;

  /// A reaction made at [at], or before every window.
  Future<void> reaction(
    String message,
    String person, {
    DateTime? at,
    String emoji = '👍',
  }) => _run(
    '''
INSERT INTO public.beacon_room_message_reaction
  (id, message_id, user_id, emoji, created_at)
VALUES (@id, @message, @person, @emoji, @at)
''',
    {
      'id': 'Ecad${_ids++}',
      'message': message,
      'person': person,
      'emoji': emoji,
      'at': _time(at),
    },
  );

  /// A coordination item, whose id is also the id of its thread.
  Future<String> item(String beaconId, CoordinationItemKind kind) async {
    final id = 'Icad${_ids++}';
    await _run(
      '''
INSERT INTO public.coordination_item
  (id, beacon_id, kind, status, title, body, creator_id, published,
   published_at, source, ordering)
VALUES (@id, @beacon, @kind, 0, 'Item', '', @creator, true, now(), 0, 0)
''',
      {
        'id': id,
        'beacon': beaconId,
        'kind': kind.smallintValue,
        'creator': _author,
      },
    );
    return id;
  }

  Future<void> event(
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

  Future<void> statusChanged(String beaconId, String actor, DateTime at) =>
      event(
        beaconId,
        actor,
        at,
        type: BeaconActivityEventTypeBits.beaconLifecycleChanged,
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

  Future<void> addressee(
    String beaconId,
    String person, {
    int access = RoomAccessBits.admitted,
  }) => participant(
    beaconId,
    person,
    role: BeaconParticipantRoleBits.addressee,
    access: access,
  );

  /// Admits [person] to the room, the way the kind of object needs it.
  Future<void> member(String beaconId, String person, {required bool post}) =>
      post ? addressee(beaconId, person) : participant(beaconId, person);

  Future<void> steward(String beaconId, String person) => _run(
    '''
INSERT INTO public.beacon_steward (beacon_id, user_id)
VALUES (@beacon, @person)
''',
    {'beacon': beaconId, 'person': person},
  );

  /// A forward from before every window, which only gives access.
  Future<void> forward(String beaconId, String sender, String recipient) =>
      _run(
        '''
INSERT INTO public.beacon_forward_edge
  (beacon_id, sender_id, recipient_id, created_at)
VALUES (@beacon, @sender, @recipient, @at)
''',
        {
          'beacon': beaconId,
          'sender': sender,
          'recipient': recipient,
          'at': _time(null),
        },
      );

  Future<void> hide(String id) => _run(
    '''
INSERT INTO public.field_hidden (viewer_id, target_kind, target_id)
VALUES (@viewer, 0, @id)
''',
    {'viewer': _viewer, 'id': id},
  );

  Future<void> mute(String id) => _run(
    '''
INSERT INTO public.notification_beacon_mute (account_id, beacon_id)
VALUES (@viewer, @id)
''',
    {'viewer': _viewer, 'id': id},
  );
}
