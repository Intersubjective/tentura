/// Testable browser-history behaviour for Field Arranging (#938 / #1062).
///
/// Web wires [FieldArrangingBrowserBackSync] to `history.pushState` / `back`;
/// VM tests use a fake port.
class FieldArrangingBrowserBackSync {
  FieldArrangingBrowserBackSync({
    required this._pushState,
    required this._back,
    required this._replaceState,
  });

  final void Function() _pushState;
  final void Function() _back;
  final void Function() _replaceState;

  void Function()? _onPop;
  var _sentinelPushed = false;
  var _suppressNextPop = false;
  var _dropWithoutTraverseOnRelease = false;

  int backInvocationCount = 0;
  int replaceStateInvocationCount = 0;

  bool get sentinelPushed => _sentinelPushed;

  bool _yieldedToModal = false;
  bool get yieldedToModal => _yieldedToModal;

  /// Returns whether this pop only exits the local editing mode, so the
  /// browser adapter can keep it from reaching the application router.
  bool onPopState() {
    _yieldedToModal = false;
    if (_suppressNextPop) {
      _suppressNextPop = false;
      return true;
    }
    if (_sentinelPushed) {
      _sentinelPushed = false;
      // The traversal spent the entry even when a modal owns the pop.
      // Let the router close it; Field will re-arm when current again.
      final dismiss = _onPop;
      if (dismiss == null) {
        _yieldedToModal = true;
        return false;
      }
      dismiss();
      return true;
    }
    return false;
  }

  void onExitForNavigation() {
    _dropWithoutTraverseOnRelease = true;
  }

  void sync({
    required bool arranging,
    required void Function()? onPopWhileArranging,
  }) {
    _onPop = onPopWhileArranging;
    if (!arranging || _onPop != null) _yieldedToModal = false;
    if (arranging) {
      if (!_sentinelPushed && _onPop != null) {
        _pushState();
        _sentinelPushed = true;
      }
      return;
    }
    if (!_sentinelPushed) {
      return;
    }
    if (_dropWithoutTraverseOnRelease) {
      _dropWithoutTraverseOnRelease = false;
      _replaceState();
      replaceStateInvocationCount++;
      _sentinelPushed = false;
      return;
    }
    _suppressNextPop = true;
    _back();
    backInvocationCount++;
    _sentinelPushed = false;
  }

  void tearDown() {
    _onPop = null;
    _yieldedToModal = false;
    _sentinelPushed = false;
    _suppressNextPop = false;
    _dropWithoutTraverseOnRelease = false;
    backInvocationCount = 0;
    replaceStateInvocationCount = 0;
  }
}
