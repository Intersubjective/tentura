import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'package:tentura/ui/navigation/home_tab.dart';

/// Updates compact Home chrome on slot changes and nested navigator pops.
/// Field uses [HomeBottomSlot] for compact group actions only; wide group
/// actions belong to the map's top chrome.
///
/// `StackRouter.onPopPage` rebuilds the URL only for active route matches.
/// A detail whose match drifted from `urlState` (query/child updates) can
/// pop without notifying history, leaving `bottomNavigationBar: null` stuck.
/// Browser back restores chrome via [RouterDelegate.setNewRoutePath]; in-app
/// back does not.
///
/// Only pop/remove are observed: push already updates the URL (history
/// notifies), and reacting to didPush mid-build can schedule a rebuild loop.
class HomeShellChromeListenable extends ChangeNotifier {
  void tick() => notifyListeners();

  late final slot = HomeBottomSlot._(_bottomChanged);

  void _bottomChanged() {
    final binding = SchedulerBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      binding.addPostFrameCallback((_) {
        if (hasListeners) tick();
      });
    } else {
      tick();
    }
  }
}

/// Page-facing API; Home alone listens for chrome changes.
class HomeBottomSlot {
  HomeBottomSlot._(this._bottomChanged);

  final VoidCallback _bottomChanged;

  // One branch owns the compact slot. A departing page cannot withdraw a
  // replacement page's actions, even during an account change in one frame.
  ({HomeTab tab, Widget actions})? _bottom;

  Widget? bottomFor(HomeTab? tab) =>
      _bottom?.tab == tab ? _bottom?.actions : null;

  void showBottom(HomeTab tab, Widget actions) {
    _bottom = (tab: tab, actions: actions);
    _bottomChanged();
  }

  void removeBottom(Widget actions) {
    if (!identical(_bottom?.actions, actions)) return;
    _bottom = null;
    _bottomChanged();
  }
}

/// Inherited by tab-branch [Navigator]s via AutoRoute's observer inheritance.
class HomeShellNavObserver extends NavigatorObserver {
  HomeShellNavObserver(this._chrome);

  final HomeShellChromeListenable _chrome;
  var _tickScheduled = false;

  /// Observer callbacks can run mid-build. Defer so [ListenableBuilder] is
  /// not marked dirty during build.
  void _bump() {
    if (_tickScheduled) return;
    _tickScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _tickScheduled = false;
      _chrome.tick();
    });
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _bump();

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _bump();
}
