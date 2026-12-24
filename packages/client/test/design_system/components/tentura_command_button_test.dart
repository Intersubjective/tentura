import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';

void main() {
  group('Component styling', () {
    testWidgets(
      'command button aligns its icon and label with themed buttons',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        await tester.pumpWidget(
          MaterialApp(
            theme: TenturaTheme.light(),
            locale: const Locale('ru'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Scaffold(
              body: Center(
                child: TenturaCommandButton(
                  label: 'Добавить',
                  icon: const Icon(Icons.add),
                  onPressed: () {},
                ),
              ),
            ),
          ),
        );

        final button = find.descendant(
          of: find.byType(TenturaCommandButton),
          matching: find.byType(Material),
        );
        final icon = find.byIcon(Icons.add);
        final label = find.text('Добавить');
        final buttonRect = tester.getRect(button);
        final iconRect = tester.getRect(icon);
        final labelRect = tester.getRect(label);

        expect(buttonRect.height, greaterThanOrEqualTo(40));
        expect(tester.getSize(icon), const Size.square(20));
        expect(labelRect.left - iconRect.right, closeTo(8, 0.01));
        expect(iconRect.left - buttonRect.left, closeTo(24, 0.01));
        expect(buttonRect.right - labelRect.right, closeTo(24, 0.01));
        expectRobotoFlexStyle(
          tester.renderObject<RenderParagraph>(label).text.style,
          size: 14,
          lineHeight: 20,
          weight: 600,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
