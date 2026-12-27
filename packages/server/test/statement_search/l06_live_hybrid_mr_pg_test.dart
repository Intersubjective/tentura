@Tags(['pg', 'mr'])
@Timeout(Duration(minutes: 2))
library;

import 'package:test/test.dart';

import '../support/field_search_api.dart';
import '../support/forward_suggestions_api.dart';
import '../support/hybrid_search_scenarios.dart';
import '../support/statement_consent_fixture.dart';

void main() {
  final encoder = SwitchableEncoder();
  late ForwardSuggestionsApi forward;
  late ScoreVisibility scores;

  setUpAll(() async {
    forward = ForwardSuggestionsApi(
      FieldSearchApi(
        await StatementConsentFixture.provision(
          scores: true,
          register: encoder.register,
          semanticSearchTimeout: HeldDeadline.duration,
        ),
      ),
    );
  });
  setUp(() async {
    await forward.search.reset();
    scores = ScoreVisibility(forward.f);
    addTearDown(scores.clear);
    await scores.clear();
  });

  // Scores reach through common acquaintances, so the subject sees the first
  // author by explicit trust: otherwise the seeker would see that author too.
  Future<ConsentVisibility> connect() async {
    await scores.show(seekerId, subjectId);
    await scores.show(seekerId, otherAuthorId);
    await scores.show(subjectId, otherAuthorId);
    await forward.f.trust(subjectId, authorId);
    return scores;
  }

  group(
    'When MeritRank scores decide whom the seeker sees, in Field search',
    () {
      registerHiddenAuthorTests(() => forward.search, encoder, connect);
    },
  );

  group('When MeritRank scores decide whom the seeker sees, in Forward '
      'suggestions', () {
    registerHiddenAuthorSuggestionTests(() => forward, encoder, connect);
  });

  // Repeats every other guarantee with nobody among the four trusting another.
  group('When MeritRank scores let everyone see each other,', () {
    registerHybridSearchTests(
      encoder: encoder,
      api: () => forward,
      connectEveryone: () async {
        for (final (left, right) in everyPair) {
          await scores.show(left, right);
        }
      },
    );
  });
}
