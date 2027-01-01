import 'package:tentura_root/domain/entity/beacon_hierarchy_owner_summary.dart';

import '../entity/constellation_field.dart';
import '../entity/gql_public/image_public_record.dart';

typedef DashboardResultCursor = ({DateTime closedAt, String beaconId});

typedef DashboardResult = ({
  String beaconId,
  String title,
  DateTime closedAt,
  String authorId,
  String authorName,
  ImagePublicRecord? authorImage,
  ConstellationAdmittedHelpers helpers,
});

typedef DashboardResultsPage = ({List<DashboardResult> results, bool hasMore});
typedef DashboardHelpersPage = ({
  List<BeaconHierarchyOwnerSummary> people,
  bool hasMore,
});

/// Live, viewer-specific results, independent of unread events and snapshots.
abstract interface class DashboardResultsPort {
  static const maxPageSize = 50;

  Future<DashboardResultsPage> results({
    required String viewerId,
    required int limit,
    DashboardResultCursor? after,
  });

  Future<DashboardHelpersPage> helpers({
    required String viewerId,
    required String beaconId,
    required String afterUserId,
  });
}
