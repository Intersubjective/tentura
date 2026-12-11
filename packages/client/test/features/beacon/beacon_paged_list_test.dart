import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_paged_list.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';

void main() {
  testWidgets('Paged-list load error offers Retry in the shared empty state', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    const locale = Locale('ru');
    var reloads = 0;
    var fetches = 0;
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: BeaconPagedList(
              beacons: const [],
              isLoading: false,
              hasError: true,
              onFetchMore: () async {
                fetches++;
              },
              onReload: () async {
                reloads++;
              },
              empty: const Text('No results'),
            ),
          ),
        ),
      ),
    );

    final retry = find.text(lookupL10n(locale).myWorkRetry);
    expect(retry, findsOneWidget);
    expect(find.text('No results'), findsNothing);
    expect(reloads, 0);
    await tester.tap(retry);
    await tester.pump();
    expect(reloads, 1);
    expect(fetches, 0);
    expect(tester.takeException(), isNull);

    final empty = find.byType(TenturaEmptyState);
    expect(empty, findsOneWidget);
    expect(find.descendant(of: empty, matching: retry), findsOneWidget);
    final glyph = find.descendant(
      of: empty,
      matching: find.byIcon(Icons.error_outline),
    );
    expect(tester.widget<Icon>(glyph).color, tester.element(glyph).tt.danger);
  });
}
