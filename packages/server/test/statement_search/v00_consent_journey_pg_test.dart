@Tags(['pg'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../support/statement_consent_fixture.dart';
import '../support/statement_consent_journey.dart';
import '../support/statement_consent_runner.dart';

const _everyoneElse = {subjectId, viewerId, secondViewerId};

void main() {
  late StatementConsentFixture f;
  setUpAll(() async {
    f = await StatementConsentFixture.provision();
  });
  setUp(() => f.reset());

  ConsentJourney start() => ConsentJourney(f, ExplicitTrustVisibility(f));

  List<ConsentTransition> untilRead(ConsentJourney journey) => [
    journey.submittedWhileInvisible(),
    journey.visibilityRegained(),
    journey.approved(),
    journey.viewerSeesBoth(),
  ];

  group('a statement about someone else', () {
    test('waits unseen until its subject sees the author, is read with its '
        'attribution once approved, and is gone when withdrawn', () async {
      final journey = start();
      final results = await journey.runner.run(journey.complete());
      expect(results.map((step) => step.name), [
        'submitted while invisible',
        'visibility regained',
        'hidden while pending',
        'restored while pending',
        'approved',
        'viewer sees both',
        'withdrawn by the author',
      ]);
      expect(results.map((step) => step.counts), [
        consentCounts(own: 1),
        consentCounts(own: 1, review: 1, unread: 1),
        consentCounts(own: 1),
        consentCounts(own: 1, review: 1, unread: 1),
        consentCounts(
          own: 1,
          review: 1,
          response: 1,
          readers: {authorId, subjectId},
        ),
        consentCounts(
          own: 1,
          review: 1,
          response: 1,
          readers: {authorId, subjectId, viewerId},
        ),
        consentCounts(response: 1),
      ]);
    });

    for (final (label, left, right, losers) in [
      ('viewer and author', viewerId, authorId, {viewerId}),
      ('viewer and subject', viewerId, subjectId, {viewerId}),
      ('subject and author', subjectId, authorId, _everyoneElse),
    ]) {
      test('once approved, is hidden from exactly the people who depend on '
          '$label seeing each other, and returns without a new '
          'approval', () async {
        final journey = start();
        final results = await journey.runner.run([
          ...untilRead(journey),
          journey.secondViewerSeesBoth(),
          journey.pairLost(left, right, hiddenFrom: losers),
          journey.pairRestored(left, right, hiddenFrom: const {}),
        ]);
        const viewers = {viewerId, secondViewerId};
        final everyone = consentCounts(
          own: 1,
          review: 1,
          response: 1,
          readers: {authorId, subjectId, ...viewers},
        );
        expect(results.skip(4).map((step) => step.counts), [
          everyone,
          consentCounts(
            own: 1,
            review: losers.contains(subjectId) ? 0 : 1,
            response: losers.contains(subjectId) ? 0 : 1,
            readers: losers.contains(subjectId)
                ? {}
                : {authorId, subjectId, ...viewers.difference(losers)},
          ),
          everyone,
        ]);
      });
    }

    test('disappears when its subject takes the approval back, and the '
        'author is not told', () async {
      final journey = start();
      final results = await journey.runner.run([
        ...untilRead(journey),
        journey.removedBySubject(),
      ]);
      expect(results.last.counts, consentCounts(own: 1, response: 1));
    });

    for (final wasApproved in [false, true]) {
      test('withdrawn out of its subject’s sight '
          '${wasApproved ? 'after' : 'before'} the approval, does not return '
          'with the visibility', () async {
        final journey = start();
        final results = await journey.runner.run([
          if (wasApproved) ...[
            ...untilRead(journey),
            journey.pairLost(subjectId, authorId, hiddenFrom: _everyoneElse),
          ] else ...[
            journey.submittedWhileInvisible(),
            journey.visibilityRegained(),
            journey.hiddenWhilePending(),
          ],
          journey.withdrawn(),
          journey.restoredAfterWithdrawal(),
        ]);
        expect(
          results.last.counts,
          consentCounts(response: wasApproved ? 1 : 0),
        );
      });
    }

    test('needs no email, semantic search or native encoder', () async {
      await start().expectNoEncoderOrEmail();
    }, skip: encoderIsConfigured);
  });

  group('the leak detector', () {
    late StatementLeakDetector detector;

    /// Real responses to the two people who must not see the pending words.
    late List<ConsentExchange> clean;

    /// The real summary of the subject while one review is pending.
    late ConsentExchange pending;

    setUp(() async {
      final journey = start();
      final receipt = journey.receipt = await f.submitStatement();
      detector = journey.detector;
      await f.trust(subjectId, authorId);
      await f.feed();
      pending = await f.send(subjectId, 'attentionSurfaceSummary');
      await f.disconnect(subjectId, authorId);
      final revisionId = receipt['revisionId']! as String;
      clean = [
        for (final person in [subjectId, viewerId])
          ...await f.readAll(person, revisionId: revisionId),
      ];
    });

    ConsentExchange captured(String operation) =>
        clean.firstWhere((reply) => reply.operation == operation);

    ConsentExchange contaminated(
      ConsentExchange reply,
      void Function(Json body) change,
    ) {
      final body = jsonDecode(reply.raw) as Json;
      change(body);
      return (
        actor: reply.actor,
        operation: reply.operation,
        variables: reply.variables,
        raw: jsonEncode(body),
      );
    }

    Matcher reports(ConsentLeak kind, String operation) => throwsA(
      isA<TestFailure>().having(
        (failure) => failure.message,
        'message',
        allOf([
          contains(operation),
          for (final other in ConsentLeak.values)
            if (other == kind)
              contains(other.name)
            else
              isNot(contains(other.name)),
        ]),
      ),
    );

    Json data(Json body, String operation) =>
        (body['data']! as Json)[operation]! as Json;

    test('passes every real response that hides the statement', () {
      expect(clean, hasLength(14));
      clean.forEach(detector.check);
      detector.check(pending, expectedCount: 1);
    });

    for (final (label, kind, stale)
        in <(String, ConsentLeak, String Function(StatementLeakDetector))>[
          ('author ID', ConsentLeak.staleAuthor, (_) => authorId),
          ('author name', ConsentLeak.staleAuthor, (_) => authorName),
          ('statement text', ConsentLeak.stalePayload, (_) => statementText),
          ('statement ID', ConsentLeak.stalePayload, (d) => d.statementId),
          ('revision ID', ConsentLeak.stalePayload, (d) => d.revisionId),
        ]) {
      test('reports a stale $label in a result and in an error', () {
        const summary = 'attentionSurfaceSummary';
        final result = contaminated(
          captured(summary),
          (body) => data(body, summary)['stale'] = stale(detector),
        );
        expect(
          () => detector.check(result),
          reports(kind, summary),
        );
        // The operation takes no variables, so this is no echo.
        final error = contaminated(
          captured(summary),
          (body) => body['errors'] = [
            {'message': 'Failed for ${stale(detector)}'},
          ],
        );
        expect(() => detector.check(error), reports(kind, summary));
      });
    }

    test('reports one line of the text, also inside a payload that is '
        'itself encoded JSON', () {
      const feed = 'attentionFeed';
      const line = 'Called the mosaic "finished".';
      final quoting = StatementLeakDetector(
        authorId: detector.authorId,
        authorName: detector.authorName,
        text: 'Repaired it twice.\n$line',
        statementId: detector.statementId,
        revisionId: detector.revisionId,
      );
      for (final item in [
        {'body': line},
        {
          'presentationPayloadJson': jsonEncode({'preview': line}),
        },
      ]) {
        final reply = contaminated(
          captured(feed),
          (body) => (data(body, feed)['page']! as Json)['items'] = [item],
        );
        expect(
          () => quoting.check(reply, expectedCount: 1),
          reports(ConsentLeak.stalePayload, feed),
        );
      }
    });

    test('reports an unread total or a list that is one too high', () {
      const summary = 'attentionSurfaceSummary';
      const feed = 'attentionFeed';
      const list = 'statementProfileList';
      final cases = <(String, void Function(Json))>[
        (summary, (body) => data(body, summary)['unreadTotal'] = 1),
        (
          feed,
          (body) => (data(body, feed)['summary']! as Json)['unreadTotal'] = 1,
        ),
        (
          feed,
          (body) => (data(body, feed)['page']! as Json)['items'] = [
            <String, Object?>{},
          ],
        ),
        (
          list,
          (body) => (body['data']! as Json)[list] = [<String, Object?>{}],
        ),
      ];
      for (final (operation, change) in cases) {
        final reply = contaminated(captured(operation), change);
        expect(
          () => detector.check(reply),
          reports(ConsentLeak.inflatedCount, operation),
        );
      }
      final twice = contaminated(
        pending,
        (body) => data(body, summary)['unreadTotal'] = 2,
      );
      expect(
        () => detector.check(twice, expectedCount: 1),
        reports(ConsentLeak.inflatedCount, summary),
      );
    });

    test('accepts an ID that the caller sent in an error, but not in a '
        'result', () {
      const detail = 'statementProfileDetail';
      final refused = captured(detail);
      expect(refused.variables, {'revisionId': detector.revisionId});
      final echo = contaminated(refused, (body) {
        final error = (body['errors']! as List<Object?>).first! as Json;
        error['message'] = 'Id not found: [${detector.revisionId}]';
      });
      detector.check(echo);
      final result = contaminated(
        refused,
        (body) => body['data'] = {
          detail: {'revisionId': detector.revisionId},
        },
      );
      expect(
        () => detector.check(result),
        reports(ConsentLeak.stalePayload, detail),
      );
    });
  });

  group('the transition runner', () {
    for (final (index, leaking) in ['first', 'middle', 'last'].indexed) {
      test('checks the responses after the $leaking step, and names that step '
          'and the operation that leaked', () async {
        const summary = 'attentionSurfaceSummary';
        final journey = start()..receipt = await f.submitStatement();
        final applied = <String>[];
        final runner = ConsentTransitionRunner(
          actors: consentActors,
          detector: () => journey.detector,
          readAll: (actor) async {
            final replies = await f.readAll(
              actor,
              revisionId: journey.revisionId,
            );
            if (actor != viewerId || applied.length != index + 1) {
              return replies;
            }
            return [
              for (final reply in replies)
                if (reply.operation == summary)
                  (
                    actor: reply.actor,
                    operation: reply.operation,
                    variables: reply.variables,
                    raw: reply.raw.replaceFirst('{', '{"stale":"$authorId",'),
                  )
                else
                  reply,
            ];
          },
        );
        const names = ['step one', 'step two', 'step three'];
        await expectLater(
          runner.run([
            for (final name in names)
              ConsentTransition(
                name,
                () async => applied.add(name),
                hiddenFrom: const {viewerId},
              ),
          ]),
          throwsA(
            isA<TestFailure>().having(
              (failure) => failure.message,
              'message',
              allOf([
                contains(summary),
                contains(ConsentLeak.staleAuthor.name),
                contains(names[index]),
              ]),
            ),
          ),
        );
        expect(applied, names.take(index + 1));
      });
    }

    test('stops at the first step that leaks and names it', () async {
      final journey = start();
      var continued = false;
      await expectLater(
        journey.runner.run([
          ...untilRead(journey).take(3),
          // The viewer really can read the words now.
          ConsentTransition('wrongly thought private', () async {
            await f.trust(viewerId, authorId);
            await f.trust(viewerId, subjectId);
          }, hiddenFrom: {viewerId}),
          ConsentTransition(
            'hidden again',
            () async {
              continued = true;
              await f.disconnect(viewerId, authorId);
            },
            hiddenFrom: {viewerId},
          ),
        ]),
        throwsA(
          isA<TestFailure>().having(
            (failure) => failure.message,
            'message',
            allOf(
              contains('wrongly thought private'),
              contains('statementProfileList'),
              contains(ConsentLeak.staleAuthor.name),
            ),
          ),
        ),
      );
      expect(continued, isFalse);
    });

    test('gives the same results for the same journey after a reset', () async {
      Future<List<ConsentStepResult>> run() {
        final journey = start();
        return journey.runner.run(journey.complete());
      }

      final first = await run();
      await f.reset();
      final second = await run();
      expect(first, hasLength(7));
      expect(
        second.map((step) => step.name),
        first.map((step) => step.name).toList(),
      );
      expect(
        second.map((step) => step.counts),
        first.map((step) => step.counts).toList(),
      );
    });

    test('leaves nothing behind a reset in the middle of a journey', () async {
      final journey = start();
      await journey.runner.run(untilRead(journey));
      // A second author leaves an unread card, and a block stays in place.
      await f.trust(secondViewerId, subjectId);
      await f.submitStatement(
        author: secondViewerId,
        text: 'Catalogued the library.',
      );
      await f.block(viewerId, authorId);
      expect(await f.reviews(), hasLength(2));
      expect(await f.summary(), containsPair('unreadTotal', 1));

      await f.reset();
      for (final person in consentActors) {
        await f.expectNothing(person);
      }
      expect(await f.pg.execute('SELECT 1 FROM public.user_block'), isEmpty);
      // Neither the block nor the old submission stands in the way.
      final again = start();
      final results = await again.runner.run(untilRead(again));
      expect(
        results.last.counts,
        consentCounts(
          own: 1,
          review: 1,
          response: 1,
          readers: {authorId, subjectId, viewerId},
        ),
      );
    });
  });
}
