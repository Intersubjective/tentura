import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/query/_queries_all.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';

import 'field_search_api.dart';
import 'statement_consent_fixture.dart';

/// `forwardSuggestions` and `beaconForward` as their signed-in user calls them,
/// over the production router of [search].
///
/// Contract to implement:
///  * arguments `beaconId: String!`, `query: String` and `context: String`;
///  * result `query`, the text that was searched, `people` as in `fieldSearch`,
///    and `availability`.
/// Each call selects every field that the server declares, so whatever else a
/// response carries takes part in the comparisons too.
final class ForwardSuggestionsApi {
  ForwardSuggestionsApi(this.search);

  static const _argumentTypes = {
    'beaconId': 'String!',
    'query': 'String',
    'context': 'String',
  };

  final FieldSearchApi search;
  StatementConsentFixture get f => search.f;

  late final String _everyField = () {
    final served = [
      for (final field in queriesAll)
        if (field.name == 'forwardSuggestions') field,
    ];
    expect(served, hasLength(1), reason: 'V2 serves no forwardSuggestions');
    return selectEveryField(served.single.type);
  }();

  /// The seeker's Request, unless it has another [author].
  Future<String> request({
    String title = rankedQuery,
    String description = '',
    String? author,
    bool discoverable = true,
    bool draft = false,
  }) => search.content.request(
    description,
    title: title,
    author: author,
    discoverable: discoverable,
    status: draft ? 3 : 0,
  );

  /// Someone whom the seeker and the first author see.
  Future<String> acquaintance(int number) async {
    final id = await search.person(number);
    await search.trustAll([(seekerId, id), (authorId, id)]);
    return id;
  }

  /// The whole response body. Only the given [arguments] are sent.
  Future<Json> send(String request, [Json arguments = const {}]) async {
    final variables = {'beaconId': request, ...arguments};
    final declared = [
      for (final name in variables.keys) '\$$name: ${_argumentTypes[name]!}',
    ].join(', ');
    final passed = [
      for (final name in variables.keys) '$name: \$$name',
    ].join(', ');
    return jsonDecode(
          await f.execute(
            seekerId,
            'query($declared) { forwardSuggestions($passed) $_everyField }',
            variables,
          ),
        )
        as Json;
  }

  Future<Json> suggest(String request, [Json arguments = const {}]) async {
    final body = await send(request, arguments);
    expect(body['errors'], anyOf(isNull, isEmpty), reason: '$body');
    return (body['data']! as Json)['forwardSuggestions']! as Json;
  }

  Future<List<String>> suggestedIds(String request) async =>
      hitIds(await suggest(request), peopleGroup);

  /// The whole response body of a send without a note.
  Future<Json> sendForward(
    String request,
    List<String> recipients, {
    String actor = seekerId,
  }) async =>
      jsonDecode(
            await f.execute(
              actor,
              r'mutation($id: String!, $recipientIds: [String!]) '
              r'{ beaconForward(id: $id, recipientIds: $recipientIds) '
              '{ deliveredRecipientIds availabilitySkippedRecipientIds '
              'alreadyForwardedRecipientIds blockedSkippedRecipientIds } }',
              {'id': request, 'recipientIds': recipients},
            ),
          )
          as Json;

  /// Forwards, and expects exactly [delivered] and [blocked] as the outcome.
  Future<void> forward(
    String request,
    List<String> recipients, {
    required List<String> delivered,
    List<String> blocked = const [],
    String actor = seekerId,
  }) async {
    final body = await sendForward(request, recipients, actor: actor);
    expect(body['errors'], anyOf(isNull, isEmpty), reason: '$body');
    expect((body['data']! as Json)['beaconForward'], {
      'deliveredRecipientIds': unorderedEquals(delivered),
      'availabilitySkippedRecipientIds': isEmpty,
      'alreadyForwardedRecipientIds': isEmpty,
      'blockedSkippedRecipientIds': blocked,
    });
  }

  Future<void> refuseForward(String request, List<String> recipients) async {
    final body = await sendForward(request, recipients);
    expect(body['errors'], isNotEmpty, reason: '$body');
    expect(await edges(request), isEmpty);
  }

  /// The stored forwards of [request], every column of them.
  Future<List<Json>> edges(String request) async => [
    for (final row in await f.pg.execute(
      'SELECT to_jsonb(e)::text FROM public.beacon_forward_edge e '
      "WHERE beacon_id = '$request'",
    ))
      jsonDecode(row.single! as String) as Json,
  ];

  Future<List<Object?>> recipients(String request) async => [
    for (final edge in await edges(request)) edge['recipient_id'],
  ];
}

/// As [expectHiddenAuthorLeavesNoTrace], for the seeker's own Request. With an
/// [alternative], the second author said something visible about the subject.
Future<void> expectHiddenAuthorLeavesNoTraceInSuggestions(
  ForwardSuggestionsApi s,
  Retrieval retrieval, {
  required bool alternative,
  required Future<ConsentVisibility> Function() connect,
  SwitchableEncoder? encoder,
}) async {
  final visibility = await connect();
  await s.search.expectSees(
    seekerId,
    {subjectId, otherAuthorId},
    hidden: {authorId},
  );
  final byMeaning = retrieval.byMeaningAlone;
  retrieval.select(encoder);
  Future<StatementIds> add(
    String text, {
    required String by,
    required String about,
    required double similarity,
  }) async {
    final ids = await s.search.approved(text, by: by, about: about);
    if (retrieval.usesVectors) {
      await s.search.embed(ids.statementId, similarity);
    }
    return ids;
  }

  final middling = byMeaning ? 'Repaired a bicycle' : bothTerms;
  final weak = byMeaning ? 'Planned the garden party' : oneTerm;
  final best = byMeaning ? 'Tuned a slow database' : wholePhrase;
  final reason = byMeaning ? 'semantic' : 'keyword';
  final request = await s.request();
  final other = await add(
    middling,
    by: subjectId,
    about: otherAuthorId,
    similarity: 0.8,
  );
  final otherHit = isQuoted(
    otherAuthorId,
    reason,
    isQuote(other, by: subjectId, text: middling),
  );
  final shown = alternative
      ? await add(
          weak,
          by: otherAuthorId,
          about: subjectId,
          similarity: 0.75,
        )
      : null;
  final without = await s.suggest(request);
  expect(hits(without, peopleGroup), [
    otherHit,
    if (shown != null)
      isQuoted(
        subjectId,
        reason,
        isQuote(shown, by: otherAuthorId, text: weak),
      ),
  ]);

  final hidden = await add(
    best,
    by: authorId,
    about: subjectId,
    similarity: 0.9,
  );
  expect(await s.suggest(request), without);

  // The same statement wins as soon as its author may be seen.
  await visibility.show(authorId, seekerId);
  expect(hits(await s.suggest(request), peopleGroup), [
    isQuoted(
      subjectId,
      byMeaning ? 'semantic' : 'wholeQuery',
      isQuote(hidden, by: authorId, text: best),
    ),
    otherHit,
  ]);
}

/// [expectHiddenAuthorLeavesNoTraceInSuggestions] for every way of finding.
/// Without an [encoder], the production default has to find by keywords alone.
void registerHiddenAuthorSuggestionTests(
  ForwardSuggestionsApi Function() api,
  SwitchableEncoder? encoder,
  Future<ConsentVisibility> Function() connect,
) {
  for (final retrieval in Retrieval.values) {
    if (retrieval.usesVectors && encoder == null) continue;
    for (final (alternative, outcome) in [
      (true, 'the person is suggested with the best visible statement'),
      (false, 'the person is not suggested'),
    ]) {
      test(
        'found by ${retrieval.label}, the best statement leaves no trace when '
        'the seeker cannot see its author, and $outcome',
        () => expectHiddenAuthorLeavesNoTraceInSuggestions(
          api(),
          retrieval,
          alternative: alternative,
          encoder: encoder,
          connect: connect,
        ),
      );
    }
  }
}
