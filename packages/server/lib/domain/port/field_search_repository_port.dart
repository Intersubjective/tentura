import 'package:tentura_server/domain/entity/field_search_result.dart';
import 'package:tentura_server/domain/policy/search_rank_policy.dart';

typedef FieldSearchPersonMatch = ({
  FieldSearchPerson item,
  SearchMatchReason reason,

  /// Null when only the name or handle matched.
  SearchQuote? quote,
});

typedef FieldSearchMatch<T> = ({T item, SearchMatchReason reason});

/// One page of matches, best first within each group, and what is known of the
/// other pages.
typedef FieldSearchMatches = ({
  List<FieldSearchPersonMatch> people,
  List<FieldSearchMatch<FieldSearchRequestHit>> requests,
  List<FieldSearchMatch<FieldSearchPostHit>> posts,

  /// Identifies every match on every page, with its quote, in order.
  List<String> order,
  bool hasMore,
});

const FieldSearchMatches emptyFieldSearchMatches = (
  people: [],
  requests: [],
  posts: [],
  order: [],
  hasMore: false,
);

/// Why a search found nothing, from what the viewer may see alone.
enum FieldSearchEmptyReason { noVisiblePeople, noVisibleStatements, noMatches }

abstract class FieldSearchRepositoryPort {
  /// Matches that [viewerId] may see, from one snapshot: at most [limit] in each
  /// group after skipping [offset]. [words] are the normalized words of
  /// [query]. Without a [queryVector] only wording counts.
  Future<FieldSearchMatches> search({
    required String viewerId,
    required String context,
    required String query,
    required List<String> words,
    required int offset,
    required int limit,
    List<double>? queryVector,
  });

  /// The people of [search] to whom [viewerId] could still forward the Request
  /// [beaconId]: at most [limit], chosen among those alone.
  Future<List<FieldSearchPersonMatch>> recipients({
    required String viewerId,
    required String beaconId,
    required String context,
    required String query,
    required List<String> words,
    required int limit,
    List<double>? queryVector,
  });

  Future<FieldSearchEmptyReason> emptyReason({
    required String viewerId,
    required String context,
  });
}
