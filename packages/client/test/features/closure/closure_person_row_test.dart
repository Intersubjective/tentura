import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/closure/ui/widget/closure_bookmark_toggle.dart';
import 'package:tentura/features/closure/ui/widget/closure_person_row.dart';
import 'package:tentura/features/closure/ui/widget/support_toggle.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';

const _locale = Locale('ru');
const _support = '☆ Поддержать';
const _supported = '★ Поддерживаю';

Future<void> _pump(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      locale: _locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(body: child),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('ClosurePersonRow', () {
    testWidgets('provides support only when it can be changed', (tester) async {
      await usePhoneSurface(tester);
      final changes = <bool>[];
      await _pump(
        tester,
        ClosurePersonRow(name: 'Ann', marked: false, onMark: (_) {}),
      );
      expect(find.text('Ann'), findsOneWidget);
      expect(find.byIcon(Icons.bookmark_border), findsOneWidget);
      expect(find.byType(SupportToggle), findsNothing);
      expect(find.text(_support), findsNothing);
      expect(find.text(_supported), findsNothing);

      for (final supported in [false, true]) {
        await _pump(
          tester,
          ClosurePersonRow(
            name: 'Ann',
            marked: false,
            onMark: (_) {},
            supported: supported,
            onSupport: changes.add,
          ),
        );
        final label = find.text(supported ? _supported : _support);
        expect(find.byType(SupportToggle), findsOneWidget);
        expect(label, findsOneWidget);
        expect(find.text(supported ? _support : _supported), findsNothing);
        await tester.tap(label);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      expect(changes, [true, false]);
    });
  });

  group('ClosureBookmarkToggle', () {
    testWidgets('announces the current mark and requests its opposite', (
      tester,
    ) async {
      final changes = <bool>[];
      final label = lookupL10n(_locale).closureAuthorBookmarkLabel('Ann');

      for (final marked in [false, true]) {
        await _pump(
          tester,
          ClosureBookmarkToggle(
            name: 'Ann',
            marked: marked,
            onChanged: changes.add,
          ),
        );
        final icon = find.byIcon(
          marked ? Icons.bookmark : Icons.bookmark_border,
        );
        expect(icon, findsOneWidget);
        expect(
          find.byIcon(marked ? Icons.bookmark_border : Icons.bookmark),
          findsNothing,
        );
        expect(
          tester.getSemantics(icon),
          isSemantics(
            label: label,
            isButton: true,
            hasToggledState: true,
            isToggled: marked,
            hasTapAction: true,
          ),
        );
        await tester.tap(icon);
        await tester.pumpAndSettle();
      }
      expect(changes, [true, false]);
    });
  });
}
