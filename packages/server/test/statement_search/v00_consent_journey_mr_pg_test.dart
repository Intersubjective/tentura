@Tags(['pg', 'mr'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../support/statement_consent_fixture.dart';
import '../support/statement_consent_journey.dart';
import '../support/statement_consent_runner.dart';

void main() {
  late StatementConsentFixture f;
  late ConsentJourney journey;
  setUpAll(() async {
    f = await StatementConsentFixture.provision(scores: true);
  });
  setUp(() async {
    await f.reset();
    final scores = ScoreVisibility(f);
    addTearDown(scores.clear);
    await scores.clear();
    journey = ConsentJourney(f, scores);
  });

  Future<void> expectOnlyScores() async {
    for (final table in ['vote_user', 'user_block']) {
      expect(
        await f.pg.execute('SELECT 1 FROM public.$table'),
        isEmpty,
        reason: '$table must not be what made anyone visible',
      );
    }
  }

  test('scores alone decide who can review and read a statement, until its '
      'author withdraws it', () async {
    const viewers = {viewerId, secondViewerId};
    const everyoneElse = {subjectId, ...viewers};
    final counts = <Map<String, Map<String, int>>>[];
    Future<void> run(ConsentTransition step) async {
      final results = await journey.runner.run([step]);
      expect(results.map((result) => result.name), [step.name]);
      counts.add(results.single.counts);
      await expectOnlyScores();
    }

    await run(journey.submittedWhileInvisible());
    final revision = {'revisionId': journey.revisionId};
    final attributed = {
      'statementId': journey.receipt['statementId'],
      ...revision,
      'authorId': authorId,
      'subjectId': subjectId,
      'text': statementText,
      'requestId': null,
      'requestTitle': null,
    };
    Future<void> expectHidden() async {
      expect(await f.reviews(), isEmpty);
      await f.refused(subjectId, 'statementReviewDetail', revision);
      for (final viewer in viewers) {
        expect(await f.profile(viewer), isEmpty);
        await f.refused(viewer, 'statementProfileDetail', revision);
      }
      await f.expectNoActivity(subjectId);
    }

    Future<void> expectReadBy(Set<String> readers) async {
      for (final viewer in readers) {
        expect(await f.profile(viewer), [attributed]);
        expect(
          await f.call<Json>(viewer, 'statementProfileDetail', revision),
          attributed,
        );
      }
    }

    await expectHidden();

    await run(journey.visibilityRegained());
    final page = (await f.feed())['page']! as Json;
    final card = (page['items']! as List<Object?>).single! as Json;
    expect(card['presentationKey'], 'statement_review_requested');
    for (final secret in [authorId, authorName, 'azurite', 'Дважды']) {
      expect(jsonEncode(card), isNot(contains(secret)));
    }
    expect(
      await f.call<Json>(subjectId, 'statementReviewDetail', revision),
      {...attributed, 'decision': null},
    );

    await run(journey.approved());
    await f.expectNoActivity(subjectId);

    // The second viewer has no scores yet, so only the first can read.
    await run(journey.viewerSeesBoth());
    await expectReadBy({viewerId});
    await f.refused(secondViewerId, 'statementProfileDetail', revision);

    await run(journey.secondViewerSeesBoth());
    await expectReadBy(viewers);

    await run(journey.pairLost(subjectId, authorId, hiddenFrom: everyoneElse));
    await expectHidden();

    await run(journey.pairRestored(subjectId, authorId, hiddenFrom: const {}));
    await expectReadBy(viewers);
    expect(await f.reviews(), [
      {...attributed, 'decision': 'approved'},
    ]);

    await run(journey.withdrawn());
    expect(await f.own(), isEmpty);
    await expectHidden();

    expect(counts, [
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
      consentCounts(
        own: 1,
        review: 1,
        response: 1,
        readers: {authorId, subjectId, ...viewers},
      ),
      consentCounts(own: 1),
      consentCounts(
        own: 1,
        review: 1,
        response: 1,
        readers: {authorId, subjectId, ...viewers},
      ),
      consentCounts(response: 1),
    ]);
  });

  test(
    'scores alone need no email, semantic search or native encoder',
    () async {
      await journey.expectNoEncoderOrEmail();
      await expectOnlyScores();
    },
    skip: encoderIsConfigured,
  );
}
