/// What search by keywords and by meaning together has to guarantee, whatever
/// makes people see each other: explicit trust or MeritRank scores.
library;

import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/consts/semantic_index_consts.dart';
import 'package:tentura_server/domain/port/query_encoder_port.dart';
import 'package:tentura_server/domain/port/semantic_search_status_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';

import 'field_content_fixture.dart';
import 'field_search_api.dart';
import 'forward_suggestions_api.dart';
import 'search_index_maintenance.dart';
import 'statement_consent_fixture.dart';

/// Shares no word with [rankedQuery].
const _unrelated = 'Repaired a bicycle';

enum SearchOperation {
  field('Field search'),
  forward('Forward suggestions');

  const SearchOperation(this.label);
  final String label;
}

List<Json> people(Json result) => hits(result, peopleGroup);

void expectAvailability(Json result, SemanticSearchState state) =>
    expect(result, containsPair('availability', state.name));

/// The seeker, the subject and both authors.
const everyPair = [
  (seekerId, subjectId),
  (seekerId, authorId),
  (seekerId, otherAuthorId),
  (subjectId, authorId),
  (subjectId, otherAuthorId),
  (authorId, otherAuthorId),
];

/// [connectEveryone] lets each of [everyPair] see each other, after a reset. The
/// fixture behind [api] needs [HeldDeadline.duration] as its search timeout.
/// People whom a test adds are connected by explicit trust.
void registerHybridSearchTests({
  required SwitchableEncoder encoder,
  required ForwardSuggestionsApi Function() api,
  required Future<void> Function() connectEveryone,
}) {
  late ForwardSuggestionsApi forward;

  /// The seeker's own Request, whose text is [rankedQuery].
  late String request;

  Future<void> prepare({IndexGeneration active = currentGeneration}) async {
    forward = api();
    await forward.search.reset(active: active);
    await connectEveryone();
    request = await forward.request();
    encoder.ready();
  }

  /// Both operations search for [rankedQuery], and neither may fail.
  Future<Json> run(SearchOperation operation) => switch (operation) {
    SearchOperation.field => forward.search.search(rankedQuery),
    SearchOperation.forward => forward.suggest(request),
  };

  /// The hits alone: their order, reasons and quotes.
  Json rows(Json result) => {
    for (final group in searchGroups)
      if (result.containsKey(group)) group: hits(result, group),
  };

  Future<StatementIds> indexed(
    String text,
    double similarity, {
    String by = authorId,
    String about = subjectId,
    double mean = 0,
  }) async {
    final ids = await forward.search.approved(text, by: by, about: about);
    await forward.search.embed(ids.statementId, similarity, mean: mean);
    return ids;
  }

  /// A weak match by the second author about someone else, for each reason that
  /// may be given for it.
  Future<Matcher Function([String reason])> control() async {
    final person = await forward.search.person(1);
    await forward.search.trustAll([
      (seekerId, person),
      (otherAuthorId, person),
    ]);
    final ids = await indexed(oneTerm, 0.75, by: otherAuthorId, about: person);
    Matcher shown([String reason = 'keyword']) => isQuoted(
      person,
      reason,
      isQuote(ids, by: otherAuthorId, text: oneTerm),
    );
    return shown;
  }

  /// In every group a good and a poor match by wording and one unrelated text.
  /// By meaning the poor match is the best, so that vectors change the order as
  /// well as the number of hits. Returns how near each source is to the query.
  Future<Map<String, double>> addMixedMatches() async {
    final similarities = <String, double>{};
    for (final (i, (text, similarity)) in const [
      (bothTerms, 0.75),
      (oneTerm, 0.9),
      (_unrelated, 0.8),
    ].indexed) {
      final person = await forward.acquaintance(i + 1);
      final ids = await forward.search.approved(text, about: person);
      for (final id in [
        ids.statementId,
        await forward.search.content.request(text),
        await forward.search.content.post(FieldContentFixture.lateRoot(text)),
      ]) {
        similarities[id] = similarity;
      }
    }
    return similarities;
  }

  /// Indexes everything in the generation whose work is unfinished.
  Future<void> embedAll(Map<String, double> similarities) async {
    for (final MapEntry(key: id, value: similarity) in similarities.entries) {
      await forward.search.embed(id, similarity);
    }
    await forward.search.embedRemaining();
    expect(await forward.search.index.jobs(), isEmpty);
  }

  /// The hits by wording alone, without what only a vector could find.
  Future<Json> keywordHits(SearchOperation operation) async {
    encoder.unavailable(SemanticSearchState.disabled);
    final result = await run(operation);
    expectAvailability(result, SemanticSearchState.disabled);
    expect(people(result), [
      containsPair('reason', 'keyword'),
      containsPair('reason', 'keyword'),
    ]);
    encoder.ready();
    return rows(result);
  }

  /// Vectors have to matter, or a comparison without them would show nothing.
  Future<void> expectVectorsCount(
    SearchOperation operation,
    Json keywords,
  ) async {
    encoder.ready();
    final result = await run(operation);
    expectAvailability(result, SemanticSearchState.ready);
    for (final MapEntry(key: group, value: found) in keywords.entries) {
      expect(
        hits(result, group),
        hasLength((found! as List<Object?>).length + 1),
        reason: group,
      );
    }
    expect(people(result).first, isNot(people(keywords).first));
  }

  for (final operation in SearchOperation.values) {
    group(operation.label, () {
      setUp(prepare);

      test(
        'finds the seeker’s statement by meaning but never statements about the seeker',
        () async {
          final written = await indexed(_unrelated, 0.9, by: seekerId);
          final excluded = [
            await forward.search.approved(
              wholePhrase,
              by: subjectId,
              about: seekerId,
            ),
            await forward.search.selfDescription(seekerId, wholePhrase),
          ];
          for (final ids in excluded) {
            await forward.search.embed(ids.statementId, 0.9);
          }
          final result = await run(operation);
          expectAvailability(result, SemanticSearchState.ready);
          expect(people(result), [
            isQuoted(
              subjectId,
              'semantic',
              isQuote(written, by: seekerId, text: _unrelated),
            ),
          ]);
          for (final ids in excluded) {
            expect(jsonEncode(result), isNot(contains(ids.revisionId)));
          }
        },
      );

      for (final (label, left, right) in [
        ('the seeker and the author', seekerId, authorId),
        ('the seeker and the subject', seekerId, subjectId),
        ('the subject and the author', subjectId, authorId),
      ]) {
        for (final (from, to, direction) in [
          (left, right, 'the first blocks the second'),
          (right, left, 'the second blocks the first'),
        ]) {
          test('hides an indexed statement while there is a block between '
              '$label, when $direction', () async {
            final shown = await control();
            final without = await run(operation);
            expect(people(without), [shown()]);

            final best = await indexed(wholePhrase, 0.9);
            final before = await run(operation);
            expectAvailability(before, SemanticSearchState.ready);
            expect(people(before), [
              isQuoted(
                subjectId,
                'wholeQuery',
                isQuote(best, by: authorId, text: wholePhrase),
              ),
              shown(),
            ]);

            final vectors = await forward.search.index.vectors();
            await forward.f.block(from, to);
            expect(await run(operation), without);
            await forward.f.unblock(from, to);
            expect(await run(operation), before);
            expect(await forward.search.index.vectors(), vectors);
          });
        }
      }

      test('keeps no transaction open while the encoder works on the '
          'query', () async {
        // Nothing else uses this database: its indexing worker is not running.
        // The query itself runs on the fixture's own connection.
        Future<List<Object?>> transactions() async => [
          for (final row in await forward.f.pg.execute('''
SELECT state || ': ' || query FROM pg_stat_activity
WHERE datname = current_database() AND pid <> pg_backend_pid()
  AND backend_type = 'client backend'
  AND (state = 'active' OR state LIKE 'idle in transaction%')
'''))
            row.single,
        ];
        await forward.f.db.transaction(() async {
          await forward.f.db.customSelect('SELECT 1').get();
          expect(
            await transactions(),
            isNotEmpty,
            reason: 'an open transaction has to be noticed',
          );
        });

        final best = await indexed(_unrelated, 0.9);
        final asked = Completer<void>();
        final release = Completer<void>();
        encoder.readyAfter(() {
          asked.complete();
          return release.future;
        });
        final search = run(operation);
        await asked.future;
        try {
          expect(await transactions(), isEmpty);
        } finally {
          release.complete();
          final result = await search;
          expectAvailability(result, SemanticSearchState.ready);
          expect(people(result), [
            isQuoted(
              subjectId,
              'semantic',
              isQuote(best, by: authorId, text: _unrelated),
            ),
          ]);
        }
      });

      for (final (label, change) in [
        (
          'withdrawn',
          (StatementIds ids) async {
            await forward.f.store.withdraw(
              statementId: ids.statementId,
              actorId: authorId,
            );
          },
        ),
        (
          'by an author whom the seeker blocked',
          (StatementIds _) => forward.f.block(seekerId, authorId),
        ),
      ]) {
        test('shows nothing of the best statement once it is $label while '
            'the encoder works on the query', () async {
          final shown = await control();
          final best = await indexed(wholePhrase, 0.9);
          expect(people(await run(operation)).first['id'], subjectId);

          encoder.readyAfter(() => change(best));
          final result = await run(operation);
          // Also shows that the change succeeded.
          expectAvailability(result, SemanticSearchState.ready);
          expect(people(result), [shown()]);
          // The text itself is also the query and the title of the Request.
          for (final trace in [best.statementId, best.revisionId]) {
            expect(jsonEncode(result), isNot(contains(trace)));
          }
        });
      }

      test('keeps only the approved version when its author edits while the '
          'encoder works on the query', () async {
        final shown = await control();
        final best = await indexed(wholePhrase, 0.9);
        final before = await run(operation);
        expect(people(before), [
          isQuoted(
            subjectId,
            'wholeQuery',
            isQuote(best, by: authorId, text: wholePhrase),
          ),
          shown(),
        ]);

        late StatementIds pending;
        encoder.readyAfter(() async {
          pending = await forward.f.store.revise(
            authorId: authorId,
            statementId: best.statementId,
            text: '$wholePhrase, revised',
            submissionKey: 'revised',
          );
        });
        final result = await run(operation);
        expectAvailability(result, SemanticSearchState.ready);
        expect(result, before);
        expect(jsonEncode(result), isNot(contains(pending.revisionId)));
      });

      test('finds a statement by its keywords that is approved while the '
          'encoder works on the query', () async {
        final shown = await control();
        final pending = await forward.search.submitted(wholePhrase);
        expect(people(await run(operation)), [shown()]);

        encoder.readyAfter(
          () => forward.f.store.decide(
            statementId: pending.statementId,
            revisionId: pending.revisionId,
            decision: 'approved',
          ),
        );
        final result = await run(operation);
        expectAvailability(result, SemanticSearchState.ready);
        expect(people(result), [
          isQuoted(
            subjectId,
            'wholeQuery',
            isQuote(pending, by: authorId, text: wholePhrase),
          ),
          // The new statement has no vector yet, so the other one is now second
          // by its words but still first by meaning, and the better of the two
          // ranks explains it. Elsewhere here both ranks are equal, and then
          // the words do.
          shown('semantic'),
        ]);
        expect(
          [
            for (final (_, source)
                in (await forward.search.index.vectors()).keys)
              source.id,
          ],
          isNot(contains(pending.statementId)),
        );
      });

      for (final (label, other) in [
        (
          'encoder',
          (encoder: 'another-encoder-v9', background: kBackgroundVersion),
        ),
        (
          'background',
          (encoder: kEncoderVersion, background: 'another-background-v9'),
        ),
      ]) {
        test('ignores the vectors of an index with another $label '
            'version', () async {
          await prepare(active: other);
          await embedAll(await addMixedMatches());
          expect(
            {
              for (final vector in await forward.search.index.current())
                vector.key.$1,
            },
            {other},
          );
          final keywords = await keywordHits(operation);
          final result = await run(operation);
          expectAvailability(result, SemanticSearchState.ready);
          expect(rows(result), keywords);
        });

        test('ignores all vectors once an index with another $label version '
            'becomes active while the encoder works on the query', () async {
          final similarities = await addMixedMatches();
          await embedAll(similarities);
          final keywords = await keywordHits(operation);
          await expectVectorsCount(operation, keywords);

          final index = forward.search.index;
          await index.stage(other);
          while (await index.backfill(1000) > 0) {}
          await embedAll(similarities);
          var activated = false;
          encoder.readyAfter(
            () async => activated = await index.activate(other),
          );
          final result = await run(operation);
          expect(activated, isTrue);
          expectAvailability(result, SemanticSearchState.ready);
          expect(rows(result), keywords);
        });
      }

      for (final length in [
        0,
        32,
        kEmbeddingDimension - 1,
        kEmbeddingDimension + 1,
      ]) {
        test('falls back to keywords, and says so, when the encoder answers '
            'with $length instead of $kEmbeddingDimension values', () async {
          await embedAll(await addMixedMatches());
          final keywords = await keywordHits(operation);
          await expectVectorsCount(operation, keywords);

          encoder.answer(
            () async => QueryEncoded([
              if (length > 0) 1,
              for (var i = 1; i < length; i++) 0,
            ]),
          );
          final result = await run(operation);
          expectAvailability(result, SemanticSearchState.degraded);
          expect(rows(result), keywords);
        });
      }

      for (final (label, fail, state) in [
        (
          'is still loading',
          () => encoder.unavailable(SemanticSearchState.unavailable),
          SemanticSearchState.unavailable,
        ),
        (
          'has ended',
          () => encoder.unavailable(SemanticSearchState.degraded),
          SemanticSearchState.degraded,
        ),
        (
          'refuses the query although it is ready',
          () => encoder.unavailable(SemanticSearchState.ready),
          SemanticSearchState.degraded,
        ),
        (
          'throws',
          () => encoder.answer(() async => throw StateError('No vector')),
          SemanticSearchState.degraded,
        ),
      ]) {
        test('ignores the stored vectors and reports ${state.name} when the '
            'encoder $label', () async {
          await embedAll(await addMixedMatches());
          final keywords = await keywordHits(operation);
          await expectVectorsCount(operation, keywords);
          fail();
          final result = await run(operation);
          expectAvailability(result, state);
          expect(rows(result), keywords);
        });
      }

      test('ignores the stored vectors and reports degraded when the encoder '
          'never answers and the deadline passes', () async {
        await embedAll(await addMixedMatches());
        final keywords = await keywordHits(operation);
        await expectVectorsCount(operation, keywords);

        final deadline = HeldDeadline();
        final asked = Completer<void>();
        encoder.answer(() {
          asked.complete();
          return Completer<QueryEncoding>().future;
        });
        var answered = false;
        final search = deadline.hold(() => run(operation));
        unawaited(search.whenComplete(() => answered = true));
        await asked.future;
        expect(answered, isFalse);
        deadline.pass();
        final result = await search;
        expectAvailability(result, SemanticSearchState.degraded);
        expect(rows(result), keywords);
      }, timeout: const Timeout(Duration(seconds: 50)));
    });
  }

  group('Field search pages', () {
    const pageSize = 20;
    setUp(prepare);

    /// 23 people in the order of how much nearer their only statement is to
    /// the query than to any other. Neither the similarity alone nor the IDs
    /// give that order, except for two equals on both sides of the page end.
    /// The rank follows similarity - mean, which falls by 0.01 with each step
    /// while the similarity itself rises by 0.01.
    /// Every hit stays above the similarity and lift floors of the ranking.
    Future<List<({String person, StatementIds statement})>> addPeople() async {
      final found = <({String person, StatementIds statement})>[];
      for (var rank = 0; rank < 23; rank++) {
        final step = rank == pageSize ? rank - 1 : rank;
        final similarity = 0.75 + 0.01 * step;
        // The earlier ranks get the larger IDs, but not within the tie.
        final person = await forward.acquaintance(switch (rank - pageSize) {
          -1 => 80,
          0 => 81,
          _ => 100 - rank,
        });
        final statement = await indexed(
          _unrelated,
          similarity,
          about: person,
          mean: similarity - (0.34 - 0.01 * step),
        );
        found.add((person: person, statement: statement));
      }
      return found;
    }

    test('people found only by meaning once each, nearest first, unmoved by '
        'a better statement that the seeker may not see', () async {
      final found = await addPeople();
      final expected = [
        for (final (:person, :statement) in found)
          isQuoted(
            person,
            'semantic',
            isQuote(statement, by: authorId, text: _unrelated),
          ),
      ];
      final first = await forward.search.search(rankedQuery);
      expectAvailability(first, SemanticSearchState.ready);
      expect(people(first), expected.take(pageSize).toList());
      final cursor = cursorOf(first);
      final second = await forward.search.search(rankedQuery, cursor: cursor);
      expect(people(second), expected.skip(pageSize).toList());
      expect(second, containsPair('nextCursor', null));

      final stranger = await forward.search.person(200);
      for (final (:person, statement: _) in [found[10], found.last]) {
        await forward.f.trust(stranger, person);
        await indexed(_unrelated, 0.99, by: stranger, about: person);
      }
      expect(await forward.search.search(rankedQuery), first);
      expect(
        await forward.search.search(rankedQuery, cursor: cursor),
        second,
      );
    });

    for (final (label, change) in [
      (
        'a quoted statement is withdrawn',
        (StatementIds ids) => forward.search.withdraw(ids, by: authorId),
      ),
      (
        'the encoder fails',
        (StatementIds _) async =>
            encoder.unavailable(SemanticSearchState.degraded),
      ),
    ]) {
      test('no further once $label, and asks to search again', () async {
        final found = await addPeople();
        final cursor = cursorOf(await forward.search.search(rankedQuery));
        await change(found[3].statement);
        expectStale(
          await forward.search.send(rankedQuery, cursor: cursor),
          [for (final (:person, statement: _) in found) person],
        );
      });
    }
  });
}

/// A clock for the encoder's deadline alone, which passes when a test says so.
/// Everything else keeps the real one: PostgreSQL does not answer in fake time.
final class HeldDeadline {
  /// Unlike the duration of any other timer, so that this one is recognised.
  static const duration = Duration(minutes: 1, milliseconds: 7);

  final _timers = <_HeldTimer>[];

  Future<T> hold<T>(Future<T> Function() action) => runZoned(
    action,
    zoneSpecification: ZoneSpecification(
      createTimer: (_, parent, zone, after, callback) {
        if (after != duration) return parent.createTimer(zone, after, callback);
        final timer = _HeldTimer(callback);
        _timers.add(timer);
        return timer;
      },
    ),
  );

  void pass() {
    final due = _timers.where((timer) => timer.isActive).toList();
    expect(due, isNotEmpty, reason: 'nothing limits the wait for the encoder');
    for (final timer in due) {
      timer.fire();
    }
  }
}

final class _HeldTimer implements Timer {
  _HeldTimer(this._callback);

  final void Function() _callback;

  @override
  bool isActive = true;

  @override
  int get tick => isActive ? 0 : 1;

  @override
  void cancel() => isActive = false;

  void fire() {
    isActive = false;
    _callback();
  }
}
