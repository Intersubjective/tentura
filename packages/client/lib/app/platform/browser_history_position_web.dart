import 'dart:js_interop';

import 'package:web/web.dart' as web;

const _menuEntry = 'tenturaMenuEntry';
const _beforeMenu = 'before';
const _withMenu = 'with';

/// The engine's entry number and whether this entry is the Back target for
/// an overflow menu opened on the first app page.
({int position, bool beforeMenu})? browserHistoryPosition() => switch (web
    .window
    .history
    .state
    .dartify()) {
  {'serialCount': final num position} && final Map<Object?, Object?> state => (
    position: position.toInt(),
    beforeMenu: state[_menuEntry] == _beforeMenu,
  ),
  _ => null,
};

/// On the first app page the preceding entry can be another document, so it
/// cannot deliver a popstate to Flutter. Give Back a same-document target.
void ensureBrowserMenuBackEntry() {
  final history = web.window.history;
  if (history.state.dartify()
      case final Map<Object?, Object?> state && {'serialCount': 0}
      when state[_menuEntry] != _withMenu) {
    // Copy Flutter's state and serial number: this is an overlay, not a page.
    // Mark both entries so opening another menu here does not push again.
    history
      ..replaceState({...state, _menuEntry: _beforeMenu}.jsify(), '')
      ..pushState({...state, _menuEntry: _withMenu}.jsify(), '');
  }
}

void browserHistoryGo(int delta) => web.window.history.go(delta);
