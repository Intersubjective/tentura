@Tags(['pg'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/domain/port/query_encoder_port.dart';
import 'package:tentura_server/domain/port/semantic_search_status_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/env.dart';

import '../support/constellation_anchor_batch_fixture.dart';
import '../support/field_content_fixture.dart';
import '../support/field_search_api.dart';
import '../support/statement_consent_fixture.dart';

const _term = 'PostgreSQL';
const _praise = 'Alex helped me set up PostgreSQL.';
const _unrelated = 'Repaired a bicycle';
const _pageSize = 20;

void main() {
  late FieldSearchApi api;

  /// The seeker, the subject and both authors all see each other.
  Future<void> everyoneConnected() => api.trustAll([
    (seekerId, subjectId),
    (seekerId, authorId),
    (seekerId, otherAuthorId),
    (subjectId, authorId),
    (subjectId, otherAuthorId),
    (authorId, otherAuthorId),
  ]);

  /// As the hidden-author tests need it.
  Future<ConsentVisibility> firstAuthorHidden() async {
    await api.trustAll([
      (subjectId, authorId),
      (subjectId, otherAuthorId),
      (seekerId, subjectId),
      (seekerId, otherAuthorId),
    ]);
    return ExplicitTrustVisibility(api.f);
  }

  /// A person whom the seeker and the first author see.
  Future<String> acquaintance(int number, {String? name}) async {
    final id = await api.person(number, name: name);
    await api.trustAll([(seekerId, id), (authorId, id)]);
    return id;
  }

  /// Two items in the order of their IDs.
  Future<List<String>> pair(Future<String> Function() create) async =>
      [await create(), await create()]..sort();

  group('Field search in the default configuration, without a model,', () {
    setUpAll(() async {
      api = FieldSearchApi(await StatementConsentFixture.provision());
      await api.installEmptyScores();
    });
    setUp(() => api.reset());

    test(
      'finds a person by a statement with no native encoder in the process',
      () async {
        await everyoneConnected();
        final ids = await api.approved(_praise);
        final result = await api.search(_term);
        expect(hits(result, peopleGroup), [
          isQuoted(
            subjectId,
            'wholeQuery',
            isQuote(ids, by: authorId, text: _praise),
          ),
        ]);
        expect(result, containsPair('availability', 'disabled'));
        api.f.expectNoSemanticSearch();
      },
    );

    test('reports that search by meaning is disabled even when there is '
        'nothing to find or to search for', () async {
      for (final query in [_term, 'P']) {
        final result = await api.search(query);
        expect(result, containsPair('availability', 'disabled'));
        for (final group in searchGroups) {
          expect(hits(result, group), isEmpty, reason: '"$query" $group');
        }
      }
    });

    group('explains', () {
      test('a person once, with the exact words, author and highlight of the '
          'statement that the subject approved', () async {
        await everyoneConnected();
        final receipt = await api.f.submitStatement(text: _praise);
        final revision = {'revisionId': receipt['revisionId']};
        expect(hits(await api.search(_term), peopleGroup), isEmpty);
        await api.f.call<bool>(subjectId, 'statementDecide', {
          ...revision,
          'decision': 'approved',
        });
        final person = isQuoted(
          subjectId,
          'wholeQuery',
          isQuote(
            (
              statementId: receipt['statementId']! as String,
              revisionId: receipt['revisionId']! as String,
            ),
            by: authorId,
            text: _praise,
            highlights: [
              allOf(
                containsPair('start', 22),
                containsPair('end', 32),
                containsPair('kind', 'exact'),
              ),
            ],
          ),
        );
        expect(hits(await api.search(_term), peopleGroup), [person]);

        final second = await api.approved(oneTerm, by: otherAuthorId);
        expect(hits(await api.search(_term), peopleGroup), [
          anyOf(
            person,
            isQuoted(
              subjectId,
              'wholeQuery',
              isQuote(second, by: otherAuthorId, text: oneTerm),
            ),
          ),
        ]);
      });

      test('a self-description as the words of the person found', () async {
        await api.f.trust(seekerId, subjectId);
        final ids = await api.selfDescription(subjectId, oneTerm);
        expect(hits(await api.search(_term), peopleGroup), [
          isQuoted(
            subjectId,
            'wholeQuery',
            isQuote(ids, by: subjectId, text: oneTerm),
          ),
        ]);
      });

      test('a name or handle match directly, without quoting a statement that '
          'does not match', () async {
        await everyoneConnected();
        await api.approved(_unrelated);
        await api.rename(subjectId, 'PostgreSQL fan');
        await api.f.pg.execute(
          "UPDATE public.\"user\" SET handle = 'postgresql_fan' WHERE id = '$otherAuthorId'",
        );
        expect(
          hits(await api.search(_term), peopleGroup),
          unorderedMatches([isNameHit(subjectId), isNameHit(otherAuthorId)]),
        );
      });

      test('a Request description and a Post root beyond its excerpt as '
          'keyword matches of no person', () async {
        await everyoneConnected();
        final request = await api.content.request(oneTerm, author: subjectId);
        final post = await api.content.post(
          FieldContentFixture.lateRoot(oneTerm),
          author: subjectId,
        );
        final result = await api.search(_term);
        expect(hits(result, peopleGroup), isEmpty);
        final byKeyword = isIn(['keyword', 'wholeQuery']);
        expect(hits(result, requestsGroup), [
          allOf(isHit(request, byKeyword), isNot(contains('quote'))),
        ]);
        expect(hits(result, postsGroup), [
          allOf(isHit(post, byKeyword), isNot(contains('quote'))),
        ]);
      });

      test('part of a word in a Request title as a direct match', () async {
        final id = await api.content.request('', title: 'Метёлка');
        expect(hits(await api.search('елка'), requestsGroup), [
          isHit(id, 'direct'),
        ]);
      });
    });

    group('orders', () {
      Future<void> expectOrder(
        String group, {
        required List<String> literal,
        required List<String> phrase,
        required List<String> partial,
      }) async {
        final result = await api.search(rankedQuery);
        expect(hitIds(result, group), [...literal, ...phrase, ...partial]);
        expect(hits(result, group).skip(literal.length), [
          for (final id in phrase) isHit(id, 'wholeQuery'),
          for (final id in partial) isHit(id, 'keyword'),
        ]);
        for (var i = 0; i < 2; i++) {
          expect(await api.search(rankedQuery), result);
        }
      }

      test('people by name, then by whole phrase, then by fewer words, with '
          'ties by ID', () async {
        final ids = {
          for (final (number, name) in [
            (1, 'Setup PostgreSQL Zed'),
            (2, 'Setup PostgreSQL Bob'),
            (3, 'Setup PostgreSQL Bob'),
            (4, 'PostgreSQL setup Amy'),
            (5, null),
            (6, null),
            (7, null),
            (8, null),
          ])
            number: await acquaintance(number, name: name),
        };
        await api.f.trust(seekerId, authorId);
        for (final number in [8, 7]) {
          await api.approved(oneTerm, about: ids[number]!);
        }
        // Zed's statement must not move him up among the names.
        for (final number in [6, 5, 1]) {
          await api.approved(wholePhrase, about: ids[number]!);
        }
        await expectOrder(
          peopleGroup,
          literal: [ids[4]!, ids[2]!, ids[3]!, ids[1]!],
          phrase: [ids[5]!, ids[6]!],
          partial: [ids[7]!, ids[8]!],
        );
      });

      for (final (group, literally, elsewhere) in [
        (
          requestsGroup,
          (String text) => api.content.request('', title: text),
          (String text) => api.content.request(text),
        ),
        (
          postsGroup,
          (String text) => api.content.post(text),
          (String text) => api.content.post(FieldContentFixture.lateRoot(text)),
        ),
      ]) {
        test('$group shown with the words by activity, then by whole phrase, '
            'then by fewer words, with ties by ID', () async {
          final oldest = await literally(wholePhrase);
          final tied = await pair(() => literally(wholePhrase));
          final newest = await literally(bothTerms);
          final partial = await pair(() => elsewhere(oneTerm));
          final phrase = await pair(() => elsewhere(wholePhrase));
          // Activity contradicts every order that it must not decide.
          for (final (id, minutes) in [
            (phrase.first, 1),
            (phrase.last, 2),
            (oldest, 10),
            (tied.first, 20),
            (tied.last, 20),
            (newest, 30),
            (partial.first, 40),
            (partial.last, 50),
          ]) {
            await api.content.activity(id, minutes);
          }
          await expectOrder(
            group,
            literal: [newest, ...tied, oldest],
            phrase: phrase,
            partial: partial,
          );
        });
      }
    });

    registerHiddenAuthorTests(() => api, null, firstAuthorHidden);
    registerEligibilityTest(() => api, firstAuthorHidden);

    group('never shows', () {
      for (final (label, left, right) in [
        ('the seeker and the author', seekerId, authorId),
        ('the seeker and the subject', seekerId, subjectId),
        ('the subject and the author', subjectId, authorId),
      ]) {
        for (final (from, to, direction) in [
          (left, right, 'the first blocks the second'),
          (right, left, 'the second blocks the first'),
        ]) {
          test('a statement with a block between $label, when $direction, '
              'while others stay', () async {
            await everyoneConnected();
            final other = await api.person(1);
            await api.trustAll([(seekerId, other), (otherAuthorId, other)]);
            final ids = await api.approved(_praise);
            final control = await api.approved(
              oneTerm,
              by: otherAuthorId,
              about: other,
            );
            final controlHit = isQuoted(
              other,
              'wholeQuery',
              isQuote(control, by: otherAuthorId, text: oneTerm),
            );
            final before = await api.search(_term);
            expect(
              hits(before, peopleGroup),
              unorderedMatches([
                controlHit,
                isQuoted(
                  subjectId,
                  'wholeQuery',
                  isQuote(ids, by: authorId, text: _praise),
                ),
              ]),
            );
            await api.f.block(from, to);
            final blocked = await api.search(_term);
            expect(hits(blocked, peopleGroup), [controlHit]);
            expect(jsonEncode(blocked), isNot(contains(ids.revisionId)));
            await api.f.unblock(from, to);
            expect(await api.search(_term), before);
          });
        }
      }

      test('the seeker, whether they wrote a statement, are its subject or '
          'describe themselves', () async {
        await everyoneConnected();
        final own = [
          await api.approved(oneTerm, by: seekerId),
          await api.approved(oneTerm, by: subjectId, about: seekerId),
          await api.selfDescription(seekerId, oneTerm),
        ];
        final control = await api.approved(oneTerm, about: otherAuthorId);
        final result = await api.search(_term);
        expect(hits(result, peopleGroup), [
          isQuoted(
            otherAuthorId,
            'wholeQuery',
            isQuote(control, by: authorId, text: oneTerm),
          ),
        ]);
        for (final ids in own) {
          expect(jsonEncode(result), isNot(contains(ids.revisionId)));
        }
      });
    });

    group('says why nothing was found:', () {
      Future<Json> expectEmpty(String reason) async {
        final result = await api.search(_term);
        for (final group in searchGroups) {
          expect(hits(result, group), isEmpty, reason: group);
        }
        expect(result, containsPair('emptyReason', reason));
        return result;
      }

      test('the seeker sees no people, whatever hidden people wrote', () async {
        final before = await expectEmpty('noVisiblePeople');
        await api.f.trust(subjectId, authorId);
        await api.approved(oneTerm);
        await api.content.request(oneTerm, author: subjectId);
        expect(await expectEmpty('noVisiblePeople'), before);
      });

      test('nobody the seeker sees has an approved statement that they may '
          'read, whatever else exists', () async {
        await api.trustAll([
          (seekerId, subjectId),
          (seekerId, otherAuthorId),
          (subjectId, otherAuthorId),
          (subjectId, authorId),
        ]);
        final before = await expectEmpty('noVisibleStatements');
        await api.approved(oneTerm);
        await api.submitted(oneTerm, by: otherAuthorId);
        await api.content.request(
          oneTerm,
          author: subjectId,
          discoverable: false,
        );
        expect(await expectEmpty('noVisibleStatements'), before);
      });

      test('no readable statement matches, whatever hidden ones say', () async {
        await api.trustAll([
          (seekerId, subjectId),
          (seekerId, otherAuthorId),
          (subjectId, otherAuthorId),
          (subjectId, authorId),
        ]);
        await api.approved(_unrelated, by: otherAuthorId);
        final before = await expectEmpty('noMatches');
        await api.approved(oneTerm);
        await api.content.request(
          oneTerm,
          author: subjectId,
          discoverable: false,
        );
        expect(await expectEmpty('noMatches'), before);
      });

      for (final (group, add) in [
        (peopleGroup, () => acquaintance(1, name: _term)),
        (
          requestsGroup,
          () => api.content.request(oneTerm, author: seekerId),
        ),
        (
          postsGroup,
          () => api.content.post(
            FieldContentFixture.lateRoot(oneTerm),
            author: seekerId,
          ),
        ),
      ]) {
        test('no reason when only $group has a result', () async {
          final id = await add();
          final result = await api.search(_term);
          for (final other in searchGroups) {
            expect(hitIds(result, other), other == group ? [id] : isEmpty);
          }
          expect(result, containsPair('emptyReason', null));
        });
      }
    });

    group('pages', () {
      /// Matches in [group], best first: a quarter by whole phrase, the others
      /// by one term. Within each part they tie.
      Future<List<String>> matches(String group, int count) async {
        final phrases = count ~/ 4;
        final ids = <String>[];
        for (var i = 0; i < count; i++) {
          final text = i < phrases ? wholePhrase : oneTerm;
          switch (group) {
            case peopleGroup:
              ids.add(await acquaintance(i + 1));
              await api.approved(text, about: ids.last);
            case requestsGroup:
              ids.add(await api.content.request(text));
            case postsGroup:
              ids.add(
                await api.content.post(FieldContentFixture.lateRoot(text)),
              );
          }
        }
        return [
          ...ids.take(phrases).toList()..sort(),
          ...ids.skip(phrases).toList()..sort(),
        ];
      }

      String cursorOf(Json page) {
        final cursor = page['nextCursor'];
        expect(cursor, isA<String>());
        return cursor! as String;
      }

      for (final (long, short) in [
        (peopleGroup, requestsGroup),
        (requestsGroup, postsGroup),
        (postsGroup, peopleGroup),
      ]) {
        test('23 $long and 2 $short, each once and in order, unmoved by '
            'matches that the seeker may not see', () async {
          await api.trustAll([(seekerId, authorId), (seekerId, subjectId)]);
          final expected = {
            long: await matches(long, 23),
            short: await matches(short, 2),
          };
          final first = await api.search(rankedQuery);
          expect(hitIds(first, long), expected[long]!.take(_pageSize));
          expect(hitIds(first, short), expected[short]);
          final cursor = cursorOf(first);

          Future<Json> last() async {
            final page = await api.search(rankedQuery, cursor: cursor);
            expect(hitIds(page, long), expected[long]!.skip(_pageSize));
            expect(hitIds(page, short), isEmpty);
            expect(page, containsPair('nextCursor', null));
            return page;
          }

          final second = await last();
          for (final page in [first, second]) {
            for (final person in hits(page, peopleGroup)) {
              expect(person['quote'], containsPair('authorId', authorId));
            }
          }

          // Each would rank first. The second author is a stranger here.
          final person = hitIds(first, peopleGroup).firstOrNull ?? subjectId;
          await api.f.trust(person, otherAuthorId);
          await api.approved(wholePhrase, by: otherAuthorId, about: person);
          await api.content.request(
            '',
            title: wholePhrase,
            author: subjectId,
            discoverable: false,
          );
          await api.content.post(wholePhrase, author: subjectId, admit: false);
          expect(await last(), second);
          expect(await api.search(rankedQuery), first);
        });
      }

      void expectNoRows(Json reply, List<String> ids, {String? reason}) {
        final data = reply['data'] as Json?;
        if (data?['fieldSearch'] case final Json result) {
          for (final group in searchGroups) {
            expect(
              result[group],
              anyOf(isNull, isEmpty),
              reason: '$reason $group',
            );
          }
        }
        final raw = jsonEncode(reply);
        for (final id in ids) {
          expect(raw, isNot(contains(id)), reason: reason);
        }
      }

      /// Every `code` in a reply, as an error or as a typed result, with the
      /// object that carries it.
      List<Json> outcomes(Object? value) => switch (value) {
        final Json map => [
          if (map['code'] != null) map,
          for (final child in map.values) ...outcomes(child),
        ],
        final List<Object?> list => [
          for (final child in list) ...outcomes(child),
        ],
        _ => const [],
      };

      void expectStale(Json reply, List<String> ids) {
        expect(
          outcomes(reply),
          contains(
            allOf(
              containsPair('code', 'STALE_REVISION'),
              containsPair('action', 'reload'),
            ),
          ),
          reason: '$reply',
        );
        expectNoRows(reply, ids);
      }

      /// 22 people quoted from the first author and one from the second, who
      /// is the first of all.
      Future<({List<String> people, StatementIds statement})>
      twoAuthors() async {
        await api.trustAll([
          (seekerId, authorId),
          (seekerId, otherAuthorId),
        ]);
        final people = [
          for (var i = 0; i < 23; i++) await acquaintance(i + 1),
        ];
        await api.f.trust(people.first, otherAuthorId);
        final statement = await api.approved(
          wholePhrase,
          by: otherAuthorId,
          about: people.first,
        );
        for (final person in people.skip(1)) {
          await api.approved(wholePhrase, about: person);
        }
        return (people: people, statement: statement);
      }

      for (final (label, change) in [
        (
          'a quoted statement is withdrawn',
          (StatementIds ids) => api.withdraw(ids, by: otherAuthorId),
        ),
        (
          'a quoted author is blocked',
          (StatementIds _) => api.f.block(seekerId, otherAuthorId),
        ),
      ]) {
        test('no further once $label, until a new search', () async {
          final (:people, :statement) = await twoAuthors();
          final first = await api.search(rankedQuery);
          expect(hitIds(first, peopleGroup), people.take(_pageSize));
          final cursor = cursorOf(first);
          expect(
            hitIds(await api.search(rankedQuery, cursor: cursor), peopleGroup),
            people.skip(_pageSize),
          );

          await change(statement);
          expectStale(await api.send(rankedQuery, cursor: cursor), people);

          final fresh = await api.search(rankedQuery);
          expect(
            hitIds(fresh, peopleGroup),
            people.skip(1).take(_pageSize),
          );
          expect(jsonEncode(fresh), isNot(contains(statement.revisionId)));
          expect(
            hitIds(
              await api.search(rankedQuery, cursor: cursorOf(fresh)),
              peopleGroup,
            ),
            people.skip(1 + _pageSize),
          );
        });
      }

      test('no further once a quote changes, even when the same people stay in '
          'the same order', () async {
        final (:people, :statement) = await twoAuthors();
        final other = await api.approved(wholePhrase, about: people.first);
        final first = await api.search(rankedQuery);
        expect(hitIds(first, peopleGroup), people.take(_pageSize));
        // The two equal statements tie by ID, so either may be quoted.
        final quote = hits(first, peopleGroup).first['quote']! as Json;
        final secondQuoted = quote['revisionId'] == statement.revisionId;
        final (quoted, by, next, nextBy) = secondQuoted
            ? (statement, otherAuthorId, other, authorId)
            : (other, authorId, statement, otherAuthorId);
        expect(quote, isQuote(quoted, by: by, text: wholePhrase));

        await api.withdraw(quoted, by: by);
        expectStale(
          await api.send(rankedQuery, cursor: cursorOf(first)),
          people,
        );
        final fresh = await api.search(rankedQuery);
        expect(hitIds(fresh, peopleGroup), people.take(_pageSize));
        expect(
          hits(fresh, peopleGroup).first['quote'],
          isQuote(next, by: nextBy, text: wholePhrase),
        );
      });

      test('nothing for a cursor that is malformed or was issued for another '
          'viewer, query or context', () async {
        await api.trustAll([(seekerId, authorId), (otherAuthorId, authorId)]);
        final people = await matches(peopleGroup, 23);
        for (final person in people) {
          await api.f.trust(otherAuthorId, person);
        }
        final cursor = cursorOf(await api.search(rankedQuery));
        const another = 'PostgreSQL server';
        for (final (label, actor, query, context) in [
          ('viewer', otherAuthorId, rankedQuery, ''),
          ('query', seekerId, another, ''),
          ('context', seekerId, rankedQuery, 'garden'),
        ]) {
          // Without the foreign cursor this very search has two pages.
          final own = await api.search(query, actor: actor, context: context);
          expect(hitIds(own, peopleGroup), hasLength(_pageSize));
          cursorOf(own);
          final reply = await api.send(
            query,
            actor: actor,
            context: context,
            cursor: cursor,
          );
          expectNoRows(reply, people, reason: 'another $label');
        }
        for (final malformed in ['not-a-cursor', '%%%']) {
          final reply = await api.send(rankedQuery, cursor: malformed);
          expectNoRows(reply, people, reason: malformed);
        }
        expect(
          hitIds(await api.search(rankedQuery, cursor: cursor), peopleGroup),
          people.skip(_pageSize),
        );
      });
    });

    test('ignores the map: neither pins nor the places of Requests change a '
        'result, and no argument could', () async {
      expect(
        api.operation.inputs.map((input) => input.name),
        unorderedEquals(['query', 'context', 'cursor']),
      );
      await everyoneConnected();
      final ids = await api.approved(_praise);
      final requests = [
        await api.content.request(oneTerm, lat: 52.1, long: 5.1),
        await api.content.request(oneTerm, lat: -33.9, long: 151.2),
        await api.content.request(oneTerm),
      ];
      final before = await api.search(_term);
      expect(hits(before, peopleGroup), [
        isQuoted(
          subjectId,
          'wholeQuery',
          isQuote(ids, by: authorId, text: _praise),
        ),
      ]);
      expect(hitIds(before, requestsGroup), [...requests]..sort());

      final anchors = constellationAnchorRepositoryFor(getIt<TenturaDb>());
      for (final x in [1.0, 30.0]) {
        for (final target in [
          ConstellationAnchorTarget.person(subjectId),
          ConstellationAnchorTarget.beacon(requests.first),
        ]) {
          await anchors.applyAnchorUpsert(
            viewerId: seekerId,
            context: '',
            target: target,
            position: ConstellationAnchorPosition(
              xUnits: x,
              yUnits: 2,
              coordinateSpaceVersion: 1,
            ),
          );
          expect(await api.search(_term), before);
        }
      }
      for (final place in [
        'lat = NULL, long = NULL',
        'lat = -33.9, long = 151.2',
        'lat = 52.1, long = 5.1',
      ]) {
        for (final id in requests) {
          await api.f.pg.execute(
            "UPDATE public.beacon SET $place WHERE id = '$id'",
          );
          expect(await api.search(_term), before, reason: '$id $place');
        }
      }
    });
  });

  group('Field search with a query encoder', () {
    final encoder = SwitchableEncoder();
    setUpAll(() async {
      api = FieldSearchApi(
        await StatementConsentFixture.provision(register: encoder.register),
      );
      await api.installEmptyScores();
    });
    setUp(() async {
      await api.reset();
      encoder.ready();
    });

    registerHiddenAuthorTests(() => api, encoder, firstAuthorHidden);

    Future<String> post(String text, {bool admit = true}) => api.content.post(
      FieldContentFixture.lateRoot(text),
      author: subjectId,
      admit: admit,
    );

    test('finds people, Requests and Posts that share no word with the query, '
        'and quotes the original words without highlights', () async {
      await everyoneConnected();
      final ids = await api.approved(_unrelated);
      final request = await api.content.request(_unrelated, author: subjectId);
      final root = await post(_unrelated);
      for (final id in [ids.statementId, request, root]) {
        await api.embed(id, 0.7);
      }
      final result = await api.search(_term);
      expect(hits(result, peopleGroup), [
        isQuoted(
          subjectId,
          'semantic',
          isQuote(ids, by: authorId, text: _unrelated, highlights: isEmpty),
        ),
      ]);
      expect(hits(result, requestsGroup), [isHit(request, 'semantic')]);
      expect(hits(result, postsGroup), [isHit(root, 'semantic')]);
    });

    test('shows what both ways find once, and what has no vector by its '
        'keywords', () async {
      await everyoneConnected();
      final other = await api.person(1);
      await api.trustAll([(seekerId, other), (authorId, other)]);
      final both = await api.approved(oneTerm);
      final unindexed = await api.approved(oneTerm, about: other);
      final requests = [
        await api.content.request(oneTerm),
        await api.content.request(oneTerm),
      ];
      final posts = [await post(oneTerm), await post(oneTerm)];
      for (final id in [both.statementId, requests.first, posts.first]) {
        await api.embed(id, 0.7);
      }
      final result = await api.search(_term);
      expect(
        hits(result, peopleGroup),
        unorderedMatches([
          isQuoted(
            subjectId,
            'wholeQuery',
            isQuote(both, by: authorId, text: oneTerm),
          ),
          isQuoted(
            other,
            'wholeQuery',
            isQuote(unindexed, by: authorId, text: oneTerm),
          ),
        ]),
      );
      for (final (group, ids) in [
        (requestsGroup, requests),
        (postsGroup, posts),
      ]) {
        expect(
          hits(result, group),
          unorderedMatches([for (final id in ids) isHit(id, 'wholeQuery')]),
        );
      }
    });

    test('ranks Requests and Posts by meaning as if those that the seeker may '
        'not read did not exist', () async {
      await everyoneConnected();
      final expected = <String, List<String>>{};
      for (final (group, create) in [
        (
          requestsGroup,
          () => api.content.request(_unrelated, author: subjectId),
        ),
        (postsGroup, () => post(_unrelated)),
      ]) {
        final ids = await pair(create);
        // Similarity contradicts the order of the IDs.
        await api.embed(ids.first, 0.4);
        await api.embed(ids.last, 0.6);
        expected[group] = ids.reversed.toList();
      }
      final before = await api.search(_term);
      for (final MapEntry(key: group, value: ids) in expected.entries) {
        expect(hits(before, group), [
          for (final id in ids) isHit(id, 'semantic'),
        ]);
      }
      final hidden = [
        await api.content.request(
          _unrelated,
          author: subjectId,
          discoverable: false,
        ),
        await post(_unrelated, admit: false),
      ];
      for (final id in hidden) {
        await api.embed(id, 0.9);
      }
      expect(await api.search(_term), before);
    });

    group('reports', () {
      late Json keywordsOnly;

      /// Results by keyword, and in each group one more that only its meaning
      /// can find.
      setUp(() async {
        await everyoneConnected();
        await api.approved(_praise);
        final related = await api.approved(_unrelated, about: otherAuthorId);
        await api.content.request(oneTerm);
        await post(oneTerm);
        final request = await api.content.request(_unrelated);
        final root = await post(_unrelated);
        encoder.unavailable(SemanticSearchState.disabled);
        final result = await api.search(_term);
        expect(result, containsPair('availability', 'disabled'));
        for (final group in searchGroups) {
          expect(hits(result, group), [containsPair('reason', 'wholeQuery')]);
        }
        keywordsOnly = hitsOnly(result);
        for (final id in [related.statementId, request, root]) {
          await api.embed(id, 0.7);
        }
      });

      test('ready once the encoder supplied the vector', () async {
        encoder.ready();
        final result = await api.search(_term);
        expect(result, containsPair('availability', 'ready'));
        for (final group in searchGroups) {
          expect(hits(result, group), hasLength(2), reason: group);
        }
      });

      test(
        'unavailable while the encoder loads, with the results by keyword',
        () async {
          encoder.unavailable(SemanticSearchState.unavailable);
          final result = await api.search(_term);
          expect(result, containsPair('availability', 'unavailable'));
          expect(hitsOnly(result), keywordsOnly);
        },
      );

      for (final (label, fail) in [
        (
          'has ended',
          () => encoder.unavailable(SemanticSearchState.degraded),
        ),
        (
          'refuses one query although it is ready',
          () => encoder.unavailable(SemanticSearchState.ready),
        ),
        (
          'throws',
          () => encoder.answer(() async => throw StateError('No vector')),
        ),
        (
          'never answers',
          () => encoder.answer(() => Completer<QueryEncoding>().future),
        ),
      ]) {
        test('degraded when the encoder $label, with the results by keyword '
            'and no error', () async {
          fail();
          // A search that waits for ever fails here, not at the suite timeout.
          final limit =
              getIt<Env>().semanticSearchTimeout + const Duration(seconds: 10);
          final result = await api.search(_term).timeout(limit);
          expect(result, containsPair('availability', 'degraded'));
          expect(hitsOnly(result), keywordsOnly);
        });
      }
    });
  });
}
