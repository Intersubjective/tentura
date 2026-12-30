@Tags(['pg'])
library;

import 'package:test/test.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/domain/closure/closure_outcome.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/port/dashboard_read_storage_port.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';

import '../../support/dashboard_event_source_pg_fixture.dart';
import '../../support/field_events_pg_fixture.dart';

typedef _Event = (String, String, DateTime);

_Event _publication(String id, DateTime at) => (id, 'newRequest', at);

void _expectEvents(List<DashboardRow> rows, List<_Event> expected) {
  expect(
    rows.map((e) => (e.beaconId, e.type.name, e.occurredAt.toUtc())),
    expected,
  );
  expect(rows.map((e) => e.key), [
    for (final (id, type, at) in expected)
      if (type == 'newRequest')
        '$id:newRequest'
      else
        transitionKey(id, type, at),
  ]);
}

Future<void> main() async {
  final f = FieldEventsPgFixture();
  if (!await f.register('dashboard')) return;
  const id = 'Bdashrequest1';
  const control = 'Bdashcontrol1';
  const recent = "now() - interval '1 hour'";
  const ancient = "now() - interval '400 days'";
  final publication = DashboardEventIdentity.newRequest(id);

  Future<DateTime> published(String request) async {
    final row = await f.db.execute(
      "SELECT published_at FROM public.beacon WHERE id = '$request'",
    );
    expect(row, hasLength(1), reason: 'Missing Request $request');
    expect(row.single.single, isA<DateTime>(), reason: 'Unpublished $request');
    return (row.single.single! as DateTime).toUtc();
  }

  Future<_Event> addControl() async {
    await f.beacon(control, publicationTime: ancient);
    return _publication(control, await published(control));
  }

  Future<void> switchTo(BeaconStatus status) async {
    await getIt<CoordinationCase>().setBeaconStatus(
      beaconId: id,
      authorUserId: fieldAuthor,
      status: status.smallintValue,
    );
  }

  Future<void> offer(String helper) async {
    await f.forward(id, fieldAuthor, helper);
    await getIt<HelpOfferCase>().offerHelp(beaconId: id, userId: helper);
  }

  Future<void> accept(String helper) async {
    await getIt<CoordinationCase>().acceptHelpOffer(
      beaconId: id,
      offerUserId: helper,
      actorUserId: fieldAuthor,
    );
  }

  Future<void> close() =>
      getIt<ClosureCase>().close(authorId: fieldAuthor, beaconId: id);

  group('Dashboard publications', () {
    test('new viewers see both 400-day-old and hour-old joinable Requests '
        'with the current title and author', () async {
      await activateDashboard(f);
      await f.beacon(id, publicationTime: ancient);
      await f.beacon(control, title: 'Recent', publicationTime: recent);
      expect(await f.readable(id), isTrue);
      expect(await f.readable(control), isTrue);
      final legacy = await f.read();
      expect(legacy.events, isEmpty, reason: 'Field is transition-only');
      expect(legacy.capped, isFalse);
      final rows = await readDashboard();
      _expectEvents(rows, [
        _publication(control, await published(control)),
        _publication(id, await published(id)),
      ]);
      expect(rows.last.key, '$id:newRequest');
      expect(rows.map((e) => e.title), ['Recent', fieldTitle]);
      for (final event in rows) {
        expect(event.authorId, fieldAuthor);
        expect(event.authorName, 'Анна');
        final avatar = event.authorImage;
        expect({
          'id': avatar?.id,
          'author_id': avatar?.authorId,
          'hash': avatar?.hash,
          'width': avatar?.width,
          'height': avatar?.height,
        }, fieldAvatar);
      }
    });

    test(
      'only open and needs-more-help rows are joinable publications',
      () async {
        // Seed current states without history. A transition is not implied by a
        // status, and a recent published_at does not make a terminal row new.
        for (final status in [0, 7, 8, 5, 6, 1, 2]) {
          await f.beacon(
            'Bdashstatus0$status',
            status: status,
            publicationTime: status == 7
                ? recent
                : "now() - interval '2 hours'",
            forwarded: status != 2,
          );
        }
        const open = 'Bdashstatus00';
        const needsMoreHelpId = 'Bdashstatus07';
        _expectEvents(await readDashboard(), [
          _publication(needsMoreHelpId, await published(needsMoreHelpId)),
          _publication(open, await published(open)),
        ]);
      },
    );

    for (final discoverable in [true, false]) {
      test('a new temporary forward from a non-peer reveals the original '
          'publication (discoverable: $discoverable)', () async {
        await f.beacon(
          id,
          author: fieldOther,
          discoverable: discoverable,
          publicationTime: ancient,
        );
        final at = await published(id);
        expect(await f.readable(id), isFalse);
        expect(await readDashboard(), isEmpty);
        await f.forward(id, fieldOther, fieldViewer);
        expect(await f.readable(id), isTrue);
        final rows = await readDashboard();
        _expectEvents(rows, [_publication(id, at)]);
        expect(rows.single.authorId, fieldOther);
        expect(rows.single.authorImage, isNull);
        // Temporary presence admits the publication, not private transitions.
        await getIt<CoordinationCase>().setBeaconStatus(
          beaconId: id,
          authorUserId: fieldOther,
          status: 8,
        );
        final transitions = await readDashboard();
        if (discoverable) {
          final wire = (await f.read()).events.single;
          _expectEvents(transitions, [(id, 'enoughHelp', eventTime(wire))]);
        } else {
          expect(await f.readable(id), isTrue);
          expect(transitions, isEmpty);
        }
      });
    }

    test('only the viewer’s readable pin adds a private peer Request; '
        'strangers and pin placeholders contribute nothing', () async {
      const denied = 'Bdashdenied01';
      const stranger = 'Bdashoutside1';
      final keep = await addControl();
      await f.beacon(denied, author: fieldStranger);
      await f.pin(denied);
      await f.beacon(stranger, author: fieldOther);
      for (final request in [denied, stranger]) {
        expect(await f.readable(request), isFalse);
        await f.log(request);
      }
      await f.beacon(id, discoverable: false, forwarded: true);
      final at = await published(id);
      await f.db.execute('''
INSERT INTO public.beacon_pinned (user_id, beacon_id) VALUES ('$fieldAuthor', '$id')
''');
      expect(await f.readable(id), isTrue);
      _expectEvents(await readDashboard(), [keep]);
      await f.pin(id);
      _expectEvents(await readDashboard(), [_publication(id, at), keep]);
      await switchTo(BeaconStatus.enoughHelp);
      await close();
      final legacy = (await f.read()).events;
      expect(legacy.map((e) => e['type']), ['closure', 'enoughHelp']);
      final pinned = await readDashboard();
      _expectEvents(pinned, [
        (id, 'closure', eventTime(legacy.first)),
        (id, 'enoughHelp', eventTime(legacy.last)),
        keep,
      ]);
      expect(pinned.take(2).map((e) => e.key), legacy.map((e) => e['key']));
      await f.db.execute('''
DELETE FROM public.beacon_pinned WHERE user_id = '$fieldViewer' AND beacon_id = '$id'
''');
      expect(await f.readable(id), isTrue);
      _expectEvents(await readDashboard(), [keep]);
    });

    test(
      'publishing a nine-day-old draft creates one event; title, '
      'description and schedule edits neither replace nor revive it',
      () async {
        await f.beacon(id, status: 3, published: false);
        final draft = await f.db.execute(
          "SELECT created_at, published_at FROM public.beacon WHERE id = '$id'",
        );
        expect(draft.single[1], isNull);
        expect(await readDashboard(), isEmpty);
        final beacons = getIt<BeaconCase>();
        await beacons.publishDraft(userId: fieldAuthor, beaconId: id);
        final at = await published(id);
        expect(at.isAfter(draft.single[0]! as DateTime), isTrue);
        final event = _publication(id, at);
        _expectEvents(await readDashboard(), [event]);
        for (final read in [false, true]) {
          if (read) await markDashboardRead(publication);
          final title = read ? 'Another location' : 'New location';
          final description = read ? 'Outside' : 'Inside';
          for (final field in ['title', 'description', 'schedule']) {
            final end = field == 'schedule'
                ? DateTime.timestamp().add(const Duration(days: 3))
                : null;
            final edited = await beacons.update(
              userId: fieldAuthor,
              beaconId: id,
              title: title,
              description: field == 'title'
                  ? (read ? 'Inside' : 'Garden')
                  : description,
              endAt: end,
            );
            expect(edited.title, title);
            if (field == 'description') expect(edited.description, description);
            if (end != null) expect(edited.endAt, isNotNull);
            expect(await published(id), at);
            final rows = await readDashboard();
            _expectEvents(rows, [if (!read) event]);
            if (!read) expect(rows.single.title, title);
          }
        }
      },
    );

    test('own Requests never contribute publications or transitions', () async {
      final keep = await addControl();
      await f.beacon(id, author: fieldViewer);
      await f.pin(id);
      _expectEvents(await readDashboard(), [keep]);
      await getIt<CoordinationCase>().setBeaconStatus(
        beaconId: id,
        authorUserId: fieldViewer,
        status: 8,
      );
      _expectEvents(await readDashboard(), [keep]);
      await getIt<ClosureCase>().close(authorId: fieldViewer, beaconId: id);
      _expectEvents(await readDashboard(), [keep]);
    });

    test(
      'pending and accepted help each remove the viewer’s publication',
      () async {
        await f.beacon(id);
        final keep = await addControl();
        _expectEvents(await readDashboard(), [
          _publication(id, await published(id)),
          keep,
        ]);
        await offer(fieldViewer);
        expect(await f.readable(id), isTrue);
        _expectEvents(await readDashboard(), [keep]);
        await accept(fieldViewer);
        expect(await f.readable(id), isTrue);
        _expectEvents(await readDashboard(), [keep]);
        await getIt<BeaconRoomCase>().createMessage(
          beaconId: id,
          userId: fieldAuthor,
          body: 'Welcome to the team',
        );
        _expectEvents(await readDashboard(), [keep]);
      },
    );
  });

  group('Dashboard current access', () {
    for (final loss in [
      'Field hide',
      'inbox rejection',
      'sole forward revoked',
      'viewer blocks author',
      'author blocks viewer',
      'deletion',
    ]) {
      test('$loss drops publications and both transitions on the next read '
          'without losing unrelated news', () async {
        final keep = await addControl();
        const closed = 'Bdashclosed01';
        await f.beacon(id, author: fieldOther, forwarded: true);
        // Seed the closed state before granting access so the inbox row can
        // still be rejected rather than being closed-before-response.
        await f.beacon(closed, author: fieldOther, status: 6, forwarded: true);
        await f.pin(id);
        final enough = await f.log(closed, at: "now() - interval '1 day'");
        final closure = await f.log(closed, to: 6);
        final before = await readDashboard();
        final open = _publication(id, await published(id));
        const requests = [id, closed];
        switch (loss) {
          case 'Field hide':
            for (final request in requests) {
              await f.hide(request);
            }
          case 'inbox rejection':
            final rejected = await f.db.execute('''
UPDATE public.inbox_item SET status = 2 WHERE user_id = '$fieldViewer'
AND beacon_id IN ('$id', '$closed') RETURNING beacon_id
''');
            expect(rejected.map((r) => r.single), unorderedEquals(requests));
          case 'sole forward revoked':
            await f.db.execute('''
UPDATE public.beacon_forward_edge SET cancelled_at = now()
WHERE recipient_id = '$fieldViewer' AND beacon_id IN ('$id', '$closed')
''');
          case 'viewer blocks author':
            await f.block(fieldViewer, fieldOther);
          case 'author blocks viewer':
            await f.block(fieldOther, fieldViewer);
          case 'deletion':
            for (final request in requests) {
              await getIt<BeaconCase>().deleteById(
                beaconId: request,
                userId: fieldOther,
              );
            }
        }
        final after = await readDashboard();
        for (final request in requests) {
          expect(
            await f.readable(request),
            loss == 'Field hide' || loss == 'inbox rejection',
          );
        }
        _expectEvents(before, [
          (closed, 'closure', closure),
          (closed, 'enoughHelp', enough),
          open,
          keep,
        ]);
        _expectEvents(after, [keep]);
      });
    }

    test(
      'grants, publication marks and transition cutoffs are per viewer',
      () async {
        await activateDashboard(f, daysAgo: 14);
        await activateDashboard(f, viewer: fieldStranger);
        const shared = 'Bdashshared01';
        const closed = 'Bdashshared02';
        await f.beacon(id, publicationTime: ancient);
        await f.beacon(shared, publicationTime: recent);
        await f.beacon(
          closed,
          status: 6,
          forwarded: true,
          publicationTime: ancient,
        );
        for (final request in [shared, closed]) {
          await f.forward(request, fieldAuthor, fieldStranger);
          expect(await f.readable(request, fieldStranger), isTrue);
        }
        expect(await f.readable(id, fieldStranger), isFalse);
        final old = await f.log(closed, to: 6, at: "now() - interval '8 days'");
        final common = _publication(shared, await published(shared));
        final viewerOnly = _publication(id, await published(id));
        final closure = (closed, 'closure', old);
        _expectEvents(await readDashboard(), [common, closure, viewerOnly]);
        _expectEvents(await readDashboard(fieldStranger), [common]);
        await markDashboardRead(DashboardEventIdentity.newRequest(shared));
        _expectEvents(await readDashboard(), [closure, viewerOnly]);
        _expectEvents(await readDashboard(fieldStranger), [common]);
        await switchTo(BeaconStatus.enoughHelp);
        final enough = (await f.read()).events.single;
        _expectEvents(await readDashboard(), [
          (id, 'enoughHelp', eventTime(enough)),
          closure,
        ]);
        _expectEvents(await readDashboard(fieldStranger), [common]);
        await f.forward(id, fieldAuthor, fieldViewer);
        await close();
        final closedAt = eventTime((await f.read()).events.first);
        _expectEvents(await readDashboard(), [
          (id, 'closure', closedAt),
          (id, 'enoughHelp', eventTime(enough)),
          closure,
        ]);
        _expectEvents(await readDashboard(fieldStranger), [common]);
      },
    );
  });

  group('Dashboard transition history', () {
    for (final (status, type) in [(6, 'closure'), (8, 'enoughHelp')]) {
      test('$type uses the inclusive microsecond boundary and stays unread '
          'after day seven', () async {
        final activation = await activateDashboard(f, daysAgo: 14);
        final bound = activation.subtract(const Duration(hours: 168));
        final before = bound.subtract(const Duration(microseconds: 1));
        final expected = <_Event>[];
        for (final (suffix, time) in [
          ('eight', activation.add(const Duration(days: 6))),
          ('bound', bound),
          ('early', before),
          ('older', activation.subtract(const Duration(days: 8))),
        ]) {
          final request = 'Bdashcut$suffix';
          await f.beacon(
            request,
            status: status,
            publicationTime: ancient,
            forwarded: status == 6,
          );
          expect(await f.readable(request), isTrue);
          final logged = await f.log(
            request,
            to: status,
            at: "'${time.toIso8601String()}'::timestamptz",
          );
          expect(logged, time);
          if (suffix == 'eight' || suffix == 'bound') {
            expected.add((request, type, time));
          }
        }
        _expectEvents(await readDashboard(), expected);
        _expectEvents(await readDashboard(), expected);
      });
    }

    test('enough help re-entry logs two independent events and reopening '
        'restores the same unread publication', () async {
      await f.beacon(id, publicationTime: recent, forwarded: true);
      final news = _publication(id, await published(id));
      _expectEvents(await readDashboard(), [news]);
      await switchTo(BeaconStatus.enoughHelp);
      final firstWire = (await f.read()).events.single;
      final first = (id, 'enoughHelp', eventTime(firstWire));
      final enough = await readDashboard();
      _expectEvents(enough, [first]);
      expect(enough.single.key, firstWire['key']);
      expect(enough.single.key, isNot(publication.key));
      await switchTo(BeaconStatus.open);
      _expectEvents(await readDashboard(), [first, news]);
      await switchTo(BeaconStatus.enoughHelp);
      final wire = (await f.read()).events;
      final logs = await f.db.execute('''
SELECT created_at FROM public.beacon_activity_event
WHERE beacon_id = '$id' AND type = ${BeaconActivityEventTypeBits.beaconLifecycleChanged}
AND diff->>'toStatus' = '8' ORDER BY created_at DESC
''');
      expect(logs, hasLength(2));
      final second = (
        id,
        'enoughHelp',
        (logs.first.single! as DateTime).toUtc(),
      );
      expect(second.$3.isAfter(first.$3), isTrue);
      expect(first.$3, (logs.last.single! as DateTime).toUtc());
      final both = await readDashboard();
      _expectEvents(both, [second, first]);
      expect(both.map((e) => e.key), wire.map((e) => e['key']));
      await markDashboardRead(publication);
      _expectEvents(await readDashboard(), [second, first]);
      await markDashboardRead(
        DashboardEventIdentity.transition(
          id,
          ConstellationFieldEventType.enoughHelp,
          first.$3,
        ),
      );
      _expectEvents(await readDashboard(), [second]);
      await switchTo(BeaconStatus.open);
      _expectEvents(await readDashboard(), [second]);
      await close();
      final closed = (await f.read()).events.first;
      final at = eventTime(closed);
      final afterClose = await readDashboard();
      _expectEvents(afterClose, [(id, 'closure', at), second]);
      expect(afterClose.first.key, closed['key']);
      await markDashboardRead(
        DashboardEventIdentity.transition(
          id,
          ConstellationFieldEventType.closure,
          at,
        ),
      );
      _expectEvents(await readDashboard(), [second]);
      _expectEvents(await readDashboard(), [second]);
    });

    test('a previously read publication does not suppress the first '
        'enough-help transition', () async {
      await f.beacon(id, publicationTime: recent);
      final before = await readDashboard();
      await markDashboardRead(publication);
      expect(await readDashboard(), isEmpty);
      await switchTo(BeaconStatus.enoughHelp);
      final wire = (await f.read()).events.single;
      final after = await readDashboard();
      _expectEvents(before, [_publication(id, await published(id))]);
      _expectEvents(after, [(id, 'enoughHelp', eventTime(wire))]);
      expect(before.single.key, isNot(after.single.key));
      await switchTo(BeaconStatus.open);
      _expectEvents(await readDashboard(), [
        (id, 'enoughHelp', eventTime(wire)),
      ]);
    });
  });

  group('Dashboard event kinds and order', () {
    test(
      'other helpers offering, joining, writing and withdrawing add nothing',
      () async {
        final keep = await addControl();
        await f.beacon(id, forwarded: true);
        final rows = [_publication(id, await published(id)), keep];
        final helper = fieldHelpers.first;
        await offer(helper);
        _expectEvents(await readDashboard(), rows);
        await accept(helper);
        _expectEvents(await readDashboard(), rows);
        await getIt<BeaconRoomCase>().createMessage(
          beaconId: id,
          userId: helper,
          body: 'I can bring the tools',
        );
        _expectEvents(await readDashboard(), rows);
        await getIt<HelpOfferCase>().withdraw(
          beaconId: id,
          userId: helper,
          withdrawReason: 'timing',
        );
        _expectEvents(await readDashboard(), rows);
      },
    );

    test('needs-more-help keeps the publication until cancellation', () async {
      final keep = await addControl();
      await f.beacon(id, forwarded: true);
      final rows = [_publication(id, await published(id)), keep];
      _expectEvents(await readDashboard(), rows);
      await switchTo(BeaconStatus.needsMoreHelp);
      _expectEvents(await readDashboard(), rows);
      await getIt<BeaconCase>().beaconCancel(beaconId: id, userId: fieldAuthor);
      _expectEvents(await readDashboard(), [keep]);
    });

    test('entering and extending review and recording a helper outcome add '
        'nothing; reopening only restores the original publication', () async {
      final keep = await addControl();
      await f.beacon(id, forwarded: true);
      final news = _publication(id, await published(id));
      for (final helper in fieldHelpers) {
        await offer(helper);
        await accept(helper);
      }
      _expectEvents(await readDashboard(), [news, keep]);
      await close();
      expect(await f.readable(id), isTrue);
      _expectEvents(await readDashboard(), [keep]);
      final closure = getIt<ClosureCase>();
      await closure.extend(authorId: fieldAuthor, beaconId: id);
      _expectEvents(await readDashboard(), [keep]);
      final epoch = await f.db.execute(
        "SELECT epoch FROM public.beacon_closure WHERE beacon_id = '$id'",
      );
      await closure.saveOutcome(
        authorId: fieldAuthor,
        beaconId: id,
        expectedEpoch: epoch.single.single! as int,
        helperId: fieldHelpers.first,
        outcome: ClosureOutcome.done,
      );
      _expectEvents(await readDashboard(), [keep]);
      await closure.reopen(authorId: fieldAuthor, beaconId: id);
      _expectEvents(await readDashboard(), [news, keep]);
    });

    test(
      'publishing and closing a readable pinned Post add no event',
      () async {
        final keep = await addControl();
        final post = await getIt<BeaconCase>().create(
          userId: fieldAuthor,
          title: '',
          kind: BeaconKind.post,
          isDiscoverable: false,
        );
        final posts = getIt<PostCase>();
        await posts.publish(
          authorId: fieldAuthor,
          beaconId: post.id,
          body: 'A garden update',
          mentionUserIds: const [],
          mentionOffsets: const [],
          mentionLengths: const [],
          recipientIds: const [],
          notes: const {},
        );
        await f.forward(post.id, fieldAuthor, fieldViewer);
        await f.pin(post.id);
        expect(await f.readable(post.id), isTrue);
        _expectEvents(await readDashboard(), [keep]);
        await posts.close(userId: fieldAuthor, beaconId: post.id);
        expect(await f.readable(post.id), isTrue);
        _expectEvents(await readDashboard(), [keep]);
      },
    );

    test('unread events interleave by time then Request id on every read; '
        'excluded rows do not count', () async {
      const a = 'Bdashorder001';
      const b = 'Bdashorder002';
      const c = 'Bdashorder003';
      const d = 'Bdashorder004';
      const hidden = 'Bdashhidden01';
      const blocked = 'Bdashblocked1';
      const denied = 'Bdashdenied01';
      final oldest = await addControl();
      await f.beacon(c, status: 8);
      final tie = await f.log(c, at: recent);
      final tiedTime = "'${tie.toIso8601String()}'::timestamptz";
      await f.beacon(b, publicationTime: tiedTime);
      await f.beacon(a, status: 6, forwarded: true);
      await f.log(a, to: 6, at: tiedTime);
      await f.beacon(d, status: 6, forwarded: true);
      final newest = await f.log(d, to: 6, at: "now() - interval '1 minute'");
      await f.beacon(id, publicationTime: 'now()');
      await markDashboardRead(publication);
      await f.beacon(hidden, publicationTime: 'now()');
      await f.hide(hidden);
      await f.beacon(blocked, author: fieldOther, forwarded: true);
      await f.pin(blocked);
      await f.block(fieldOther, fieldViewer);
      await f.beacon(denied, author: fieldStranger);
      for (final request in [hidden, blocked, denied]) {
        await f.log(request);
      }
      final expected = [
        (d, 'closure', newest),
        (a, 'closure', tie),
        _publication(b, tie),
        (c, 'enoughHelp', tie),
        oldest,
      ];
      _expectEvents(await readDashboard(), expected);
      _expectEvents(await readDashboard(), expected);
    });
  });
}
