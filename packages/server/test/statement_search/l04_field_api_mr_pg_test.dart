@Tags(['pg', 'mr'])
@Timeout(Duration(minutes: 2))
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/port/semantic_search_status_port.dart';

import '../support/field_search_api.dart';
import '../support/statement_consent_fixture.dart';

void main() {
  final encoder = SwitchableEncoder();
  late FieldSearchApi api;
  late ScoreVisibility scores;

  setUpAll(() async {
    api = FieldSearchApi(
      await StatementConsentFixture.provision(
        scores: true,
        register: encoder.register,
      ),
    );
  });
  setUp(() async {
    await api.reset();
    scores = ScoreVisibility(api.f);
    addTearDown(scores.clear);
    await scores.clear();
  });

  // Scores reach through common acquaintances. A seeker who sees the subject
  // by score, who in turn sees the first author by score, would see that
  // author as well. So each group leaves one of the two to explicit trust.
  group('when scores decide whom the seeker sees,', () {
    registerHiddenAuthorTests(() => api, encoder, () async {
      await scores.show(seekerId, subjectId);
      await scores.show(seekerId, otherAuthorId);
      await scores.show(subjectId, otherAuthorId);
      await api.f.trust(subjectId, authorId);
      return scores;
    });
  });

  group('when scores decide who sees the first author,', () {
    Future<ConsentVisibility> connect() async {
      await api.trustAll([
        (seekerId, subjectId),
        (seekerId, otherAuthorId),
        (subjectId, otherAuthorId),
      ]);
      await scores.show(authorId, subjectId);
      return scores;
    }

    registerHiddenAuthorTests(() => api, encoder, connect);
    registerEligibilityTest(() => api, () {
      encoder.unavailable(SemanticSearchState.disabled);
      return connect();
    });
  });
}
