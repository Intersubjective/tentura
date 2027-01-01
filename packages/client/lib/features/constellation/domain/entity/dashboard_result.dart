import 'package:tentura/domain/entity/profile.dart';

/// Live server pages, independent of the open projection and the event queue.
typedef DashboardSlice<T> = ({List<T> items, String? continuation});

typedef DashboardResult = ({
  String beaconId,
  String title,
  DateTime closedAt,
  Profile author,
  int total,
  DashboardSlice<Profile> helpers,
});

final class DashboardSection<T> {
  const DashboardSection({
    this.items = const [],
    this.continuation,
    this.loading = false,
    this.failed = false,
  });
  final List<T> items;
  final String? continuation;
  final bool loading;
  final bool failed;
  bool get visible => loading || failed || items.isNotEmpty;
}
