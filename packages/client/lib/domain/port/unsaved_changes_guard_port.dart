/// Browser «Leave site?» guard for editors with unpersisted work (#1059).
// ignore: one_member_abstracts -- injectable boundary with a test reset hook
abstract class UnsavedChangesGuardPort {
  void setDirty(Object owner, bool dirty);

  /// Clears all owners; for widget/integration test teardown only.
  void resetForTest();
}

/// Draft editors decide whether a browser history transition may remove them.
abstract interface class DraftRouteLeaveGuard {
  /// [save] returns true if the editor can leave after saving or discarding.
  void setDraftRouteSave(Object owner, Future<bool> Function()? save);

  /// Null when no draft editor needs to decide. Otherwise resolves to whether
  /// the transition can proceed.
  Future<bool>? saveBeforeDraftRouteLeave();
}
