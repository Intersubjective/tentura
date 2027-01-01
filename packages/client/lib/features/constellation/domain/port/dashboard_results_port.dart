import '../entity/dashboard_result.dart';

abstract interface class DashboardResultsPort {
  Future<DashboardSlice<DashboardResult>> results({
    required int limit,
    String? continuation,
  });
}
