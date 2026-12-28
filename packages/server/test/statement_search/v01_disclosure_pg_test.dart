@Tags(['pg'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/query/_queries_all.dart';
import 'package:tentura_server/data/repository/statement_review_delivery_repository.dart';

import '../agent/mcp/mcp_people_read_pg_fixture.dart' show jsonRows;
import '../support/field_search_api.dart';
import '../support/statement_consent_fixture.dart';
import '../support/statement_disclosure_probe.dart';
import 'disclosure_accounts.dart';
import 'search_mcp_fixture.dart';
import 'statement_mcp_fixture.dart';

void main() {
  late DisclosureAccounts s;
  late StatementConsentFixture f;
  setUpAll(() async {
    s = await DisclosureAccounts.start();
    f = s.f;
  });
  setUp(() => s.reset());

  Future<void> detail(String id) async {
    final row = await f.call<Json>(c, 'statementProfileDetail', {
      'revisionId': id,
    });
    expect(
      row,
      allOf(
        containsPair('revisionId', id),
        containsPair('authorId', a),
        containsPair('text', s.bestText),
      ),
    );
  }

  test(
    'An invisible author leaves the same complete search, profile, suggestions and Activity replies as no submission',
    () async {
      await s.seed(Retrieval.combined);
      await s.api.expectSees(c, {b, d}, hidden: {a});
      final absent = await s.read(activity: true, reviewer: c);
      s.expectRank(absent);
      await s.approve();
      final hidden = await s.read(activity: true, reviewer: c);
      s.same(absent, hidden);
      expect(list(hidden, reviews), isEmpty);
      await f.expectNoActivity(c);
      for (final id in [s.best.revisionId, 'R000000000000']) {
        await f.refused(c, 'statementProfileDetail', {'revisionId': id});
      }
    },
  );

  for (final mode in Retrieval.values) {
    test(
      'Field and Forward with ${mode.label} rerank only visible quotes on either lost sightline, restoration and withdrawal',
      () async {
        for (final (name, args) in [
          (field, ['query', 'context', 'cursor']),
          (forward, ['beaconId', 'query', 'context']),
        ]) {
          expect(
            queriesAll
                .singleWhere((op) => op.name == name)
                .inputs
                .map((input) => input.name),
            unorderedEquals(args),
          );
        }
        await s.seed(mode);
        final absent = await s.read();
        s.expectRank(absent);
        await f.trust(c, a);
        await f.disconnect(b, a);
        final withoutSubjectConsent = await s.read();
        await f.trust(b, a);
        await f.disconnect(c, a);
        await s.approve();
        final decisions = await s.decisions();
        final hidden = await s.read();
        s.same(absent, hidden);
        await f.trust(c, a);
        s.expectRank(await s.read(), winning: true);
        await f.disconnect(c, a);
        s.same(absent, await s.read());
        await f.trust(c, a);
        await f.disconnect(b, a);
        await s.api.expectSees(c, {a, b, d});
        final lost = await s.read();
        s
          ..same(withoutSubjectConsent, lost)
          ..sameDiscovery(hidden, lost)
          ..expectRank(lost);
        await f.trust(b, a);
        s.expectRank(await s.read(), winning: true);
        expect(await s.decisions(), decisions);
        await f.disconnect(c, a);
        await s.api.withdraw(s.weak, by: d);
        s.expectRank(await s.read(), alternative: false);
      },
    );
    if (!mode.usesVectors) continue;
    for (final operation in [field, forward]) {
      test(
        '$operation with ${mode.label} discards a withdrawn winner while waiting for the query vector',
        () async {
          await s.seed(mode);
          await f.trust(c, a);
          final absent = await s.gql(c, operation);
          await s.approve();
          s.expectRank(await s.read(), winning: true);
          var withdrawn = false;
          s.encoder.readyAfter(() async {
            s.encoder.ready();
            await s.api.withdraw(s.best, by: a);
            withdrawn = true;
          });
          final finished = await s.gql(c, operation);
          expect(withdrawn, isTrue);
          expect(finished.body, absent.body);
          expect(hitIds(ranked(finished), peopleGroup), [d, b]);
          expect(
            hits(ranked(finished), peopleGroup).last,
            containsPair('quote', isQuote(s.weak, by: d, text: s.weakText)),
          );
          s.probe.check(absent, finished.body, count: 2);
          s.probe.ranking(finished);
          s.probe.verify();
        },
      );
    }
  }

  for (final change in ['withdrawal', 'visibility loss', 'block']) {
    test(
      'A Field cursor cannot survive $change and both transports restart with every remaining person once',
      () async {
        await s.seed(Retrieval.keywords, alternative: false);
        await f.trust(c, a);
        final remaining = [d];
        for (var i = 1; i <= 22; i++) {
          final person = await s.api.person(i);
          await s.api.trustAll([(c, person), (d, person)]);
          await s.api.approved(oneTerm, by: d, about: person);
          remaining.add(person);
        }
        await s.approve();
        Future<Capture> page({required bool mcp, String? cursor}) => mcp
            ? s.call(c, searchTool, {
                'query': rankedQuery,
                'context': '',
                'cursor': ?cursor,
              })
            : s.gql(c, field, {'cursor': ?cursor});
        final app = await page(mcp: false);
        final toolPage = await page(mcp: true);
        for (final first in [app, toolPage]) {
          expect(hitIds(payload(first), peopleGroup).first, b);
          expect(
            hits(payload(first), peopleGroup).first['quote'],
            containsPair('revisionId', s.best.revisionId),
          );
        }
        final appCursor = cursorOf(payload(app));
        final toolCursor = cursorOf(payload(toolPage));
        final continuation = await page(mcp: false, cursor: appCursor);
        expect(hitIds(payload(continuation), peopleGroup), isNotEmpty);
        s.search.expectSamePeople(
          payload(await page(mcp: true, cursor: toolCursor))['people'],
          payload(continuation)['people'],
        );
        switch (change) {
          case 'withdrawal':
            await s.api.withdraw(s.best, by: a);
          case 'visibility loss':
            await f.disconnect(c, a);
          case 'block':
            await f.block(c, a);
        }
        final ids = [
          ...remaining,
          a,
          b,
          c,
          s.best.statementId,
          s.best.revisionId,
        ];
        expectStale(await s.api.send(rankedQuery, cursor: appCursor), ids);
        final stale = await s.agent.send(c, searchTool, {
          'query': rankedQuery,
          'context': '',
          'cursor': toolCursor,
        });
        expectCode(stale, 'stale_cursor');
        for (final id in ids) {
          expect(stale.body, isNot(contains(id)));
        }
        _noRows(jsonDecode(stale.body));
        for (final mcp in [false, true]) {
          final seen = <String>[];
          String? cursor;
          do {
            final reply = await page(mcp: mcp, cursor: cursor);
            final people = hitIds(payload(reply), peopleGroup);
            expect(people, isNotEmpty);
            seen.addAll(people);
            expect(seen.length, lessThanOrEqualTo(remaining.length));
            s.probe.check(reply, reply.body, count: people.length);
            if (cursor == null) s.probe.ranking(reply);
            cursor = payload(reply)['nextCursor'] as String?;
          } while (cursor != null);
          expect(seen, unorderedEquals(remaining));
        }
        s.probe.verify();
      },
    );
  }

  test(
    'A fresh session with empty visibility cache cannot replay an old revision, query or Request until sight returns',
    () async {
      await s.seed(Retrieval.combined);
      final absent = await s.read();
      await f.trust(c, a);
      await s.approve();
      final decisions = await s.decisions();
      final saved = await s.read();
      s.expectRank(saved, winning: true);
      final id = revisionOf(
        list(saved, profile).singleWhere((r) => r['authorId'] == a),
      );
      await detail(id);
      Future<void> coldStart() async {
        await f.pg.execute('TRUNCATE public.person_visible_set_cache');
        await f.newSession(c);
        s.newAgentSession();
      }

      await f.disconnect(c, a);
      await coldStart();
      await f.refused(c, 'statementProfileDetail', {'revisionId': id});
      final hidden = await s.read();
      s.same(absent, hidden);
      await f.trust(c, a);
      await coldStart();
      await detail(id);
      s.expectRank(await s.read(), winning: true);
      expect(await s.decisions(), decisions);
    },
  );

  for (final (pair, x, y) in [('C–A', c, a), ('C–B', c, b), ('B–A', b, a)]) {
    for (final (scenario, from, to) in [
      ('active shared Request', x, y),
      ('block by ${pair[0]}', x, y),
      ('block by ${pair[2]}', y, x),
    ]) {
      final bond = scenario.startsWith('active');
      test(
        '$pair $scenario cannot disclose a statement across a missing pair; restoration needs no new decision',
        () async {
          await s.seed(Retrieval.keywords, alternative: false);
          await f.trust(c, a);
          if (bond) await f.bond(x, y);
          Future<void> revoke() async {
            if (!bond) return f.block(from, to);
            await f.disconnect(x, y);
            expect(
              await f.people.bondPeerIds(viewerId: x),
              contains(y),
              reason:
                  '$pair must still share an active Request after losing visibility',
            );
            expect(
              await f.people.mutuallyVisiblePeerIds(
                viewerId: x,
                peerIds: [y],
                context: '',
              ),
              isEmpty,
            );
          }

          Future<void> restore() => bond ? f.trust(x, y) : f.unblock(from, to);
          await revoke();
          final reviewer = x == b ? b : c;
          final absent = await s.read(reviewer: reviewer);
          await restore();
          await s.approve();
          s.expectRank(await s.read(), winning: true, alternative: false);
          final decisions = await s.decisions();
          if (x == b) {
            expect(
              (await f.reviews()).single,
              containsPair('revisionId', s.best.revisionId),
            );
          }
          await revoke();
          final hidden = await s.read(reviewer: reviewer);
          s.same(absent, hidden);
          expect(list(hidden, reviews), isEmpty);
          expect(list(hidden, profile), isEmpty);
          for (final op in [field, forward]) {
            expect(
              hitIds(payload(hidden[op]!), peopleGroup),
              isNot(contains(b)),
            );
          }
          if (bond && y == b) {
            await s.suggestions.forward(s.request, [b], delivered: [b]);
            final row = (await s.suggestions.edges(s.request)).single;
            expect(row, containsPair('recipient_id', b));
            expect(row, containsPair('sender_id', c));
            for (final value in [
              s.best.statementId,
              s.best.revisionId,
              s.bestText,
              s.middle.statementId,
              s.middle.revisionId,
              s.middleText,
            ]) {
              expect(jsonEncode(row), isNot(contains(value)));
            }
          }
          await restore();
          await detail(s.best.revisionId);
          final restored = await s.read();
          expect(
            hits(payload(restored[field]!), peopleGroup).first,
            isQuoted(b, 'wholeQuery', isQuote(s.best, by: a, text: s.bestText)),
          );
          if (!bond || y != b) {
            s.expectRank(restored, winning: true, alternative: false);
          }
          expect(await s.decisions(), decisions);
          // Even when there were no ranked rows a fabricated extra hit must fail.
          // With C–A visibility, A can still legitimately appear in the
          // manual candidates list. Check the entire envelope against absence
          // above, and mutate only surfaces without that unrelated identity.
          for (final op in [field, searchTool, forward]) {
            final clean = hidden[op]!;
            final rows = ranked(clean)['people']! as List<Object?>;
            s.probe.control(
              clean,
              'inflatedCount',
              (copy) => (ranked(copy)['people']! as List<Object?>).add({
                'id': b,
                'reason': 'keyword',
                'quote': null,
              }),
              count: rows.length,
            );
          }
          s.probe.verify();
        },
      );
    }
  }
  Future<Capture> counters(String actor) => s.call(
    actor,
    'tentura_attention_reconcile',
    {'operation_id': 'summary-$actor'},
  );

  test(
    'One comparator rejects isolated attribution, quote, order, reason, row and badge changes in app, tool and socket replies',
    () async {
      await s.seed(Retrieval.keywords);
      final socket = await DisclosureEvents.listen(f, b);
      final absent = await s.read(activity: true, reviewer: c);
      await s.approve(text: statementText);
      final hidden = await s.read(activity: true, reviewer: c);
      s.same(absent, hidden);
      final notification = (await socket.drain()).firstWhere(_notification);
      final probe = s.probe;
      for (final name in [field, searchTool, forward, candidatesTool]) {
        final reply = hidden[name]!;
        probe
          ..privateValues(reply)
          ..ranking(reply);
      }
      probe
        ..privateValues(frame(notification))
        ..extraRow(hidden[profile]!)
        ..extraRow(hidden[personStatementsTool]!)
        ..unread(hidden['attentionFeed']!)
        ..unread(hidden['attentionSurfaceSummary']!)
        ..unread(await counters(c))
        ..verify();
    },
    tags: 'multi-connection',
  );

  Future<String> card(String actor, String kind) async {
    final feed = await f.feed(actor);
    expect(feed['summary'], containsPair('unreadTotal', 1));
    final item = jsonRows((feed['page']! as Json)['items']).single;
    expect(item['presentationKey'], kind);
    expect(
      await f.summary(actor),
      allOf(containsPair('unreadTotal', 1), containsPair('forYouDot', true)),
    );
    return item['id']! as String;
  }

  test(
    'Pending reviews, unread badges, decisions and the private reply disappear on loss and reopen with the original cards',
    () async {
      await f.trust(a, b);
      final receipt = await f.submitStatement();
      final id = revisionOf(receipt);
      final revision = {'revisionId': id};
      final probe = disclosureProbe(receipt, statementText);
      Future<String> pending() async {
        final rows = jsonRows(await f.reviews());
        expect(
          rows.single,
          allOf(
            containsPair('revisionId', id),
            containsPair('authorId', a),
            containsPair('text', statementText),
          ),
        );
        expectSameRows(payload(await s.call(b, reviewsTool)), rows);
        expect(
          await f.call<Json>(b, 'statementReviewDetail', revision),
          rows.single,
        );
        return card(b, 'statement_review_requested');
      }

      final review = await pending();
      await f.disconnect(b, a);
      expect(await f.reviews(), isEmpty);
      expectSameRows(payload(await s.call(b, reviewsTool)), []);
      await f.expectNoActivity(b);
      // Compare the actual badge reply with the tool's summary and keep both
      // captures for the off-by-one controls while the review is suspended.
      final badges = await s.gql(b, 'attentionSurfaceSummary');
      final noReview = await counters(b);
      for (final summary in [payload(badges), payload(noReview)['summary']]) {
        expect(
          summary,
          allOf(
            containsPair('unreadTotal', 0),
            containsPair('forYouDot', false),
          ),
        );
      }
      await f.refused(b, 'statementReviewDetail', revision);
      await f.refused(b, 'statementDecide', {
        ...revision,
        'decision': 'approved',
      });
      expect(await s.decisions(), isEmpty);
      await f.trust(b, a);
      expect(await pending(), review);
      const note = 'I remember the blue tile too';
      await s.agent.appDecide(receipt, note: note);
      final response = await card(a, 'statement_response');
      Future<void> open() async {
        final app = await s.agent.graphql<Json>(a, 'statementResponseDetail', {
          'responseId': response,
        });
        expect(
          app,
          allOf(
            containsPair('note', note),
            containsPair('revisionId', id),
            containsPair('text', statementText),
          ),
        );
        expect(
          comparable(
            payload(await s.call(a, responseTool, {'revision_id': id})),
            app,
          ),
          app,
        );
      }

      await open();
      await f.disconnect(a, b);
      await f.expectNoActivity(a);
      await s.agent.graphqlNotFound(a, 'statementResponseDetail', {
        'responseId': response,
      });
      expectCode(
        await s.agent.send(a, responseTool, {'revision_id': id}),
        'not_found',
      );
      await f.trust(a, b);
      expect(await card(a, 'statement_response'), response);
      await open();
      probe
        ..unread(badges)
        ..unread(noReview)
        ..verify();
    },
  );

  test(
    'An invisible submission is silent and a due review push is suppressed permanently; all socket changes omit private data',
    () async {
      await f.trust(c, b);
      final subject = await DisclosureEvents.listen(f, b);
      final seeker = await DisclosureEvents.listen(f, c);
      final receipt = await f.submitStatement();
      final probe = disclosureProbe(receipt, statementText);
      // Keep draining even when an early frame leaks, so the worker,
      // restoration and withdrawal are all exercised in the same sessions.
      final disclosures = <String>[];
      Future<void> changes({bool? notified, bool requireSeeker = false}) async {
        final toB = await subject.drain();
        final toC = await seeker.drain();
        if (notified != null) {
          expect(toB.where(_notification), notified ? isNotEmpty : isEmpty);
        }
        if (requireSeeker) expect(toC, isNotEmpty);
        disclosures
          ..addAll(subject.disclosures(probe, toB))
          ..addAll(seeker.disclosures(probe, toC));
        await f.expectNoActivity(c);
      }

      Future<void> reconcile() =>
          StatementReviewDeliveryRepository(f.db).reconcile([a, b, c]);
      Future<List<String>> queued() async => [
        for (final row in await f.pg.execute(
          "SELECT id FROM public.attention_channel_delivery WHERE account_id='$b'",
        ))
          row.single! as String,
      ];
      await changes(notified: false);
      await f.expectNoActivity(b);
      expect(await queued(), isEmpty);
      await f.trust(a, b);
      await reconcile();
      final review = await card(b, 'statement_review_requested');
      final job = (await queued()).single;
      final alert = (await f.pg.execute(
        "SELECT receipt_id,available_at FROM public.attention_channel_delivery WHERE id='$job'",
      )).single;
      expect(alert.first, review);
      await changes(notified: true);
      await f.disconnect(a, b);
      await f.deliverDue(
        (alert.last! as DateTime).difference(DateTime.timestamp()) +
            (const Duration(seconds: 1)),
      );
      expect(f.channels.pushes, isEmpty);
      expect(f.channels.emails, isEmpty);
      await reconcile();
      await changes();
      await f.expectNoActivity(b);
      await f.trust(a, b);
      await reconcile();
      expect(await card(b, 'statement_review_requested'), review);
      expect(
        await queued(),
        everyElement(job),
        reason: 'Restoring a review cannot queue another push',
      );
      await f.deliverDue(const Duration(days: 1));
      expect(f.channels.pushes, isEmpty);
      expect(f.channels.emails, isEmpty);
      await changes(notified: true);
      await s.agent.appDecide(receipt);
      await changes(notified: true, requireSeeker: true);
      await f.disconnect(a, b);
      await reconcile();
      await changes();
      await f.trust(a, b);
      await reconcile();
      await changes();
      expect(
        await f.call<bool>(a, 'statementWithdraw', {
          'statementId': statementOf(receipt),
        }),
        isTrue,
      );
      await changes(requireSeeker: true);
      await f.deliverDue(const Duration(days: 2));
      expect(
        await f.pg.execute(
          "SELECT 1 FROM public.attention_channel_delivery WHERE account_id='$c'",
        ),
        isEmpty,
      );
      expect(f.channels.pushes, isNot(contains(c)));
      expect(f.channels.emails, isNot(contains(c)));
      expect(disclosures, isEmpty);
    },
    tags: 'multi-connection',
  );
}

bool _notification(Json message) =>
    message['path'] == 'entity_changes' &&
    (message['payload'] as Json?)?['entity'] == 'notification';

/// Check both the structured error and any embedded JSON in MCP content.
void _noRows(Object? value) {
  switch (value) {
    case final Json map:
      for (final entry in map.entries) {
        if (searchGroups.contains(entry.key)) {
          expect(entry.value, anyOf(isNull, isEmpty));
        }
        _noRows(entry.value);
      }
    case final List<Object?> items:
      items.forEach(_noRows);
    case final String text when text.trimLeft().startsWith('{'):
      _noRows(jsonDecode(text));
  }
}
