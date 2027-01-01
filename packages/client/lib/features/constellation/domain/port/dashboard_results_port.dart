import 'package:tentura/domain/entity/profile.dart';

import '../entity/dashboard_result.dart';

abstract interface class DashboardResultsPort {
  /// Null means the result itself is no longer available.
  Future<DashboardSlice<Profile>?> helpers(
    String beaconId,
    String continuation,
  );

  Future<DashboardSlice<DashboardResult>> results({
    required int limit,
    String? continuation,
  });
}
