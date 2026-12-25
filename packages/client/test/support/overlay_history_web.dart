import 'dart:async';
import 'dart:ui_web' as ui_web;

import 'package:web/web.dart' as web;

/// Flutter's browser widget runner otherwise uses an in-memory URL strategy.
void Function() useBrowserHistory(String initialPath) {
  final original = browserAddress();
  final originalState = web.window.history.state;
  final originalStrategy = ui_web.debugDefaultUrlStrategyOverride;
  final originalEnvironment = ui_web.TestEnvironment.instance;
  // The widget-test environment drops the router's address updates.
  ui_web.TestEnvironment.setUp(
    const ui_web.TestEnvironment(
      forceTestFonts: true,
      disableFontFallbacks: true,
      keepSemanticsDisabledOnUpdate: true,
    ),
  );
  ui_web.debugDefaultUrlStrategyOverride = const ui_web.HashUrlStrategy();
  web.window.history.replaceState(null, '', '#$initialPath');
  return () {
    ui_web.debugDefaultUrlStrategyOverride = originalStrategy;
    ui_web.TestEnvironment.setUp(originalEnvironment);
    web.window.history.replaceState(originalState, '', original);
  };
}

String browserAddress() => web.window.location.href;

Future<void> traverseBrowserBack() async {
  final popped = web.window.onPopState.first.timeout(
    const Duration(seconds: 5),
  );
  web.window.history.back();
  await popped;
}
