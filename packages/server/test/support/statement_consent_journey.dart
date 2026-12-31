import 'dart:convert';

import 'package:test/test.dart';

import 'statement_consent_fixture.dart';
import 'statement_consent_runner.dart';

/// The life of one statement, as steps a suite can put in order. Each step
/// makes one change and asserts what every person then sees.
final class ConsentJourney {
  ConsentJourney(this.f, this.visibility);

  final StatementConsentFixture f;
  final ConsentVisibility visibility;

  late Json receipt;
  late Json _submittedRow;
  late Object? _cardId;
  String? _decision;

  String get revisionId => receipt['revisionId']! as String;
  Json get _revision => {'revisionId': revisionId};

  late final runner = ConsentTransitionRunner(
    actors: consentActors,
    readAll: (actor) => f.readAll(actor, revisionId: revisionId),
    detector: () => detector,
  );

  StatementLeakDetector get detector => StatementLeakDetector(
    authorId: authorId,
    authorName: authorName,
    text: statementText,
    statementId: receipt['statementId']! as String,
    revisionId: revisionId,
  );

  Json get _profileRow => {
    'statementId': receipt['statementId'],
    'revisionId': revisionId,
    'authorId': authorId,
    'subjectId': subjectId,
    'text': statementText,
    'requestId': null,
    'requestTitle': null,
  };

  Future<void> _expectAudience(Set<String> hiddenFrom) async {
    if (hiddenFrom.contains(subjectId)) {
      expect(await f.reviews(), isEmpty);
      await f.refused(subjectId, 'statementReviewDetail', _revision);
    } else {
      final row = {..._profileRow, 'decision': _decision};
      expect(await f.reviews(), [row]);
      expect(
        await f.call<Json>(subjectId, 'statementReviewDetail', _revision),
        row,
      );
    }
    for (final person in [viewerId, secondViewerId]) {
      if (hiddenFrom.contains(person)) {
        expect(await f.profile(person), isEmpty, reason: person);
        await f.refused(person, 'statementProfileDetail', _revision);
      } else {
        expect(await f.profile(person), [_profileRow], reason: person);
        expect(
          await f.call<Json>(person, 'statementProfileDetail', _revision),
          _profileRow,
          reason: person,
        );
      }
    }
  }

  /// The author still has the row they submitted. Its status is left open, as
  /// a decision may change it.
  Future<Json> _expectOwnRow() async {
    final row = (await f.own()).single! as Json;
    expect({...row, 'status': null}, {..._submittedRow, 'status': null});
    return row;
  }

  /// The one pending card. It must not tell who wrote, or what.
  Future<Object?> _expectCard() async {
    final feed = await f.feed();
    expect(feed['summary'], {'unreadTotal': 1, 'needsYouTotal': 0});
    final items = (feed['page']! as Json)['items']! as List<Object?>;
    expect(items, hasLength(1));
    final item = items.single! as Json;
    expect(item['presentationKey'], 'statement_review_requested');
    final raw = jsonEncode(item);
    for (final secret in [
      authorId,
      authorName,
      statementText,
      statementText.split('\n').first,
    ]) {
      final encoded = jsonEncode(secret);
      expect(raw, isNot(contains(encoded.substring(1, encoded.length - 1))));
    }
    expect(
      await f.summary(),
      allOf(
        containsPair('unreadTotal', 1),
        containsPair('needsYouTotal', 0),
        containsPair('myDeskCount', 0),
        containsPair('forYouDot', true),
      ),
    );
    return item['id'];
  }

  ConsentTransition _step(
    String name,
    Set<String> hiddenFrom,
    Future<void> Function() change,
  ) => ConsentTransition(name, () async {
    await change();
    await _expectAudience(hiddenFrom);
  }, hiddenFrom: hiddenFrom);

  /// From a submission nobody can see to its withdrawal.
  List<ConsentTransition> complete() => [
    submittedWhileInvisible(),
    visibilityRegained(),
    hiddenWhilePending(),
    restoredWhilePending(),
    approved(),
    viewerSeesBoth(),
    withdrawn(),
  ];

  /// Runs the [complete] journey with nothing to infer or to mail with. The
  /// push shows that delivery ran, so the absence of emails means something.
  Future<void> expectNoEncoderOrEmail() async {
    f.expectNoSemanticSearch();
    final steps = complete();
    await runner.run(steps.take(2).toList());
    await f.deliverDue(const Duration(minutes: 5));
    expect(f.channels.pushes, contains(subjectId));
    final rest = await runner.run(steps.skip(2).toList());
    expect(rest.last.counts, consentCounts(response: 1));
    await f.deliverDue(const Duration(hours: 1));
    expect(f.channels.emails, isEmpty);
    f.expectNoSemanticSearch();
  }

  ConsentTransition submittedWhileInvisible() => _step(
    'submitted while invisible',
    {subjectId, viewerId, secondViewerId},
    () async {
      receipt = await f.submitStatement();
      expect(receipt['receipt'], 'submitted');
      expect(receipt['subjectId'], subjectId);
      final rows = await f.own();
      expect(rows, [
        {
          for (final MapEntry(:key, :value) in receipt.entries)
            if (key != 'receipt') key: value,
          'status': 'submitted',
          'text': statementText,
          'requestId': null,
          'requestTitle': null,
        },
      ]);
      _submittedRow = rows.single! as Json;
      await f.expectNoActivity(subjectId);
    },
  );

  ConsentTransition visibilityRegained() => _step(
    'visibility regained',
    {viewerId, secondViewerId},
    () async {
      await visibility.show(subjectId, authorId);
      _cardId = await _expectCard();
    },
  );

  ConsentTransition hiddenWhilePending() => _step(
    'hidden while pending',
    {subjectId, viewerId, secondViewerId},
    () async {
      await visibility.hide(subjectId, authorId);
      await f.expectNoActivity(subjectId);
      await f.refused(subjectId, 'statementDecide', {
        ..._revision,
        'decision': 'approved',
      });
      expect(
        await f.pg.execute('SELECT 1 FROM public.statement_decision'),
        isEmpty,
      );
    },
  );

  ConsentTransition restoredWhilePending() => _step(
    'restored while pending',
    {viewerId, secondViewerId},
    () async {
      await visibility.show(subjectId, authorId);
      expect(await _expectCard(), _cardId);
    },
  );

  ConsentTransition approved() => _step(
    'approved',
    {viewerId, secondViewerId},
    () async {
      expect(
        await f.call<bool>(subjectId, 'statementDecide', {
          ..._revision,
          'decision': 'approved',
        }),
        isTrue,
      );
      _decision = 'approved';
      await f.expectNoActivity(subjectId);
    },
  );

  ConsentTransition viewerSeesBoth() => _step(
    'viewer sees both',
    {secondViewerId},
    () async {
      await visibility.show(viewerId, authorId);
      await visibility.show(viewerId, subjectId);
    },
  );

  ConsentTransition secondViewerSeesBoth() => _step(
    'second viewer sees both',
    {},
    () async {
      await visibility.show(secondViewerId, authorId);
      await visibility.show(secondViewerId, subjectId);
    },
  );

  ConsentTransition pairLost(
    String left,
    String right, {
    required Set<String> hiddenFrom,
  }) => _step(
    'pair lost',
    hiddenFrom,
    () async {
      await visibility.hide(left, right);
      await _expectOwnRow();
      await f.expectNoActivity(subjectId);
    },
  );

  ConsentTransition pairRestored(
    String left,
    String right, {
    required Set<String> hiddenFrom,
  }) => _step(
    'pair restored',
    hiddenFrom,
    () async {
      await visibility.show(left, right);
      await f.expectNoActivity(subjectId);
    },
  );

  ConsentTransition removedBySubject() => _step(
    'removed by the subject',
    {subjectId, viewerId, secondViewerId},
    () async {
      final before = await _expectOwnRow();
      expect(
        await f.call<bool>(subjectId, 'statementRemove', _revision),
        isTrue,
      );
      // Nothing tells the author.
      expect(await f.own(), [before]);
      await f.expectNoActivity(subjectId);
    },
  );

  ConsentTransition withdrawn() => _step(
    'withdrawn by the author',
    {subjectId, viewerId, secondViewerId},
    () async {
      expect(
        await f.call<bool>(authorId, 'statementWithdraw', {
          'statementId': receipt['statementId'],
        }),
        isTrue,
      );
      expect(await f.own(), isEmpty);
      await f.expectNoActivity(subjectId);
    },
  );

  ConsentTransition restoredAfterWithdrawal() => _step(
    'visibility restored after the withdrawal',
    {subjectId, viewerId, secondViewerId},
    () async {
      await visibility.show(subjectId, authorId);
      for (final person in consentActors) {
        if (person == authorId && _decision != null) {
          // Withdrawal removes the statement, not the private decision receipt.
          final page = (await f.feed(authorId))['page']! as Json;
          final item = (page['items']! as List<Object?>).single! as Json;
          expect(item['presentationKey'], 'statement_response');
          continue;
        }
        await f.expectNothing(person);
      }
    },
  );
}

/// What everyone is given after a step, in the form the runner reports it.
Map<String, Map<String, int>> consentCounts({
  int own = 0,
  int review = 0,
  int unread = 0,
  int response = 0,
  Set<String> readers = const {},
}) => {
  for (final person in consentActors)
    person: {
      'statementOwnList': person == authorId ? own : 0,
      'statementReviewList': person == subjectId ? review : 0,
      'statementProfileList': readers.contains(person) ? 1 : 0,
      'attentionFeed': person == authorId
          ? response
          : person == subjectId
          ? unread
          : 0,
      'attentionSurfaceSummary': person == authorId
          ? response
          : person == subjectId
          ? unread
          : 0,
    },
};
