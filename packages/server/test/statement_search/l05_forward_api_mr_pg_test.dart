@Tags(['pg', 'mr'])
@Timeout(Duration(minutes: 2))
library;

import 'package:test/test.dart';

import '../support/field_search_api.dart';
import '../support/forward_suggestions_api.dart';
import '../support/statement_consent_fixture.dart';

void main() {
  final encoder = SwitchableEncoder();
  late ForwardSuggestionsApi api;
  late ScoreVisibility scores;

  setUpAll(() async {
    api = ForwardSuggestionsApi(
      FieldSearchApi(
        await StatementConsentFixture.provision(
          scores: true,
          register: encoder.register,
        ),
      ),
    );
  });
  setUp(() async {
    await api.search.reset();
    scores = ScoreVisibility(api.f);
    addTearDown(scores.clear);
    await scores.clear();
  });

  // Scores reach through common acquaintances, so the subject sees the first
  // author by explicit trust: otherwise the seeker would see that author too.
  group('Forward suggestions when scores decide whom the seeker sees:', () {
    registerHiddenAuthorSuggestionTests(() => api, encoder, () async {
      await scores.show(seekerId, subjectId);
      await scores.show(seekerId, otherAuthorId);
      await scores.show(subjectId, otherAuthorId);
      await api.f.trust(subjectId, authorId);
      return scores;
    });
  });
}
