import 'package:collection/collection.dart';
import 'package:injectable/injectable.dart';

import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/exception/generic_exception.dart';

import '../../domain/entity/constellation_field_search_result.dart';
import '../../domain/port/constellation_field_search_port.dart';
import '../gql/_g/field_search.req.gql.dart';

@LazySingleton(
  as: ConstellationFieldSearchPort,
  env: [Environment.dev, Environment.prod],
  order: 1,
)
final class ConstellationFieldSearchRepository
    implements ConstellationFieldSearchPort {
  ConstellationFieldSearchRepository(this._remoteApiService);

  final RemoteApiService _remoteApiService;

  @override
  Future<ConstellationFieldSearchResult> search({
    required String query,
    required String context,
    String? cursor,
  }) async {
    final payload = await _remoteApiService
        .request(
          GFieldSearchReq(
            (b) => b.vars
              ..query = query
              ..context = context
              ..cursor = cursor,
          ),
        )
        .firstLinkResponse(label: 'FieldSearch')
        .then(
          (response) => response.dataOrThrow(label: 'FieldSearch').fieldSearch,
        )
        .onError<RemoteApiException>(
          (_, _) => throw const ConstellationFieldSearchStaleException(),
          test: (error) => error.code == _staleRevision,
        );
    final people = payload.people?.toList() ?? const [];
    final requests = payload.requests?.toList() ?? const [];
    final posts = payload.posts?.toList() ?? const [];
    return ConstellationFieldSearchResult(
      people: [
        for (final row in people)
          ConstellationFieldSearchPersonHit(
            id: row.id,
            displayName: row.displayName,
            handle: row.handle,
            reason: _reason(row.reason),
            quote: switch (row.quote) {
              null => null,
              final quote => ConstellationFieldSearchQuote(
                authorId: quote.authorId,
                source: SearchQuoteSource.fromWire(quote.source),
                text: quote.text,
                highlights: _ranges(quote.text, [
                  for (final range in quote.highlights)
                    (start: range.start, end: range.end),
                ]),
              ),
            },
          ),
      ],
      requests: [
        for (final row in requests)
          ConstellationFieldSearchRequestHit(
            id: row.id,
            authorId: row.authorId,
            title: row.title,
            status: row.status,
            hidden: row.hidden,
            lastActivityAt: DateTime.parse(row.lastActivityAt).toUtc(),
            reason: _reason(row.reason),
          ),
      ],
      posts: [
        for (final row in posts)
          ConstellationFieldSearchPostHit(
            id: row.id,
            authorId: row.authorId,
            rootExcerpt: row.rootExcerpt,
            status: row.status,
            hidden: row.hidden,
            lastActivityAt: DateTime.parse(row.lastActivityAt).toUtc(),
            expiresAt: row.expiresAt == null
                ? null
                : DateTime.parse(row.expiresAt!).toUtc(),
            reason: _reason(row.reason),
          ),
      ],
      availability: ConstellationFieldSearchAvailability.values.byName(
        payload.availability,
      ),
      emptyReason: switch (payload.emptyReason) {
        null => null,
        final reason => ConstellationFieldSearchEmptyReason.values.byName(
          reason,
        ),
      },
      nextCursor: payload.nextCursor,
    );
  }

  static const _staleRevision = 'STALE_REVISION';

  static ConstellationFieldSearchReason _reason(String wire) =>
      ConstellationFieldSearchReason.values.byName(wire);

  /// The ranges that can be drawn on [text], in order; a bad one costs only
  /// its own emphasis.
  static List<({int start, int end})> _ranges(
    String text,
    List<({int start, int end})> wire,
  ) {
    final ranges = <({int start, int end})>[];
    var from = 0;
    for (final range in wire.sortedBy((range) => range.start)) {
      if (range.start < from ||
          range.end <= range.start ||
          range.end > text.length) {
        continue;
      }
      ranges.add(range);
      from = range.end;
    }
    return ranges;
  }
}
