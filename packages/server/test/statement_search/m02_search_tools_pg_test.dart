@Tags(['pg'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/query_encoder_port.dart';
import 'package:tentura_server/domain/port/semantic_search_status_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';

import '../agent/activity/agent_activity_pg_fixture.dart';
import '../agent/grants/agent_grants_pg_fixture.dart';
import '../agent/mcp/mcp_confirmation_pg_fixture.dart'
    show expectConfirmationRequired;
import '../agent/mcp/mcp_people_read_pg_fixture.dart';
import '../agent/mcp/mcp_pg_fixture.dart';
import '../agent/mcp/mcp_transport_fixture.dart';
import '../support/field_content_fixture.dart';
import '../support/field_search_api.dart';
import '../support/search_index_maintenance.dart';
import 'search_mcp_fixture.dart';
import 'statement_mcp_fixture.dart';

const _bicycle = 'Repaired a bicycle';
const _linkedTitle = 'Malachite workshop';
const _elsewhere = 'gardening';

/// What searching must not touch and sharing may only add to.
const _effects = [
  'beacon_forward_edge',
  'inbox_item',
  'notification_outbox',
  'attention_occurrence',
];

Future<void> main() async {
  await McpPgFixture.register('search_tools', _withoutModel);
  final encoder = SwitchableEncoder();
  await McpPgFixture.register(
    'search_tools_encoder',
    (mcp) => _withEncoder(mcp, encoder),
    beforeStart: () async {
      getIt.skipDoubleRegistration = true;
      addTearDown(() => getIt.skipDoubleRegistration = false);
      encoder.register();
    },
  );
}

void _withoutModel(McpPgFixture Function() mcp) {
  late StatementMcpFixture f;
  late SearchMcpFixture s;

  setUpAll(() => PeopleReadPgFixture(mcp()).installForwardGraph());
  setUp(() async {
    f = await StatementMcpFixture.create(mcp());
    s = SearchMcpFixture(f);
  });

  /// Someone besides the author who sees the subject and the viewer.
  Future<String> secondAuthor() async {
    final id = await f.people.createUser('AnselmQuartz');
    await f.trust(id, f.subject);
    await f.trust(id, f.viewer);
    return id;
  }

  Future<Map<String, List<String>>> storedRows() async => {
    ...await f.stored(),
    for (final table in _effects) table: await f.rowsIn(table),
  };

  group('Field search over MCP', () {
    test('returns people, Requests and Posts with the reasons and in the order '
        'of the app', () async {
      // Each group is created worst match first.
      final partly = await s.described(oneTerm);
      final wholly = await s.described(wholePhrase);
      final named = await s.acquaintance('PostgreSQL setup crew');
      final described = await s.request(
        title: 'Weekend plan',
        description: oneTerm,
      );
      final titled = await s.request();
      final late = await s.content.post(FieldContentFixture.lateRoot(oneTerm));
      final shown = await s.content.post(wholePhrase);

      final result = await s.searchAsApp(rankedQuery);
      expect(hits(result, peopleGroup), [
        isNameHit(named),
        isHit(wholly, 'wholeQuery'),
        isHit(partly, 'keyword'),
      ]);
      expect(hits(result, requestsGroup), [
        isHit(titled, 'wholeQuery'),
        isHit(described, 'keyword'),
      ]);
      expect(hits(result, postsGroup), [
        isHit(shown, 'wholeQuery'),
        isHit(late, 'keyword'),
      ]);
    });

    test('finds in each context the people whom the app finds there', () async {
      final distant = await f.people.createUser('Distant helper');
      await f.trust(f.author, distant);
      await s.score(f.viewer, distant, _elsewhere);
      await s.approved(wholePhrase, about: distant);
      await s.approved(oneTerm);

      final here = await s.searchAsApp(rankedQuery);
      expect(hitIds(here, peopleGroup), [f.subject]);
      final there = await s.searchAsApp(rankedQuery, context: _elsewhere);
      expect(hitIds(there, peopleGroup), [distant, f.subject]);
    });

    test('quotes the best statement about a person once, as untrusted words of '
        'its author', () async {
      final other = await secondAuthor();
      await s.approved(oneTerm, by: other);
      final best = await s.approved(wholePhrase);
      await s.approved(_bicycle);

      final result = await s.searchAsApp(rankedQuery);
      expect(hits(result, peopleGroup), [
        isQuotedRow(
          f.subject,
          'wholeQuery',
          best,
          by: f.author,
          text: wholePhrase,
          highlights: isNotEmpty,
        ),
      ]);

      final term = await s.searchAsApp('bicycle');
      final quote = hits(term, peopleGroup).single['quote']! as JsonObject;
      expect(plain(quote['text']), _bicycle);
      expect(quote['highlights'], [
        {'start': 11, 'end': 18, 'kind': 'exact'},
      ]);
    });

    test('only the author can search a pending review over MCP', () async {
      final request = await s.request();
      final before = await s.searchAsApp(rankedQuery);
      final suggestions = await s.suggestAsApp(request);
      await f.appSubmit(wholePhrase);
      expect(await s.searchAsApp(rankedQuery), before);
      expect(await s.suggestAsApp(request), suggestions);
      await f.appSubmit(wholePhrase, from: f.viewer);
      for (final result in [
        await s.searchAsApp(rankedQuery),
        await s.suggestAsApp(request),
      ]) {
        final row = hits(result, peopleGroup).single;
        final quote = row['quote']! as JsonObject;
        expect(quote['source'], 'ownUnapproved');
        expect(quote['text'], readText(wholePhrase, by: 'self'));
      }
    });

    test(
      'quotes the caller’s stronger match as self in search and suggestions',
      () async {
        final own = await s.approved(wholePhrase, by: f.viewer);
        final request = await s.request();
        await s.approved(oneTerm);
        for (final result in [
          await s.searchAsApp(rankedQuery),
          await s.suggestAsApp(request),
        ]) {
          final row = hits(result, peopleGroup).single;
          expect(row, isHit(f.subject, 'wholeQuery'));
          final quote = row['quote']! as JsonObject;
          expect(quote['revisionId'], own.revisionId);
          expect(quote['authorId'], f.viewer);
          expect(quote['text'], readText(wholePhrase, by: 'self'));
        }
      },
    );

    test('has no quote for a person found by name or handle, even if a '
        'statement about them says something else', () async {
      final named = await s.acquaintance('PostgreSQL fan');
      await s.approved(_bicycle, about: named);
      final handled = await s.acquaintance('Quiet friend');
      await f.mcp.oauth.query(
        "UPDATE public.\"user\" SET handle = 'postgresql_fan' WHERE id = @id",
        {'id': handled},
      );
      final result = await s.searchAsApp('PostgreSQL');
      expect(
        hits(result, peopleGroup),
        unorderedMatches([isNameHit(named), isNameHit(handled)]),
      );
    });

    group('links a quote to its Request', () {
      for (final (label, read) in <(String, Future<Object?> Function())>[
        ('in search', () => s.search(rankedQuery)),
        (
          'in recipient suggestions',
          () async => s.suggest(await s.request()),
        ),
      ]) {
        test('$label only while the caller may read that Request', () async {
          final linked = await f.openRequest(
            _linkedTitle,
            owner: f.author,
            participants: [f.subject],
          );
          final ids = await s.approved(wholePhrase, request: linked);
          // Another statement about the same person, with a link of its own.
          final readable = await f.openRequest(
            'Obsidian library',
            owner: f.author,
            participants: [f.subject, f.viewer],
          );
          await s.approved(oneTerm, request: readable);
          Future<JsonObject> quoted() async {
            final rows = hits((await read())! as JsonObject, peopleGroup);
            expect(rows, [isHit(f.subject, 'wholeQuery')]);
            return rows.single['quote']! as JsonObject;
          }

          expect(await quoted(), isNot(contains('request')));
          expect(s.lastBody, isNot(contains(linked)));
          expect(s.lastBody, isNot(contains(_linkedTitle)));

          await f.participate(linked, f.viewer);
          final quote = await quoted();
          final profile = rowsOf(
            await f.read(f.viewer, personStatementsTool, id: f.subject),
          ).singleWhere((row) => statementOf(row) == ids.statementId);
          final request = quote['request']! as JsonObject;
          expect(request.keys, unorderedEquals(['id', 'title']));
          expect(request['id'], linked);
          expect(plain(request['title']), _linkedTitle);
          expect(request, profile['request']);
        });
      }
    });

    group('reports', () {
      test('that search by meaning is disabled, and still finds '
          'keywords', () async {
        await s.approved(wholePhrase);
        final result = await s.searchAsApp(rankedQuery);
        expect(result['availability'], 'disabled');
        expect(result['emptyReason'], isNull);
        expect(hitIds(result, peopleGroup), [f.subject]);
      });

      test('why nothing was found, as the app does', () async {
        Future<void> expectEmpty(String actor, String reason) async {
          final result = await s.searchAsApp(rankedQuery, actor: actor);
          for (final group in searchGroups) {
            expect(hits(result, group), isEmpty, reason: group);
          }
          expect(result['emptyReason'], reason);
          expect(result['availability'], 'disabled');
          expect(result['nextCursor'], isNull);
        }

        await expectEmpty(f.stranger, 'noVisiblePeople');
        // The third reason that GraphQL declares.
        await expectEmpty(f.viewer, 'noVisibleStatements');
        await s.approved(_bicycle);
        await expectEmpty(f.viewer, 'noMatches');
      });
    });

    group('pages', () {
      /// People of whom the first and best is described by [first], and the
      /// others by the author.
      Future<({List<String> people, StatementIds quoted})> crowd(
        int count, {
        String? first,
      }) async {
        final people = [await f.people.createUser('Helper')];
        await f.trust(f.viewer, people.single);
        await f.trust(first ?? f.author, people.single);
        final quoted = await s.approved(
          wholePhrase,
          by: first,
          about: people.single,
        );
        for (var i = 1; i < count; i++) {
          people.add(await s.described(oneTerm));
        }
        return (people: people, quoted: quoted);
      }

      Future<JsonObject> page(String? cursor) =>
          s.search(rankedQuery, limit: 2, cursor: cursor);

      Future<List<JsonObject>> allPages() async {
        final pages = <JsonObject>[];
        String? cursor;
        do {
          expect(pages.length, lessThan(20), reason: 'The pages must end');
          pages.add(await page(cursor));
          expect(pages.last, contains('nextCursor'));
          cursor = pages.last['nextCursor'] as String?;
        } while (cursor != null);
        return pages;
      }

      test('return every row of every group once in the order of the app, '
          'however many there are', () async {
        // More people than the app shows on one page.
        final (:people, quoted: _) = await crowd(23);
        for (final text in [wholePhrase, oneTerm, oneTerm]) {
          await s.request(title: 'Weekend plan', description: text);
        }
        await s.content.post(wholePhrase);

        final expected = {for (final group in searchGroups) group: <String>[]};
        String? cursor;
        do {
          final app = await s.graphqlSearch(rankedQuery, cursor: cursor);
          for (final group in searchGroups) {
            expected[group]!.addAll(hitIds(app, group));
          }
          cursor = app['nextCursor'] as String?;
        } while (cursor != null);
        expect(expected[peopleGroup], unorderedEquals(people));
        expect(expected[requestsGroup], hasLength(3));
        expect(expected[postsGroup], hasLength(1));

        final pages = await allPages();
        for (final group in searchGroups) {
          expect(
            [for (final page in pages) ...hitIds(page, group)],
            expected[group],
            reason: group,
          );
          for (final page in pages) {
            expect(hits(page, group).length, lessThanOrEqualTo(2));
          }
        }
        expect(hits(pages.first, peopleGroup), [
          isHit(people.first, 'wholeQuery'),
          isHit(expected[peopleGroup]![1], 'keyword'),
        ]);
      });

      test('end with a stale cursor once a quoted statement is '
          'withdrawn', () async {
        final (:people, :quoted) = await crowd(5);
        final first = await page(null);
        expect(hitIds(first, peopleGroup).first, people.first);
        final cursor = first['nextCursor']! as String;
        expect(hits(await page(cursor), peopleGroup), hasLength(2));

        await s.withdraw(quoted);
        final refused = await s.sendSearch(
          rankedQuery,
          limit: 2,
          cursor: cursor,
        );
        expectCode(refused, 'stale_cursor');
        for (final id in people) {
          expect(refused.body, isNot(contains(id)));
        }
        expect(
          [
            for (final page in await allPages()) ...hitIds(page, peopleGroup),
          ],
          unorderedEquals(people.skip(1)),
        );
      });

      test('take no cursor of another query, context or grant', () async {
        await crowd(5);
        final cursor = (await page(null))['nextCursor']! as String;
        const other = 'PostgreSQL server';
        for (final (label, query, context, scopes) in [
          ('query', other, '', readOnlyScopes),
          ('context', rankedQuery, _elsewhere, readOnlyScopes),
          ('grant', rankedQuery, '', sharingScopes),
        ]) {
          // The same search has a second page of its own.
          final own = await s.search(
            query,
            context: context,
            scopes: scopes,
            limit: 2,
          );
          expect(own['nextCursor'], isA<String>(), reason: label);
          final refused = await s.sendSearch(
            query,
            context: context,
            scopes: scopes,
            limit: 2,
            cursor: cursor,
          );
          expectMcpError(refused, -32602);
        }
        expect(hits(await page(cursor), peopleGroup), hasLength(2));
      });

      test('stay as they are when a match is added that the caller may not '
          'see', () async {
        final (:people, quoted: _) = await crowd(5);
        final before = await allPages();
        expect(before, hasLength(3));
        // Each of these would come first.
        await f.trust(people.last, f.stranger);
        await s.approved(wholePhrase, by: f.stranger, about: people.last);
        await s.request(author: f.author, discoverable: false);
        await s.content.post(wholePhrase, author: f.author, admit: false);
        expect(await page(before.first['nextCursor']! as String), before[1]);
        expect(await allPages(), before);
      });
    });
  });

  group('A statement leaves no trace in search or suggestions', () {
    final cases =
        <
          (
            String,
            (String, String) Function(),
            Future<void> Function(String, String) hide,
            Future<void> Function(String, String) show,
          )
        >[
          for (final (label, pair) in <(String, (String, String) Function())>[
            ('the caller and the author', () => (f.viewer, f.author)),
            ('the caller and the subject', () => (f.viewer, f.subject)),
            ('the subject and the author', () => (f.subject, f.author)),
          ]) ...[
            (
              '$label do not see each other',
              pair,
              (left, right) => f.disconnect(left, right),
              (left, right) => f.trust(left, right),
            ),
            (
              'of $label the first blocks the second',
              pair,
              (left, right) => f.block(left, right),
              (left, right) => f.unblock(left, right),
            ),
            (
              'of $label the second blocks the first',
              pair,
              (left, right) => f.block(right, left),
              (left, right) => f.unblock(right, left),
            ),
          ],
        ];
    for (final (label, pair, hide, show) in cases) {
      test('while $label, and is quoted afterwards', () async {
        final other = await secondAuthor();
        final control = await f.people.createUser('Control');
        await f.trust(control, f.viewer);
        await f.trust(control, other);
        await s.approved(bothTerms, by: other, about: control);
        final weaker = await s.approved(oneTerm, by: other);
        final request = await s.request();
        final (left, right) = pair();
        await hide(left, right);
        // Only this pair is apart: the other two still see each other.
        for (final (one, two) in [
          (f.viewer, f.author),
          (f.viewer, f.subject),
          (f.subject, f.author),
        ]) {
          await s.expectSeeEachOther(
            one,
            two,
            seen: (one, two) != (left, right),
          );
        }

        Future<List<Object?>> outputs() async {
          final first = await s.search(rankedQuery, limit: 1);
          final cursor = first['nextCursor'] as String?;
          return [
            await s.searchAsApp(rankedQuery),
            first,
            if (cursor != null)
              await s.search(rankedQuery, limit: 1, cursor: cursor),
            await s.suggestAsApp(request),
            await s.suggestAsApp(request, query: 'PostgreSQL'),
            readToolOutput(await s.sendSuggest(request)),
          ];
        }

        final before = await outputs();
        final shown = [
          isHit(control, 'keyword'),
          // Someone else's words still count unless the subject is hidden.
          if (right != f.subject)
            isQuotedRow(f.subject, 'keyword', weaker, by: other, text: oneTerm),
        ];
        expect(hits(before.first! as JsonObject, peopleGroup), shown);
        expect(
          hits(await s.suggest(request), peopleGroup),
          shown,
        );

        final best = await s.approved(wholePhrase);
        expect(await outputs(), before);

        await show(left, right);
        final quoted = isQuotedRow(
          f.subject,
          'wholeQuery',
          best,
          by: f.author,
          text: wholePhrase,
        );
        for (final result in [
          await s.searchAsApp(rankedQuery),
          await s.suggestAsApp(request),
        ]) {
          expect(hits(result, peopleGroup), [
            quoted,
            isHit(control, 'keyword'),
          ]);
        }
      });
    }
  });

  group('Recipient suggestions over MCP', () {
    test('search the text of the Request or a typed query as the app does, and '
        'leave the Request as it is', () async {
      final database = await s.described(wholePhrase);
      final partly = await s.described(oneTerm);
      final cyclist = await s.described(_bicycle);
      final request = await s.request(description: 'For  the shop');
      Future<String> stored() async => (await f.rowsIn(
        'beacon',
      )).singleWhere((row) => row.contains(request));
      final before = await stored();

      final derived = await s.suggestAsApp(request);
      // How the words are spaced is up to the app, whose query is the same.
      expect((plain(derived['query'])! as String).split(RegExp(r'\s+')), [
        ...rankedQuery.split(' '),
        ...['For', 'the', 'shop'],
      ]);
      expect(derived['availability'], 'disabled');
      expect(hitIds(derived, peopleGroup), [database, partly]);

      final typed = await s.suggestAsApp(request, query: 'bicycle');
      expect(plain(typed['query']), 'bicycle');
      expect(hits(typed, peopleGroup), [isHit(cyclist, 'wholeQuery')]);
      expect(await stored(), before);
    });

    test('use the context of the Request', () async {
      final distant = await f.people.createUser('Distant helper');
      await f.trust(f.author, distant);
      await s.score(f.viewer, distant, _elsewhere);
      await s.approved(wholePhrase, about: distant);
      await s.approved(oneTerm);

      final there = await s.request(context: _elsewhere);
      expect(
        hitIds(await s.suggestAsApp(there, context: _elsewhere), peopleGroup),
        [distant, f.subject],
      );
      final here = await s.request();
      expect(hitIds(await s.suggestAsApp(here), peopleGroup), [f.subject]);
    });

    test('leave out the caller, the author of the Request, and those who '
        'already have or dismissed it', () async {
      await s.approved(wholePhrase, by: f.subject, about: f.viewer);
      await s.approved(wholePhrase, by: f.subject, about: f.author);
      final forwarded = await s.described(wholePhrase);
      final dismissed = await s.described(bothTerms);
      final free = await s.described(oneTerm);
      final request = await s.request(author: f.author);
      expect(hitIds(await s.suggestAsApp(request), peopleGroup), [
        forwarded,
        dismissed,
        free,
      ]);
      expect(
        hitIds(await s.search(rankedQuery), peopleGroup),
        contains(f.author),
        reason: 'the caller may find the author elsewhere',
      );

      await s.share(request, [forwarded]);
      // Status 2 is a Request that its recipient dismissed.
      await f.mcp.oauth.query(
        'INSERT INTO public.inbox_item (user_id, beacon_id, status) '
        'VALUES (@user, @request, 2)',
        {'user': dismissed, 'request': request},
      );
      expect(hitIds(await s.suggestAsApp(request), peopleGroup), [free]);
    });

    test(
      'come beside the ordinary list, which stays the same and offers people '
      'without a statement',
      () async {
        final person = await s.described(oneTerm);
        final plainPerson = await s.acquaintance('Plain');
        final shared = await s.acquaintance('Shared');
        final request = await s.request();
        await s.share(request, [shared], operation: 'earlier');

        Future<JsonObject> list([JsonObject arguments = const {}]) => f.read(
          f.viewer,
          candidatesTool,
          known: {'request_id': request, ...arguments},
          scopes: readOnlyScopes,
        );
        final ordinary = await list();
        final suggesting = await list({'suggest': true});
        for (final field in ['items', 'nextCursor', 'context']) {
          expect(suggesting[field], ordinary[field], reason: field);
        }
        expect(ordinary['suggestions'], isNull);
        final items = {
          for (final row in jsonRows(ordinary['items'])) row['id']: row,
        };
        expect(
          items.keys,
          unorderedEquals([f.author, f.subject, person, plainPerson, shared]),
        );
        expect(items[plainPerson]!['restrictions'], isEmpty);
        expect(items[shared]!['restrictions'], ['already_shared']);
        expect(
          hitIds(suggesting['suggestions']! as JsonObject, peopleGroup),
          [person],
        );

        final paged = <Object?>[];
        String? cursor;
        do {
          final page = await list({'limit': 2, 'cursor': ?cursor});
          paged.addAll(jsonRows(page['items']));
          cursor = page['nextCursor'] as String?;
        } while (cursor != null && paged.length < 10);
        expect(paged, ordinary['items']);

        expect((await s.share(request, [plainPerson]))['delivered'], [
          plainPerson,
        ]);
        expect(
          await s.recipients(request),
          unorderedEquals([shared, plainPerson]),
        );
      },
    );
  });

  group('Sharing after suggestions', () {
    late String first;
    late String second;
    late StatementIds statement;
    late String request;

    setUp(() async {
      first = await s.acquaintance();
      statement = await s.approved(wholePhrase, about: first);
      second = await s.described(oneTerm);
      request = await s.request();
    });

    Future<void> suggested(List<String> people) async =>
        expect(hitIds(await s.suggest(request), peopleGroup), people);

    test('skips a person blocked since and names them, while the other '
        'receives the Request', () async {
      await suggested([first, second]);
      await f.block(f.viewer, first);
      final output = await s.share(request, [first, second]);
      expect(output['delivered'], [second]);
      expect(output['skipped'], [
        {'recipient_id': first, 'reason': 'blocked'},
      ]);
      expect(await s.recipients(request), [second]);
      await suggested([]);
    });

    test('is refused for everyone once the caller and one person no longer see '
        'each other', () async {
      await suggested([first, second]);
      await f.disconnect(f.viewer, first);
      expectCode(
        await f.attempt(
          f.viewer,
          shareTool,
          'share',
          known: {
            'request_id': request,
            'recipients': [first, second],
          },
          scopes: sharingScopes,
        ),
        'request_unavailable',
      );
      expect(await s.edges(request), isEmpty);
      await suggested([second]);
    });

    test('still reaches a person whose statement was withdrawn', () async {
      await suggested([first, second]);
      await s.withdraw(statement);
      await suggested([second]);
      expect((await s.share(request, [first]))['delivered'], [first]);
      expect(await s.recipients(request), [first]);
    });

    test('waits for a confirmation and then stores one forward for each '
        'person', () async {
      await suggested([first, second]);
      final arguments = {
        'operation_id': 'approved-people',
        'request_id': request,
        'recipients': [first, second],
      };
      expectConfirmationRequired(
        await f.send(f.viewer, shareTool, arguments, scopes: sharingScopes),
      );
      expect(await s.edges(request), isEmpty);
      for (var i = 0; i < 2; i++) {
        final response = await f.send(f.viewer, shareTool, {
          ...arguments,
          'confirm': true,
        }, scopes: sharingScopes);
        expect(
          readToolOutput(response)['delivered'],
          unorderedEquals([first, second]),
        );
        expect(
          await s.recipients(request),
          unorderedEquals([first, second]),
        );
      }
      await suggested([]);
    });
  });

  group('Searching and suggesting', () {
    const statement = 'Zqstatement zqtyped';

    test('store, send and publish nothing, even with a confirmation', () async {
      await s.approved(statement);
      await s.approved(statement, by: f.viewer);
      final request = await s.request(title: 'Zqtyped');
      final before = await storedRows();
      final drafts = await f.rowsIn('beacon');
      expect(hitIds(await s.search('Zqtyped'), peopleGroup), [f.subject]);
      expect(hitIds(await s.suggest(request), peopleGroup), [f.subject]);
      for (final (tool, arguments) in [
        (searchTool, {'query': 'Zqtyped'}),
        (candidatesTool, {'request_id': request, 'suggest': true}),
        (
          candidatesTool,
          {'request_id': request, 'suggest': true, 'query': 'Zqtyped'},
        ),
      ]) {
        for (final scopes in [readOnlyScopes, allScopes]) {
          final output = readToolOutput(
            await f.send(f.viewer, tool, {
              ...arguments,
              'confirm': true,
            }, scopes: scopes),
          );
          final found = tool == searchTool ? output : output['suggestions'];
          expect(hitIds(found! as JsonObject, peopleGroup), [f.subject]);
        }
      }
      expect(await storedRows(), before);
      expect(await f.rowsIn('beacon'), drafts);
    });

    test('leave neither the query nor the statement in what a recipient gets, '
        'in the server log or in the assistant activity log', () async {
      final ids = await s.approved(statement);
      final request = await s.request(title: 'Weekend plan');
      final before = await storedRows();
      final logs = await StatementMcpFixture.logsOf(() async {
        Logger('probe').fine('log capture works');
        final found = await s.search('Zqtyped', scopes: sharingScopes);
        expect(hitIds(found, peopleGroup), [f.subject]);
        final suggested = await s.suggest(
          request,
          query: 'Zqtyped',
          scopes: sharingScopes,
        );
        expect(hits(suggested, peopleGroup), [
          isQuotedRow(
            f.subject,
            'wholeQuery',
            ids,
            by: f.author,
            text: statement,
          ),
        ]);
        expect((await s.share(request, [f.subject]))['delivered'], [f.subject]);
      });

      final edges = await f.addedTo('beacon_forward_edge', before);
      expect(edges, [containsPair('recipient_id', f.subject)]);
      final notifications = await f.addedTo('notification_outbox', before);
      expect(
        notifications,
        contains(containsPair('account_id', f.subject)),
        reason: 'the recipient is notified',
      );
      final delivered = jsonEncode([
        edges,
        notifications,
        await f.addedTo('inbox_item', before),
      ]).toLowerCase();
      expect(delivered, contains(request.toLowerCase()));
      for (final secret in [
        'zqtyped',
        'zqstatement',
        ids.statementId,
        ids.revisionId,
        f.author,
        StatementMcpFixture.names.first,
      ]) {
        expect(delivered, isNot(contains(secret.toLowerCase())));
      }

      final grant = await f.grantOf(f.viewer, sharingScopes);
      final listed = await mcp().activity(
        await mcp().humanJwt(user: f.viewer),
        grant,
        names: true,
      );
      expect(
        jsonRows(listed['items']),
        contains(containsPair('tool', shareTool)),
      );
      expect(logs, contains('log capture works'));
      for (final log in [
        logs,
        jsonEncode(listed),
        (await mcp().storedActivity(grant)).join('\n'),
      ]) {
        expect(log.toLowerCase(), isNot(contains('zqtyped')));
        expect(log.toLowerCase(), isNot(contains('zqstatement')));
      }
    });
  });

  group('A grant with tentura.read alone', () {
    test('is offered both reads, gets the results of the full grant and cannot '
        'share', () async {
      await s.approved(wholePhrase);
      final request = await s.request();
      final listed = await f.tools(f.viewer, readOnlyScopes);
      for (final tool in [searchTool, candidatesTool]) {
        expect(
          listed[tool]?['annotations'],
          containsPair('readOnlyHint', true),
          reason: tool,
        );
      }
      final properties =
          (listed[candidatesTool]!['inputSchema']! as JsonObject)['properties']!
              as JsonObject;
      expect(properties['suggest'], containsPair('type', 'boolean'));
      expect(properties['query'], containsPair('type', 'string'));

      final found = await s.search(rankedQuery);
      expect(hitIds(found, peopleGroup), [f.subject]);
      expect(await s.search(rankedQuery, scopes: allScopes), found);
      final suggested = readToolOutput(await s.sendSuggest(request));
      expect(
        hitIds(suggested['suggestions']! as JsonObject, peopleGroup),
        [f.subject],
      );
      expect(
        readToolOutput(await s.sendSuggest(request, scopes: allScopes)),
        suggested,
      );

      for (final confirm in [false, true]) {
        expectMcpScopeDenial(
          await f.send(f.viewer, shareTool, {
            'operation_id': 'read-only',
            'request_id': request,
            'recipients': [f.subject],
            if (confirm) 'confirm': true,
          }, scopes: readOnlyScopes),
          'requests.write',
        );
      }
      expect(await s.edges(request), isEmpty);
    });
  });
}

void _withEncoder(McpPgFixture Function() mcp, SwitchableEncoder encoder) {
  late StatementMcpFixture f;
  late SearchMcpFixture s;

  setUpAll(() async {
    await PeopleReadPgFixture(mcp()).installForwardGraph();
    // Only an index without content can be made ready at once.
    await SearchIndexMaintenance(mcp().oauth.writer).restart();
  });
  setUp(() async {
    f = await StatementMcpFixture.create(mcp());
    s = SearchMcpFixture(f);
    encoder.ready();
  });

  test('Search and suggestions find by meaning what the app finds, and quote '
      'it without highlights', () async {
    final ids = await s.approved(_bicycle);
    final request = await s.request(title: 'Weekend plan');
    final post = await s.content.post(FieldContentFixture.lateRoot(_bicycle));
    for (final id in [ids.statementId, request, post]) {
      await s.index.embed(id, 0.8);
    }
    final quoted = isQuotedRow(
      f.subject,
      'semantic',
      ids,
      by: f.author,
      text: _bicycle,
      highlights: isEmpty,
    );
    final result = await s.searchAsApp(rankedQuery);
    expect(result['availability'], 'ready');
    expect(hits(result, peopleGroup), [quoted]);
    expect(hits(result, requestsGroup), [isHit(request, 'semantic')]);
    expect(hits(result, postsGroup), [isHit(post, 'semantic')]);

    final suggested = await s.suggestAsApp(request);
    expect(suggested['availability'], 'ready');
    expect(hits(suggested, peopleGroup), [quoted]);
  });

  test('A statement found by meaning leaves no trace while the caller sees its '
      'subject but not its author, and is quoted afterwards', () async {
    final other = await f.people.createUser('AnselmQuartz');
    await f.trust(other, f.subject);
    await f.trust(other, f.viewer);
    final control = await f.people.createUser('Control');
    await f.trust(control, f.viewer);
    await f.trust(control, other);
    Future<StatementIds> add(
      String text,
      double similarity, {
      String? by,
      String? about,
    }) async {
      final ids = await s.approved(text, by: by, about: about);
      await s.index.embed(ids.statementId, similarity);
      return ids;
    }

    final middling = await add(_bicycle, 0.8, by: other, about: control);
    final weaker = await add('Planned the garden party', 0.75, by: other);
    final request = await s.request(title: 'Weekend plan');
    await f.disconnect(f.viewer, f.author);
    await s.expectSeeEachOther(f.viewer, f.subject, seen: true);
    await s.expectSeeEachOther(f.subject, f.author, seen: true);
    await s.expectSeeEachOther(f.viewer, f.author, seen: false);

    Future<List<JsonObject>> outputs() async => [
      await s.searchAsApp(rankedQuery),
      await s.suggestAsApp(request, query: rankedQuery),
    ];
    final controlRow = isQuotedRow(
      control,
      'semantic',
      middling,
      by: other,
      text: _bicycle,
    );
    final before = await outputs();
    for (final result in before) {
      expect(result['availability'], 'ready');
      expect(hits(result, peopleGroup), [
        controlRow,
        isQuotedRow(
          f.subject,
          'semantic',
          weaker,
          by: other,
          text: 'Planned the garden party',
        ),
      ]);
    }

    const hidden = 'Tuned the harpsichord';
    final best = await add(hidden, 0.9);
    expect(await outputs(), before);

    await f.trust(f.viewer, f.author);
    for (final result in await outputs()) {
      expect(hits(result, peopleGroup), [
        isQuotedRow(f.subject, 'semantic', best, by: f.author, text: hidden),
        controlRow,
      ]);
    }
  });

  test('Search and suggestions keep the keyword matches, and say that they are '
      'degraded, when the encoder throws', () async {
    await s.approved(wholePhrase);
    final request = await s.request();
    encoder.unavailable(SemanticSearchState.disabled);
    final keywords = await s.searchAsApp(rankedQuery);
    final suggested = await s.suggestAsApp(request);
    for (final result in [keywords, suggested]) {
      expect(result['availability'], 'disabled');
      expect(hits(result, peopleGroup), [isHit(f.subject, 'wholeQuery')]);
    }

    encoder.answer(() async => throw StateError('No vector for the query'));
    expect(await s.searchAsApp(rankedQuery), {
      ...keywords,
      'availability': 'degraded',
    });
    expect(await s.suggestAsApp(request), {
      ...suggested,
      'availability': 'degraded',
    });
  });

  test('A failing encoder that repeats the query puts nothing of it in the '
      'log', () async {
    await s.approved('Zqstatement zqtyped');
    final request = await s.request(title: 'Weekend plan');
    encoder.answer(() async => throw StateError('Zqtyped'));
    final logs = await StatementMcpFixture.logsOf(() async {
      Logger('probe').fine('log capture works');
      expect(hitIds(await s.search('Zqtyped'), peopleGroup), [f.subject]);
      expect(
        hitIds(await s.suggest(request, query: 'Zqtyped'), peopleGroup),
        [f.subject],
      );
    });
    expect(logs, contains('log capture works'));
    expect(logs.toLowerCase(), isNot(contains('zqtyped')));
    expect(logs.toLowerCase(), isNot(contains('zqstatement')));
  });

  test('Suggestions are refused alike for a Request that is hidden, unknown, '
      'someone else’s draft or a Post, before anything is searched', () async {
    var encoded = 0;
    encoder.answer(() async {
      encoded++;
      return const QueryEncodingUnavailable();
    });
    const secret = 'Zqhiddentitle PostgreSQL';
    await s.approved(oneTerm);
    final readable = await s.suggest(await s.request());
    expect(hitIds(readable, peopleGroup), [f.subject]);
    expect(encoded, 1, reason: 'a readable Request is searched');

    final refused = [
      await s.request(title: secret, author: f.author, discoverable: false),
      'B0123456789ab',
      await s.request(title: secret, author: f.author, draft: true),
      await s.content.post(secret),
    ];
    for (final query in [null, 'PostgreSQL']) {
      final bodies = <String>[];
      for (final id in refused) {
        final response = await s.sendSuggest(id, query: query);
        expectCode(response, 'request_unavailable');
        for (final leak in ['Zqhiddentitle', f.subject, oneTerm]) {
          expect(response.body, isNot(contains(leak)));
        }
        bodies.add(response.body);
      }
      expect(bodies.toSet(), hasLength(1), reason: '$bodies');
    }
    expect(encoded, 1, reason: 'a refused Request must not be searched');
  });
}
