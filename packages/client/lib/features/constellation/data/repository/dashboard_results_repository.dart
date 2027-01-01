import 'package:injectable/injectable.dart';
import 'package:tentura/data/model/image_model_v2.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';

import '../../domain/entity/dashboard_result.dart';
import '../../domain/port/dashboard_results_port.dart';
import '../gql/_g/dashboard_results.req.gql.dart';

@LazySingleton(as: DashboardResultsPort)
final class DashboardResultsRepository implements DashboardResultsPort {
  DashboardResultsRepository(this._api);
  final RemoteApiService _api;

  @override
  Future<DashboardSlice<DashboardResult>> results({
    required int limit,
    String? continuation,
  }) async {
    const label = 'DashboardResults';
    final response = await _api
        .request(
          GDashboardResultsReq((b) {
            b
              ..fetchPolicy = FetchPolicy.NoCache
              ..vars.limit = limit
              ..vars.continuation = continuation;
          }),
        )
        .firstLinkResponse(label: label);
    final page = response.dataOrThrow(label: label).dashboardResults;
    return (
      continuation: page.continuation,
      items: [
        for (final row in page.results)
          (
            beaconId: row.beaconId,
            title: row.title,
            closedAt: DateTime.parse(row.closedAt),
            author: Profile(
              id: row.authorId,
              displayName: row.authorName,
              image: row.authorImage == null
                  ? null
                  : ImageModelV2(row.authorImage!).asEntity,
            ),
            total: row.helpers.total,
            helpers: (
              continuation: row.helpers.continuation,
              items: [
                for (final person in row.helpers.people)
                  Profile(
                    id: person.id,
                    displayName: person.displayName,
                    image: person.avatarImageId == null
                        ? null
                        : ImageEntity(id: person.avatarImageId!),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
