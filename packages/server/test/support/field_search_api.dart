import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart' show Session;
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/query/_queries_all.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/semantic_index_consts.dart';
import 'package:tentura_server/domain/port/query_encoder_port.dart';
import 'package:tentura_server/domain/port/semantic_search_status_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/domain/use_case/statement_authoring_case.dart';

import 'field_content_fixture.dart';
import 'search_index_maintenance.dart';
import 'statement_consent_fixture.dart';

const peopleGroup = 'people';
const requestsGroup = 'requests';
const postsGroup = 'posts';
const searchGroups = [peopleGroup, requestsGroup, postsGroup];

const seekerId = viewerId;
const otherAuthorId = secondViewerId;

/// The query of the ranking scenarios, a wording that contains it whole, and
/// wordings with both of its terms apart and with only one of them.
const rankedQuery = 'PostgreSQL setup';
const wholePhrase = 'PostgreSQL setup';
const bothTerms = 'Our setup of PostgreSQL';
const oneTerm = 'Knows some PostgreSQL';

/// The query encoder and its status as search sees them, without a model.
final class SwitchableEncoder implements SemanticSearchStatusPort {
  SemanticSearchState state = SemanticSearchState.disabled;
  Future<QueryEncoding> Function() _answer = _unavailable;

  static Future<QueryEncoding> _unavailable() async =>
      const QueryEncodingUnavailable();

  /// Give this to [StatementConsentFixture.provision].
  void register() => getIt
    ..registerSingleton<QueryEncoderPort>(QueryEncoderPort((_) => _answer()))
    ..registerSingleton<SemanticSearchStatusPort>(this);

  /// Every query gets the vector that [FieldSearchApi.embed] measures from.
  void ready() => readyAfter(() async {});

  /// As [ready], but every query is held until [work] is done.
  void readyAfter(Future<void> Function() work) => answer(() async {
    await work();
    return QueryEncoded(_unitVector(1));
  });

  void answer(Future<QueryEncoding> Function() encode) {
    state = SemanticSearchState.ready;
    _answer = encode;
  }

  /// No query gets a vector while the encoder is in this [without] state.
  void unavailable(SemanticSearchState without) {
    state = without;
    _answer = _unavailable;
  }

  @override
  Future<SemanticSearchState> status() async => state;
}

/// A unit vector whose product with `_unitVector(1)` is [similarity].
List<double> _unitVector(double similarity) => [
  similarity,
  sqrt(1 - similarity * similarity),
  for (var i = 2; i < kEmbeddingDimension; i++) 0,
];

/// The generation that this release writes and reads.
const IndexGeneration currentGeneration = (
  encoder: kEncoderVersion,
  background: kBackgroundVersion,
);

/// See [FieldSearchApi.installEmptyScores].
Future<void> installEmptyMeritRankScores(Session db) async {
  for (final signature in [
    'mr_mutual_scores(text, text)',
    'mr_node_score(text, text, text)',
  ]) {
    await db.execute('''
CREATE FUNCTION public.$signature
RETURNS TABLE (src text, dst text, score_value_of_dst double precision,
               score_value_of_src double precision,
               score_cluster_of_dst integer, score_cluster_of_src integer)
LANGUAGE sql STABLE AS
  'SELECT NULL::text, NULL::text, 0::double precision, 0::double precision, 0, 0 WHERE false'
''');
  }
}

extension SearchVectors on SearchIndexMaintenance {
  /// Empties the index and makes it ready for the vectors of [embed].
  Future<void> restart([IndexGeneration active = currentGeneration]) async {
    await clear();
    await stage(active);
    expect(await activate(active), isTrue);
  }

  /// Stores the vector of a statement, Request or Post as the indexer does.
  Future<void> embed(
    String sourceId,
    double similarity, {
    double mean = 0,
  }) async {
    final (generation, source) = (await jobs()).keys.singleWhere(
      (key) => key.$2.id == sourceId,
    );
    expect(
      await complete(
        generation,
        source,
        Embedding(
          float32Bytes(_unitVector(similarity)),
          mean: source.type == 'statement' ? mean : null,
        ),
      ),
      isTrue,
    );
  }
}

/// Selects all that the V2 query [name] declares.
String selectEveryFieldOf(String name) => selectEveryField(
  queriesAll.singleWhere((field) => field.name == name).type,
);

/// Selects all that [type] declares, down to its scalars.
String selectEveryField(GraphQLType<dynamic, dynamic> type) => switch (type) {
  GraphQLNonNullableType(:final ofType) => selectEveryField(ofType),
  GraphQLListType(:final ofType) => selectEveryField(ofType),
  GraphQLObjectType(:final fields) =>
    '{ ${[for (final field in fields) '${field.name} ${selectEveryField(field.type)}'].join(' ')} }',
  _ => '',
};

/// `fieldSearch` as its signed-in user calls it, over [f]'s production router.
///
/// Contract to implement; the names are bound here and in the matchers below:
///  * argument `cursor: String`, the previous page's `nextCursor`;
///  * result `availability` (disabled, unavailable, degraded or ready),
///    `emptyReason` (noVisiblePeople, noVisibleStatements, noMatches or null)
///    and `nextCursor` (null on the last page);
///  * every hit `reason` (direct, wholeQuery, keyword or semantic);
///  * a person `quote` (null for a name match alone) with `statementId`,
///    `revisionId`, `authorId`, `text` and `highlights { start end kind }`.
///    Requests and Posts have no quote.
/// Each search selects every field that the server declares, so whatever else a
/// response carries takes part in the comparisons too.
final class FieldSearchApi {
  FieldSearchApi(this.f);

  final StatementConsentFixture f;
  late final content = FieldContentFixture(f.pg, seekerId);
  late final index = SearchIndexMaintenance(f.pg);
  late final GraphQLObjectField<dynamic, dynamic> operation = queriesAll
      .singleWhere((field) => field.name == 'fieldSearch');
  late final String _everyField = selectEveryField(operation.type);
  var _submissions = 0;

  /// Installs a MeritRank that has a score for nobody. The function that lists
  /// everyone a viewer sees fails closed when there is no MeritRank at all, and
  /// then nobody's handle and no Request of another person can be found.
  Future<void> installEmptyScores() => installEmptyMeritRankScores(f.pg);

  /// Four accounts that cannot see each other, and an empty active index.
  Future<void> reset({IndexGeneration active = currentGeneration}) async {
    await f.reset();
    await index.restart(active);
  }

  /// The whole response body, whether the search succeeded or was refused.
  Future<Json> send(
    String query, {
    String actor = seekerId,
    String context = '',
    String? cursor,
  }) async {
    final paged = cursor != null;
    final raw = await f.execute(
      actor,
      'query(\$query: String!, \$context: String!${paged ? r', $cursor: String' : ''}) '
      '{ fieldSearch(query: \$query, context: \$context${paged ? r', cursor: $cursor' : ''}) '
      '$_everyField }',
      {'query': query, 'context': context, 'cursor': ?cursor},
    );
    return jsonDecode(raw) as Json;
  }

  Future<Json> search(
    String query, {
    String actor = seekerId,
    String context = '',
    String? cursor,
  }) async {
    final body = await send(
      query,
      actor: actor,
      context: context,
      cursor: cursor,
    );
    expect(body['errors'], anyOf(isNull, isEmpty), reason: '$body');
    return (body['data']! as Json)['fieldSearch']! as Json;
  }

  /// Someone besides the four actors. Smaller numbers have smaller IDs.
  Future<String> person(int number, {String? name}) async {
    final id = 'U5c${number.toRadixString(16).padLeft(10, '0')}';
    await f.insertUsers([id]);
    if (name != null) await rename(id, name);
    return id;
  }

  Future<void> rename(String id, String name) => f.pg.execute(
    '''UPDATE public."user" SET display_name = '$name' WHERE id = '$id' ''',
  );

  Future<void> trustAll(List<(String, String)> pairs) async {
    for (final (left, right) in pairs) {
      await f.trust(left, right);
    }
  }

  Future<StatementIds> submitted(
    String text, {
    String by = authorId,
    String about = subjectId,
  }) => f.store.create(
    authorId: by,
    subjectId: about,
    text: text,
    submissionKey: 'search-${++_submissions}',
  );

  /// An approved statement, beyond the submission limits.
  Future<StatementIds> approved(
    String text, {
    String by = authorId,
    String about = subjectId,
  }) async {
    final ids = await submitted(text, by: by, about: about);
    await f.store.decide(
      statementId: ids.statementId,
      revisionId: ids.revisionId,
      decision: 'approved',
    );
    return ids;
  }

  Future<StatementIds> selfDescription(String person, String text) async {
    final receipt = await getIt<StatementAuthoringCase>().publish(
      authorId: person,
      subjectId: person,
      text: text,
      submissionKey: 'search-${++_submissions}',
    );
    return (statementId: receipt.statementId, revisionId: receipt.revisionId);
  }

  Future<void> withdraw(StatementIds ids, {required String by}) async => expect(
    await f.call<bool>(by, 'statementWithdraw', {
      'statementId': ids.statementId,
    }),
    isTrue,
  );

  /// See [SearchVectors.embed].
  Future<void> embed(String sourceId, double similarity, {double mean = 0}) =>
      index.embed(sourceId, similarity, mean: mean);

  /// Finishes all other indexing work, with vectors far from every query.
  Future<void> embedRemaining() async {
    for (final (_, source) in (await index.jobs()).keys) {
      await embed(source.id, 0);
    }
  }

  /// Exactly which of the given people the viewer sees, asked pair by pair and
  /// as the list of everyone visible, which search uses as well.
  Future<void> expectSees(
    String viewer,
    Set<String> visible, {
    Set<String> hidden = const {},
  }) async {
    final asked = {...visible, ...hidden};
    expect(
      await f.people.mutuallyVisiblePeerIds(
        viewerId: viewer,
        peerIds: asked,
        context: '',
      ),
      visible,
      reason: 'whom $viewer sees',
    );
    final listed = await f.pg.execute(
      "SELECT unnest(public.person_visible_peer_ids_tx('$viewer', ''))",
    );
    expect(
      {for (final row in listed) row.single}.intersection(asked),
      visible,
      reason: 'who is listed as visible to $viewer',
    );
  }
}

List<Json> hits(Json result, String group) {
  expect(result, contains(group));
  return (result[group]! as List<Object?>).cast<Json>();
}

List<String> hitIds(Json result, String group) => [
  for (final hit in hits(result, group)) hit['id']! as String,
];

/// The rows alone: their order, reasons and quotes.
Json hitsOnly(Json result) => {
  for (final group in searchGroups) group: hits(result, group),
};

Matcher isHit(String id, Object reason) =>
    allOf(containsPair('id', id), containsPair('reason', reason));

/// A person found by their name or handle alone.
Matcher isNameHit(String id) =>
    allOf(isHit(id, 'direct'), containsPair('quote', null));

Matcher isQuote(
  StatementIds ids, {
  required String by,
  required String text,
  Object highlights = anything,
}) => allOf(
  containsPair('statementId', ids.statementId),
  containsPair('revisionId', ids.revisionId),
  containsPair('authorId', by),
  containsPair('text', text),
  containsPair('highlights', highlights),
);

Matcher isQuoted(String id, Object reason, Matcher quote) =>
    allOf(isHit(id, reason), containsPair('quote', quote));

/// How a shared scenario finds statements. [keywords] is also the scenario for
/// search by meaning being disabled.
enum Retrieval {
  keywords('keywords alone'),
  vectors('vectors alone'),
  combined('keywords and vectors together');

  const Retrieval(this.label);
  final String label;

  bool get usesVectors => this != keywords;

  /// Whether the scenarios word their statements unlike the query.
  bool get byMeaningAlone => this == vectors;

  /// Switches search by meaning on or off, as this way of finding needs it. No
  /// [encoder] is the production default, where it is off.
  void select(SwitchableEncoder? encoder) => usesVectors
      ? encoder!.ready()
      : encoder?.unavailable(SemanticSearchState.disabled);
}

/// Every object in a [reply] that carries a `code`, as an error or as a typed
/// result.
List<Json> _outcomes(Object? reply) => switch (reply) {
  final Json map => [
    if (map['code'] != null) map,
    for (final child in map.values) ..._outcomes(child),
  ],
  final List<Object?> list => [
    for (final child in list) ..._outcomes(child),
  ],
  _ => const [],
};

/// A `fieldSearch` [reply] that names none of [ids] and lists nobody else.
void expectNoRows(Json reply, List<String> ids, {String? reason}) {
  final data = reply['data'] as Json?;
  if (data?['fieldSearch'] case final Json result) {
    for (final group in searchGroups) {
      expect(result[group], anyOf(isNull, isEmpty), reason: '$reason $group');
    }
  }
  final raw = jsonEncode(reply);
  for (final id in ids) {
    expect(raw, isNot(contains(id)), reason: reason);
  }
}

/// A [reply] to an outdated cursor, which tells the client to search again.
void expectStale(Json reply, List<String> ids) {
  expect(
    _outcomes(reply),
    contains(
      allOf(
        containsPair('code', 'STALE_REVISION'),
        containsPair('action', 'reload'),
      ),
    ),
    reason: '$reply',
  );
  expectNoRows(reply, ids);
}

String cursorOf(Json page) {
  final cursor = page['nextCursor'];
  expect(cursor, isA<String>());
  return cursor! as String;
}

/// The best statement leaves no trace in the response of someone who cannot see
/// its author. [connect] lets the subject see both authors and the seeker see
/// the subject and the second author, but not the first.
Future<void> expectHiddenAuthorLeavesNoTrace(
  FieldSearchApi s,
  Retrieval retrieval, {
  required Future<ConsentVisibility> Function() connect,
  SwitchableEncoder? encoder,
}) async {
  final visibility = await connect();
  await s.expectSees(subjectId, {authorId, otherAuthorId, seekerId});
  await s.expectSees(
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
    double mean = 0,
  }) async {
    final ids = await s.approved(text, by: by, about: about);
    if (retrieval.usesVectors) {
      await s.embed(ids.statementId, similarity, mean: mean);
    }
    return ids;
  }

  // The subject ranks below the other person until the hidden statement
  // counts, so a leak would also show in the order.
  final middling = byMeaning ? 'Repaired a bicycle' : bothTerms;
  final weak = byMeaning ? 'Planned the garden party' : oneTerm;
  final best = byMeaning ? 'Tuned a slow database' : wholePhrase;
  final other = await add(
    middling,
    by: subjectId,
    about: otherAuthorId,
    similarity: 0.75,
  );
  // Near to every query, so its distance above its own mean is small.
  final shown = await add(
    weak,
    by: otherAuthorId,
    about: subjectId,
    similarity: 0.8,
    mean: 0.5,
  );
  final reason = byMeaning ? 'semantic' : 'keyword';
  final otherHit = isQuoted(
    otherAuthorId,
    reason,
    isQuote(other, by: subjectId, text: middling),
  );
  final without = await s.search(rankedQuery);
  expect(hits(without, peopleGroup), [
    otherHit,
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
  expect(await s.search(rankedQuery), without);

  // The same statement wins as soon as its author may be seen.
  await visibility.show(authorId, seekerId);
  expect(hits(await s.search(rankedQuery), peopleGroup), [
    isQuoted(
      subjectId,
      byMeaning ? 'semantic' : 'wholeQuery',
      isQuote(hidden, by: authorId, text: best),
    ),
    otherHit,
  ]);
}

/// [expectHiddenAuthorLeavesNoTrace], one test per way of finding. Without an
/// [encoder], the production default has to find by keywords alone.
void registerHiddenAuthorTests(
  FieldSearchApi Function() api,
  SwitchableEncoder? encoder,
  Future<ConsentVisibility> Function() connect,
) {
  for (final retrieval in Retrieval.values) {
    if (retrieval.usesVectors && encoder == null) continue;
    test(
      'found by ${retrieval.label}, the best statement leaves no trace in '
      'the response of someone who cannot see its author',
      () => expectHiddenAuthorLeavesNoTrace(
        api(),
        retrieval,
        encoder: encoder,
        connect: connect,
      ),
    );
  }
}

/// [connect] as in [registerHiddenAuthorTests]. The seeker's sight of the
/// subject must not depend on the first author.
void registerEligibilityTest(
  FieldSearchApi Function() api,
  Future<ConsentVisibility> Function() connect,
) {
  test('each search quotes the best statement whose people all see each other '
      'at that moment, without a new approval', () async {
    final s = api();
    final visibility = await connect();
    final first = await s.approved(wholePhrase);
    final second = await s.approved(oneTerm, by: otherAuthorId);
    final byFirst = isQuoted(
      subjectId,
      'wholeQuery',
      isQuote(first, by: authorId, text: wholePhrase),
    );
    final bySecond = isQuoted(
      subjectId,
      'keyword',
      isQuote(second, by: otherAuthorId, text: oneTerm),
    );
    Future<void> expectPeople(String step, List<Matcher> expected) async =>
        expect(
          hits(await s.search(rankedQuery), peopleGroup),
          expected,
          reason: step,
        );

    await expectPeople('the seeker cannot see the first author', [bySecond]);

    await visibility.show(authorId, seekerId);
    await expectPeople('the seeker sees both authors', [byFirst]);

    await visibility.hide(authorId, subjectId);
    await s.expectSees(seekerId, {authorId, subjectId});
    await expectPeople('the subject cannot see the first author', [bySecond]);

    await visibility.show(authorId, subjectId);
    await expectPeople('the subject sees the first author again', [byFirst]);

    await visibility.hide(authorId, seekerId);
    await s.expectSees(seekerId, {subjectId}, hidden: {authorId});
    await expectPeople('the first author is hidden again', [bySecond]);

    await s.withdraw(second, by: otherAuthorId);
    await expectPeople('the only visible statement is withdrawn', []);
  });
}
