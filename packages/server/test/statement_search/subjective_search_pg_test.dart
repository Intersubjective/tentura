@Tags(['pg', 'repo-files'])
@Timeout(Duration(minutes: 5))
library;

import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';
import '../support/field_search_api.dart';
import '../support/forward_suggestions_api.dart';
import '../support/hybrid_search_scenarios.dart';
import '../support/statement_consent_fixture.dart';

void main() {
  late FieldSearchApi api;
  late ForwardSuggestionsApi forward;
  final encoder = SwitchableEncoder();
  setUpAll(() async {
    api = FieldSearchApi(
      await StatementConsentFixture.provision(register: encoder.register),
    );
    forward = ForwardSuggestionsApi(api);
    await api.installEmptyScores();
  });
  setUp(() async {
    await api.reset();
    await api.trustAll(everyPair);
  });

  Json quote(Json response, String source) {
    final person = people(response).single;
    expect(person['id'], subjectId);
    final result = person['quote']! as Json;
    expect(result['source'], source);
    return result;
  }

  Future<void> note(String text, {String owner = seekerId}) =>
      api.f.pg.executeWithOwnerScopes(
        [owner],
        '''
INSERT INTO public.person_note (owner_id, subject_user_id, body)
VALUES ('$owner', '$subjectId', '$text')
''',
      );

  test(
    'only the author finds pending, declined and removed reviews; approval publishes',
    () async {
      const query = 'Orchard';
      final before = await api.search(query, actor: otherAuthorId);
      final subjectBefore = await api.search(query, actor: subjectId);
      final ids = await api.submitted(query, by: seekerId);
      Future<void> private() async {
        final own = quote(await api.search(query), 'ownUnapproved');
        expect(own, isQuote(ids, by: seekerId, text: query));
        expect(await api.search(query, actor: otherAuthorId), before);
        expect(await api.search(query, actor: subjectId), subjectBefore);
      }

      await private();
      await api.f.store.decide(
        statementId: ids.statementId,
        revisionId: ids.revisionId,
        decision: 'declined',
      );
      await private();
      await api.withdraw(ids, by: seekerId);
      expect(people(await api.search(query)), isEmpty);

      final approved = await api.approved(query, by: seekerId);
      for (final actor in [seekerId, otherAuthorId]) {
        expect(
          quote(await api.search(query, actor: actor), 'published'),
          isQuote(approved, by: seekerId, text: query),
        );
      }
      await api.f.store.removeApproval(approved.revisionId);
      expect(
        quote(await api.search(query), 'ownUnapproved')['revisionId'],
        approved.revisionId,
      );
      expect(await api.search(query, actor: otherAuthorId), before);
    },
  );

  test(
    'an edit immediately supersedes the approved wording and withdrawal removes the replacement',
    () async {
      final old = await api.approved('Plumbing', by: seekerId);
      final current = await api.f.store.revise(
        authorId: seekerId,
        statementId: old.statementId,
        text: 'Welding',
        submissionKey: 'replacement',
      );
      for (final actor in [seekerId, otherAuthorId]) {
        expect(people(await api.search('Plumbing', actor: actor)), isEmpty);
      }
      expect(
        quote(await api.search('Welding'), 'ownUnapproved')['revisionId'],
        current.revisionId,
      );
      expect(
        people(await api.search('Welding', actor: otherAuthorId)),
        isEmpty,
      );
      await api.withdraw(current, by: seekerId);
      expect(people(await api.search('Welding')), isEmpty);
    },
  );

  test(
    'a note matches the same inflections and highlights, but changes no other response',
    () async {
      const text = 'Помог с настройкой PostgreSQL';
      const query = 'настройка PostgreSQL';
      final before = await api.search(query, actor: otherAuthorId);
      final subjectBefore = await api.search(query, actor: subjectId);
      await note(text);
      final own = quote(await api.search(query), 'ownNote');
      expect(own['authorId'], seekerId);
      expect(own['text'], text);
      expect(own['highlights'], hasLength(2));
      expect(await api.search(query, actor: otherAuthorId), before);
      expect(await api.search(query, actor: subjectId), subjectBefore);
      await api.submitted(text, by: otherAuthorId);
      final review = quote(
        await api.search(query, actor: otherAuthorId),
        'ownUnapproved',
      );
      expect(review['highlights'], own['highlights']);
      await api.f.pg.execute(
        "DELETE FROM public.person_note WHERE owner_id = '$seekerId'",
      );
      expect(people(await api.search(query)), isEmpty);
    },
  );

  test(
    'Forward uses the same private matches and blocks suppress both surfaces',
    () async {
      final request = await forward.request();
      await note('Gardening');
      await api.submitted('Plumbing', by: seekerId);
      await note('Sailing', owner: otherAuthorId);
      await api.submitted('Skating', by: otherAuthorId);
      Future<Json> suggest(String query) =>
          forward.suggest(request, {'query': query});
      quote(await suggest('Gardening'), 'ownNote');
      quote(await suggest('Plumbing'), 'ownUnapproved');
      for (final query in ['Sailing', 'Skating']) {
        expect(people(await suggest(query)), isEmpty);
      }
      await api.f.block(subjectId, seekerId);
      for (final query in ['Gardening', 'Plumbing']) {
        expect(people(await suggest(query)), isEmpty);
        expect(people(await api.search(query)), isEmpty);
      }
    },
  );

  test('private text grants no visibility', () async {
    await api.reset();
    await note('Gardening');
    await api.submitted('Plumbing', by: seekerId);
    for (final query in ['Gardening', 'Plumbing']) {
      expect(people(await api.search(query)), isEmpty);
    }
  });
}
