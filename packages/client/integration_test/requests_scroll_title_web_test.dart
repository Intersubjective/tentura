import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';

import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Requests shows its toolbar title only while scrolled down', (
    tester,
  ) async {
    expect(kIsWeb, isTrue);
    await launchApp(app.main);
    await pumpSettleBounded(tester);
    final runId = uniqueRunId('requests-scroll-title');
    final fixture = await bootstrapFixture(
      runId: runId,
    );
    await logout(tester);
    await loginAs(tester, fixture.authorEmail);
    final requestName = 'Park cleanup $runId';
    for (var index = 0; index < 12; index++) {
      await createPublishedBeacon(title: '$requestName $index');
    }
    // Start a new signed-in session so the desk fetches the published rows.
    await logout(tester);
    await loginAs(tester, fixture.authorEmail);
    await goToPath(tester, kPathMyWork);

    final screen = find.byType(MyWorkScreen);
    final scroll = find
        .descendant(
          of: screen,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          ),
        )
        .first;
    await pumpUntil(
      tester,
      () {
        if (scroll.evaluate().isEmpty) return false;
        final position = tester.state<ScrollableState>(scroll).position;
        return position.hasContentDimensions && position.maxScrollExtent > 300;
      },
      label: 'the authored Requests make the desk scrollable',
    );
    final bar = find.descendant(
      of: screen,
      matching: find.byType(TenturaTopBar),
    );
    expect(bar, findsOneWidget);
    final title = L10n.of(tester.element(screen))!.myWork;
    final barTitle = find.descendant(of: bar, matching: find.text(title));
    final position = tester.state<ScrollableState>(scroll).position;
    expect(position.pixels, 0);
    expect(position.maxScrollExtent, greaterThan(300));

    final pageTitle = find.descendant(of: scroll, matching: find.text(title));
    ({int page, int toolbar}) titleVisibility() => (
      page: pageTitle.hitTestable().evaluate().length,
      toolbar: barTitle.hitTestable().evaluate().length,
    );

    final atTop = titleVisibility();
    await tester.drag(scroll, const Offset(0, -330));
    await pumpSettleBounded(tester);
    expect(position.pixels, greaterThanOrEqualTo(300));
    final scrolled = titleVisibility();

    await tester.drag(scroll, Offset(0, position.pixels + 40));
    await pumpSettleBounded(tester);
    expect(position.pixels, 0);
    final backAtTop = titleVisibility();

    expect(
      [atTop, scrolled, backAtTop],
      [(page: 1, toolbar: 0), (page: 0, toolbar: 1), (page: 1, toolbar: 0)],
      reason: 'page and toolbar titles at the top, scrolled down, and back',
    );
  });
}
