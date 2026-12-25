import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Index of the current history entry as Flutter's engine numbers them, or
/// null for an entry it has not numbered.
int? browserHistoryPosition() => switch (web.window.history.state.dartify()) {
  {'serialCount': final num position} => position.toInt(),
  _ => null,
};

void browserHistoryGo(int delta) => web.window.history.go(delta);
