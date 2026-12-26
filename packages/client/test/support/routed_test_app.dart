import 'package:flutter/material.dart';

/// [MaterialApp] that hosts [home] through a [Router] instead of `home:`.
///
/// On the web, a `home:` app switches the engine to single-entry browser
/// history, which fails in a browser run that also drives the real app's
/// multi-entry router. A router that reports no route information leaves the
/// browser history alone.
MaterialApp routedTestApp({
  required Widget home,
  required ThemeData theme,
  required Iterable<LocalizationsDelegate<dynamic>> localizationsDelegates,
  required Iterable<Locale> supportedLocales,
  Locale? locale,
  Map<ShortcutActivator, Intent>? shortcuts,
  GlobalKey<ScaffoldMessengerState>? scaffoldMessengerKey,
}) => MaterialApp.router(
  locale: locale,
  theme: theme,
  localizationsDelegates: localizationsDelegates,
  supportedLocales: supportedLocales,
  shortcuts: shortcuts,
  scaffoldMessengerKey: scaffoldMessengerKey,
  routerConfig: RouterConfig(
    routerDelegate: _SinglePageDelegate(home),
    // Nested routers need a parent dispatcher, as under a `home:` app.
    backButtonDispatcher: RootBackButtonDispatcher(),
  ),
);

class _SinglePageDelegate extends RouterDelegate<Object>
    with ChangeNotifier, PopNavigatorRouterDelegateMixin<Object> {
  _SinglePageDelegate(this.home);

  final Widget home;

  // Stable across pumps, so re-pumping the app keeps the navigator's state.
  @override
  GlobalKey<NavigatorState> get navigatorKey =>
      const GlobalObjectKey<NavigatorState>(_SinglePageDelegate);

  @override
  Widget build(BuildContext context) => Navigator(
    key: navigatorKey,
    pages: [MaterialPage<void>(child: home)],
    onDidRemovePage: (_) {},
  );

  @override
  Future<void> setNewRoutePath(Object configuration) async {}
}
