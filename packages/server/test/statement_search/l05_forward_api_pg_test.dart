@Tags(['pg'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/query_encoder_port.dart';
import 'package:tentura_server/domain/port/semantic_search_status_port.dart';
import 'package:tentura_server/env.dart';

import '../support/derived_queries.dart';
import '../support/field_search_api.dart';
import '../support/forward_suggestions_api.dart';
import '../support/log_capture.dart';
import '../support/statement_consent_fixture.dart';

const _bicycle = 'Repaired a bicycle';
const _pageSize = 20;

/// The `truncation` of the model manifest.
const _encoderTokens = 256;

/// Shares no word with any statement in this suite.
const _ordinaryWords = [
  'green', 'paint', 'wood', 'roof', 'door', 'lamp', 'tools', 'glue', //
  'nails', 'rope', 'fence', 'brick', 'stone', 'water', 'chair', 'table',
];

/// Ordinary words, of at most [length] characters together.
String _ordinaryText(int length) {
  final text = StringBuffer(_ordinaryWords.first);
  for (var i = 1; ; i++) {
    final word = _ordinaryWords[i % _ordinaryWords.length];
    if (text.length + 1 + word.length > length) return '$text';
    text.write(' $word');
  }
}

void main() {
  late ForwardSuggestionsApi api;

  Future<String> stored(String request) async =>
      (await api.f.pg.execute(
            "SELECT to_jsonb(b)::text FROM public.beacon b WHERE id = '$request'",
          )).single.single!
          as String;

  List<Json> people(Json result) => hits(result, peopleGroup);

  /// Someone whose only statement is [text], by the first author.
  Future<String> described(int number, String text) async {
    final id = await api.acquaintance(number);
    await api.search.approved(text, about: id);
    return id;
  }

  Future<void> everyoneConnected() => api.search.trustAll([
    (seekerId, subjectId),
    (seekerId, otherAuthorId),
    (subjectId, authorId),
    (subjectId, otherAuthorId),
    (authorId, otherAuthorId),
  ]);

  group('Forward suggestions in the default configuration, without a model,', () {
    setUpAll(() async {
      api = ForwardSuggestionsApi(
        FieldSearchApi(await StatementConsentFixture.provision()),
      );
      await api.search.installEmptyScores();
    });
    setUp(() async {
      await api.search.reset();
      await api.f.trust(seekerId, authorId);
    });

    group('rank', () {
      test('people alone, exactly as Field search does for the text of the '
          'Request, each once with the attributed words', () async {
        // The order of the IDs contradicts the ranking.
        final partly = await api.acquaintance(1);
        final wholly = await api.acquaintance(2);
        await api.search.trustAll([
          (seekerId, otherAuthorId),
          (wholly, otherAuthorId),
        ]);
        final part = await api.search.approved(oneTerm, about: partly);
        final whole = await api.search.approved(wholePhrase, about: wholly);
        await api.search.approved(oneTerm, by: otherAuthorId, about: wholly);
        final request = await api.request();

        final result = await api.suggest(request);
        expect(result, containsPair('query', rankedQuery));
        expect(result, containsPair('availability', 'disabled'));
        for (final group in [requestsGroup, postsGroup]) {
          expect(result, isNot(contains(group)));
        }
        expect(people(result), [
          isQuoted(
            wholly,
            'wholeQuery',
            isQuote(whole, by: authorId, text: wholePhrase),
          ),
          isQuoted(
            partly,
            'keyword',
            isQuote(part, by: authorId, text: oneTerm),
          ),
        ]);
        expect(people(result), people(await api.search.search(rankedQuery)));
        api.f.expectNoSemanticSearch();
      });

      test('a person found by name as Field search does, without a '
          'quote', () async {
        await described(1, wholePhrase);
        final named = await api.acquaintance(2);
        await api.search.rename(named, 'PostgreSQL setup crew');
        final result = await api.suggest(await api.request());
        expect(people(result), hasLength(2));
        expect(people(result).first, isNameHit(named));
        expect(people(result), people(await api.search.search(rankedQuery)));
      });
    });

    group('search', () {
      for (final (label, title, description, expected) in [
        (
          'the title, then the description, with single spaces',
          '  PostgreSQL \n setup ',
          '\tfor  a\nshop ',
          'PostgreSQL setup for a shop',
        ),
        (
          'the description alone when the title is empty',
          '',
          '\tfor  a\nSHOP ',
          'for a SHOP',
        ),
        (
          'the title alone when the description is blank',
          'PostgreSQL setup',
          ' \n ',
          'PostgreSQL setup',
        ),
        (
          'every word of a text well within the limit of the encoder',
          'PostgreSQL setup',
          _ordinaryText(180),
          'PostgreSQL setup ${_ordinaryText(180)}',
        ),
      ]) {
        test('$label, the same each time', () async {
          final request = await api.request(
            title: title,
            description: description,
            draft: true,
          );
          for (var i = 0; i < 2; i++) {
            expect(
              await api.suggest(request),
              containsPair('query', expected),
            );
          }
        });
      }

      test('a typed query instead of the Request, which stays as it '
          'is', () async {
        final database = await described(1, oneTerm);
        final cyclist = await described(2, _bicycle);
        final request = await api.request(description: 'For the shop');
        final before = await stored(request);
        final typed = await api.suggest(request, {'query': 'bicycle'});
        expect(typed, containsPair('query', 'bicycle'));
        expect(hitIds(typed, peopleGroup), [cyclist]);
        expect(await api.suggestedIds(request), [database]);
        expect(await stored(request), before);
      });

      test('the Request when the typed query is missing or blank', () async {
        final database = await described(1, oneTerm);
        final request = await api.request();
        final derived = await api.suggest(request);
        expect(derived, containsPair('query', rankedQuery));
        expect(hitIds(derived, peopleGroup), [database]);
        for (final blank in [null, '', ' \n\t ']) {
          expect(
            await api.suggest(request, {'query': blank}),
            derived,
            reason: 'query: ${jsonEncode(blank)}',
          );
        }
      });
    });

    group('for a draft', () {
      test('follow the text that its author saved last, although it cannot be '
          'forwarded yet', () async {
        final database = await described(1, oneTerm);
        final cyclist = await described(2, _bicycle);
        final draft = await api.request(
          title: 'PostgreSQL',
          description: 'Needed soon',
          draft: true,
        );
        final before = await api.suggest(draft);
        expect(before, containsPair('query', 'PostgreSQL Needed soon'));
        expect(hitIds(before, peopleGroup), [database]);

        final saved =
            jsonDecode(
                  await api.f.execute(
                    seekerId,
                    r'mutation($id: String!, $title: String!, $text: String) { '
                    r'beaconUpdateDraft(id: $id, title: $title, description: $text, '
                    // The composer always sends it.
                    'isDiscoverable: true) { id } }',
                    {'id': draft, 'title': 'Bicycle', 'text': 'Two wheels'},
                  ),
                )
                as Json;
        expect(saved['errors'], anyOf(isNull, isEmpty), reason: '$saved');
        final after = await api.suggest(draft);
        expect(after, containsPair('query', 'Bicycle Two wheels'));
        expect(hitIds(after, peopleGroup), [cyclist]);

        await api.refuseForward(draft, [cyclist]);
      });

      test('without any text are empty, and no error', () async {
        await described(1, oneTerm);
        for (final blank in ['', ' \n ']) {
          final draft = await api.request(
            title: blank,
            description: blank,
            draft: true,
          );
          final result = await api.suggest(draft);
          expect(result, containsPair('query', ''));
          expect(people(result), isEmpty);
        }
      });
    });

    group('leave out', () {
      test('the seeker and the author of the Request, whatever is said about '
          'them', () async {
        await api.search.trustAll([
          (seekerId, otherAuthorId),
          (authorId, otherAuthorId),
        ]);
        await api.search.approved(wholePhrase, about: seekerId);
        await api.search.approved(wholePhrase, about: otherAuthorId);
        final person = await described(1, oneTerm);
        final request = await api.request(author: otherAuthorId);
        expect(
          hitIds(await api.search.search(rankedQuery), peopleGroup),
          contains(otherAuthorId),
          reason: 'the seeker may find the author elsewhere',
        );
        expect(await api.suggestedIds(request), [person]);
      });

      for (final (label, exclude) in [
        (
          'to whom the seeker already forwarded the Request',
          (String request, String person) =>
              api.forward(request, [person], delivered: [person]),
        ),
        for (final (status, offer) in [(0, 'an active'), (1, 'a withdrawn')])
          (
            'with $offer help offer on the Request',
            (String request, String person) => api.f.pg.execute(
              'INSERT INTO public.beacon_help_offer (beacon_id, user_id, status) '
              "VALUES ('$request', '$person', $status)",
            ),
          ),
        (
          'who dismissed the Request',
          (String request, String person) => api.f.pg.execute(
            'INSERT INTO public.inbox_item (user_id, beacon_id, status) '
            "VALUES ('$person', '$request', 2)",
          ),
        ),
      ]) {
        test('a person $label, even as the best match', () async {
          final best = await described(1, wholePhrase);
          final other = await described(2, oneTerm);
          final request = await api.request();
          final unrelated = await api.request();
          expect(await api.suggestedIds(request), [best, other]);
          await exclude(request, best);
          expect(await api.suggestedIds(request), [other]);
          expect(await api.suggestedIds(unrelated), [best, other]);
        });
      }

      test('ineligible people before the page is filled', () async {
        final best = [
          for (var i = 1; i <= _pageSize; i++) await described(i, wholePhrase),
        ];
        final next = await described(_pageSize + 1, oneTerm);
        final request = await api.request();
        expect(await api.suggestedIds(request), best);
        await api.forward(request, best, delivered: best);
        expect(await api.suggestedIds(request), [next]);
      });

      test('a person known only from a shared Request, who can still be '
          'chosen', () async {
        await api.f.trust(subjectId, authorId);
        await api.f.bond(seekerId, subjectId);
        // By default the first author writes it about the subject.
        await api.search.approved(wholePhrase);
        final visible = await described(1, oneTerm);
        final request = await api.request();
        expect(await api.suggestedIds(request), [visible]);
        await api.forward(request, [subjectId], delivered: [subjectId]);
        expect(await api.recipients(request), [subjectId]);
      });
    });

    group('keep', () {
      test('a person to whom only somebody else forwarded the '
          'Request', () async {
        final person = await described(1, oneTerm);
        await api.search.trustAll([
          (seekerId, otherAuthorId),
          (otherAuthorId, person),
        ]);
        final request = await api.request(author: otherAuthorId);
        await api.forward(
          request,
          [person],
          delivered: [person],
          actor: otherAuthorId,
        );
        expect(await api.suggestedIds(request), [person]);
      });

      test('a person visible through mutual trust without any '
          'score', () async {
        final person = await described(1, oneTerm);
        final scores = await api.f.pg.execute(
          "SELECT count(*) FROM public.mr_mutual_scores('$seekerId', '')",
        );
        expect(scores.single.single, 0);
        expect(await api.suggestedIds(await api.request()), [person]);
      });
    });

    registerHiddenAuthorSuggestionTests(() => api, null, () async {
      await api.f.disconnect(seekerId, authorId);
      await api.search.trustAll([
        (subjectId, authorId),
        (subjectId, otherAuthorId),
        (seekerId, subjectId),
        (seekerId, otherAuthorId),
      ]);
      return ExplicitTrustVisibility(api.f);
    });

    for (final (label, left, right) in [
      ('the seeker and the author', seekerId, authorId),
      ('the seeker and the subject', seekerId, subjectId),
      ('the subject and the author', subjectId, authorId),
    ]) {
      for (final (from, to, direction) in [
        (left, right, 'the first blocks the second'),
        (right, left, 'the second blocks the first'),
      ]) {
        test('a statement leaves no trace with a block between $label, when '
            '$direction', () async {
          await everyoneConnected();
          final shown = await api.search.approved(oneTerm, by: otherAuthorId);
          final control = await api.search.person(1);
          await api.search.trustAll([
            (seekerId, control),
            (otherAuthorId, control),
          ]);
          await api.search.approved(
            bothTerms,
            by: otherAuthorId,
            about: control,
          );
          final request = await api.request();

          await api.f.block(from, to);
          final without = await api.suggest(request);
          expect(people(without), [
            isHit(control, 'keyword'),
            // Someone else's words still count unless the subject is hidden.
            if ({from, to}.contains(authorId))
              isQuoted(
                subjectId,
                'keyword',
                isQuote(shown, by: otherAuthorId, text: oneTerm),
              ),
          ]);

          await api.f.unblock(from, to);
          final best = await api.search.approved(wholePhrase);
          expect(
            people(await api.suggest(request)).first,
            isQuoted(
              subjectId,
              'wholeQuery',
              isQuote(best, by: authorId, text: wholePhrase),
            ),
          );

          await api.f.block(from, to);
          expect(await api.suggest(request), without);
        });
      }
    }

    group('beside forwarding', () {
      test('suggesting people sends and stores nothing', () async {
        await api.f.trust(seekerId, subjectId);
        await api.f.trust(subjectId, authorId);
        await api.search.approved(wholePhrase);
        final request = await api.request();
        final feed = await api.f.feed();
        final summary = await api.f.summary();
        expect(await api.suggestedIds(request), [subjectId]);
        expect(
          hitIds(await api.suggest(request, {'query': oneTerm}), peopleGroup),
          [subjectId],
        );
        await api.f.deliverDue(const Duration(days: 1));
        expect(await api.edges(request), isEmpty);
        expect(await api.f.feed(), feed);
        expect(await api.f.summary(), summary);
        expect(api.f.channels.pushes, isEmpty);
        expect(api.f.channels.emails, isEmpty);
      });

      test('the recipient learns neither the query, nor the statement, nor '
          'who wrote it', () async {
        await api.f.trust(seekerId, subjectId);
        await api.f.trust(subjectId, authorId);
        final ids = await api.search.approved(_bicycle);
        final request = await api.request();
        final found = await api.suggest(request, {'query': 'bicycle'});
        expect(people(found), [
          isQuoted(
            subjectId,
            'wholeQuery',
            isQuote(ids, by: authorId, text: _bicycle),
          ),
        ]);
        await api.forward(request, [subjectId], delivered: [subjectId]);

        final edge = (await api.edges(request)).single;
        expect(edge, containsPair('sender_id', seekerId));
        expect(edge, containsPair('recipient_id', subjectId));
        expect(edge, containsPair('note', ''));
        final feed = jsonEncode(await api.f.feed());
        expect(feed, contains(request), reason: 'the forward must arrive');
        for (final delivered in [jsonEncode(edge), feed]) {
          for (final secret in [
            'bicycle',
            ids.statementId,
            ids.revisionId,
            authorId,
            authorName,
          ]) {
            expect(
              delivered.toLowerCase(),
              isNot(contains(secret.toLowerCase())),
            );
          }
        }
      });

      test('a suggested person named twice receives one forward', () async {
        final person = await described(1, oneTerm);
        final request = await api.request();
        expect(await api.suggestedIds(request), [person]);
        await api.forward(request, [person, person], delivered: [person]);
        expect(await api.recipients(request), [person]);
      });

      test('a person without any statement is not suggested but can be '
          'chosen', () async {
        final plain = await api.acquaintance(1);
        final person = await described(2, oneTerm);
        final request = await api.request();
        expect(await api.suggestedIds(request), [person]);
        await api.forward(request, [plain], delivered: [plain]);
        expect(await api.recipients(request), [plain]);
      });

      test('a person still receives it after their statement is '
          'withdrawn', () async {
        final person = await api.acquaintance(1);
        final ids = await api.search.approved(oneTerm, about: person);
        final request = await api.request();
        expect(await api.suggestedIds(request), [person]);
        await api.search.withdraw(ids, by: authorId);
        expect(await api.suggestedIds(request), isEmpty);
        await api.forward(request, [person], delivered: [person]);
        expect(await api.recipients(request), [person]);
      });

      test('nobody receives it once the seeker and one chosen person no '
          'longer see each other', () async {
        final lost = await described(1, oneTerm);
        final other = await described(2, oneTerm);
        final request = await api.request();
        expect(await api.suggestedIds(request), [lost, other]);
        await api.f.disconnect(seekerId, lost);
        expect(await api.suggestedIds(request), [other]);
        await api.refuseForward(request, [lost, other]);
      });

      test('a chosen person blocked since is skipped and named, while the '
          'others receive it', () async {
        final blocked = await described(1, oneTerm);
        final other = await described(2, oneTerm);
        final request = await api.request();
        expect(await api.suggestedIds(request), [blocked, other]);
        await api.f.block(seekerId, blocked);
        expect(await api.suggestedIds(request), [other]);
        await api.forward(
          request,
          [blocked, other],
          delivered: [other],
          blocked: [blocked],
        );
        expect(await api.recipients(request), [other]);
      });
    });
  });

  group('Forward suggestions with a query encoder', () {
    final encoder = SwitchableEncoder();
    setUpAll(() async {
      api = ForwardSuggestionsApi(
        FieldSearchApi(
          await StatementConsentFixture.provision(register: encoder.register),
        ),
      );
      await api.search.installEmptyScores();
    });
    setUp(() async {
      await api.search.reset();
      await api.f.trust(seekerId, authorId);
      encoder.ready();
    });

    test(
      'a draft matches the viewer’s approved UI statement by default, by word and by meaning',
      () async {
        final person = await api.acquaintance(1);
        const text = 'Тестировщик UI';
        final ids = await api.search.approved(
          text,
          by: seekerId,
          about: person,
        );
        final draft = await api.request(
          title: 'Нужна помощь',
          description: 'Проверить UI',
          draft: true,
        );
        encoder.unavailable(SemanticSearchState.disabled);
        final automatic = await api.suggest(draft);
        expect(automatic['query'], 'Нужна помощь Проверить UI');
        expect(hitIds(automatic, peopleGroup), [person]);
        Future<List<Json>> typed(String query) async =>
            hits(await api.suggest(draft, {'query': query}), peopleGroup);
        expect(await typed('ui'), [
          isQuoted(
            person,
            'wholeQuery',
            isQuote(ids, by: seekerId, text: text, highlights: isNotEmpty),
          ),
        ]);
        // Russian stemming gives тестировк and тестировщик, not a shared stem.
        expect(await typed('тестировка'), isEmpty);
        // Simulate the pinned encoder's cosine and passage mean for this pair.
        await api.search.embed(ids.statementId, 0.85907, mean: 0.60961);
        encoder.ready();
        expect(await typed('тестировка'), [
          isQuoted(
            person,
            'semantic',
            isQuote(ids, by: seekerId, text: text, highlights: isEmpty),
          ),
        ]);
        await api.f.block(person, seekerId);
        expect(await typed('тестировка'), isEmpty);
        expect(await typed('ui'), isEmpty);
      },
    );

    registerHiddenAuthorSuggestionTests(() => api, encoder, () async {
      await api.f.disconnect(seekerId, authorId);
      await api.search.trustAll([
        (subjectId, authorId),
        (subjectId, otherAuthorId),
        (seekerId, subjectId),
        (seekerId, otherAuthorId),
      ]);
      return ExplicitTrustVisibility(api.f);
    });

    test('are refused alike for a Request that is hidden, unknown or a draft '
        'of somebody else, before anything is searched', () async {
      var encoded = 0;
      encoder.answer(() async {
        encoded++;
        return const QueryEncodingUnavailable();
      });
      final person = await described(1, oneTerm);
      await api.f.trust(seekerId, otherAuthorId);
      expect(await api.suggestedIds(await api.request()), [person]);
      expect(encoded, 1, reason: 'a readable Request is searched');

      const secret = 'Zqhiddentitle PostgreSQL';
      final refused = [
        await api.request(
          title: secret,
          author: otherAuthorId,
          discoverable: false,
        ),
        'Bunknown00001',
        await api.request(title: secret, author: otherAuthorId, draft: true),
      ];
      for (final arguments in [
        const <String, Object?>{},
        {'query': 'PostgreSQL'},
      ]) {
        final replies = [
          for (final id in refused) await api.send(id, arguments),
        ];
        for (final reply in replies) {
          expect(reply['errors'], isNotEmpty, reason: '$reply');
          expect(
            (reply['data'] as Json?)?['forwardSuggestions'],
            isNull,
            reason: '$reply',
          );
          final raw = jsonEncode(reply);
          expect(raw, isNot(contains('Zqhiddentitle')));
          expect(raw, isNot(contains(person)));
          expect(reply, replies.first);
        }
      }
      expect(encoded, 1, reason: 'a refused Request must not be searched');
    });

    test('are refused for a Post, even of the seeker', () async {
      final person = await described(1, oneTerm);
      final post = await api.search.content.post(rankedQuery);
      for (final arguments in [
        const <String, Object?>{},
        {'query': 'PostgreSQL'},
      ]) {
        final reply = await api.send(post, arguments);
        expect(reply['errors'], isNotEmpty, reason: '$reply');
        expect((reply['data'] as Json?)?['forwardSuggestions'], isNull);
        expect(jsonEncode(reply), isNot(contains(person)));
      }
    });

    test('search the beginning of a long Request up to a whole word, whether '
        'or not the encoder is ready', () async {
      final database = await described(1, oneTerm);
      await described(2, _bicycle);
      const last = ' bicycle';
      final description = '${_ordinaryText(2048 - last.length)}$last';
      final request = await api.request(description: description);
      final full = '$rankedQuery $description';

      final first = await api.suggest(request);
      final query = first['query']! as String;
      expect(full, startsWith('$query '), reason: 'cut after a whole word');
      expect(
        query,
        startsWith('$rankedQuery ${_ordinaryWords.take(5).join(' ')}'),
        reason: 'the description counts as far as it fits',
      );
      expect(hitIds(first, peopleGroup), [database]);
      expect(await api.suggest(request), first);

      encoder.unavailable(SemanticSearchState.disabled);
      final disabled = await api.suggest(request);
      expect(disabled, containsPair('query', query));
      expect(people(disabled), people(first));
    });

    // The native suite counts the tokens of the probe's texts with the real
    // tokenizer. That proves something about the operation only while both
    // derive the same text.
    test('search the text whose tokens the native suite counts', () async {
      final requests = [
        {'title': rankedQuery, 'description': _ordinaryText(2048)},
        {'title': 'Ремонт сарая', 'description': 'Нужен  мастер ' * 140},
        {'title': '7 🚲 #4', 'description': '§ 91 ⚙️ 3/8 ' * 150},
      ];
      final served = [
        for (final request in requests)
          (await api.suggest(
            await api.request(
              title: request['title']!,
              description: request['description']!,
            ),
          ))['query'],
      ];
      expect(served, await derivedQueries(requests));
    });

    test('search fewer words than the encoder has tokens, however short the '
        'words of the Request are', () async {
      final result = await api.suggest(
        await api.request(description: List.filled(1024, 'a').join(' ')),
      );
      final query = result['query']! as String;
      expect(query, startsWith('$rankedQuery a a a'));
      // Every word takes a token, and so do the prompt and the special ones.
      expect(query.split(' ').length, lessThan(_encoderTokens));
    });

    for (final (label, fail) in [
      (
        'throws',
        () => encoder.answer(() async => throw StateError('No vector')),
      ),
      (
        'never answers',
        () => encoder.answer(() => Completer<QueryEncoding>().future),
      ),
    ]) {
      test('are those found by keywords, and marked degraded, when the encoder '
          '$label', () async {
        await described(1, wholePhrase);
        await described(2, oneTerm);
        final request = await api.request();
        encoder.unavailable(SemanticSearchState.disabled);
        final keywords = await api.suggest(request);
        expect(keywords, containsPair('availability', 'disabled'));
        expect(people(keywords), hasLength(2));

        fail();
        // A call that waits for ever fails here, not at the suite timeout.
        final limit =
            getIt<Env>().semanticSearchTimeout + const Duration(seconds: 10);
        final result = await api.suggest(request).timeout(limit);
        expect(result, containsPair('availability', 'degraded'));
        expect(result, containsPair('query', rankedQuery));
        expect(people(result), people(keywords));
      });
    }

    test('leave neither the query, nor the Request, nor a statement in the '
        'log', () async {
      const statement = 'Zqstatement zqtitle zqtyped';
      final person = await described(1, statement);
      final request = await api.request(
        title: 'Zqtitle',
        description: 'Zqdescription',
      );
      final lines = <String>[];
      final level = Logger.root.level;
      Logger.root.level = Level.ALL;
      final records = Logger.root.onRecord.listen(
        (record) => lines.add(logRecordText(record)),
      );
      final debugPrint = driftRuntimeOptions.debugPrint;
      driftRuntimeOptions.debugPrint = lines.add;
      try {
        await runZoned(
          () async {
            Logger('probe').fine('log capture works');
            for (final prepare in [
              () => encoder.unavailable(SemanticSearchState.disabled),
              encoder.ready,
              () => encoder.answer(
                () async => throw StateError('Zqtyped Zqtitle Zqdescription'),
              ),
              () => encoder.answer(() => Completer<QueryEncoding>().future),
            ]) {
              prepare();
              for (final arguments in [
                const <String, Object?>{},
                {'query': 'Zqtyped'},
              ]) {
                final result = await api.suggest(request, arguments);
                expect(hitIds(result, peopleGroup), [person]);
              }
            }
          },
          zoneSpecification: ZoneSpecification(
            print: (_, _, _, line) => lines.add(line),
          ),
        );
      } finally {
        driftRuntimeOptions.debugPrint = debugPrint;
        await records.cancel();
        Logger.root.level = level;
      }
      final log = lines.join('\n').toLowerCase();
      expect(log, contains('log capture works'));
      for (final secret in [
        'zqtyped',
        'zqtitle',
        'zqdescription',
        'zqstatement',
      ]) {
        expect(log, isNot(contains(secret)));
      }
    });
  });
}
