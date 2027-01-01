@Tags(['pg'])
library;

import 'package:test/test.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/domain/entity/field_hidden_item.dart';
import 'package:tentura_server/domain/port/dashboard_read_storage_port.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/field_visibility_case.dart';

import '../../support/dashboard_event_source_pg_fixture.dart';
import '../../support/field_events_pg_fixture.dart';

Future<void> main() async {
  final f = FieldEventsPgFixture();
  if (!await f.register('repository')) return;
  const id = 'Bferequest01';

  void expectIds(
    FieldEventsPage page,
    List<String> ids, {
    bool capped = false,
  }) {
    expect(page.events.map((e) => e['beaconId']), ids);
    expect(page.capped, capped);
  }

  Future<void> switchTo(int status) async {
    await getIt<CoordinationCase>().setBeaconStatus(
      beaconId: id,
      authorUserId: fieldAuthor,
      status: status,
    );
  }

  Future<DateTime> latestTransition(int to) async {
    final result = await f.db.execute('''
SELECT max(created_at) FROM public.beacon_activity_event
WHERE beacon_id = '$id' AND type = ${BeaconActivityEventTypeBits.beaconLifecycleChanged}
  AND diff->>'toStatus' = '$to'
''');
    return (result.single.single! as DateTime).toUtc();
  }

  test(
    'a timed hide overrides a pin and removes both transitions without marking them read',
    () async {
      await activateDashboard(f, daysAgo: 2);
      await f.beacon(id, forwarded: true);
      await f.pin(id);
      await switchTo(8);
      await getIt<ClosureCase>().close(authorId: fieldAuthor, beaconId: id);
      final before = await f.read();
      final unread = (await readDashboard()).map((e) => e.key).toList();
      expectIds(before, [id, id]);
      expect(unread, hasLength(2));
      Future<void> setVisibility({required bool hidden}) =>
          getIt<FieldVisibilityCase>().setHidden(
            viewerId: fieldViewer,
            targetKind: FieldTargetKind.request,
            targetId: id,
            hidden: hidden,
            duration: FieldHideDuration.day,
          );
      for (final expire in [false, true]) {
        await setVisibility(hidden: true);
        expect(await f.readable(id), isTrue);
        expectIds(await f.read(), []);
        expect(await readDashboard(), isEmpty);
        if (expire) {
          await f.db.execute(
            "UPDATE public.field_hidden SET expires_at = now() WHERE viewer_id = '$fieldViewer' AND target_id = '$id'",
          );
        } else {
          await setVisibility(hidden: false);
        }
        expect((await f.read()).events, before.events);
        expect((await readDashboard()).map((e) => e.key), unread);
      }
    },
  );

  test(
    'Dashboard activation and marks do not change the rolling Field query '
    'or expose publications to it',
    () async {
      await activateDashboard(f, daysAgo: 14);
      const old = 'Bfeoldclosed1';
      const fresh = 'Bfefresh0001';
      await f.beacon(old, status: 6, forwarded: true);
      final oldAt = await f.log(old, to: 6, at: "now() - interval '8 days'");
      await f.beacon(id, forwarded: true);
      await switchTo(8);
      final enoughAt = await latestTransition(8);
      await getIt<ClosureCase>().close(authorId: fieldAuthor, beaconId: id);
      final closedAt = await latestTransition(6);
      final before = await f.read();
      expectIds(before, [id, id]);
      expect(before.events.map((e) => e['type']), ['closure', 'enoughHelp']);
      expect(before.events.map(eventTime), [closedAt, enoughAt]);
      for (final event in before.events) {
        expect(event['title'], fieldTitle);
        expect(event['authorId'], fieldAuthor);
        expect(event['authorName'], 'Анна');
        expect(event['authorImage'], fieldAvatar);
      }
      await f.beacon(fresh, publicationTime: 'now()');
      expect((await f.read()).events, before.events);
      final unread = await readDashboard();
      for (final (type, at) in [
        (ConstellationFieldEventType.closure, closedAt),
        (ConstellationFieldEventType.enoughHelp, enoughAt),
      ]) {
        await markDashboardRead(
          DashboardEventIdentity.transition(id, type, at),
        );
      }
      final after = await f.read();
      expectIds(after, [id, id]);
      expect(after.events, before.events);
      final olderKey = transitionKey(old, 'closure', oldAt);
      expect(unread.map((e) => e.key), [
        '$fresh:newRequest',
        transitionKey(id, 'closure', closedAt),
        transitionKey(id, 'enoughHelp', enoughAt),
        olderKey,
      ]);
      expect((await readDashboard()).map((e) => e.key), [
        '$fresh:newRequest',
        olderKey,
      ]);
    },
  );

  test(
    'the seven-day limit applies to every read',
    () async {
      const old = 'Bfeold000001';
      const closed = 'Bferecent006';
      const oldClosed = 'Bfeold000006';
      final freshJwt = await f.strangerJwt();
      for (final request in [id, old, closed, oldClosed]) {
        await f.beacon(
          request,
          status: request == closed || request == oldClosed ? 6 : 8,
        );
        await f.forward(request, fieldAuthor, fieldStranger);
        expect(await f.readable(request, fieldStranger), isTrue);
      }
      final at = await f.log(id, at: "now() - interval '6 days 23 hours'");
      await f.log(old, at: "now() - interval '7 days 1 hour'");
      final closedAt = await f.log(
        closed,
        to: 6,
        at: "now() - interval '6 days 23 hours'",
      );
      await f.log(oldClosed, to: 6, at: "now() - interval '7 days 1 hour'");
      for (var i = 0; i < 2; i++) {
        final page = await f.read(token: freshJwt);
        expectIds(page, [closed, id]);
        expect(page.events.map(eventTime), [closedAt, at]);
      }
    },
  );

  test(
    're-entering enough help keeps the first key and creates a new key and time',
    () async {
      await f.beacon(id);
      await switchTo(8);
      final firstAt = await latestTransition(8);
      final initial = await f.post(f.jwt);
      final repeated = await f.post(f.jwt);
      await switchTo(0);
      final reopened = await f.post(f.jwt);
      await switchTo(8);
      final secondAt = await latestTransition(8);
      expect(secondAt.isAfter(firstAt), isTrue);
      final first = f.decode(initial);
      expectIds(first, [id]);
      final key = first.events.single['key'];
      for (final page in [first, f.decode(repeated), f.decode(reopened)]) {
        expectIds(page, [id]);
        expect(page.events.single['type'], 'enoughHelp');
        expect(page.events.single['key'], key);
        expect(eventTime(page.events.single), firstAt);
      }
      final latest = await f.read();
      expectIds(latest, [id, id]);
      expect(latest.events.map((e) => e['type']), ['enoughHelp', 'enoughHelp']);
      expect(latest.events.map(eventTime), [secondAt, firstAt]);
      expect(latest.events.last['key'], key);
      expect(latest.events.first['key'], isNot(key));
    },
  );

  test(
    'closing after enough help keeps both events and their distinct identities',
    () async {
      await f.beacon(id, forwarded: true);
      await switchTo(8);
      final at = await latestTransition(8);
      final before = await f.post(f.jwt);
      await getIt<ClosureCase>().close(authorId: fieldAuthor, beaconId: id);
      final closed = await latestTransition(6);
      final page = await f.read();
      expectIds(page, [id, id]);
      expect(page.events.map((e) => e['type']), ['closure', 'enoughHelp']);
      expect(page.events.map(eventTime), [closed, at]);
      expect(page.events.last['key'], f.decode(before).events.single['key']);
      expect(page.events.first['key'], isNot(page.events.last['key']));
    },
  );

  test(
    'a discoverable Request reaches a visible peer but not a stranger',
    () async {
      await f.beacon(id, status: 8);
      await f.log(id);
      expect(await f.readable(id), isTrue);
      expect(await f.readable(id, fieldStranger), isFalse);
      final other = await f.strangerJwt();
      expectIds(await f.read(), [id]);
      expectIds(await f.read(token: other), []);
    },
  );

  for (final reason in ['unpublished', 'own', 'hidden', 'inbox-rejected']) {
    test(
      'a readable but $reason Request is absent from Field events',
      () async {
        const control = 'Bfecontrol01';
        await f.beacon(control, status: 8);
        await f.log(control);
        await f.beacon(
          id,
          status: 8,
          author: reason == 'own' ? fieldViewer : fieldAuthor,
          published: reason != 'unpublished',
          forwarded: reason == 'inbox-rejected' || reason == 'unpublished',
        );
        await f.log(id);
        if (reason == 'hidden') await f.hide(id);
        if (reason == 'inbox-rejected') {
          final rejected = await f.db.execute('''
UPDATE public.inbox_item SET status = 2 WHERE user_id = '$fieldViewer' AND beacon_id = '$id' RETURNING beacon_id
''');
          expect(rejected.single.single, id);
        }
        expect(await f.readable(id), isTrue);
        expectIds(await f.read(), [control]);
      },
    );
  }

  test(
    'a non-discoverable forward needs the viewer’s own pin, not just read access',
    () async {
      await f.beacon(id, status: 8, forwarded: true, discoverable: false);
      final at = await f.log(id);
      expect(await f.readable(id), isTrue);
      // Someone else's pin must not make the Request available to this viewer.
      await f.db.execute(
        "INSERT INTO public.beacon_pinned (user_id, beacon_id) VALUES ('$fieldAuthor', '$id')",
      );
      final before = await f.post(f.jwt);
      await f.pin(id);
      expectIds(f.decode(before), []);
      final page = await f.read();
      expectIds(page, [id]);
      expect(eventTime(page.events.single), at);
    },
  );

  for (final viewerBlocks in [true, false]) {
    test(
      'an existing ${viewerBlocks ? 'viewer' : 'author'} block hides both transitions on the first read',
      () async {
        const control = 'Bfecontrol01';
        await f.beacon(control, status: 8);
        await f.log(control);
        await f.beacon(id, author: fieldOther, forwarded: true);
        await getIt<CoordinationCase>().setBeaconStatus(
          beaconId: id,
          authorUserId: fieldOther,
          status: 8,
        );
        await getIt<ClosureCase>().close(authorId: fieldOther, beaconId: id);
        expect(await f.readable(id), isTrue);
        if (viewerBlocks) {
          await f.block(fieldViewer, fieldOther);
        } else {
          await f.block(fieldOther, fieldViewer);
        }
        expect(await f.readable(id), isFalse);
        expectIds(await f.read(), [control]);
      },
    );
  }

  for (final loss in [
    'forward revoked',
    'viewer blocks author',
    'author blocks viewer',
  ]) {
    test(
      'the very next read drops both event types when access changes: $loss',
      () async {
        // The forward, not peer visibility, is the only content grant.
        await f.beacon(id, author: fieldOther, forwarded: true);
        await getIt<CoordinationCase>().setBeaconStatus(
          beaconId: id,
          authorUserId: fieldOther,
          status: 8,
        );
        await getIt<ClosureCase>().close(authorId: fieldOther, beaconId: id);
        expect(await f.readable(id), isTrue);
        final before = await f.post(f.jwt);
        switch (loss) {
          case 'forward revoked':
            await f.db.execute(
              "UPDATE public.beacon_forward_edge SET cancelled_at = now() WHERE beacon_id = '$id'",
            );
          case 'viewer blocks author':
            await f.block(fieldViewer, fieldOther);
          case 'author blocks viewer':
            await f.block(fieldOther, fieldViewer);
        }
        expect(await f.readable(id), isFalse);
        final prior = f.decode(before);
        expectIds(prior, [id, id]);
        expect(prior.events.map((e) => e['type']), ['closure', 'enoughHelp']);
        expectIds(await f.read(), []);
      },
    );
  }

  test(
    'events keep the exact Request title and author with and without an avatar',
    () async {
      const other = 'Bfeother0001';
      await f.beacon(id, status: 6, forwarded: true);
      await f.log(id, to: 6, at: "now() - interval '1 hour'");
      await f.beacon(
        other,
        title: 'Ремонт',
        author: fieldOther,
        status: 8,
        forwarded: true,
      );
      await f.log(other);
      final page = await f.read();
      expectIds(page, [other, id]);
      final closed = page.events.last;
      expect(closed['title'], 'Собрать теплицу');
      expect(closed['authorId'], fieldAuthor);
      expect(closed['authorName'], 'Анна');
      expect(closed['authorImage'], fieldAvatar);
      final enough = page.events.first;
      expect(enough['title'], 'Ремонт');
      expect(enough['authorId'], fieldOther);
      expect(enough['authorName'], 'Мария 1');
      expect(enough, containsPair('authorImage', isNull));
    },
  );

  test(
    'newest transitions first, equal times by ascending Request id, identical keys on repeat',
    () async {
      const a = 'Bfeorder0001';
      const b = 'Bfeorder0002';
      const c = 'Bfeorder0003';
      const d = 'Bfeorder0004';
      for (final request in [b, a, c, d]) {
        await f.beacon(
          request,
          status: request == b ? 6 : 8,
          forwarded: request == b,
        );
      }
      final tie = await f.log(b, to: 6, at: "now() - interval '1 hour'");
      await f.log(a, at: "'${tie.toIso8601String()}'::timestamptz");
      final oldest = await f.log(c, at: "now() - interval '3 hours'");
      final newest = await f.log(d);
      final first = await f.read();
      expectIds(first, [d, a, b, c]);
      expect(first.events.map(eventTime), [newest, tie, tie, oldest]);
      final second = await f.read();
      expectIds(second, [d, a, b, c]);
      expect(
        second.events.map((e) => e['key']),
        first.events.map((e) => e['key']),
      );
    },
  );

  group('The 150-event limit counts only permitted transitions', () {
    Future<void> seed(int n) async {
      await f.db.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status, is_discoverable, published_at)
SELECT 'Bfebatch' || i, '$fieldAuthor', 'Garden ' || i, '', 8, true, now() - interval '2 days'
FROM generate_series(1, $n) AS i
''');
      await f.db.execute('''
INSERT INTO public.beacon_activity_event (beacon_id, visibility, type, actor_id, diff, created_at)
SELECT 'Bfebatch' || i, ${BeaconActivityEventVisibilityBits.public}, ${BeaconActivityEventTypeBits.beaconLifecycleChanged},
  '$fieldAuthor', '{"fromStatus":0,"fromState":0,"toStatus":8,"toState":8,"reason":"enoughHelp"}',
  now() - interval '1 day' + i * interval '1 minute'
FROM generate_series(1, $n) AS i
''');
    }

    List<String> newest(int n) => [
      for (var i = n; i > 0 && i > n - 150; i--) 'Bfebatch$i',
    ];

    test('Dashboard returns the full unread history while Field still '
        'counts marked events against its cap', () async {
      await seed(151);
      final legacy = await f.read();
      expectIds(legacy, newest(151), capped: true);
      const markedId = 'Bfebatch151';
      final marked = legacy.events.singleWhere(
        (e) => e['beaconId'] == markedId,
      );
      expect(marked['type'], 'enoughHelp');
      final all = await readDashboard();
      await markDashboardRead(
        DashboardEventIdentity.transition(
          markedId,
          ConstellationFieldEventType.enoughHelp,
          eventTime(marked),
        ),
      );
      final after = await f.read();
      expectIds(after, newest(151), capped: true);
      expect(after.events, legacy.events);
      expect(all.map((e) => e.beaconId), ['Bfebatch151', ...newest(150)]);
      expect((await readDashboard()).map((e) => e.beaconId), newest(150));
    });

    for (final n in [150, 151]) {
      test(
        '$n permitted events return the newest 150 with capped = ${n > 150}',
        () async {
          await seed(n);
          expectIds(await f.read(), newest(n), capped: n > 150);
        },
      );
    }

    test(
      'two transitions of one Request take two places in the newest 150',
      () async {
        await seed(149);
        await f.beacon(id, forwarded: true);
        await switchTo(8);
        await getIt<ClosureCase>().close(authorId: fieldAuthor, beaconId: id);
        final page = await f.read();
        expectIds(page, [id, id, ...newest(149).take(148)], capped: true);
        expect(page.events.take(2).map((e) => e['type']), [
          'closure',
          'enoughHelp',
        ]);
      },
    );

    test(
      'newer unreadable, blocked and hidden rows neither displace nor count against 150 visible events',
      () async {
        await seed(150);
        const denied = 'Bfedenied001';
        const blocked = 'Bfeblocked01';
        const hidden = 'Bfehidden001';
        await f.beacon(denied, author: fieldStranger, status: 8);
        await f.beacon(blocked, author: fieldOther, status: 8, forwarded: true);
        await f.beacon(hidden, status: 8);
        for (final request in [denied, blocked, hidden]) {
          await f.log(request);
        }
        await f.block(fieldOther, fieldViewer);
        await f.hide(hidden);
        expect(await f.readable(denied), isFalse);
        expect(await f.readable(blocked), isFalse);
        expect(await f.readable(hidden), isTrue);
        expectIds(await f.read(), newest(150));
      },
    );

    test(
      'a transition older than seven days cannot tip the capped flag',
      () async {
        await seed(150);
        await f.beacon(id, status: 8);
        await f.log(id, at: "now() - interval '7 days 1 hour'");
        expectIds(await f.read(), newest(150));
      },
    );
  });
}
