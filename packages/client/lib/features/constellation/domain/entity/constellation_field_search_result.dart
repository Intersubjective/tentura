import 'package:meta/meta.dart';
import 'package:tentura/features/phantoms/domain/entity/person_note.dart';

/// Why the server returned a hit. Only [semantic] is a match by meaning alone.
enum ConstellationFieldSearchReason { direct, wholeQuery, keyword, semantic }

/// Whether search by meaning took part; keyword search always does.
enum ConstellationFieldSearchAvailability {
  disabled,
  unavailable,
  degraded,
  ready,
}

enum ConstellationFieldSearchEmptyReason {
  noVisiblePeople,
  noVisibleStatements,
  noMatches,
}

/// The rows moved between two pages, so the cursor is void: search again from
/// the start.
final class ConstellationFieldSearchStaleException implements Exception {
  const ConstellationFieldSearchStaleException();
}

enum SearchQuoteSource {
  published,
  ownUnapproved,
  ownNote;

  static SearchQuoteSource fromWire(String? source) => switch (source) {
    'ownNote' => ownNote,
    'ownUnapproved' => ownUnapproved,
    _ => published,
  };
}

/// The words that explain a person hit.
@immutable
final class ConstellationFieldSearchQuote {
  const ConstellationFieldSearchQuote({
    required this.authorId,
    required this.text,
    this.authorName = '',
    this.isByViewer = false,
    this.source = SearchQuoteSource.published,
    this.highlights = const [],
  });

  final String authorId;
  final String text;

  final bool isByViewer;
  final SearchQuoteSource source;

  /// Empty for the viewer's words, self-descriptions and unresolved authors.
  final String authorName;

  /// Ascending half-open UTF-16 ranges of [text] that do not overlap.
  final List<({int start, int end})> highlights;

  ConstellationFieldSearchQuote by(
    String authorName, {
    bool isByViewer = false,
  }) => ConstellationFieldSearchQuote(
    authorId: authorId,
    text: text,
    authorName: authorName,
    isByViewer: isByViewer,
    source: source,
    highlights: highlights,
  );
}

@immutable
final class ConstellationFieldSearchPersonHit {
  const ConstellationFieldSearchPersonHit({
    required this.id,
    this.displayName,
    this.handle,
    this.reason = ConstellationFieldSearchReason.direct,
    this.quote,
  });

  final String id;
  final String? displayName;
  final String? handle;
  final ConstellationFieldSearchReason reason;
  final ConstellationFieldSearchQuote? quote;

  bool get isSelfDescription => quote?.authorId == id;

  ConstellationFieldSearchPersonHit withQuote(
    ConstellationFieldSearchQuote? quote,
  ) => ConstellationFieldSearchPersonHit(
    id: id,
    displayName: displayName,
    handle: handle,
    reason: reason,
    quote: quote,
  );
}

@immutable
final class ConstellationFieldSearchRequestHit {
  const ConstellationFieldSearchRequestHit({
    required this.id,
    required this.authorId,
    required this.title,
    required this.status,
    required this.hidden,
    required this.lastActivityAt,
    this.reason = ConstellationFieldSearchReason.direct,
  });

  final String id;
  final String authorId;
  final String title;
  final int status;
  final bool hidden;
  final DateTime lastActivityAt;
  final ConstellationFieldSearchReason reason;
}

@immutable
final class ConstellationFieldSearchPostHit {
  const ConstellationFieldSearchPostHit({
    required this.id,
    required this.authorId,
    required this.rootExcerpt,
    required this.status,
    required this.hidden,
    required this.lastActivityAt,
    this.expiresAt,
    this.reason = ConstellationFieldSearchReason.direct,
  });

  final String id;
  final String authorId;
  final String rootExcerpt;
  final int status;
  final bool hidden;
  final DateTime lastActivityAt;
  final DateTime? expiresAt;
  final ConstellationFieldSearchReason reason;
}

@immutable
final class ConstellationFieldSearchResult {
  const ConstellationFieldSearchResult({
    this.people = const [],
    this.requests = const [],
    this.posts = const [],
    this.noteSubjects = const [],
    this.availability = ConstellationFieldSearchAvailability.ready,
    this.emptyReason,
    this.nextCursor,
  });

  final List<ConstellationFieldSearchPersonHit> people;
  final List<ConstellationFieldSearchRequestHit> requests;
  final List<ConstellationFieldSearchPostHit> posts;
  final List<PersonNoteSubject> noteSubjects;

  final ConstellationFieldSearchAvailability availability;

  /// Set by the server when no group has a hit.
  final ConstellationFieldSearchEmptyReason? emptyReason;

  /// Opaque; null on the last page. One cursor covers all groups.
  final String? nextCursor;

  /// This list extended by the next [page]: an ID appears once per group, at
  /// its first place.
  ConstellationFieldSearchResult followedBy(
    ConstellationFieldSearchResult page,
  ) => ConstellationFieldSearchResult(
    people: _once([...people, ...page.people], (hit) => hit.id),
    requests: _once([...requests, ...page.requests], (hit) => hit.id),
    posts: _once([...posts, ...page.posts], (hit) => hit.id),
    noteSubjects: [...noteSubjects, ...page.noteSubjects],
    availability: page.availability,
    emptyReason: page.emptyReason,
    nextCursor: page.nextCursor,
  );

  ConstellationFieldSearchResult copyWith({
    List<ConstellationFieldSearchPersonHit>? people,
    List<PersonNoteSubject>? noteSubjects,
  }) => ConstellationFieldSearchResult(
    people: people ?? this.people,
    requests: requests,
    posts: posts,
    noteSubjects: noteSubjects ?? this.noteSubjects,
    availability: availability,
    emptyReason: emptyReason,
    nextCursor: nextCursor,
  );

  static List<T> _once<T>(List<T> hits, String Function(T hit) idOf) {
    final seen = <String>{};
    return [
      for (final hit in hits)
        if (seen.add(idOf(hit))) hit,
    ];
  }

  bool get isEmpty =>
      people.isEmpty &&
      requests.isEmpty &&
      posts.isEmpty &&
      noteSubjects.isEmpty;
}

const emptyConstellationFieldSearchResult = ConstellationFieldSearchResult();
