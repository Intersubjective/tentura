import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';

import 'package:tentura_server/consts/semantic_index_consts.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/field_search_repository_port.dart';
import 'package:tentura_server/domain/port/query_encoder_port.dart';
import 'package:tentura_server/domain/port/semantic_search_status_port.dart';
import 'package:tentura_server/domain/use_case/field_visibility_case.dart';
import 'package:tentura_server/env.dart';

/// The most rows of each group on one page.
const kFieldSearchPageSize = 20;

typedef FieldSearchPage = ({
  FieldSearchMatches matches,
  SemanticSearchState availability,

  /// Null when any group has a match.
  FieldSearchEmptyReason? emptyReason,
  String? nextCursor,
});

typedef FieldSearchRecipients = ({
  List<FieldSearchPersonMatch> people,
  SemanticSearchState availability,
});

typedef _Meaning = ({SemanticSearchState availability, List<double>? vector});

/// Searches people, Requests and Posts by wording and, when the encoder
/// answers in time, by meaning.
@injectable
final class FieldSearchCase {
  const FieldSearchCase(
    this._repository,
    this._encoder,
    this._status,
    this._env,
  );

  static final _log = Logger('FieldSearchCase');

  final FieldSearchRepositoryPort _repository;
  final QueryEncoderPort _encoder;
  final SemanticSearchStatusPort _status;
  final Env _env;

  /// The best [limit] matches of each group, or those that follow [cursor].
  Future<FieldSearchPage> search({
    required String viewerId,
    required String query,
    required String context,
    String? cursor,
    int limit = kFieldSearchPageSize,
  }) async {
    final scope = _digest([viewerId, context, query]);
    final position = cursor == null ? null : _parse(cursor, scope);
    final words = FieldVisibilityCase.queryWords(query);
    // Before the database, so that no connection waits for the encoder.
    final meaning = await _meaning(words.isEmpty ? null : query);
    final offset = position?.offset ?? 0;
    final matches = words.isEmpty
        ? emptyFieldSearchMatches
        : await _repository.search(
            viewerId: viewerId,
            context: context,
            query: query,
            words: words,
            offset: offset,
            limit: limit,
            queryVector: meaning.vector,
          );
    // Covers the viewer's own matches on all pages and nothing else, so a
    // change that they may not see cannot be noticed.
    final revision = _digest(matches.order);
    if (position != null && position.revision != revision) {
      throw const FieldSearchStaleException();
    }
    return (
      matches: matches,
      availability: meaning.availability,
      emptyReason: matches.order.isEmpty
          ? await _repository.emptyReason(viewerId: viewerId, context: context)
          : null,
      nextCursor: matches.hasMore ? '${offset + limit}.$scope.$revision' : null,
    );
  }

  /// The best people of [search] to whom [viewerId] could still forward the
  /// Request [beaconId]. The caller has checked that they may read it.
  Future<FieldSearchRecipients> recipients({
    required String viewerId,
    required String beaconId,
    required String query,
    required String context,
    String? meaningQuery,
  }) async {
    final words = FieldVisibilityCase.queryWords(query);
    final meaning = await _meaning(
      words.isEmpty ? null : meaningQuery ?? query,
    );
    return (
      people: words.isEmpty
          ? const <FieldSearchPersonMatch>[]
          : await _repository.recipients(
              viewerId: viewerId,
              beaconId: beaconId,
              context: context,
              query: query,
              words: words,
              limit: kFieldSearchPageSize,
              queryVector: meaning.vector,
            ),
      availability: meaning.availability,
    );
  }

  /// The status alone when there is no [query] to encode.
  Future<_Meaning> _meaning(String? query) async {
    Future<_Meaning> ask() async {
      final state = await _status.status();
      if (query == null || state != SemanticSearchState.ready) {
        return (availability: state, vector: null);
      }
      // Give bare Latin word pairs a help-seeking context, inside the
      // native query prompt. Leave full sentences, other scripts and the
      // original lexical query alone (see semantic-cutoff.md).
      final text = RegExp(r'^[a-zA-Z]+ [a-zA-Z]+$').hasMatch(query)
          ? 'Can you help me with a $query?'
          : query;
      return switch (await _encoder.encode(text)) {
        QueryEncoded(:final vector) when vector.length == kEncoderDimension => (
          availability: state,
          vector: vector,
        ),
        // A vector of another length cannot be compared with the stored ones.
        QueryEncoded() || QueryEncodingUnavailable() => _degraded,
      };
    }

    try {
      return await ask().timeout(_env.semanticSearchTimeout);
    } on Object catch (error) {
      // Whatever ails the encoder, the wording still finds its matches. The
      // error may quote the query, so only its type is logged.
      _log.warning('Query encoding failed: ${error.runtimeType}');
      return _degraded;
    }
  }

  static const _Meaning _degraded = (
    availability: SemanticSearchState.degraded,
    vector: null,
  );

  static String _digest(Object value) =>
      '${sha256.convert(utf8.encode(jsonEncode(value)))}';

  /// A cursor needs no signature: a forged one can only skip the caller's rows.
  static ({int offset, String revision}) _parse(String cursor, String scope) {
    if (cursor.split('.') case [
      final start,
      final issuedFor,
      final revision,
    ] when issuedFor == scope) {
      final offset = int.tryParse(start);
      if (offset != null && offset > 0) {
        return (offset: offset, revision: revision);
      }
    }
    throw const IdWrongException(description: 'Invalid cursor');
  }
}
