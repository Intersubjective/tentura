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

  for (final decision in ['declined', 'approved']) {
    test('an edit is private until approved ($decision)', () async {
      final old = await api.approved('Plumbing', by: seekerId);
      final current = await api.f.store.revise(
        authorId: seekerId,
        statementId: old.statementId,
        text: 'Welding',
        submissionKey: 'replacement',
      );
      Future<void> check({bool published = false}) async {
        expect(people(await api.search('Plumbing')), isEmpty);
        expect(
          quote(
            await api.search('Welding'),
            published ? 'published' : 'ownUnapproved',
          )['revisionId'],
          current.revisionId,
        );
        final before = await api.search('Plumbing', actor: otherAuthorId);
        final after = await api.search('Welding', actor: otherAuthorId);
        expect(people(published ? before : after), isEmpty);
        expect(
          quote(published ? after : before, 'published')['revisionId'],
          published ? current.revisionId : old.revisionId,
        );
      }

      await check();
      await api.f.store.decide(
        statementId: old.statementId,
        revisionId: current.revisionId,
        decision: decision,
      );
      await check(published: decision == 'approved');
      await api.withdraw(current, by: seekerId);
      expect(people(await api.search('Welding')), isEmpty);
      for (final query in ['Welding', 'Plumbing']) {
        expect(people(await api.search(query, actor: otherAuthorId)), isEmpty);
      }
    });
  }

  test(
    'third-party search stays identical across repeated edits until withdrawal',
    () async {
      const query = 'Repair';
      Future<Json> viewer() => api.search(query, actor: otherAuthorId);
      final empty = await viewer();
      final old = await api.approved('Repair bicycles', by: seekerId);
      final original = await viewer();
      expect(people(original), hasLength(1));
      for (final item in ['cars', 'trains', 'boats']) {
        final next = await api.f.store.revise(
          authorId: seekerId,
          statementId: old.statementId,
          text: 'Repair $item',
          submissionKey: item,
        );
        expect(await viewer(), original);
        expect(
          quote(await api.search(query), 'ownUnapproved')['revisionId'],
          next.revisionId,
        );
        if (item == 'cars') {
          await api.f.store.decide(
            statementId: old.statementId,
            revisionId: next.revisionId,
            decision: 'declined',
          );
          expect(await viewer(), original);
        } else if (item == 'boats') {
          await api.withdraw(next, by: seekerId);
          expect(await viewer(), empty);
          expect(people(await api.search(query)), isEmpty);
        }
      }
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

  group('meaning alone', () {
    const query = 'Orchard';
    const text = 'Tending apple trees';
    setUp(encoder.ready);

    Future<String> embedPrivatePassage() async {
      final claimed = (await api.f.pg.execute('''
SELECT source_id, passage FROM public.claim_search_index_job(
  1, '${currentGeneration.encoder}', '${currentGeneration.background}')
''')).single;
      expect(claimed[1], text);
      final id = claimed[0]! as String;
      await api.embed(id, 0.9);
      return id;
    }

    void expectSemantic(Json response, String source) {
      expect(people(response).single, isHit(subjectId, 'semantic'));
      expect(quote(response, source)['text'], text);
    }

    test(
      'an edit retains the public vector without re-encoding and isolates the new vector',
      () async {
        final old = await api.approved(text, by: seekerId);
        await embedPrivatePassage();
        final next = await api.f.store.revise(
          authorId: seekerId,
          statementId: old.statementId,
          text: 'Growing pears',
          submissionKey: 'replacement',
        );
        Future<Json> public() => api.search(query, actor: otherAuthorId);
        expectSemantic(await public(), 'published');
        expect(people(await api.search(query)), isEmpty);
        await api.embed(old.statementId, 0.95);
        expectSemantic(await public(), 'published');
        expect(
          quote(await api.search(query), 'ownUnapproved')['revisionId'],
          next.revisionId,
        );
        await api.f.store.decide(
          statementId: old.statementId,
          revisionId: next.revisionId,
          decision: 'declined',
        );
        expectSemantic(await public(), 'published');
        await api.withdraw(next, by: seekerId);
        expect(await api.index.vectors(), isEmpty);
      },
    );

    test(
      'only the author sees a pending or declined vector; withdrawal purges it',
      () async {
        final ids = await api.submitted(text, by: seekerId);
        expect(await embedPrivatePassage(), ids.statementId);
        final request = await forward.request();
        Future<void> private() async {
          expectSemantic(await api.search(query), 'ownUnapproved');
          expectSemantic(
            await forward.suggest(request, {'query': query}),
            'ownUnapproved',
          );
          expect(
            people(await api.search(query, actor: otherAuthorId)),
            isEmpty,
          );
          expect(people(await api.search(query, actor: subjectId)), isEmpty);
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
        expect(await api.index.vectors(), isEmpty);
      },
    );

    test(
      'removing approval hides the vector from others without reindexing',
      () async {
        final ids = await api.approved(text, by: seekerId);
        await embedPrivatePassage();
        expectSemantic(
          await api.search(query, actor: otherAuthorId),
          'published',
        );
        await api.f.store.removeApproval(ids.revisionId);
        expectSemantic(await api.search(query), 'ownUnapproved');
        expect(people(await api.search(query, actor: otherAuthorId)), isEmpty);
        await api.f.store.revise(
          authorId: seekerId,
          statementId: ids.statementId,
          text: 'Plumbing',
          submissionKey: 'edited',
        );
        expect(people(await api.search(query)), isEmpty);
        expect(await api.index.vectors(), isEmpty);
      },
    );

    test(
      'only the note owner sees its vector; edits and deletion invalidate it',
      () async {
        final before = await api.search(query, actor: otherAuthorId);
        final subjectBefore = await api.search(query, actor: subjectId);
        await note(text);
        final id = await embedPrivatePassage();
        expectSemantic(await api.search(query), 'ownNote');
        expect(await api.search(query, actor: otherAuthorId), before);
        expect(await api.search(query, actor: subjectId), subjectBefore);
        final request = await forward.request();
        expectSemantic(
          await forward.suggest(request, {'query': query}),
          'ownNote',
        );
        await api.f.pg.executeWithOwnerScopes(
          [seekerId],
          "UPDATE public.person_note SET body = 'Plumbing', revision = revision + 1 WHERE owner_id = '$seekerId'",
        );
        expect(people(await api.search(query)), isEmpty);
        expect(await api.index.vectors(), isEmpty);
        await api.embed(id, 0.9);
        await api.f.pg.execute(
          "DELETE FROM public.person_note WHERE owner_id = '$seekerId'",
        );
        expect(await api.index.vectors(), isEmpty);
        expect(people(await api.search(query)), isEmpty);
      },
    );

    test(
      'a block excludes even a strong semantic match on private text',
      () async {
        await api.submitted(text, by: seekerId);
        await embedPrivatePassage();
        await note(text);
        await embedPrivatePassage();
        final request = await forward.request();
        await api.f.block(seekerId, subjectId);
        expect(people(await api.search(query)), isEmpty);
        expect(
          people(await forward.suggest(request, {'query': query})),
          isEmpty,
        );
      },
    );
  });

  test('private text grants no visibility', () async {
    await api.reset();
    await note('Gardening');
    await api.submitted('Plumbing', by: seekerId);
    for (final query in ['Gardening', 'Plumbing']) {
      expect(people(await api.search(query)), isEmpty);
    }
  });
}
