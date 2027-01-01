import 'dart:math';

import 'package:tentura_server/domain/port/person_visibility_repository_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';

/// Reciprocal rank fusion adds `1 / (this + rank)` for each path of a result.
const kRankFusionConstant = 10;

// Calibrated for kEncoderVersion (Gemma Mini20 int8a4), not a
// percentile of the current result set: an unrelated query can return none.
// Statements have a measured per-document background; content doesn't.
// See docs/plans/statement-search/semantic-cutoff.md.
const _statementCosineFloor = 0.66;
const _statementLiftFloor = 0.05;
const _contentCosineFloor = 0.72;

/// A query token credited by the lexical matcher, not the spelling in the
/// passage. A single occurrence can match several distinct query tokens.
typedef QueryTermMatch = ({String term, bool exact});

typedef StatementEmbedding = ({
  VisibleStatementRevision statement,
  List<double> vector,
  double mean,
});

typedef ContentKeywordHit = ({
  String id,
  String text,
  int matchedTerms,
  int totalTerms,
  bool exactPhrase,
  List<StatementHighlight> highlights,
});

typedef PeopleSearchInput = ({
  List<String> direct,
  List<StatementSearchHit> keyword,
  List<StatementEmbedding> semantic,
});

typedef ContentSearchInput = ({
  List<String> direct,
  List<ContentKeywordHit> keyword,
  List<({String id, List<double> vector})> semantic,
});

enum SearchMatchReason { direct, wholeQuery, keyword, semantic }

typedef SearchQuote = ({
  VisibleStatementRevision statement,
  List<StatementHighlight> highlights,
});
typedef RankedSearchHit = ({
  String id,
  SearchMatchReason reason,
  SearchQuote? quote,
});
typedef RankedSearchResults = ({
  List<RankedSearchHit> people,
  List<RankedSearchHit> requests,
  List<RankedSearchHit> posts,
});

/// The caller supplies only current, authorized revisions and readable objects.
/// Direct IDs are exact name, handle or title matches, not additional witnesses.
/// Rank each population independently. Without a query embedding, stored
/// embeddings contribute neither hits nor rank positions.
///
/// [matchesByForm] carries lexical identities for this query, keyed by the
/// lowercased original slice. Supply all matching query tokens for inflections,
/// normalized variants and multi-term matches. Only a simple exact match is
/// implicit. Display highlights alone cannot recover dictionary identities.
RankedSearchResults rankSearchResults({
  required String query,
  required PeopleSearchInput people,
  required ContentSearchInput requests,
  required ContentSearchInput posts,
  required int limit,
  List<double>? queryVector,
  Map<String, Set<QueryTermMatch>> matchesByForm = const {},
  int k = kRankFusionConstant,
}) {
  RangeError.checkNotNegative(k, 'k');
  RangeError.checkNotNegative(limit, 'limit');
  final tokens = RegExp(r'\p{L}+', unicode: true)
      .allMatches(query)
      .map((m) => query.substring(m.start, m.end).toLowerCase())
      .toSet();
  final fillers = tokens.intersection(_fillerWords);
  final highlights = {
    for (final hit in people.keyword) hit.statement.revisionId: hit.highlights,
  };
  final rankedPeople = _merge(
    direct: people.direct,
    keyword: [
      for (final hit in people.keyword)
        (
          id: hit.statement.subjectId,
          quality: _keywordQuality(
            hit.statement.text,
            hit.matchedTerms,
            hit.exactPhrase,
            hit.highlights,
            matchesByForm,
            fillers,
            query: query,
          ),
          statement: hit.statement,
        ),
    ],
    semantic: [
      if (queryVector != null)
        for (final hit in people.semantic)
          if (_dot(queryVector, hit.vector) case final cosine
              when cosine >= _statementCosineFloor &&
                  cosine - hit.mean >= _statementLiftFloor)
            (
              id: hit.statement.subjectId,
              quality: cosine - hit.mean,
              statement: hit.statement,
            ),
    ],
    highlights: highlights,
    queryTerms: tokens.length - fillers.length,
    k: k,
    limit: limit,
  );

  List<RankedSearchHit> content(ContentSearchInput input) => _merge(
    direct: input.direct,
    keyword: [
      for (final hit in input.keyword)
        (
          id: hit.id,
          quality: _keywordQuality(
            hit.text,
            hit.matchedTerms,
            hit.exactPhrase,
            hit.highlights,
            matchesByForm,
            fillers,
          ),
          statement: null,
        ),
    ],
    semantic: [
      if (queryVector != null)
        for (final hit in input.semantic)
          if (_dot(queryVector, hit.vector) case final cosine
              when cosine >= _contentCosineFloor)
            (id: hit.id, quality: cosine, statement: null),
    ],
    k: k,
    limit: limit,
  );
  return (
    people: rankedPeople,
    requests: content(requests),
    posts: content(posts),
  );
}

double _dot(List<double> query, List<double> passage) {
  if (query.length != passage.length) {
    throw ArgumentError('Query and passage dimensions must match');
  }
  var sum = 0.0;
  for (var i = 0; i < query.length; i++) {
    sum += query[i] * passage[i];
  }
  return sum;
}

// A filler breaks ties in meaningful coverage, but cannot outweigh another
// meaningful term. Never discard it: a short literal phrase can be exact.
const _fillerWords = {
  'a',
  'an',
  'the',
  'with',
  'of',
  'to',
  'for',
  'in',
  'on',
  'and',
  'or',
  'is',
  'de',
  'het',
  'een',
  'met',
  'van',
  'voor',
  'op',
  'en',
  'с',
  'со',
  'в',
  'во',
  'и',
  'или',
  'для',
  'на',
  'к',
  'по',
  'о',
};

typedef _Keyword = ({
  bool phrase,
  bool subphrase,
  int meaningful,
  int matched,
  int width,
  int exact,
});

// The lexical matcher supplies distinct query-term coverage and ordered
// UTF-16 spans. Use the tightest covering window, not first-to-last occurrence:
// repeating a term outside the best window must not move a hit up or down.
_Keyword _keywordQuality(
  String text,
  int matched,
  bool phrase,
  List<StatementHighlight> spans,
  Map<String, Set<QueryTermMatch>> matchesByForm,
  Set<String> fillers, {
  String? query,
}) {
  final exact = <String>{};
  final covered = <String>{};
  final occurrences = <Set<String>>[];
  for (final span in spans) {
    final form = text.substring(span.start, span.end).toLowerCase();
    final matches = matchesByForm[form];
    if (matches == null && span.kind != 'exact') {
      throw ArgumentError('An inflected occurrence needs its query terms');
    }
    final terms = <String>{};
    for (final match in matches ?? {(term: form, exact: true)}) {
      terms.add(match.term);
      if (match.exact) exact.add(match.term);
    }
    covered.addAll(terms);
    occurrences.add(terms);
  }
  if (covered.length != matched || matched == 0) {
    throw ArgumentError('Occurrence identities disagree with matched terms');
  }

  final counts = <String, int>{};
  var left = 0;
  var width = matched > 1 ? text.length : 0;
  for (var right = 0; right < spans.length; right++) {
    for (final term in occurrences[right]) {
      counts[term] = (counts[term] ?? 0) + 1;
    }
    while (counts.length == matched) {
      width = min(width, spans[right].end - spans[left].start);
      for (final term in occurrences[left++]) {
        final count = counts.remove(term) ?? 0;
        if (count > 1) counts[term] = count - 1;
      }
    }
  }
  final meaningful = matched - covered.where(fillers.contains).length;
  return (
    phrase: phrase,
    // One of several skills (e.g. "play the piano") can account for very
    // little of the full query. Keep this vote, without a whole-query boost.
    subphrase:
        query != null &&
        meaningful >= 2 &&
        query.toLowerCase().contains(
          text.substring(spans.first.start, spans.last.end).toLowerCase(),
        ),
    meaningful: meaningful,
    matched: matched,
    width: width,
    exact: exact.length,
  );
}

int _compareKeyword(_Keyword a, _Keyword b) {
  if (a.phrase != b.phrase) return a.phrase ? -1 : 1;
  if (a.meaningful != b.meaningful) return b.meaningful.compareTo(a.meaningful);
  if (a.matched != b.matched) return b.matched.compareTo(a.matched);
  if (a.width != b.width) return a.width.compareTo(b.width);
  return b.exact.compareTo(a.exact);
}

typedef _Evidence<T> = ({
  String id,
  T quality,
  VisibleStatementRevision? statement,
});
typedef _Winner<T> = ({int rank, _Evidence<T> hit});

/// Collapse witnesses before assigning one-based ranks. Ties between two
/// statements use statement ID; ties between subjects use subject ID only.
Map<String, _Winner<T>> _rankPath<T>(
  List<_Evidence<T>> hits,
  Comparator<T> compare,
) {
  final best = <String, _Evidence<T>>{};
  for (final hit in hits) {
    final current = best[hit.id];
    if (current == null) {
      best[hit.id] = hit;
      continue;
    }
    final order = compare(hit.quality, current.quality);
    final hitId = hit.statement?.statementId ?? hit.id;
    final currentId = current.statement?.statementId ?? current.id;
    if (order < 0 || (order == 0 && hitId.compareTo(currentId) < 0)) {
      best[hit.id] = hit;
    }
  }
  final sorted = best.values.toList()
    ..sort((a, b) {
      final order = compare(a.quality, b.quality);
      return order == 0 ? a.id.compareTo(b.id) : order;
    });
  return {
    for (final (index, hit) in sorted.indexed)
      hit.id: (rank: index + 1, hit: hit),
  };
}

List<RankedSearchHit> _merge({
  required List<String> direct,
  required List<_Evidence<_Keyword>> keyword,
  required List<_Evidence<double>> semantic,
  required int k,
  required int limit,
  Map<String, List<StatementHighlight>> highlights = const {},
  int? queryTerms,
}) {
  final descriptive = queryTerms != null && queryTerms >= 4;
  // Only for people and only with real semantic evidence. A lone conjunction
  // or incidental words in a long Request must not earn a second vote or
  // replace a better quote. Preserve whole phrases and lexical fallback.
  final literal = _rankPath([
    for (final hit in keyword)
      if (queryTerms == null ||
          semantic.isEmpty ||
          hit.quality.phrase ||
          hit.quality.subphrase ||
          queryTerms == 0 ||
          (hit.quality.meaningful > 0 &&
              (!descriptive || 3 * hit.quality.meaningful >= queryTerms)))
        hit,
  ], _compareKeyword);
  // Prune weak neighbours, not strong matches. In a descriptive query a
  // shared detail (e.g. location) alone can already give a lift over .10.
  final minimum = queryTerms == null || semantic.isEmpty
      ? 0.0
      : min(
          descriptive ? .16 : .10,
          semantic.map((hit) => hit.quality).reduce(max) - .05,
        );
  final meaning = _rankPath([
    for (final hit in semantic)
      if (hit.quality + 1e-9 >= minimum) hit,
  ], (a, b) => b.compareTo(a));
  final identities = direct.toSet();
  double contribution(int? rank) => rank == null ? 0 : 1 / (k + rank);
  final merged = <({String id, int tier, double score})>[];
  for (final id in {...identities, ...literal.keys, ...meaning.keys}) {
    final word = literal[id];
    final phrase = word?.hit.quality.phrase ?? false;
    merged.add((
      id: id,
      tier: identities.contains(id) ? 0 : (phrase ? 1 : 2),
      score: contribution(word?.rank) + contribution(meaning[id]?.rank),
    ));
  }
  merged.sort((a, b) {
    if (a.tier != b.tier) return a.tier.compareTo(b.tier);
    if (a.score != b.score) return b.score.compareTo(a.score);
    return a.id.compareTo(b.id);
  });

  RankedSearchHit explain(String id) {
    final word = literal[id];
    final related = meaning[id];
    final reason = switch ((word, related)) {
      (null, null) => SearchMatchReason.direct,
      (final w?, _) when w.hit.quality.phrase => SearchMatchReason.wholeQuery,
      (null, _) => SearchMatchReason.semantic,
      (final w?, final s?) when s.rank < w.rank => SearchMatchReason.semantic,
      _ => SearchMatchReason.keyword,
    };
    final statement = reason == SearchMatchReason.semantic
        ? related?.hit.statement
        : word?.hit.statement;
    return (
      id: id,
      reason: reason,
      quote: statement == null
          ? null
          : (
              statement: statement,
              highlights:
                  highlights[statement.revisionId] ??
                  const <StatementHighlight>[],
            ),
    );
  }

  return [for (final hit in merged.take(limit)) explain(hit.id)];
}
