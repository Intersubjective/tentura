@Tags(['pg'])
library;

import 'package:test/test.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/data/database/main_db_pool.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/dashboard_read_storage_port.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';

import '../../support/dashboard_event_snapshot_pg_fixture.dart';
import '../../support/dashboard_event_source_pg_fixture.dart';
import '../../support/field_events_pg_fixture.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/query_counter.dart';

const _old = "now() - interval '400 days'";
const _id = 'Bsnaprequest1';
const _denied = 'Bsnapdenied01';
const _new = DashboardEventIdentity.newRequest;

String _time(DateTime at) => "'${at.toUtc().toIso8601String()}'::timestamptz";
String _batchId(int i, {String kind = 'n'}) =>
    'Bsnap$kind${i.toString().padLeft(7, '0')}';
List<String> _keys(SnapshotPage page) {
  for (final event in page.events) {
    expect(
      event.key,
      event.type == ConstellationFieldEventType.newRequest
          ? _new(event.beaconId).key
          : DashboardEventIdentity.transition(
              event.beaconId,
              event.type,
              event.occurredAt,
            ).key,
      reason: 'The event shown and the identity to mark must agree',
    );
  }
  return [for (final event in page.events) event.key];
}

void _counts(SnapshotPage page, int total, int open) {
  expect(page.totalUnread, total, reason: 'Unread events across all pages');
  expect(page.openNew, open, reason: 'Distinct unread joinable Requests');
}

String _reference(String? value) {
  expect(value, isNotNull, reason: 'Missing snapshot reference');
  expect(value!.trim(), isNotEmpty);
  expect(
    value.length,
    lessThanOrEqualTo(1024),
    reason: 'Opaque, not an inline queue',
  );
  return value;
}

// Only application rejections count; a failed assertion, missing method or
// null dereference must never look like a refused reference.
Future<(Type, String)> _refusal(Future<Object?> call) async {
  try {
    await call;
  } on ExceptionBase catch (error) {
    return (error.runtimeType, error.toString());
  }
  fail('Expected refusal, not a successful response');
}

Future<void> main() async {
  final f = FieldEventsPgFixture();
  if (!await f.register('snapshot')) return;
  late final reader = dashboardReader(f.db);
  late DateTime tie;
  setUp(() async {
    final activation = await activateDashboard(f);
    tie = activation.subtract(const Duration(days: 1));
  });

  // Insert in reverse id order. Indices 0,3,... are publications, 1,4,...
  // closures and 2,5,... enough-help. Thus the literal index sequence is the
  // expected mixed queue; no test-side sorting or interleaver is needed.
  // Prefixes sort c,h,n, so a plain ORDER BY time, id cannot pass.
  Future<List<String>> seed(
    int n, {
    int start = 0,
    bool onlyOpen = false,
  }) async {
    if (n == 0) return [];
    final at = _time(tie);
    final kind = onlyOpen
        ? "'n'"
        : "CASE i % 3 WHEN 0 THEN 'n' WHEN 1 THEN 'c' ELSE 'h' END";
    await f.db.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status,
                           is_discoverable, published_at, created_at)
SELECT 'Bsnap' || $kind || lpad(i::text, 7, '0'), '$fieldAuthor', 'Garden ' || i, '',
       ${onlyOpen ? '0' : 'CASE i % 3 WHEN 0 THEN 0 WHEN 1 THEN 6 ELSE 8 END'},
       true, $at, $at
FROM generate_series(${n - 1}, $start, -1) AS i
''');
    if (!onlyOpen) {
      await f.db.execute('''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
SELECT id, user_id, '$fieldViewer' FROM public.beacon
WHERE status = 6 AND id BETWEEN '${_batchId(start, kind: 'c')}' AND '${_batchId(n - 1, kind: 'c')}'
''');
      await f.db.execute('''
INSERT INTO public.beacon_activity_event
  (beacon_id, visibility, type, actor_id, diff, created_at)
SELECT id, ${BeaconActivityEventVisibilityBits.public},
       ${BeaconActivityEventTypeBits.beaconLifecycleChanged}, user_id,
       jsonb_build_object('fromStatus', 0, 'toStatus', status, 'fromState', 0,
         'toState', status, 'reason', CASE status WHEN 6 THEN 'directClose' ELSE 'enoughHelp' END), $at
FROM public.beacon WHERE status IN (6, 8)
  AND (id BETWEEN '${_batchId(start, kind: 'c')}' AND '${_batchId(n - 1, kind: 'c')}'
    OR id BETWEEN '${_batchId(start, kind: 'h')}' AND '${_batchId(n - 1, kind: 'h')}')
ORDER BY id DESC
''');
    }
    return [
      for (var i = start; i < n; i++)
        if (onlyOpen || i % 3 == 0)
          _new(_batchId(i)).key
        else
          transitionKey(
            _batchId(i, kind: i % 3 == 1 ? 'c' : 'h'),
            i % 3 == 1 ? 'closure' : 'enoughHelp',
            tie,
          ),
    ];
  }

  Future<void> status(BeaconStatus value) async {
    await getIt<CoordinationCase>().setBeaconStatus(
      beaconId: _id,
      authorUserId: fieldAuthor,
      status: value.smallintValue,
    );
  }

  Future<void> offer(String request) async {
    await getIt<HelpOfferCase>().offerHelp(
      beaconId: request,
      userId: fieldViewer,
    );
  }

  // Use an explicit finite expected page count, so a repeating or surplus
  // cursor fails immediately instead of sending the test into an endless loop.
  Future<List<String>> collect(
    SnapshotPage first,
    List<int> sizes,
    int total,
    int open,
  ) async {
    final keys = <String>[];
    var page = first;
    for (final (index, size) in sizes.indexed) {
      expect(page.events.length, lessThanOrEqualTo(150));
      expect(page.events, hasLength(size), reason: 'Page ${index + 1}');
      _counts(page, total, open);
      keys.addAll(_keys(page));
      if (index + 1 == sizes.length) {
        expect(page.continuation, isNull, reason: 'No empty trailing page');
      } else {
        page = await reader.page(after: _reference(page.continuation));
      }
    }
    expect(keys.toSet(), hasLength(keys.length));
    return keys;
  }

  group('Unread Dashboard pages', () {
    for (final (n, sizes, open) in [
      (0, [0], 0),
      (1, [1], 1),
      (150, [150], 50),
      (151, [150, 1], 51),
      (324, [150, 150, 24], 108),
    ]) {
      test(
        '$n tied events alternate by type and ascending Request id without gaps',
        () async {
          final expected = await seed(n);
          for (var read = 0; read < 2; read++) {
            final first = await reader.page();
            expect(await collect(first, sizes, n, open), expected);
            expect(first.unreadRequestIds, <String>{});
          }
        },
      );
    }

    test(
      'newest first within each type; a read closure leaves its slot empty',
      () async {
        // The older publication has a smaller id and is forwarded most recently.
        const n1 = 'Bsnapnew00002';
        const n2 = 'Bsnapnew00001';
        const c1 = 'Bsnapclose002';
        const c2 = 'Bsnapclose001';
        const h1 = 'Bsnapenough01';
        final published = tie.subtract(const Duration(hours: 1));
        await f.beacon(n1, publicationTime: _time(published));
        await f.beacon(n2, publicationTime: _old, forwarded: true);
        await f.beacon(c1, status: 6, forwarded: true);
        await f.beacon(c2, status: 6, forwarded: true);
        await f.beacon(h1, status: 8);
        final older = await f.log(c2, to: 6, at: _time(tie));
        final newer = await f.log(
          c1,
          to: 6,
          at: _time(tie.add(const Duration(hours: 1))),
        );
        final help = await f.log(h1);
        final firstClosure = DashboardEventIdentity.transition(
          c1,
          ConstellationFieldEventType.closure,
          newer,
        );
        final survivors = [
          _new(n1).key,
          transitionKey(h1, 'enoughHelp', help),
          _new(n2).key,
          transitionKey(c2, 'closure', older),
        ];
        final before = await reader.page();
        expect(_keys(before), [
          survivors.first,
          firstClosure.key,
          ...survivors.skip(1),
        ]);
        expect(before.events.first.occurredAt.toUtc(), published);
        _counts(before, 5, 2);
        await markDashboardRead(firstClosure);
        final after = await reader.page();
        _counts(after, 4, 2);
        expect(_keys(after), survivors);
        expect(
          await reader.selection(_reference(after.selection)),
          unorderedEquals(survivors),
        );
      },
    );

    test(
      'enough-help reentries retain independent identities in descending time order',
      () async {
        await f.beacon(_id, status: 8);
        final later = await f.log(
          _id,
          at: _time(tie.add(const Duration(microseconds: 1))),
        );
        final earlier = await f.log(_id, at: _time(tie));
        final expected = [
          transitionKey(_id, 'enoughHelp', later),
          transitionKey(_id, 'enoughHelp', earlier),
        ];
        final page = await reader.page();
        _counts(page, 2, 0);
        expect(_keys(page), expected);
        expect(
          await reader.selection(_reference(page.selection)),
          unorderedEquals(expected),
        );
      },
    );

    for (final index in [0, 309]) {
      test(
        'reading ${index == 0 ? 'a loaded' : 'an unloaded'} event lowers continuation counts without shifting the next page',
        () async {
          final expected = await seed(324);
          final first = await reader.page();
          expect(_keys(first), expected.take(150));
          await markDashboardRead(_new(_batchId(index)));
          final second = await reader.page(
            after: _reference(first.continuation),
          );
          final tail = await collect(
            second,
            [150, if (index == 0) 24 else 23],
            323,
            107,
          );
          expect(
            tail,
            expected.skip(150).where((key) => key != expected[index]),
          );
          expect(
            await reader.selection(_reference(first.selection)),
            unorderedEquals(expected),
          );
        },
      );
    }

    for (final publicationFirst in [false, true]) {
      test(
        'reopening counts one Request and two events; reading ${publicationFirst ? 'publication' : 'enough help'} affects only that event',
        () async {
          await f.beacon(_id, publicationTime: _old, forwarded: true);
          await status(BeaconStatus.enoughHelp);
          final time = eventTime((await f.read()).events.single);
          await status(BeaconStatus.open);
          final help = DashboardEventIdentity.transition(
            _id,
            ConstellationFieldEventType.enoughHelp,
            time,
          );
          final news = _new(_id);
          final both = await reader.page(displayed: [_id]);
          _counts(both, 2, 1);
          expect(_keys(both), [news.key, help.key]);
          expect(both.unreadRequestIds, {_id});
          await markDashboardRead(publicationFirst ? news : help);
          final one = await reader.page(displayed: [_id]);
          _counts(one, 1, publicationFirst ? 0 : 1);
          expect(_keys(one), [if (publicationFirst) help.key else news.key]);
          expect(one.unreadRequestIds, <String>{if (!publicationFirst) _id});
          await markDashboardRead(publicationFirst ? help : news);
          final none = await reader.page(displayed: [_id]);
          _counts(none, 0, 0);
          expect(none.events, isEmpty);
          expect(none.unreadRequestIds, <String>{});
        },
      );
    }
  });

  group('Overview unread membership', () {
    test(
      'only requested, joinable, unread publications qualify, even beyond page one',
      () async {
        final queue = await seed(151, onlyOpen: true);
        const read = 'Bsnapmarked01';
        const enough = 'Bsnapenough01';
        const closed = 'Bsnapclosed01';
        const own = 'Bsnapmine0001';
        const offered = 'Bsnapoffer001';
        const accepted = 'Bsnapaccept01';
        await f.beacon(_id, status: 7, publicationTime: _old);
        expect(await f.readable(_id), isTrue);
        await f.beacon(read);
        await markDashboardRead(_new(read));
        await f.beacon(enough, status: 8);
        await f.beacon(closed, status: 6, forwarded: true);
        await f.beacon(own, author: fieldViewer);
        await f.beacon(_denied, author: fieldStranger);
        await f.pin(_denied);
        expect(await f.readable(_denied), isFalse);
        for (final id in [offered, accepted]) {
          await f.beacon(id, forwarded: true);
          await offer(id);
        }
        await getIt<CoordinationCase>().acceptHelpOffer(
          beaconId: accepted,
          offerUserId: fieldViewer,
          actorUserId: fieldAuthor,
        );
        final page = await reader.page(
          displayed: [
            _batchId(1),
            _batchId(150),
            _id,
            read,
            enough,
            closed,
            own,
            offered,
            accepted,
            _denied,
          ],
        );
        expect(_keys(page), queue.take(150));
        expect(page.unreadRequestIds, {_batchId(1), _batchId(150), _id});
        _counts(page, 152, 152);
      },
    );

    test(
      'an empty displayed list returns no badges despite unread events',
      () async {
        final expected = await seed(1);
        final page = await reader.page();
        expect(_keys(page), expected);
        expect(page.unreadRequestIds, <String>{});
        _counts(page, 1, 1);
      },
    );

    test(
      '150 displayed ids are accepted in full and 151 are refused',
      () async {
        await seed(151, onlyOpen: true);
        final ids = List.generate(151, _batchId);
        final displayed = ids.sublist(1);
        await _refusal(reader.page(displayed: ids));
        final page = await reader.page(displayed: displayed);
        expect(page.unreadRequestIds, unorderedEquals(displayed));
      },
    );

    test('only transitions have a seven-day first-login boundary', () async {
      final firstLogin = await activateDashboard(f, daysAgo: 14);
      final bound = firstLogin.subtract(const Duration(hours: 168));
      await f.beacon(_id, publicationTime: _old);
      final expected = [_new(_id).key];
      for (final (to, type) in [(6, 'closure'), (8, 'enoughHelp')]) {
        for (final (index, hours) in [1, -1].indexed) {
          final id = 'Bsnapwindow$to$index';
          await f.beacon(
            id,
            status: to,
            forwarded: to == 6,
            publicationTime: _old,
          );
          expect(await f.readable(id), isTrue);
          final at = bound.add(Duration(hours: hours));
          await f.log(id, to: to, at: _time(at));
          if (hours > 0) expected.add(transitionKey(id, type, at));
        }
      }
      final first = await reader.page(displayed: [_id]);
      expect(await collect(first, [3], 3, 1), expected);
      expect(first.unreadRequestIds, {_id});
      expect(
        await reader.selection(_reference(first.selection)),
        unorderedEquals(expected),
      );
    });

    for (final enough in [true, false]) {
      test(
        '${enough ? 'enough help' : 'offering help'} removes an old unloaded publication on fresh and continued reads',
        () async {
          final keep = await seed(151, onlyOpen: true);
          await f.beacon(_id, publicationTime: _old, forwarded: true);
          final first = await reader.page(displayed: [_id]);
          expect(_keys(first), keep.take(150));
          _counts(first, 152, 152);
          expect(first.unreadRequestIds, {_id});
          expect(
            await reader.selection(_reference(first.selection)),
            unorderedEquals([...keep, _new(_id).key]),
          );
          if (enough) {
            await status(BeaconStatus.enoughHelp);
          } else {
            await offer(_id);
          }
          expect(await f.readable(_id), isTrue);
          final next = await reader.page(
            after: _reference(first.continuation),
            displayed: [_id],
          );
          expect(await collect(next, [1], 151, 151), [keep.last]);
          expect(next.unreadRequestIds, <String>{});
          final fresh = await reader.page(displayed: [_id]);
          expect(fresh.unreadRequestIds, <String>{});
          final expected = [...keep];
          if (enough) {
            final time = eventTime((await f.read()).events.single);
            expected.insert(1, transitionKey(_id, 'enoughHelp', time));
          }
          expect(
            await collect(
              fresh,
              [150, expected.length - 150],
              expected.length,
              151,
            ),
            expected,
          );
        },
      );
    }
  });

  group('Snapshot membership', () {
    test(
      'mark-all includes unloaded keys but not prior reads or newer inaccessible events',
      () async {
        final expected = await seed(324);
        await f.beacon(_id, publicationTime: _old);
        await markDashboardRead(_new(_id));
        await f.beacon(
          _denied,
          author: fieldStranger,
          publicationTime: 'now()',
        );
        // The pin supplies a Field candidate, never read permission.
        await f.pin(_denied);
        await f.log(_denied);
        await f.log(_denied, to: 6);
        expect(await f.readable(_denied), isFalse);
        final first = await reader.page(
          displayed: [_denied, _id, _batchId(321)],
        );
        expect(first.events, hasLength(150));
        _counts(first, 324, 108);
        expect(first.unreadRequestIds, {_batchId(321)});
        final selection = _reference(first.selection);
        expect(await reader.selection(selection), unorderedEquals(expected));
        expect(await collect(first, [150, 150, 24], 324, 108), expected);
        expect(await reader.selection(selection), unorderedEquals(expected));
      },
    );

    test(
      'later publication, backdated closure and access grant enter only a fresh snapshot',
      () async {
        final expected = await seed(324);
        const closed = 'Bsnapclosed01';
        await f.beacon(_id, status: 3, published: false);
        await f.beacon(closed, status: 6, forwarded: true);
        await f.beacon(_denied, author: fieldOther, publicationTime: _old);
        expect(await f.readable(_denied), isFalse);
        final first = await reader.page(displayed: [_id, _denied]);
        expect(first.events, hasLength(150));
        expect(first.unreadRequestIds, <String>{});
        final ref = _reference(first.selection);
        await getIt<BeaconCase>().publishDraft(
          userId: fieldAuthor,
          beaconId: _id,
        );
        // tie is one day before activation; this is backdated but inside
        // the seven-day transition window.
        final at = await f.log(
          closed,
          to: 6,
          at: _time(tie.subtract(const Duration(days: 1))),
        );
        await f.forward(_denied, fieldOther, fieldViewer);
        expect(await f.readable(_denied), isTrue);
        expect(await reader.selection(ref), unorderedEquals(expected));
        expect(await collect(first, [150, 150, 24], 324, 108), expected);
        final fresh = await reader.page(displayed: [_id, _denied]);
        expect(fresh.unreadRequestIds, {_id, _denied});
        final all = [
          ...expected,
          _new(_id).key,
          transitionKey(closed, 'closure', at),
          _new(_denied).key,
        ];
        expect(
          await collect(fresh, [150, 150, 27], 327, 110),
          unorderedEquals(all),
        );
        expect(
          await reader.selection(_reference(fresh.selection)),
          unorderedEquals(all),
        );
      },
    );

    test(
      'revoking the sole forward drops just that unloaded event and both counts',
      () async {
        // Make the last publication a temporary grant rather than a peer row.
        final id = _batchId(321);
        final expected = [
          ...await seed(321),
          _new(id).key,
          ...await seed(324, start: 322),
        ];
        await f.beacon(
          id,
          author: fieldOther,
          publicationTime: _time(tie),
          forwarded: true,
        );
        expect(await f.readable(id), isTrue);
        final first = await reader.page(displayed: [id]);
        expect(_keys(first), expected.take(150));
        _counts(first, 324, 108);
        expect(first.unreadRequestIds, {id});
        await f.db.execute('''
UPDATE public.beacon_forward_edge SET cancelled_at = now()
WHERE beacon_id = '$id' AND recipient_id = '$fieldViewer'
''');
        expect(await f.readable(id), isFalse);
        final second = await reader.page(
          after: _reference(first.continuation),
          displayed: [id],
        );
        expect(second.unreadRequestIds, <String>{});
        final tail = await collect(second, [150, 23], 323, 107);
        final all = [..._keys(first), ...tail];
        expect(all.toSet(), hasLength(323));
        expect(all, expected.where((key) => key != _new(id).key));
      },
    );
  });

  group('Viewer-bound references', () {
    test(
      'foreign, altered and unknown references give the same refusal without consuming the owner’s read',
      () async {
        final expected = await seed(151);
        final first = await reader.page();
        final cursor = _reference(first.continuation);
        final selection = _reference(first.selection);
        Future<void> check(
          String ref,
          Future<Object?> Function(String, String) use,
        ) async {
          final foreign = await _refusal(use(ref, fieldStranger));
          final altered = ref.replaceRange(
            0,
            1,
            ref.startsWith('a') ? 'b' : 'a',
          );
          expect(
            await _refusal(use(altered, fieldViewer)),
            foreign,
            reason:
                'Identical exception type and message for altered and foreign references',
          );
          expect(
            await _refusal(use('unknown-reference', fieldViewer)),
            foreign,
            reason:
                'Identical exception type and message for unknown and foreign references',
          );
        }

        await check(
          cursor,
          (ref, viewer) => reader.page(after: ref, viewer: viewer),
        );
        await check(
          selection,
          (ref, viewer) => reader.selection(ref, viewer: viewer),
        );
        final next = await reader.page(after: cursor);
        expect(await collect(next, [1], 151, 51), [expected.last]);
        expect(await reader.selection(selection), unorderedEquals(expected));
      },
    );

    test(
      'an actor is required for a first page, continuation and selection',
      () async {
        final expected = await seed(151);
        final unauthorized = throwsA(isA<UnauthorizedException>());
        await expectLater(reader.page(viewer: null), unauthorized);
        final first = await reader.page();
        final cursor = _reference(first.continuation);
        final selection = _reference(first.selection);
        await expectLater(
          reader.page(after: cursor, viewer: null),
          unauthorized,
        );
        await expectLater(
          reader.selection(selection, viewer: null),
          unauthorized,
        );
        expect(_keys(await reader.page(after: cursor)), [expected.last]);
        expect(await reader.selection(selection), unorderedEquals(expected));
      },
    );
  });

  test(
    'one and 150 returned rows cost the same SQL calls and use bounded references',
    () async {
      final counter = QueryCounter();
      // Scoped handles over the DI pool share the same leased executor, so
      // count every repository called by the use case, not fixture writes.
      final db = TenturaDb.scoped(
        getIt<MainDbPool>(),
        scopeInterceptor: () => counter,
      );
      addTearDown(db.close);
      // Verify interception through the actual DI database, not just the
      // handle opening the lease. Exclude this probe from each measurement.
      await db.withConnectionScope(() async {
        final result = await getIt<TenturaDb>()
            .customSelect('SELECT 1 AS probe')
            .getSingle();
        expect(result.read<int>('probe'), 1);
        expect(
          counter.count,
          greaterThan(0),
          reason: 'The DI executor must be intercepted',
        );
      });
      Future<(SnapshotPage, int)> measure(int size, {String? after}) async {
        counter.reset();
        final page = await db.withConnectionScope(
          () => reader.page(after: after),
        );
        expect(page.events, hasLength(size));
        expect(counter.count, greaterThan(0), reason: 'Must observe real SQL');
        if (after == null || page.selection != null) _reference(page.selection);
        if (page.continuation != null) _reference(page.continuation);
        return (page, counter.count);
      }

      await seed(1);
      final (single, smallFirst) = await measure(1);
      _counts(single, 1, 1);
      expect(single.continuation, isNull);
      await seed(151, start: 1);
      final (partial, _) = await measure(150);
      final (last, smallNext) = await measure(
        1,
        after: _reference(partial.continuation),
      );
      expect(last.continuation, isNull);
      await seed(324, start: 151);
      final (full, largeFirst) = await measure(150);
      _counts(full, 324, 108);
      final (middle, largeNext) = await measure(
        150,
        after: _reference(full.continuation),
      );
      _reference(middle.continuation);
      expect(largeFirst, smallFirst, reason: 'First page fan-out');
      expect(largeNext, smallNext, reason: 'Continuation fan-out');
    },
  );

  group('Temporary snapshot storage', () {
    Future<List<String>> durable([String viewer = fieldViewer]) async {
      final result = await f.db.execute('''
SELECT to_jsonb(a)::text FROM public.dashboard_activation a WHERE viewer_id = '$viewer'
UNION ALL
SELECT to_jsonb(m)::text FROM public.dashboard_event_read m WHERE viewer_id = '$viewer'
ORDER BY 1
''');
      expect(
        result,
        hasLength(2),
        reason: 'One activation and one permanent mark',
      );
      return [for (final row in result) row.single! as String];
    }

    test(
      'expired references stop working; cleanup keeps live snapshots, activation and marks',
      () async {
        await seed(151);
        await f.beacon(_id, publicationTime: _old);
        await f.forward(_id, fieldAuthor, fieldStranger);
        await markDashboardRead(_new(_id));
        final before = await durable();
        final first = await reader.page();
        final cursor = _reference(first.continuation);
        final ref = _reference(first.selection);
        final live = await reader.page(viewer: fieldStranger);
        final keep = _reference(live.selection);
        expect(_keys(live), [_new(_id).key]);
        final store = reader.storage;
        final liveIds = await store.stored(fieldStranger);
        expect(liveIds, isNotEmpty);
        expect(store.lifetime, greaterThan(Duration.zero));
        await store.backdate(
          fieldViewer,
          store.lifetime + const Duration(minutes: 1),
        );
        final expired = await store.stored(fieldViewer);
        expect(expired, isNotEmpty);
        await _refusal(reader.page(after: cursor));
        await _refusal(reader.selection(ref));
        // A sweep must not just delete everything for the expired viewer.
        await f.beacon(_batchId(151));
        final replacement = await reader.page();
        final freshRef = _reference(replacement.selection);
        await store.cleanUp();
        final remaining = await store.stored(fieldViewer);
        expect(remaining, isNotEmpty);
        expect(remaining.intersection(expired), isEmpty);
        expect(await reader.selection(freshRef), hasLength(152));
        expect(await store.stored(fieldStranger), liveIds);
        expect(await reader.selection(keep, viewer: fieldStranger), [
          _new(_id).key,
        ]);
        expect(await durable(), before);
      },
    );

    test(
      'repeated reads stay under the viewer limit without evicting another viewer or durable state',
      () async {
        // A fresh account and exactly one distinct publication per read
        // give a stable storage footprint even for one-row-per-event stores.
        final viewer = fieldHelpers.first;
        await activateDashboard(f, viewer: viewer);
        await f.beacon(_id);
        await f.forward(_id, fieldAuthor, fieldStranger);
        await f.forward(_id, fieldAuthor, viewer);
        await markDashboardRead(_new(_id), viewer);
        final before = await durable(viewer);
        final other = await reader.page(viewer: fieldStranger);
        final otherRef = _reference(other.selection);
        final store = reader.storage;
        final limit = store.limit;
        expect(limit, greaterThan(0));
        expect(await store.stored(viewer), isEmpty);
        int? footprint;
        for (var i = 0; i < limit + 2; i++) {
          await f.db.execute(
            "UPDATE public.beacon_forward_edge SET cancelled_at = now() WHERE recipient_id = '$viewer' AND cancelled_at IS NULL",
          );
          final id = _batchId(i);
          await f.beacon(id);
          await f.forward(id, fieldAuthor, viewer);
          expect(await f.readable(id, viewer), isTrue);
          final page = await reader.page(viewer: viewer);
          _counts(page, 1, 1);
          final size = (await store.stored(viewer)).length;
          footprint ??= size;
          expect(size, inInclusiveRange(1, footprint * limit));
          expect(
            await reader.selection(_reference(page.selection), viewer: viewer),
            [_new(id).key],
          );
        }
        expect(
          await reader.selection(
            otherRef,
            viewer: fieldStranger,
          ),
          [_new(_id).key],
        );
        expect(await durable(viewer), before);
      },
    );

    test('deleting an account removes only its own stored snapshots', () async {
      const viewer = 'Usnapdelete01';
      await f.db.execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$viewer', 'Snapshot owner', '${pgTestPublicKey('snapshot', 1)}')
''');
      await f.beacon(_id);
      await f.forward(_id, fieldAuthor, viewer);
      final owner = await reader.page();
      final deleted = await reader.page(viewer: viewer);
      expect(_keys(deleted), [_new(_id).key]);
      _reference(deleted.selection);
      final store = reader.storage;
      expect(await store.stored(viewer), isNotEmpty);
      await f.db.execute('''DELETE FROM public."user" WHERE id = '$viewer' ''');
      expect(await store.stored(viewer), isEmpty);
      expect(await reader.selection(_reference(owner.selection)), [
        _new(_id).key,
      ]);
    });
  });
}
