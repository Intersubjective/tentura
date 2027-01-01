@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/main_db_pool.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/domain/use_case/user_erasure_case.dart';

import '../../support/dashboard_event_source_pg_fixture.dart'
    show activateDashboard;
import '../../support/dashboard_results_pg_fixture.dart';
import '../../support/field_events_pg_fixture.dart';
import '../../support/query_counter.dart';

const _sameTime = "'2026-01-03T08:15:12.123456Z'::timestamptz";
const _emptyRoster = {'total': 0, 'people': <Json>[], 'continuation': null};

Future<void> main() async {
  final f = DashboardResultsFixture();
  if (!await f.register('results')) return;
  final field = f.field;
  final a = resultId(1);
  final b = resultId(2);
  final c = resultId(3);
  final d = resultId(4);

  Future<void> expectOnly(List<String> ids, {String? bearer}) async {
    final page = await f.page(bearer: bearer);
    expect(page.ids, ids);
    expect(page['continuation'], isNull);
  }

  test('only published Requests closed with explicit success qualify', () async {
    for (final (id, choice) in [(a, true), (b, false), (c, null)]) {
      await field.beacon(id, forwarded: true);
      await f.admit(id, [fieldHelpers.first]);
      await f.close(id, confirmed: choice);
    }
    await f.seed(
      d,
      confirmed: false,
      at: "now() - interval '400 days'",
    );
    await f.openReview(resultId(5));
    for (final (i, status) in [
      BeaconStatus.open,
      BeaconStatus.needsMoreHelp,
      BeaconStatus.enoughHelp,
      BeaconStatus.cancelled,
      BeaconStatus.deleted,
    ].indexed) {
      // A stale confirmation and closure event must not override current state.
      await f.seed(
        resultId(6 + i),
        status: status,
        author: fieldViewer,
        forwarded: false,
      );
    }
    await f.seed(
      resultId(11),
      author: fieldViewer,
      published: false,
      forwarded: false,
    );
    final post = resultId(12);
    await f.sql('''
INSERT INTO public.beacon (id, user_id, title, description, status, kind, is_discoverable, published_at)
VALUES ('$post', '$fieldViewer', '', '', 6, 1, false, now())
''');
    await f.sql(
      "INSERT INTO public.beacon_participant (beacon_id, user_id, room_access) VALUES ('$post', '${fieldHelpers.first}', 3)",
    );
    await f.confirm(post);
    await field.log(post, to: 6);
    // The author can read even an unpublished row; access alone isn't enough.
    await expectOnly([a]);
  });

  test(
    'only the final attempt contributes success and closure time after reopening',
    () async {
      await activateDashboard(field);
      for (final id in [a, b]) {
        await f.openReview(id);
        await f.stack.closure.reopen(
          authorId: fieldAuthor,
          beaconId: id,
          expectedEpoch: 1,
        );
        await f.close(id, confirmed: id == b ? true : null);
        expect((await f.stack.closures.liveEpoch(id))!.epoch, 2);
        await f.finalize(id);
      }
      final event = (await f.closureEvents()).singleWhere(
        (e) => e['beaconId'] == b,
      );
      final expected = eventTime(event);
      expect(expected, await f.closedAt(b));
      final page = await f.page();
      expect(page.ids, [b]);
      expect(
        DateTime.parse(page.results.single['closedAt']! as String),
        expected,
      );
    },
  );

  test(
    'editing an old result preserves the latest Closed transition and newest-first order',
    () async {
      final old = await f.seed(a, at: "now() - interval '400 days'");
      await field.log(a, to: 6, at: "now() - interval '420 days'");
      final recent = await f.seed(b, at: "now() - interval '1 day'");
      await f.sql(
        "UPDATE public.beacon SET description = 'Edited later', updated_at = now() WHERE id = '$a'",
      );
      final page = await f.page();
      expect(page.ids, [b, a]);
      expect(
        page.results.map((r) => DateTime.parse(r['closedAt']! as String)),
        [recent, old],
      );
    },
  );

  test(
    'no helper, pending, declined and withdrawn offers do not qualify as acceptance',
    () async {
      await f.seed(a, helpers: [fieldHelpers.first]);
      await field.beacon(b, forwarded: true);
      await f.close(b, confirmed: true);
      expect((await f.stack.confirmation(b)).published, isTrue);
      for (final (i, state) in ['pending', 'declined', 'withdrawn'].indexed) {
        final id = resultId(i + 3);
        await field.beacon(id, forwarded: true);
        await f.offer(id, fieldHelpers.first, state);
        await f.close(id, confirmed: true);
        expect((await f.stack.confirmation(id)).published, isTrue);
        expect(
          await field.db.execute(
            "SELECT 1 FROM public.beacon_admitted_helper WHERE beacon_id = '$id'",
          ),
          isEmpty,
        );
      }
      await expectOnly([a]);
    },
  );

  test(
    'a sole accepted but protected helper qualifies without disclosing identity or count',
    () async {
      final blank = personId(56);
      await f.sql(
        '''UPDATE public."user" SET display_name = E' \\t\\n ' WHERE id = '$blank' ''',
      );
      final protected = [personId(1), personId(2), blank];
      for (final (i, id) in [a, b, c].indexed) {
        await f.seed(id, helpers: [protected[i]], at: _sameTime);
      }
      await field.block(fieldViewer, protected[0]);
      await field.block(protected[1], fieldViewer);
      final page = await f.page();
      expect(page.ids, [a, b, c]);
      for (final row in page.results) {
        expect(row.helpers, _emptyRoster);
      }
      for (final value in [...protected, 'Helper #1.', 'Helper #2.']) {
        expect(jsonEncode(page), isNot(contains(value)));
      }
    },
  );

  test(
    'an author-helper block removes the admission itself in either direction',
    () async {
      await f.seed(a, helpers: [personId(1)]);
      await f.seed(b, helpers: [personId(2)]);
      await f.seed(c, helpers: [personId(3)]);
      await field.block(fieldAuthor, personId(1));
      await field.block(personId(2), fieldAuthor);
      await expectOnly([c]);
    },
  );

  test(
    'erasure removes authors and accepted helpers before qualification and counting',
    () async {
      final erased = personId(54);
      final author = personId(55);
      await f.seed(a, helpers: [erased, personId(2)]);
      await f.seed(b, helpers: [erased]);
      await f.seed(c, author: author);
      for (final id in [erased, author]) {
        expect(await getIt<AccountErasureCase>().deleteById(id: id), isTrue);
      }
      final page = await f.page();
      expect(page.ids, [a]);
      expect(page.results.single.helpers, {
        'total': 1,
        'people': [person(2)],
        'continuation': null,
      });
      expect(jsonEncode(page), isNot(contains(erased)));
      expect(jsonEncode(page), isNot(contains('Helper #54.')));
    },
  );

  for (final (role, allowed) in [
    ('author', true),
    ('active recipient', true),
    ('accepted helper', true),
    ('parent Request member', true),
    ('stranger', false),
    ('mutual trust only', false),
    ('cancelled recipient', false),
    ('blocked by author', false),
    ('blocks author', false),
  ]) {
    test(
      'results respect existing content access for the $role without changing it',
      () async {
        final viewer = switch (role) {
          'accepted helper' => personId(1),
          'cancelled recipient' => fieldViewer,
          _ => fieldStranger,
        };
        if (role == 'parent Request member') {
          await field.beacon(b, author: fieldOther, discoverable: false);
          await f.admit(b, [viewer]);
          await f.sql('''
INSERT INTO public.beacon (id, user_id, title, description, status, parent_beacon_id, published_at, is_discoverable)
VALUES ('$a', '$fieldAuthor', '$fieldTitle', '', 6, '$b', now(), false)
''');
          await f.admit(a, [personId(1)]);
          await f.confirm(a);
          await field.log(a, to: 6);
        } else {
          await f.seed(
            a,
            author: role == 'author' ? viewer : fieldAuthor,
            forwarded: false,
            helpers: [personId(1)],
            discoverable: role == 'mutual trust only',
          );
        }
        switch (role) {
          case 'accepted helper':
            expect(await field.readable(a, viewer), isTrue);
            // Make admission the sole access route, not a pending offer.
            await f.sql(
              "DELETE FROM public.beacon_help_offer WHERE beacon_id = '$a' AND user_id = '$viewer'",
            );
            expect(
              await field.db.execute(
                "SELECT 1 FROM public.beacon_admitted_helper WHERE beacon_id = '$a' AND user_id = '$viewer'",
              ),
              hasLength(1),
            );
          case 'active recipient' ||
              'cancelled recipient' ||
              'blocked by author' ||
              'blocks author':
            await field.forward(a, fieldAuthor, viewer);
            expect(await field.readable(a, viewer), isTrue);
            if (role == 'cancelled recipient') await f.revoke(a);
            if (role == 'blocked by author') {
              await field.block(fieldAuthor, viewer);
            }
            if (role == 'blocks author') await field.block(viewer, fieldAuthor);
          case 'mutual trust only':
            await f.sql('''
INSERT INTO public.vote_user (subject, object, amount)
VALUES ('$viewer', '$fieldAuthor', 1), ('$fieldAuthor', '$viewer', 1)
''');
            addTearDown(
              () => f.sql('''
DELETE FROM public.vote_user WHERE (subject, object) IN
  (('$viewer', '$fieldAuthor'), ('$fieldAuthor', '$viewer'))
'''),
            );
        }
        final bearer = await f.token(viewer);
        final before = await field.readable(a, viewer);
        expect(before, allowed);
        final page = await f.page(bearer: bearer);
        expect(await field.readable(a, viewer), before);
        expect(page.ids, [if (allowed) a]);
        if (allowed) {
          expect(page.results.single.helpers, {
            'total': 1,
            'people': [person(1)],
            'continuation': null,
          });
        }
      },
    );
  }

  test(
    'Field hide, unhide and inbox rejection affect only that reader and Request',
    () async {
      await f.seed(a, helpers: [personId(1)], at: _sameTime);
      await f.seed(b, at: _sameTime);
      for (final id in [a, b]) {
        await field.forward(id, fieldAuthor, fieldStranger);
      }
      final other = await field.strangerJwt();
      Future<void> check({required bool visible}) async {
        expect(await field.readable(a), isTrue);
        await expectOnly([if (visible) a, b]);
        await expectOnly([a, b], bearer: other);
      }

      // field_hide_is_effective (m0290): a newer forward supersedes B’s old hide.
      await f.sql(
        "INSERT INTO public.field_hidden (viewer_id, target_kind, target_id, hidden_at) VALUES ('$fieldViewer', 0, '$b', now() - interval '1 day')",
      );
      await field.hide(a);
      await check(visible: false);
      await f.sql("DELETE FROM public.field_hidden WHERE target_id = '$a'");
      await check(visible: true);
      await f.sql('''
INSERT INTO public.field_hidden (viewer_id, target_kind, target_id)
VALUES ('$fieldViewer', 2, '$fieldAuthor'), ('$fieldViewer', 2, '${personId(1)}')
''');
      await check(visible: true);
      expect(
        await field.db.execute('''
UPDATE public.inbox_item SET status = 2 WHERE user_id = '$fieldViewer' AND beacon_id = '$a' RETURNING beacon_id
'''),
        hasLength(1),
      );
      await check(visible: false);
    },
  );

  test(
    'eight equal-time closed results page in ascending ID order without open Requests',
    () async {
      final ids = List.generate(8, resultId);
      for (final id in ids.reversed) {
        await f.seed(id, at: _sameTime);
      }
      String? cursor;
      for (var i = 0; i < 8; i += 2) {
        final page = await f.page(limit: 2, after: cursor);
        expect(page.ids, ids.sublist(i, i + 2));
        if (i == 6) {
          expect(page['continuation'], isNull);
        } else {
          cursor = page.next;
        }
      }
    },
  );

  test(
    'a cursor survives loss of its anchor and skips newly inaccessible results',
    () async {
      for (final id in [a, b, c, d]) {
        await f.seed(id, title: 'Title for $id', at: _sameTime);
      }
      final first = await f.page(limit: 2);
      expect(first.ids, [a, b]);
      final cursor = first.next;
      await f.revoke(b);
      await f.revoke(c);
      final last = await f.page(limit: 2, after: cursor);
      expect(last.ids, [d]);
      expect(last['continuation'], isNull);
      for (final id in [b, c]) {
        expect(jsonEncode(last), isNot(contains(id)));
      }
    },
  );

  test(
    'one, eight and fifty three-helper results use the same number of SQL statements',
    () async {
      final counter = QueryCounter();
      final db = TenturaDb.scoped(
        getIt<MainDbPool>(),
        scopeInterceptor: () => counter,
      );
      addTearDown(db.close);
      // Verify this scope observes a real request through the router before
      // measuring the new read. No fixture or probe SQL enters the counts.
      await db.withConnectionScope(() async {
        final body = await f.post(
          '{ dashboardEvents { totalUnread } }',
          bearer: f.jwt,
        );
        body.data('dashboardEvents');
        expect(counter.count, greaterThan(0));
      });
      List<String> helpersFor(int i) => [
        personId(i + 1),
        personId(51),
        personId(52),
      ];
      final counts = <int>[];
      final ids = <String>[];
      for (final size in [1, 8, 50]) {
        while (ids.length < size) {
          ids.add(resultId(ids.length));
          await f.seed(
            ids.last,
            helpers: helpersFor(ids.length - 1),
            at: _sameTime,
          );
        }
        counter.reset();
        final page = await db.withConnectionScope(() => f.page(limit: 50));
        expect(page.ids, ids);
        expect(page['continuation'], isNull);
        for (final (i, row) in page.results.indexed) {
          expect(row.helpers['total'], 3);
          expect(row.helpers.rows('people').map((p) => p['id']), helpersFor(i));
        }
        expect(counter.count, greaterThan(0));
        counts.add(counter.count);
      }
      expect(counts, everyElement(counts.first));
    },
  );
}
