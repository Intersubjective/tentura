import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../support/phone_surface.dart';

void main() {
  for (final destructive in [false, true]) {
    testWidgets(
      destructive
          ? 'paints the icon and text in the error colour'
          : 'places a muted icon before body text with the standard gap',
      (tester) async {
        await usePhoneSurface(tester);
        const locale = Locale('ru');
        const text = 'Настройки';
        const glyph = Icons.settings_outlined;
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            theme: TenturaTheme.light(),
            home: Scaffold(
              body: destructive
                  ? TenturaMenuItemLabel(
                      icon: glyph,
                      label: text,
                      destructive: true,
                    )
                  : TenturaMenuItemLabel(icon: glyph, label: text),
            ),
          ),
        );

        final label = find.text(text);
        final icon = find.byIcon(glyph);
        expect(label, findsOneWidget);
        expect(icon, findsOneWidget);
        expect(find.byType(Text), findsOneWidget);
        expect(find.byType(Icon), findsOneWidget);
        final context = tester.element(label);
        final scheme = Theme.of(context).colorScheme;
        final tt = context.tt;
        expect(tester.widget<Icon>(icon).size, tt.iconSize);
        expect(
          tester.widget<Icon>(icon).color,
          destructive ? scheme.error : scheme.onSurfaceVariant,
        );
        expect(
          tester.widget<Text>(label).style,
          TenturaText.bodyMedium(
            destructive ? scheme.error : scheme.onSurface,
          ),
        );
        expect(
          tester.getTopLeft(label).dx - tester.getTopRight(icon).dx,
          closeTo(tt.avatarTextGap, 0.01),
        );
      },
    );
  }
}
