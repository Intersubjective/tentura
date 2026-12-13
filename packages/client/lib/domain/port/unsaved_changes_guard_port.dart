/// Browser «Leave site?» guard for editors with unpersisted work (#1059).
// ignore: one_member_abstracts -- injectable boundary with a test reset hook
abstract class UnsavedChangesGuardPort {
  void setDirty(Object owner, bool dirty);

  /// Clears all owners; for widget/integration test teardown only.
  void resetForTest();
}

/// Draft editors can save before a browser history transition removes them.
abstract interface class DraftRouteLeaveGuard {
  void setDraftRouteSave(Object owner, Future<void> Function()? save);

  /// Null when the transition has no pending draft write to wait for.
  Future<void>? saveBeforeDraftRouteLeave();
}
