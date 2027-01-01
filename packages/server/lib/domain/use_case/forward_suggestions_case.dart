import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/policy/beacon_kind_policy.dart';
import 'package:tentura_server/domain/policy/request_query_policy.dart';
import 'package:tentura_server/domain/port/beacon_access_guard.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/use_case/field_search_case.dart';

/// Suggests to whom a Request could be forwarded, from what is said about the
/// people whom the viewer sees. It never forwards anything.
@injectable
final class ForwardSuggestionsCase {
  const ForwardSuggestionsCase(this._guard, this._beacons, this._search);

  final BeaconAccessGuard _guard;
  final BeaconRepositoryPort _beacons;
  final FieldSearchCase _search;

  /// Searches the saved text of the Request unless [typedQuery] has any text.
  /// Returns what was searched along with the people.
  Future<({String query, FieldSearchRecipients found})> suggest({
    required String viewerId,
    required String beaconId,
    required String context,
    String? typedQuery,
  }) async {
    // The refusal is the same for a hidden and for an unknown Request.
    if (!await _guard.canReadContent(beaconId: beaconId, viewerId: viewerId)) {
      throw const UnauthorizedException(
        description: 'Viewer cannot read request content',
      );
    }
    final beacon = await _beacons.getBeaconById(beaconId: beaconId);
    BeaconKindPolicy.requireRequest(beacon);
    final automatic = typedQuery == null || typedQuery.trim().isEmpty;
    final query = automatic
        ? requestSearchQuery(
            title: beacon.title,
            description: beacon.description,
          )
        : typedQuery;
    // A descriptive title states the need; logistics in the description can
    // otherwise move the embedding towards a location or a date. Keep the
    // full lexical query, including when semantic search is unavailable.
    final title = automatic
        ? requestSearchQuery(title: beacon.title, description: '')
        : '';
    return (
      query: query,
      found: await _search.recipients(
        viewerId: viewerId,
        beaconId: beaconId,
        query: query,
        meaningQuery: title.split(' ').length >= 4 ? title : query,
        context: context,
      ),
    );
  }
}
