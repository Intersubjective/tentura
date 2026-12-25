import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';

import '../../support/phone_surface.dart';

void main() {
  testWidgets(
    'compact width opens overflow entries in a bottom sheet, RU 375×667',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final l10n = lookupL10n(const Locale('ru'));
      const wide = Size(1440, 900);

      Future<void> pump({required Size size}) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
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
                      key: const Key('menu-anchor'),
                      icon: const Icon(Icons.more_vert),
                      onPressed: () async {
                        await showAnchoredPopupMenu<String>(
                          anchorContext: context,
                          sheetTitle: l10n.beaconHudOverflowMore,
                          items: [
                            PopupMenuItem<String>(
                              value: 'forward',
                              child: Text(l10n.labelForward),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pump(size: kPhoneSurface);
      await tester.tap(find.byKey(const Key('menu-anchor')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.labelForward), findsOneWidget);
      await tester.tap(find.text(l10n.labelForward));
      await tester.pumpAndSettle();

      await pump(size: wide);
      await tester.tap(find.byKey(const Key('menu-anchor')));
      await tester.pumpAndSettle();
      expect(find.byType(TenturaSheetBody), findsNothing);
      expect(find.byType(Material), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
