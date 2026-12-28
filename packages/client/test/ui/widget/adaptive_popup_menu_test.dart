// Row and overflow menus: a bottom sheet on phones, an anchored popup on wide
// screens, from the same entries (#1591).
import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';

import '../../support/phone_surface.dart';

const _anchor = Key('menu-anchor');
const _forward = Key('menu-forward');
const _wide = Size(1440, 900);

void main() {
  final l10n = lookupL10n(const Locale('ru'));

  Future<void> pump(
    WidgetTester tester, {
    required Size size,
    required void Function(BuildContext context) open,
  }) async {
    // The view, not only the surface: the width class comes from MediaQuery.
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        locale: const Locale('ru'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: Align(
              alignment: AlignmentDirectional.topEnd,
              child: Builder(
                builder: (context) => IconButton(
                  key: _anchor,
                  icon: const Icon(Icons.more_vert),
                  onPressed: () => open(context),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(_anchor));
    await tester.pumpAndSettle();
  }

  for (final (size, sheet) in [(kPhoneSurface, true), (_wide, false)]) {
    testWidgets(
      '${size.width.toInt()}×${size.height.toInt()} RU: the entries open as '
      '${sheet ? 'a sheet' : 'an anchored popup'}, and the value comes back',
      (tester) async {
        String? chosen;
        await pump(
          tester,
          size: size,
          open: (context) async {
            chosen = await showAnchoredPopupMenu<String>(
              anchorContext: context,
              sheetTitle: l10n.beaconHudOverflowMore,
              items: [
                PopupMenuItem(
                  key: _forward,
                  value: 'forward',
                  child: Text(l10n.labelForward),
                ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'delete',
                  enabled: false,
                  child: Text(l10n.buttonDelete),
                ),
              ],
            );
          },
        );

        expect(
          find.byType(TenturaSheetBody),
          sheet ? findsOneWidget : findsNothing,
        );
        expect(
          find.text(l10n.beaconHudOverflowMore),
          sheet ? findsOneWidget : findsNothing,
        );
        final entry = tester.getRect(find.text(l10n.labelForward));
        if (sheet) {
          // One gutter, not the sheet's and the row's on top of each other.
          expect(entry.left, closeTo(16, .5));
        }

        await tester.tap(find.text(l10n.buttonDelete));
        await tester.pumpAndSettle();
        expect(chosen, isNull, reason: 'A disabled entry does nothing');
        expect(find.byKey(_forward), findsOneWidget);

        await tester.tap(find.byKey(_forward));
        await tester.pumpAndSettle();
        expect(chosen, 'forward');
        expect(find.byKey(_forward), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'a navigating sheet entry pushes only after the menu sheet pops',
    (tester) async {
      final navLog = <String>[];
      final observer = _MenuNavObserver(navLog);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = kPhoneSurface;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          locale: const Locale('ru'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          navigatorObservers: [observer],
          home: TenturaResponsiveScope(
            child: Scaffold(
              body: Builder(
                builder: (context) => IconButton(
                  key: _anchor,
                  icon: const Icon(Icons.more_vert),
                  onPressed: () => unawaited(
                    showAnchoredPopupMenu<void>(
                      anchorContext: context,
                      items: [
                        PopupMenuItem(
                          onTap: () => unawaited(
                            Navigator.of(context).push<void>(
                              MaterialPageRoute<void>(
                                settings: const RouteSettings(name: 'next'),
                                builder: (_) => const Scaffold(
                                  body: Center(child: Text('next page')),
                                ),
                              ),
                            ),
                          ),
                          child: Text(l10n.profile),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(_anchor));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.profile));
      await tester.pumpAndSettle();
      expect(navLog, ['menu-pop', 'page-push']);
      expect(find.text('next page'), findsOneWidget);
      expect(find.byType(TenturaSheetBody), findsNothing);
    },
  );

  testWidgets(
    'an entry that opens a sheet leaves that sheet open, RU 375×667',
    (tester) async {
      await pump(
        tester,
        size: kPhoneSurface,
        open: (context) => unawaited(
          showAnchoredPopupMenu<void>(
            anchorContext: context,
            items: [
              PopupMenuItem(
                onTap: () => unawaited(
                  showTenturaAdaptiveSheet<void>(
                    context: context,
                    builder: (_) => const Text('next sheet'),
                  ),
                ),
                child: Text(l10n.labelForward),
              ),
            ],
          ),
        ),
      );

      await tester.tap(find.text(l10n.labelForward));
      await tester.pumpAndSettle();
      expect(find.text('next sheet'), findsOneWidget);
      expect(find.text(l10n.labelForward), findsNothing);
    },
  );

  for (final (kind, sheet) in [
    (PointerDeviceKind.touch, true),
    (PointerDeviceKind.mouse, false),
    (null, false),
  ]) {
    testWidgets(
      'a pointer menu from ${kind?.name ?? 'an unnamed pointer'} on a phone '
      'is ${sheet ? 'a sheet' : 'a popup'}',
      (tester) async {
        await pump(
          tester,
          size: kPhoneSurface,
          open: (context) => unawaited(
            showPointerPopupMenu<void>(
              context: context,
              globalPosition: const Offset(40, 80),
              pointerDeviceKind: kind,
              items: [PopupMenuItem(child: Text(l10n.labelForward))],
            ),
          ),
        );
        expect(find.text(l10n.labelForward), findsOneWidget);
        expect(
          find.byType(TenturaSheetBody),
          sheet ? findsOneWidget : findsNothing,
        );
      },
    );
  }
}

final class _MenuNavObserver extends NavigatorObserver {
  _MenuNavObserver(this._log);

  final List<String> _log;

  @override
  void didPop(Route route, Route? previousRoute) {
    if (route is PopupRoute) _log.add('menu-pop');
    super.didPop(route, previousRoute);
  }

  @override
  void didPush(Route route, Route? previousRoute) {
    if (route.settings.name == 'next') _log.add('page-push');
    super.didPush(route, previousRoute);
  }
}
