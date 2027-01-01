import 'package:tentura/domain/entity/profile.dart';

/// Live server pages, independent of the open projection and the event queue.
typedef DashboardSlice<T> = ({List<T> items, String? continuation});

typedef DashboardResult = ({
  String beaconId,
  String title,
  DateTime closedAt,
  Profile author,
  int total,
  DashboardSection<Profile> helpers,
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
  DashboardSection<T> update(
    List<T> rows, {
    bool loading = false,
    bool failed = false,
  }) => DashboardSection(
    items: rows,
    continuation: continuation,
    loading: loading,
    failed: failed,
  );

  DashboardSection<T> append(DashboardSlice<T> next, String Function(T) key) {
    final seen = items.map(key).toSet();
    return DashboardSection(
      items: [
        ...items,
        for (final item in next.items)
          if (seen.add(key(item))) item,
      ],
      continuation: next.continuation == continuation
          ? null
          : next.continuation,
    );
  }

  bool get visible => loading || failed || items.isNotEmpty;
}
