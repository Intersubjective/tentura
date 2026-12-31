import 'package:injectable/injectable.dart';
import 'package:tentura/data/service/remote_api_client/fetch_cancellation_link.dart';
import 'package:tentura/data/service/remote_api_service.dart';

import '../../domain/entity/constellation_anchor_projection.dart';
import '../../domain/entity/constellation_field.dart';
import '../../domain/port/constellation_repository_port.dart';
import '../gql/_g/constellation_anchors_fetch.req.gql.dart';
import '../gql/_g/constellation_field_fetch.req.gql.dart';
import '../model/constellation_field_mapper.dart';

@LazySingleton(
  as: ConstellationRepositoryPort,
  env: [Environment.dev, Environment.prod],
  order: 1,
)
final class ConstellationRepository
    implements ConstellationRepositoryPort, ConstellationFreshReadPort {
  ConstellationRepository(this._remoteApiService);

  final RemoteApiService _remoteApiService;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) {
    if (projection == ConstellationProjection.anchors) {
      return _remoteApiService
          .request(
            GConstellationAnchorsFetchReq((b) {
              b.vars
                ..showClosed = membershipFilters.showClosed
                ..participatedOnly = membershipFilters.participatedOnly;
            }),
          )
          .firstWhere((response) => response.dataSource == DataSource.Link)
          .then(
            (response) => mapConstellationFieldFromAnchorsFetch(
              response
                  .dataOrThrow(label: 'ConstellationAnchorsFetch')
                  .constellationField,
            ),
          );
    }

    return _fetchFull(membershipFilters, projection);
  }

  @override
  Future<ConstellationField> fetchFresh() => _fetchFull(
    ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection.full,
    fresh: true,
  );

  Future<ConstellationField> _fetchFull(
    ConstellationFieldMembershipFilters membershipFilters,
    ConstellationProjection projection, {
    bool fresh = false,
  }) => _remoteApiService
      .request(
        GConstellationFieldFetchReq((b) {
          if (fresh) b.context = SeparateRead.context();
          b.vars
            ..showClosed = membershipFilters.showClosed
            ..participatedOnly = membershipFilters.participatedOnly
            ..projection = projectionToWire(projection);
        }),
      )
      // Ferry reports decoding failures without a link data source.
      .firstWhere(
        (response) =>
            response.dataSource == DataSource.Link || response.hasErrors,
      )
      .then(
        (response) => mapConstellationFieldFromFieldFetch(
          response
              .dataOrThrow(label: 'ConstellationFieldFetch')
              .constellationField,
        ),
      );
}
