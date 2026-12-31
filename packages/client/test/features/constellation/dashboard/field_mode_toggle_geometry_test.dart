@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/dashboard/field_overview.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../../support/constellation_field_wire_fixture.dart';
import '../../../support/field_journey.dart';
import '../../../support/field_toolbar_checks.dart';
import '../../../support/phone_surface.dart';
import '../../../support/statement_app_harness.dart';
import '../../../support/typography_expectations.dart';

final _overview = find.byKey(
  TestIds.key(TestIds.constellationAppBarViewModeOverview),
);
final _graph = find.byKey(TestIds.key(TestIds.constellationAppBarViewModeMap));

void main() {
  setUpAll(loadBundledBodyFont);

  for (final theme in [ThemeMode.light, ThemeMode.dark]) {
    fieldTest(
      'English phone mode toggle keeps its placement and contents on a round trip (${theme.name})',
      (field) async {
        final tester = field.tester;
        final overviewPage = find.byType(FieldOverview);
        final toggle = fieldButton('view_mode');
        expect(MediaQuery.sizeOf(tester.element(toggle)), kPhoneSurface);
        expect(
          Localizations.localeOf(tester.element(toggle)),
          const Locale('en'),
        );
        expect(field.server.fieldReads, greaterThan(0));
        expect(overviewPage, findsOneWidget);

        final before = _appearance(tester);
        final bounds = tester.getRect(toggle);
        await tester.tap(_graph.hitTestable());
        await field.app.settle();
        expect(overviewPage, findsNothing);
        expect(mapNode(accountA.id), findsOneWidget);
        final graphBounds = tester.getRect(toggle);
        final inGraph = _appearance(tester);

        await tester.tap(_overview.hitTestable());
        await field.app.settle();
        expect(overviewPage, findsOneWidget);
        expect(tester.getRect(toggle), bounds);
        expect(_appearance(tester), before);
        expect(
          [graphBounds, inGraph],
          [bounds, before],
          reason:
              'Selection must not move or resize the toggle or change which icons or words are shown',
        );
        expect(before.map((segment) => segment.icon), everyElement(isNotNull));
      },
      arrange: (server) => server.parts = {
        'phantoms': [
          constellationPhantomWire(
            'phantom-neighbor',
            'A neighbor',
            now: DateTime.utc(2026, 12, 20, 12),
          ),
        ],
      },
      window: kPhoneSurface,
      theme: theme,
      startInOverview: true,
    );
  }
}

List<({IconData? icon, String? word})> _appearance(WidgetTester tester) => [
  for (final segment in [_overview, _graph])
    (
      icon: tester
          .widgetList<Icon>(
            find.descendant(of: segment, matching: find.byType(Icon)),
          )
          .singleOrNull
          ?.icon,
      word: tester
          .widgetList<Text>(
            find.descendant(of: segment, matching: find.byType(Text)),
          )
          .singleOrNull
          ?.data,
    ),
];
