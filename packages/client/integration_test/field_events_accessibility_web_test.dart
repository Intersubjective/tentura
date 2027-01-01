import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/domain/entity/field_dashboard.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news_row.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';

import 'support/statement_browser_support.dart' show resizeViewport;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'phone Events exposes a separate actionable browser button per row',
    (tester) async {
      await resizeViewport(tester, const Size(375, 667));
      const locale = Locale('ru');
      final dismissed = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: Scaffold(
              body: Column(
                children: [
                  for (final title in ['Инструменты', 'Ремонт'])
                    DashboardNewsRow(
                      entry: DashboardEvent(
                        ConstellationFieldEvent(
                          key: title,
                          type: ConstellationFieldEventType.closure,
                          beaconId: title,
                          title: title,
                          authorId: 'ann',
                          authorName: 'Анна',
                          authorImage: null,
                          occurredAt: DateTime.utc(2026),
                        ),
                        'selection',
                      ),
                      fullPage: false,
                      hasNext: title == 'Инструменты',
                      open: () => fail('Dismiss opened the Request'),
                      dismiss: () => dismissed.add(title),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.close), findsNothing);
      for (final title in ['Инструменты', 'Ремонт']) {
        final label = '${lookupL10n(locale).dashboardMarkRead}: $title';
        final nodes = web.document.querySelectorAll('[role="button"]');
        final buttons = [
          for (var i = 0; i < nodes.length; i++)
            nodes.item(i)! as web.HTMLElement,
        ];
        String name(web.HTMLElement node) =>
            node.getAttribute('aria-label') ?? node.textContent ?? '';
        expect(buttons.map(name), containsOnce(label));
        final button = buttons.singleWhere((node) => name(node) == label);
        expect(button.getBoundingClientRect().width, greaterThan(0));
        expect(button.getBoundingClientRect().height, greaterThan(0));
        button.click();
        await tester.pump();
        expect(dismissed, [title]);
        dismissed.clear();
      }
    },
  );
}
