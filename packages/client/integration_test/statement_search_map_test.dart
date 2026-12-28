// The way from the search of the Field to a preview and back in a real
// browser: DOM focus and typing, Enter, Escape, touch and the browser's Back.
// Run it at 375x667, 660x900 and 1280x900 (--browser-dimension WxH): the
// expectations follow the width of the window.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';

import 'package:web/web.dart' as web;
import 'package:tentura/consts.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_target_kind.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/test_ids.dart';

import '../test/support/keyboard_focus.dart';
import 'support/browser_history.dart';
import 'support/e2e_test_helpers.dart';
import 'support/statement_author_journey.dart' show browserIsEditing;
import 'support/statement_subject_journey.dart' show touch;

final _input = find.byType(EditableText);
final _preview = find.byKey(const Key('constellation.request_preview'));
final _back = find.byWidgetPredicate(
  (widget) => switch (widget) {
    Text(:final data) => data == 'Back to results',
    Tooltip(:final message) => message == 'Back to results',
    Icon(:final semanticLabel) => semanticLabel == 'Back to results',
    _ => false,
  },
  description: '"Back to results"',
);

Finder _row(String id) =>
    find.byKey(Key('constellation.field_search.request.$id'));

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await pumpSettleBounded(tester);
}

Future<void> _search(WidgetTester tester, String query, Finder row) async {
  await tapConstellationControl(
    tester,
    find.byKey(const Key('constellation.app_bar.search')),
  );
  await pumpUntilVisible(tester, _input);
  await pumpUntil(tester, browserIsEditing, label: 'DOM focus on the query');
  await tester.enterText(_input.hitTestable().last, query);
  await pumpUntil(
    tester,
    () => finderHasMatch(row.hitTestable()),
    label: 'the result for $query',
  );
}

Future<void> _focusRow(WidgetTester tester, Finder row) async {
  for (var stop = 0; stop < 40; stop++) {
    if (ownsPrimaryFocus(row) || labelHasPrimaryFocus(row)) return;
    await _press(tester, LogicalKeyboardKey.tab);
  }
  fail('Tab never reaches $row');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a result opens with Enter or touch, and Escape, the return action and '
    'the browser Back lead to the same results, then to the Field',
    (tester) async {
      e2eDrainExceptions = false;
      await launchApp(app.main);
      final fixture = await bootstrapWitnessFixture(
        runId: uniqueRunId('search-map'),
      );
      final query = 'Boxes ${DateTime.now().millisecondsSinceEpoch}';
      await loginAs(tester, fixture.carolEmail);
      final id = await createPublishedBeacon(title: query);
      await forwardBeaconTo(beaconId: id, recipientId: fixture.eveUserId);
      await loginAs(tester, fixture.eveEmail);
      // Hidden, so that the map can only draw it for the time of the search.
      await GetIt.I<ConstellationFieldHideCase>().hide(
        targetKind: ConstellationFieldTargetKind.request.wireValue,
        targetId: id,
      );

      await openConstellation(tester);
      await setConstellationViewMode(tester, ConstellationViewMode.map);
      final cubit = readConstellationCubit(tester);
      final row = _row(id);
      final outline = find.byKey(
        TestIds.key(TestIds.constellationTemporaryOutline(id)),
      );
      final width =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;

      Future<void> expectPreview(String how) async {
        await pumpUntilVisible(tester, _preview, label: 'the preview by $how');
        await pumpSettleBounded(tester);
        // The return action stands above the preview card, in the same panel.
        expect(_back.hitTestable(), findsWidgets);
        expect(outline, findsOneWidget);
        expect(finderHasMatch(row.hitTestable()), width >= 1200, reason: how);
        expect(tester.takeException(), isNull);
      }

      Future<void> expectResults(String after) async {
        await pumpUntil(
          tester,
          () =>
              _preview.evaluate().isEmpty && finderHasMatch(row.hitTestable()),
          label: 'the results after $after',
        );
        await pumpSettleBounded(tester);
        expect(
          tester
              .widget<EditableText>(_input.hitTestable().last)
              .controller
              .text,
          query,
        );
        expect(ownsPrimaryFocus(row) || labelHasPrimaryFocus(row), isTrue);
        expect(browserIsEditing(), isFalse, reason: 'Focus on the row');
        expect(browserRoute().path, kPathConstellation);
      }

      Future<void> expectField() async {
        await pumpUntil(
          tester,
          () => row.evaluate().isEmpty && _preview.evaluate().isEmpty,
          label: 'only the Field is left',
        );
        await pumpSettleBounded(tester);
        expect(browserRoute().path, kPathConstellation);
        expect(outline, findsNothing);
        expect(cubit.state.selectedRequestId, isNull);
      }

      await _search(tester, query, row);
      await _focusRow(tester, row);
      await _press(tester, LogicalKeyboardKey.enter);
      await expectPreview('Enter');
      await _press(tester, LogicalKeyboardKey.escape);
      await expectResults('Escape');

      await touch(tester, row);
      await expectPreview('touch');
      final camera = cubit.graphController.cameraScale;
      await touch(tester, _back.hitTestable().first);
      await expectResults('the return action');
      expect(cubit.graphController.cameraScale, closeTo(camera, 0.001));

      await touch(tester, row);
      await expectPreview('a second touch');
      // The Field handles this popstate before any later listener sees it, so
      // `browserBack` cannot observe it: wait for what Back does.
      web.window.history.back();
      await expectResults('Back');
      web.window.history.back();
      await expectField();
    },
  );
}
