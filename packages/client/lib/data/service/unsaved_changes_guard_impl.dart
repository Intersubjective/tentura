import 'package:injectable/injectable.dart';

import 'package:tentura/domain/port/unsaved_changes_guard_port.dart';

import 'unsaved_changes_guard.dart';

@Singleton(as: UnsavedChangesGuardPort)
class UnsavedChangesGuard
    implements UnsavedChangesGuardPort, DraftRouteLeaveGuard {
  final _draftSaves = <Object, Future<void> Function()>{};
  Future<void>? _saving;

  @override
  void setDraftRouteSave(Object owner, Future<void> Function()? save) {
    if (save == null) {
      _draftSaves.remove(owner);
    } else {
      _draftSaves[owner] = save;
    }
  }

  @override
  Future<void>? saveBeforeDraftRouteLeave() {
    final saving = _saving;
    if (saving != null) return saving;
    if (_draftSaves.isEmpty) return null;
    final save = Future.wait(_draftSaves.values.toList().map((save) => save()));
    final pending = save.whenComplete(() => _saving = null);
    _saving = pending;
    return pending;
  }

  @override
  void setDirty(Object owner, bool dirty) =>
      unsavedChangesGuardSetDirty(owner, dirty);

  @override
  void resetForTest() {
    _draftSaves.clear();
    unsavedChangesGuardResetForTest();
  }
}
