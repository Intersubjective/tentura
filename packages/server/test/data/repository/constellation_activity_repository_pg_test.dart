@Tags(['pg'])
@Timeout(Duration(minutes: 3))
library;

import 'package:drift_postgres/drift_postgres.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;

import '../../support/constellation_activity_bindings.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/query_counter.dart';

/// Has a live forward to most objects, so may read their involvement.
const _viewer = 'Ucarviewer';

/// Is a member of the parent Request only: content access, no involvement.
const _contentViewer = 'Ucarcontentviewer';

// Visible to both viewers.
const _author = 'Ucarauthor';
const _changer = 'Ucarchanger';
const _helper = 'Ucarhelper';
const _admitter = 'Ucaradmitter';

// Visible, but with a block between them and the viewer.
const _blocksViewer = 'Ucarblocksviewer';
const _blockedByViewer = 'Ucarblockedbyviewer';

// Outside the symmetric visible set.
const _bonded = 'Ucarbonded';
const _temporary = 'Ucartemporary';
const _trustedOnly = 'Ucartrustedonly';
const _trustsOnly = 'Ucartrustsonly';
const _stranger = 'Ucarstranger';

const _visible = [
  _author,
  _changer,
  _helper,
  _admitter,
  _blocksViewer,
  _blockedByViewer,
];

const _people = [
  _viewer,
  _contentViewer,
  ..._visible,
  _bonded,
  _temporary,
  _trustedOnly,
  _trustsOnly,
  _stranger,
];

const _published = BeaconActivityEventTypeBits.beaconPublished;
const _statusChanged = BeaconActivityEventTypeBits.beaconLifecycleChanged;

const _autoAdmit = 0;
const _accept = 1;
const _decline = 2;
const _remove = 3;

const _live = Duration(seconds: 10);
const _replay = Duration(minutes: 15);
const _tick = Duration(milliseconds: 100);

/// Visibility is stubbed (`person_visible_peers_symmetric` returns a fixed
/// list), so the suite needs no MeritRank. Both that function and
/// `beacon_can_read_involvement` count their calls in a sequence.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CONSTELLATION_ACTIVITY_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_constellation_activity',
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
    await seed.people();
    await seed.countingStubs();
  });

  setUp(
    () => session.writer.execute('DELETE FROM public.person_visible_set_cache'),
  );

  tearDownAll(() => tearDownDisposablePgWriter(session: session, drift: db));

  ReadActivity? bound;
  Future<List<ActivityRow>> read(
    Iterable<String> ids, {
    String viewer = _viewer,
    bool replay = true,
  }) async {
    final activity = bound ??= await bindActivityRepository(db);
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

  /// Fixture check: what the existing access rules say about [viewer].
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

  group('who, where and when', () {
    test(
      'one read gives the actor of a publication, the actor of a status '
      'change and the admitted helper, not the person who admitted',
      () async {
        final now = await currentSlot(_replay);
        final published = await seed.request();
        final changed = await seed.request();
        final joined = await seed.request();
        await seed.event(
          published,
          _author,
          now.subtract(_replay * 2).add(const Duration(minutes: 7)),
        );
        await seed.event(
          changed,
          _changer,
          now.subtract(_replay * 5).add(const Duration(minutes: 14)),
          type: _statusChanged,
        );
        await seed.admission(
          joined,
          _helper,
          now.subtract(_replay * 9).add(const Duration(minutes: 1)),
        );

        expect(
          await read([published, changed, joined]),
          unorderedEquals([
            (_author, published, now.subtract(_replay * 2)),
            (_changer, changed, now.subtract(_replay * 5)),
            (_helper, joined, now.subtract(_replay * 9)),
          ]),
        );
      },
    );

    test('only publications and status changes count among the activity events '
        'of a Request', () async {
      final now = await currentSlot(_replay);
      final expected = <ActivityRow>[];
      final ids = <String>[];
      for (final type in [
        BeaconActivityEventTypeBits.factPinned,
        _published,
        _statusChanged,
        BeaconActivityEventTypeBits.participantRemoved,
        BeaconActivityEventTypeBits.participantJoined,
      ]) {
        final id = await seed.request();
        ids.add(id);
        await seed.event(id, _author, now.subtract(_replay), type: type);
        if (type == _published || type == _statusChanged) {
          expected.add((_author, id, now.subtract(_replay)));
        }
      }
      expect(await read(ids), unorderedEquals(expected));
    });

    test(
      'an event without an actor or for the room only is left out',
      () async {
        final now = await currentSlot(_replay);
        for (final type in [_published, _statusChanged]) {
          final id = await seed.request();
          await seed.event(id, null, now.subtract(_replay * 2), type: type);
          await seed.event(
            id,
            _changer,
            now.subtract(_replay * 3),
            type: type,
            visibility: BeaconActivityEventVisibilityBits.room,
          );
          await seed.event(id, _author, now.subtract(_replay * 4), type: type);
          expect(await read([id]), [
            (_author, id, now.subtract(_replay * 4)),
          ], reason: 'type $type');
        }
      },
    );
  });

  group('admissions', () {
    test('are returned with involvement access, not with content access '
        'only', () async {
      final now = await currentSlot(_replay);
      final parent = await seed.request(forwardTo: null);
      await seed.participant(parent, _contentViewer);
      final id = await seed.request(parent: parent);
      await seed.admission(id, _helper, now.subtract(_replay * 2));
      await seed.event(id, _author, now.subtract(_replay * 3));
      // The admitted helper also did something everyone with access may see.
      final both = await seed.request(parent: parent);
      await seed.admission(both, _helper, now.subtract(_replay * 2));
      await seed.event(
        both,
        _helper,
        now.subtract(_replay * 2).add(const Duration(minutes: 3)),
        type: _statusChanged,
      );

      for (final beacon in [id, both]) {
        for (final viewer in [_viewer, _contentViewer]) {
          expect(
            await access(beacon, viewer),
            (content: true, involvement: viewer == _viewer),
            reason: 'fixture',
          );
        }
      }

      final open = [
        (_author, id, now.subtract(_replay * 3)),
        (_helper, both, now.subtract(_replay * 2)),
      ];
      expect(
        await read([id, both]),
        unorderedEquals([
          ...open,
          (_helper, id, now.subtract(_replay * 2)),
        ]),
      );
      expect(
        await read([id, both], viewer: _contentViewer),
        unorderedEquals(open),
      );
    });

    // Steps of one helper on one Request, in the order they are stored: the
    // action and how many slots ago it happened.
    for (final (label, steps, slot) in [
      ('an automatic admission counts', [(_autoAdmit, 4)], 4),
      ('an accepted offer counts', [(_accept, 4)], 4),
      ('a decline cancels it', [(_accept, 4), (_decline, 3)], null),
      ('a removal cancels it', [(_accept, 4), (_remove, 3)], null),
      (
        'a removal cancels an automatic admission',
        [(_autoAdmit, 4), (_remove, 3)],
        null,
      ),
      (
        'a decline stored later at the same time cancels it',
        [(_accept, 4), (_decline, 4)],
        null,
      ),
      (
        'a removal stored later at the same time cancels it',
        [(_accept, 4), (_remove, 4)],
        null,
      ),
      (
        'an admission stored after a removal at the same time counts',
        [(_accept, 6), (_remove, 4), (_accept, 4)],
        4,
      ),
      (
        'the order of storing decides against the clock',
        [(_accept, 3), (_remove, 4)],
        null,
      ),
      (
        'after accept, remove and accept only the last one counts',
        [(_accept, 8), (_remove, 6), (_accept, 4)],
        4,
      ),
      (
        'an old admission after a removal in the window does not count',
        [(_remove, 4), (_accept, 100)],
        null,
      ),
      ('one older than the window does not count', [(_accept, 100)], null),
    ]) {
      test('the latest decision about a helper is used: $label', () async {
        final now = await currentSlot(_replay);
        final id = await seed.request();
        await seed.event(id, _author, now.subtract(_replay * 2));
        for (final (action, ago) in steps) {
          // The helper stays admitted, so that only the decision excludes them.
          await seed.admission(
            id,
            _helper,
            now.subtract(_replay * ago).add(const Duration(minutes: 2)),
            action: action,
          );
        }
        expect(
          await read([id]),
          unorderedEquals([
            (_author, id, now.subtract(_replay * 2)),
            if (slot != null) (_helper, id, now.subtract(_replay * slot)),
          ]),
        );
      });
    }

    test('decisions about one helper do not touch another helper or '
        'Request', () async {
      final now = await currentSlot(_replay);
      final id = await seed.request();
      final otherId = await seed.request();
      await seed.admission(id, _helper, now.subtract(_replay * 5));
      await seed.admission(id, _changer, now.subtract(_replay * 4));
      await seed.admission(otherId, _helper, now.subtract(_replay * 3));
      await seed.admission(
        id,
        _helper,
        now.subtract(_replay * 2),
        action: _remove,
      );
      expect(
        await read([id, otherId]),
        unorderedEquals([
          (_changer, id, now.subtract(_replay * 4)),
          (_helper, otherId, now.subtract(_replay * 3)),
        ]),
      );
    });

    test(
      'a helper who is no longer admitted to the room is left out',
      () async {
        final now = await currentSlot(_replay);
        for (final access in [
          RoomAccessBits.none,
          RoomAccessBits.requested,
          RoomAccessBits.invited,
          RoomAccessBits.muted,
          RoomAccessBits.left,
        ]) {
          final id = await seed.request();
          await seed.event(id, _author, now.subtract(_replay * 2));
          await seed.admission(id, _helper, now.subtract(_replay * 3));
          await seed.participant(id, _helper, access: access);
          expect(await read([id]), [
            (_author, id, now.subtract(_replay * 2)),
          ], reason: 'room access $access');
        }
      },
    );
  });

  group('whose activity is shown', () {
    /// A status change and an admission of [person], and the control event of
    /// a visible person, each in its own slot.
    Future<(String, List<ActivityRow>, ActivityRow)> actsOnRequest(
      String person,
      DateTime now,
    ) async {
      final id = await seed.request();
      await seed.event(id, _author, now.subtract(_replay * 2));
      await seed.event(
        id,
        person,
        now.subtract(_replay * 3),
        type: _statusChanged,
      );
      await seed.admission(id, person, now.subtract(_replay * 4));
      return (
        id,
        [
          (person, id, now.subtract(_replay * 3)),
          (person, id, now.subtract(_replay * 4)),
        ],
        (_author, id, now.subtract(_replay * 2)),
      );
    }

    test('a visible person and the viewer are shown', () async {
      final now = await currentSlot(_replay);
      for (final person in [_changer, _viewer]) {
        final (id, own, control) = await actsOnRequest(person, now);
        expect(
          await read([id]),
          unorderedEquals([...own, control]),
          reason: person,
        );
      }
    });

    test('a person known through a private bond, a temporary forward or '
        'one-way trust only is not shown', () async {
      final now = await currentSlot(_replay);
      Future<Set<Object?>> peers(String function) async => {
        for (final row in await session.writer.execute(
          Sql.named('SELECT peer_id FROM public.$function(@viewer)'),
          parameters: {'viewer': _viewer},
        ))
          row.first,
      };
      await seed.bondAndTemporaryForward();
      expect(await peers('person_bond_peers'), contains(_bonded));
      expect(
        await peers('person_temporary_forward_peers'),
        contains(_temporary),
      );

      for (final person in [
        _bonded,
        _temporary,
        _trustedOnly,
        _trustsOnly,
        _stranger,
      ]) {
        final (id, _, control) = await actsOnRequest(person, now);
        expect(await read([id]), [control], reason: person);
      }
    });

    test('a block in either direction hides a person whom the visible set '
        'still holds', () async {
      final now = await currentSlot(_replay);
      for (final person in [_blocksViewer, _blockedByViewer]) {
        final (id, _, control) = await actsOnRequest(person, now);
        expect(await read([id]), [control], reason: person);
      }
    });

    test('a deleted account is not shown', () async {
      const deleted = 'Ucardeleted';
      final now = await currentSlot(_replay);
      await seed.person(deleted);
      await seed.makeVisible([deleted]);
      final (id, own, control) = await actsOnRequest(deleted, now);
      expect(await read([id]), unorderedEquals([...own, control]));

      await session.writer.execute(
        '''DELETE FROM public."user" WHERE id = '$deleted' ''',
      );
      expect(await read([id]), [control]);
    });

    test('a blocked and a visible person in one slot give the visible '
        'one', () async {
      final now = await currentSlot(_replay);
      final id = await seed.request();
      for (final (i, person) in [
        _blocksViewer,
        _author,
        _blockedByViewer,
        _stranger,
      ].indexed) {
        await seed.event(
          id,
          person,
          now.subtract(_replay).add(Duration(minutes: i)),
        );
      }
      expect(await read([id]), [(_author, id, now.subtract(_replay))]);
    });
  });

  test('objects that do not count for the viewer give nothing, although they '
      'hold events', () async {
    final now = await currentSlot(_replay);
    final labels = <String, String>{
      'own draft': await seed.request(author: _viewer, status: 3),
      'own unpublished': await seed.request(author: _viewer, published: false),
      'own deleted': await seed.request(author: _viewer, status: 2),
      'hidden': await seed.request(),
      'rejected': await seed.request(),
      'muted': await seed.request(),
      'muted for a while': await seed.request(),
      'author blocks the viewer': await seed.request(author: _blocksViewer),
      'viewer blocks the author': await seed.request(author: _blockedByViewer),
      'unreadable': await seed.request(forwardTo: null),
      'expired Post': await seed.post(author: _viewer, expired: true),
      'Post of others': await seed.post(author: _author),
      // Controls.
      'own': await seed.request(author: _viewer),
      'forwarded': await seed.request(),
      'closed': await seed.request(status: 6),
      'mute has ended': await seed.request(),
      'open Post': await seed.post(author: _viewer),
    };
    expect(
      await access(labels['unreadable']!, _viewer),
      (content: false, involvement: false),
      reason: 'fixture',
    );
    await seed.hide(labels['hidden']!);
    await seed.reject(labels['rejected']!);
    await seed.mute(labels['muted']!);
    await seed.mute(labels['muted for a while']!, until: '1 day');
    await seed.mute(labels['mute has ended']!, until: '-1 minute');
    for (final MapEntry(key: label, value: id) in labels.entries) {
      await seed.event(id, _author, now.subtract(_replay * 2));
      // A Post takes no help offers.
      if (!label.contains('Post')) {
        await seed.admission(id, _helper, now.subtract(_replay * 3));
      }
    }

    final names = {for (final e in labels.entries) e.value: e.key};
    final rows = await read([...labels.values, 'Bcarnosuchbeacon']);
    expect(
      [for (final (person, id, _) in rows) (names[id] ?? id, person)],
      unorderedEquals([
        for (final label in ['own', 'forwarded', 'closed', 'mute has ended'])
          for (final person in [_author, _helper]) (label, person),
        ('open Post', _author),
      ]),
    );
  });

  test('only the requested objects are read', () async {
    final now = await currentSlot(_replay);
    final asked = await seed.request();
    final other = await seed.request();
    for (final id in [asked, other]) {
      await seed.event(id, _author, now.subtract(_replay));
      await seed.admission(id, _helper, now.subtract(_replay));
    }
    expect(
      await read([asked]),
      unorderedEquals([
        (_author, asked, now.subtract(_replay)),
        (_helper, asked, now.subtract(_replay)),
      ]),
    );
  });

  group('slots and windows', () {
    // Both sources of activity follow the same clock.
    for (final (source, person) in [
      ('status changes', _changer),
      ('admissions', _helper),
    ]) {
      Future<String> happened(List<DateTime> times) async {
        final id = await seed.request();
        for (final at in times) {
          if (person == _helper) {
            await seed.admission(id, person, at);
          } else {
            await seed.event(id, person, at, type: _statusChanged);
          }
        }
        return id;
      }

      test('live $source are in slots of 10 seconds that began in the last '
          'minute', () async {
        final before = await seed.request();
        final now = await currentSlot(_live);
        final boundary = now.subtract(_live);
        final justBefore = await happened([boundary.subtract(_tick)]);
        final justAfter = await happened([boundary.add(_tick)]);
        final oldestSlot = now.subtract(_live * 5);
        final oldest = await happened([oldestSlot.add(_tick)]);
        // Less than a minute ago itself, but in a slot that began before: the
        // current slot has started, so this one began over a minute ago.
        final tooOld = await happened([oldestSlot.subtract(_tick)]);
        final minutesAgo = await happened([now.subtract(_replay)]);

        expect(
          await read([
            before,
            justBefore,
            justAfter,
            oldest,
            tooOld,
            minutesAgo,
          ], replay: false),
          unorderedEquals([
            (person, justBefore, boundary.subtract(_live)),
            (person, justAfter, boundary),
            (person, oldest, oldestSlot),
          ]),
        );
      });

      test('replayed $source are in slots of 15 minutes that began in the last '
          '24 hours', () async {
        final now = await currentSlot(_replay);
        final boundary = now.subtract(_replay * 3);
        final justBefore = await happened([boundary.subtract(_tick)]);
        final justAfter = await happened([boundary.add(_tick)]);
        final oldestSlot = now.subtract(_replay * 95);
        final oldest = await happened([oldestSlot.add(_tick)]);
        // Less than 24 hours ago itself, but in a slot that began before.
        final tooOld = await happened([oldestSlot.subtract(_tick)]);
        final dayBefore = await happened([
          now.subtract(const Duration(hours: 25)),
        ]);

        expect(
          await read([justBefore, justAfter, oldest, tooOld, dayBefore]),
          unorderedEquals([
            (person, justBefore, boundary.subtract(_replay)),
            (person, justAfter, boundary),
            (person, oldest, oldestSlot),
          ]),
        );
      });
    }

    for (final (name, length, replay) in [
      ('live', _live, false),
      ('replay', _replay, true),
    ]) {
      test('$name: events either side of a boundary give two rows, events in '
          'one slot give one', () async {
        final apart = await seed.request();
        final together = await seed.request();
        final now = await currentSlot(length);
        final slot = now.subtract(length);
        await seed.event(apart, _author, slot.subtract(_tick));
        await seed.event(apart, _author, slot.add(_tick));
        // Different kinds of activity of one person merge as well.
        await seed.event(together, _author, slot.add(_tick));
        await seed.event(
          together,
          _author,
          slot.add(length ~/ 2),
          type: _statusChanged,
        );
        await seed.admission(together, _author, now.subtract(_tick));

        expect(
          await read([apart, together], replay: replay),
          unorderedEquals([
            (_author, apart, slot.subtract(length)),
            (_author, apart, slot),
            (_author, together, slot),
          ]),
        );
      });
    }

    test('a second read gives the same rows', () async {
      for (final replay in [false, true]) {
        final id = await seed.request();
        final now = await currentSlot(replay ? _replay : _live);
        await seed.event(id, _author, now.subtract(const Duration(seconds: 4)));
        final first = await read([id], replay: replay);
        expect(first, hasLength(1));
        expect(await read([id], replay: replay), first);
      }
    });
  });

  group('at most 1000 rows', () {
    const slots = 20;

    test('the newest 1000 are returned, newest slot first', () async {
      final now = await currentSlot(_replay);
      final ids = await seed.requests('Bcarcap', 55);
      await seed.eventsInSlots(ids, _author, now, slots);

      final rows = await read(ids);
      expect(rows, hasLength(1000));
      expect(rows.toSet(), hasLength(1000));
      final times = [for (final (_, _, slot) in rows) slot];
      expect(times, [...times]..sort((a, b) => b.compareTo(a)));

      // 18 whole slots of 55 rows, and 10 rows of the next one.
      final all = {
        for (var ago = 1; ago <= slots; ago++)
          for (final id in ids) (_author, id, now.subtract(_replay * ago)),
      };
      expect(all, containsAll(rows));
      final lastWhole = now.subtract(_replay * 18);
      expect(
        rows.where((row) => !row.$3.isBefore(lastWhole)).toSet(),
        all.where((row) => !row.$3.isBefore(lastWhole)).toSet(),
      );
      expect(times.last, now.subtract(_replay * 19));
    });

    test('rows the viewer may not see do not take up the limit', () async {
      final now = await currentSlot(_replay);
      final ids = await seed.requests('Bcarcrowd', 55);
      await seed.eventsInSlots(ids, _stranger, now, slots);
      await seed.eventsInSlots(ids, _blocksViewer, now, slots);
      await seed.event(ids.first, _author, now.subtract(_replay * 30));
      expect(await read(ids), [
        (_author, ids.first, now.subtract(_replay * 30)),
      ]);
    });
  });

  group('the work of one read', () {
    late List<String> batch;
    late DateTime batchSlot;

    setUpAll(() async {
      batch = await seed.requests('Bcarbatch', 400);
      batchSlot = (await currentSlot(_replay)).subtract(_replay);
      await seed.eventsInSlots(batch, _author, batchSlot.add(_replay), 1);
    });

    Future<({List<ActivityRow> rows, int visibility, int involvement})> measure(
      Iterable<String> ids,
    ) async {
      await session.writer.execute(
        'DELETE FROM public.person_visible_set_cache',
      );
      await seed.resetCalls();
      final rows = await read(ids);
      return (
        rows: rows,
        visibility: await seed.calls('visibility'),
        involvement: await seed.calls('involvement'),
      );
    }

    test('nothing that counts asks neither for visibility nor for '
        'involvement', () async {
      final now = await currentSlot(_replay);
      final quiet = await seed.requests('Bcarquiet', 5);
      await seed.event(quiet[1], _author, now.subtract(_replay * 100));
      await seed.admission(quiet[2], _helper, now.subtract(_replay * 100));
      await seed.event(
        quiet[3],
        _author,
        now.subtract(_replay),
        type: BeaconActivityEventTypeBits.factPinned,
      );
      final result = await measure(quiet);
      expect(result.rows, isEmpty);
      expect(result.visibility, 0);
      expect(result.involvement, 0);
    });

    test('400 objects without admissions never ask for involvement', () async {
      final result = await measure(batch);
      expect(
        result.rows,
        unorderedEquals([for (final id in batch) (_author, id, batchSlot)]),
      );
      expect(result.involvement, 0);
      expect(result.visibility, lessThanOrEqualTo(1));
    });

    test('50 events of one person on one object ask once for each', () async {
      final now = await currentSlot(_replay);
      final [id] = await seed.requests('Bcarbusy', 1);
      await seed.eventsInSlots([id], _helper, now, 50);
      // As many decisions about the same person, the last one an admission.
      for (var i = 0; i < 25; i++) {
        for (final action in [_remove, _accept]) {
          await seed.admission(
            id,
            _helper,
            now.subtract(_replay * 60),
            action: action,
          );
        }
      }
      expect(
        await access(id, _viewer),
        (content: true, involvement: true),
        reason: 'fixture',
      );
      final result = await measure([id]);
      expect(
        result.rows,
        unorderedEquals([
          for (var ago = 1; ago <= 50; ago++)
            (_helper, id, now.subtract(_replay * ago)),
          (_helper, id, now.subtract(_replay * 60)),
        ]),
      );
      // Not zero: the answer above needs both, so the counters do count.
      expect(result.visibility, 1);
      expect(result.involvement, 1);
    });

    test('involvement is asked once per object with admissions, however '
        'many helpers it has, and not for other objects', () async {
      final now = await currentSlot(_replay);
      final ids = await seed.requests('Bcarcrew', 2);
      const helpers = [_helper, _changer, _admitter, _author];
      for (final id in ids) {
        for (final person in helpers) {
          await seed.admission(id, person, now.subtract(_replay));
        }
      }
      final others = await seed.requests('Bcarother', 10);
      await seed.eventsInSlots(others, _author, now, 1);
      for (final id in ids) {
        expect(
          await access(id, _viewer),
          (content: true, involvement: true),
          reason: 'fixture',
        );
      }
      final result = await measure([...ids, ...others]);
      expect(
        result.rows,
        unorderedEquals([
          for (final id in ids)
            for (final person in helpers) (person, id, now.subtract(_replay)),
          for (final id in others) (_author, id, now.subtract(_replay)),
        ]),
      );
      expect(result.visibility, 1);
      expect(result.involvement, 2);
    });

    test('activity on unreadable objects only asks at most once for '
        'visibility', () async {
      final now = await currentSlot(_replay);
      final ids = await seed.requests('Bcarwall', 20, author: _stranger);
      await seed.eventsInSlots(ids, _author, now, 3);
      await seed.admission(ids.first, _helper, now.subtract(_replay));
      for (final id in ids) {
        expect(
          await access(id, _viewer),
          (content: false, involvement: false),
          reason: 'fixture',
        );
      }
      final result = await measure(ids);
      expect(result.rows, isEmpty);
      expect(result.visibility, lessThanOrEqualTo(1));
    });

    // The counter also sees BEGIN and COMMIT. One statement needs neither: it
    // is a transaction of its own, in which the visible set is kept.
    test('one statement reads 1 id and 400 ids, none an empty list', () async {
      expect(batch, hasLength(400));
      for (final ids in [
        [batch.first],
        batch,
      ]) {
        counter.reset();
        final rows = await read(ids);
        expect(counter.count, 1, reason: '${ids.length} ids');
        expect(rows, hasLength(ids.length));
      }
      for (final ids in [
        [batch.first],
        batch,
      ]) {
        counter.reset();
        await read(ids, replay: false);
        expect(counter.count, 1, reason: '${ids.length} ids, live');
      }
      for (final replay in [false, true]) {
        counter.reset();
        expect(await read(const [], replay: replay), isEmpty);
        expect(counter.count, 0, reason: 'empty list');
      }
    });
  });
}

/// Writes the rows behind the cases.
final class _Seeder {
  _Seeder(this._writer);

  final Connection _writer;
  int _beacons = 0;
  int _admissions = 0;

  Future<void> _run(String sql, Map<String, Object?> parameters) =>
      _writer.execute(Sql.named(sql), parameters: parameters);

  Future<void> person(String id) => _run(
    '''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, 'pk-' || @id::text)
''',
    {'id': id},
  );

  Future<void> people() async {
    for (final id in _people) {
      await person(id);
    }
    for (final (subject, object) in [
      (_viewer, _trustedOnly),
      (_trustsOnly, _viewer),
    ]) {
      await _run(
        '''
INSERT INTO public.vote_user (subject, object, amount)
VALUES (@subject, @object, 1)
''',
        {'subject': subject, 'object': object},
      );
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
      'CREATE TABLE public._car_visible (peer_id text PRIMARY KEY)',
    );
    await makeVisible(_visible);
    await _writer.execute('CREATE SEQUENCE public._car_visibility_calls');
    await _writer.execute('CREATE SEQUENCE public._car_involvement_calls');
    await _writer.execute('''
ALTER FUNCTION public.person_visible_peers_symmetric(text, text)
  RENAME TO _car_symmetric_impl
''');
    await _writer.execute(r'''
CREATE FUNCTION public.person_visible_peers_symmetric(viewer_id text, ctx text)
RETURNS TABLE(peer_id text) LANGUAGE plpgsql STABLE AS $$
BEGIN
  PERFORM nextval('public._car_visibility_calls');
  RETURN QUERY SELECT v.peer_id FROM public._car_visible v;
END;
$$
''');
    await _writer.execute('''
ALTER FUNCTION public.beacon_can_read_involvement(text, text)
  RENAME TO _car_involvement_impl
''');
    await _writer.execute(r'''
CREATE FUNCTION public.beacon_can_read_involvement(
  p_beacon_id text, p_viewer_id text
) RETURNS boolean LANGUAGE plpgsql STABLE COST 1000 AS $$
BEGIN
  PERFORM nextval('public._car_involvement_calls');
  RETURN public._car_involvement_impl(p_beacon_id, p_viewer_id);
END;
$$
''');
  }

  Future<void> resetCalls() async {
    for (final name in ['visibility', 'involvement']) {
      await _writer.execute(
        "SELECT setval('public._car_${name}_calls', 1, false)",
      );
    }
  }

  Future<int> calls(String name) async =>
      (await _writer.execute(
            'SELECT CASE WHEN is_called THEN last_value ELSE 0 END '
            'FROM public._car_${name}_calls',
          )).single.single!
          as int;

  Future<void> makeVisible(List<String> people) => _run(
    'INSERT INTO public._car_visible SELECT unnest(@ids::text[])',
    {'ids': TypedValue(Type.textArray, people)},
  );

  /// A Request that [forwardTo] may read because it was forwarded to them.
  Future<String> request({
    String author = _author,
    int status = 0,
    bool published = true,
    String? parent,
    String? forwardTo = _viewer,
  }) async {
    final id = 'Bcar${_beacons++}';
    await _run(
      '''
INSERT INTO public.beacon
  (id, user_id, title, description, status, is_discoverable, published_at,
   parent_beacon_id)
VALUES (@id, @author, 'Activity', '', @status, false,
        CASE WHEN @published::boolean THEN now() - interval '2 days' END,
        @parent)
''',
      {
        'id': id,
        'author': author,
        'status': status,
        'published': published,
        'parent': parent,
      },
    );
    if (forwardTo != null && forwardTo != author) {
      await _forward(id, author, forwardTo);
    }
    return id;
  }

  /// Discoverable Requests. Whoever sees [author] may read their content and
  /// their involvement: the last branch of `beacon_can_read_involvement`.
  Future<List<String>> requests(
    String prefix,
    int count, {
    String author = _author,
  }) async {
    final ids = [for (var i = 0; i < count; i++) '$prefix$i'];
    await _run(
      '''
INSERT INTO public.beacon
  (id, user_id, title, description, status, is_discoverable, published_at)
SELECT id, @author, 'Activity', '', 0, true, now() - interval '2 days'
FROM unnest(@ids::text[]) AS id
''',
      {'ids': TypedValue(Type.textArray, ids), 'author': author},
    );
    return ids;
  }

  Future<String> post({required String author, bool expired = false}) async {
    final id = 'Bcar${_beacons++}';
    await _run(
      '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable,
   published_at, expires_at)
VALUES (@id, @author, '', '', 1, 0, false, now() - interval '2 days',
        now() + @expiresIn::text::interval)
''',
      {
        'id': id,
        'author': author,
        'expiresIn': expired ? '-1 minute' : '1 day',
      },
    );
    return id;
  }

  /// A forward gives access here. It is older than every window, so that it is
  /// no activity itself.
  Future<void> _forward(String id, String sender, String recipient) => _run(
    '''
INSERT INTO public.beacon_forward_edge
  (beacon_id, sender_id, recipient_id, created_at)
VALUES (@id, @sender, @recipient, now() - interval '2 days')
''',
    {'id': id, 'sender': sender, 'recipient': recipient},
  );

  Future<void> event(
    String beaconId,
    String? actor,
    DateTime at, {
    int type = _published,
    int visibility = BeaconActivityEventVisibilityBits.public,
  }) => _run(
    '''
INSERT INTO public.beacon_activity_event
  (beacon_id, visibility, type, actor_id, created_at)
VALUES (@beacon, @visibility, @type, @actor, @at)
''',
    {
      'beacon': beaconId,
      'visibility': visibility,
      'type': type,
      'actor': actor,
      'at': TypedValue(Type.timestampTz, at),
    },
  );

  /// One status change of [actor] on every one of [ids], in each of the
  /// [count] slots before the one that starts at [now].
  Future<void> eventsInSlots(
    List<String> ids,
    String actor,
    DateTime now,
    int count,
  ) => _run(
    '''
INSERT INTO public.beacon_activity_event
  (beacon_id, visibility, type, actor_id, created_at)
SELECT id, 0, $_statusChanged, @actor,
       @now::timestamptz - ago * interval '15 minutes' + interval '1 minute'
FROM unnest(@ids::text[]) AS id, generate_series(1, @count::int) AS ago
''',
    {
      'ids': TypedValue(Type.textArray, ids),
      'actor': actor,
      'now': TypedValue(Type.timestampTz, now),
      'count': count,
    },
  );

  /// A decision of [_admitter] about the help offer of [person], who is in the
  /// room afterwards whatever the decision.
  Future<void> admission(
    String beaconId,
    String person,
    DateTime at, {
    int action = _accept,
  }) async {
    await _run(
      '''
INSERT INTO public.beacon_help_offer (beacon_id, user_id)
VALUES (@beacon, @person)
ON CONFLICT DO NOTHING
''',
      {'beacon': beaconId, 'person': person},
    );
    await participant(beaconId, person);
    await _run(
      '''
INSERT INTO public.beacon_help_offer_admission_event
  (id, beacon_id, offer_user_id, actor_user_id, action, reason, created_at)
VALUES (@id, @beacon, @person, @by, @action, @reason, @at)
''',
      {
        // Descending, so that the id never stands in for the sequence.
        'id': 'Ecar${100000 - _admissions++}',
        'beacon': beaconId,
        'person': person,
        'by': _admitter,
        'action': action,
        'reason': action == _decline || action == _remove ? 'Not now' : null,
        'at': TypedValue(Type.timestampTz, at),
      },
    );
  }

  Future<void> participant(
    String beaconId,
    String person, {
    int access = RoomAccessBits.admitted,
  }) => _run(
    '''
INSERT INTO public.beacon_participant
  (beacon_id, user_id, role, status, room_access)
VALUES (@beacon, @person, ${BeaconParticipantRoleBits.helper}, 1, @access)
ON CONFLICT (beacon_id, user_id) DO UPDATE SET room_access = EXCLUDED.room_access
''',
    {'beacon': beaconId, 'person': person, 'access': access},
  );

  Future<void> bondAndTemporaryForward() async {
    final shared = await request(author: _stranger, forwardTo: null);
    await participant(shared, _viewer);
    await participant(shared, _bonded);
    final forwarded = await request(author: _temporary);
    await _run(
      '''
INSERT INTO public.inbox_item (user_id, beacon_id, status)
VALUES (@viewer, @id, 0)
ON CONFLICT (user_id, beacon_id) DO UPDATE SET status = 0
''',
      {'viewer': _viewer, 'id': forwarded},
    );
  }

  Future<void> hide(String id) => _run(
    '''
INSERT INTO public.field_hidden (viewer_id, target_kind, target_id)
VALUES (@viewer, 0, @id)
''',
    {'viewer': _viewer, 'id': id},
  );

  Future<void> reject(String id) => _run(
    '''
INSERT INTO public.inbox_item (user_id, beacon_id, status)
VALUES (@viewer, @id, 2)
ON CONFLICT (user_id, beacon_id) DO UPDATE SET status = 2
''',
    {'viewer': _viewer, 'id': id},
  );

  /// Mutes for good, or [until] an interval from now.
  Future<void> mute(String id, {String? until}) => _run(
    '''
INSERT INTO public.notification_beacon_mute (account_id, beacon_id, muted_until)
VALUES (@viewer, @id, now() + @until::text::interval)
''',
    {'viewer': _viewer, 'id': id, 'until': until},
  );
}
