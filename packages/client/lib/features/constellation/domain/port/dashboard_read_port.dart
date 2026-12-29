/// Device-local discovery only. Independent of discussion and Activity reads.
abstract interface class DashboardReadPort {
  Future<Set<String>> read(String viewerId);
  Future<void> update(String viewerId, Set<String> ids, {required bool read});
}
