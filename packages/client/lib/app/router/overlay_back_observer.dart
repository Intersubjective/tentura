import 'package:auto_route/auto_route.dart';
import 'package:flutter/widgets.dart';

import 'package:tentura/app/platform/browser_history_position.dart';
import 'package:tentura/design_system/components/tentura_menu_anchor.dart';

/// Makes Back close the topmost menu or sheet instead of leaving the page
/// (#1591, #1595).
///
/// Must observe the binding before the [Router] does, so that a handled Back
/// never reaches it. The browser has already traversed by then, so the
/// traversal is undone when the previous entry is an app page. A menu on
/// the first app page uses a same-URL Back target instead.
class OverlayBackObserver with WidgetsBindingObserver {
  OverlayBackObserver(this._router);

  final RootStackRouter _router;

  var _attached = false;
  var _disposed = false;
  var _restoring = false;

  /// History entry the app is on; tells Back from Forward and a typed address.
  int? _position;

  void attach() {
    if (_attached) return;
    _attached = true;
    WidgetsBinding.instance
      ..addObserver(this)
      // Every pushed entry and every newly opened overlay schedules a frame.
      ..addPersistentFrameCallback((_) {
        if (_disposed || _restoring) return;
        _position = browserHistoryPosition()?.position ?? _position;
      });
  }

  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
  }

  /// System Back. Routed menus and sheets already close on it.
  @override
  Future<bool> didPopRoute() async => TenturaOpenMenus.closeTopmost();

  /// Browser Back.
  @override
  Future<bool> didPushRouteInformation(RouteInformation _) async {
    if (_restoring) {
      _restoring = false;
      return true;
    }
    final from = _position;
    final entry = browserHistoryPosition();
    final to = entry?.position;
    _position = to ?? from;
    if (entry?.beforeMenu == true && from == to) {
      // Consume the same-URL entry on Back. If the menu was dismissed in
      // another way, continue to the real predecessor without an extra stop.
      if (!_closeTopOverlay()) browserHistoryGo(-1);
      return true;
    }
    if (from == null || to == null || to >= from || !_closeTopOverlay()) {
      return false;
    }
    _position = from;
    _restoring = true;
    browserHistoryGo(from - to);
    return true;
  }

  bool _closeTopOverlay() {
    if (TenturaOpenMenus.closeTopmost()) return true;
    // Stops at the router whose navigator holds a route that is not a page.
    final router = _router.topMostRouter();
    final navigator = router is StackRouter
        ? router.navigatorKey.currentState
        : null;
    Route<Object?>? top;
    navigator?.popUntil((route) {
      top = route;
      return true;
    });
    final overlay = top;
    if (overlay is! PopupRoute) return false;
    // A dialog with an address of its own is a history entry: Back leaves it
    // like a page, unless it has something to ask first.
    if (overlay.settings is Page &&
        overlay.popDisposition != RoutePopDisposition.doNotPop) {
      return false;
    }
    // maybePop, so a dirty sheet can ask before it is discarded.
    navigator!.maybePop();
    return true;
  }
}
