import 'package:injectable/injectable.dart';

import 'package:tentura/domain/port/unsaved_changes_guard_port.dart';

import 'unsaved_changes_guard.dart';

@Singleton(as: UnsavedChangesGuardPort)
class UnsavedChangesGuard
    implements UnsavedChangesGuardPort, DraftRouteLeaveGuard {
  final _draftSaves = <Object, Future<bool> Function()>{};
  Future<bool>? _saving;

  @override
  void setDraftRouteSave(Object owner, Future<bool> Function()? save) {
    if (save == null) {
      _draftSaves.remove(owner);
    } else {
      _draftSaves[owner] = save;
    }
  }

  @override
  Future<bool>? saveBeforeDraftRouteLeave() {
    final saving = _saving;
    if (saving != null) return saving;
    if (_draftSaves.isEmpty) return null;
    final save = Future.wait(_draftSaves.values.toList().map((save) => save()));
    final pending = save
        .then((saved) => saved.every((canLeave) => canLeave))
        .whenComplete(() => _saving = null);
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
