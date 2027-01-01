import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/features/my_work/requests_title_test_support.dart';
import 'beacon_card_shell_web_test.dart' show checkRequestActionEdges;
import 'support/populated_screen_geometry.dart';
import 'people_list_row_web_test.dart' show checkPersonMenuEdge;
import 'post_feed_card_accessibility_web_test.dart' show checkPostActionEdges;

// One Chrome target so the three journeys can run without also running the
// unrelated keyboard and semantics journeys in those files.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpRequestsTitleTests();
  testWidgets(
    'Populated screens keep their gutters and isolate touches at row, card and header edges',
    (tester) async {
      final misses = await checkRequestActionEdges(tester);
      expect(tester.takeException(), isNull, reason: 'My Work wire screen');
      await checkPostActionEdges(tester);
      expect(tester.takeException(), isNull, reason: 'Posts wire screen');
      await _headerEdges(tester);
      // Restore real browser dimensions after the compact wire fixtures.
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      final fixture = await checkPersonMenuEdge(tester);
      expect(tester.takeException(), isNull, reason: 'People QA screen');
      misses.addAll(await populatedScreenGeometry(tester, fixture));
      expect(misses, isEmpty);
    },
  );
}

// Audited actions in this target: Request body, overflow and offer; post
// and draft bodies, Open, draft menu and Continue; section info, sheet close;
// QA People menu and row. Other app actions belong to the screen audit.
Future<void> _headerEdges(WidgetTester tester) async {
  final actions = <String>[];
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(
        body: TenturaSheetBody(
          header: TenturaSheetHeader(
            title: 'Group',
            onClose: () => actions.add('close'),
          ),
          child: TenturaSectionHeader(
            spacing: SectionSpacing.separated,
            label: 'Details',
            trailing: IconButton(
              icon: const Icon(Icons.info_outline),
              onPressed: () => actions.add('info'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  for (final icon in [Icons.info_outline, Icons.close]) {
    await tester.tapAt(
      tester.getCenter(find.byIcon(icon)) - const Offset(23, 0),
    );
    await tester.pumpAndSettle();
    expect(actions, icon == Icons.close ? ['info', 'close'] : ['info']);
  }
}
