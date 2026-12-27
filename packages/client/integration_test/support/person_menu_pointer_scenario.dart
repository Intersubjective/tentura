import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/people_tags/ui/widget/person_menu.dart';
import 'package:tentura/ui/l10n/l10n.dart';

void testPersonMenuPointerGestures() {
  for (final longPress in [false, true]) {
    final label = longPress ? 'long-press' : 'right-click';
    testWidgets('a person row $label opens its menu at the global pointer', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var profileOpens = 0;
      const rowKey = Key('person-row');
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Stack(
              children: [
                Positioned(
                  left: 80,
                  top: 100,
                  width: 680,
                  height: 480,
                  child: Navigator(
                    onGenerateRoute: (_) => MaterialPageRoute<void>(
                      builder: (_) => Align(
                        alignment: Alignment.topLeft,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 176),
                          child: PersonMenuGestures(
                            enabled: true,
                            personId: 'ana',
                            leading: [
                              PopupMenuItem<void>(
                                onTap: () => profileOpens++,
                                child: const Text('Profile'),
                              ),
                            ],
                            child: const SizedBox(
                              key: rowKey,
                              width: 240,
                              height: 48,
                              child: ColoredBox(
                                color: Colors.white,
                                child: Center(child: Text('Ana')),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final row = find.byKey(rowKey);
      final pointer = tester.getCenter(row);
      expect(pointer, const Offset(200, 300));
      if (longPress) {
        await tester.longPressAt(pointer);
      } else {
        await tester.tapAt(
          pointer,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
      }
      await tester.pumpAndSettle();

      final profile = find.text('Profile');
      expect(profile, findsOneWidget);
      final menu = find
          .ancestor(
            of: profile,
            matching: find.byType(Material),
          )
          .first;
      final menuOrigin = tester.getTopLeft(menu);
      expect(
        find.text(lookupL10n(const Locale('en')).peopleTagsAddToTag),
        findsOneWidget,
      );
      await tester.tap(profile);
      await tester.pumpAndSettle();
      expect(profileOpens, 1);
      expect(profile, findsNothing);
      expect(
        (menuOrigin - pointer).distance,
        lessThan(1),
        reason:
            'The menu should start at $pointer in global coordinates. '
            'Its actual top-left was $menuOrigin.',
      );
    });
  }
}
