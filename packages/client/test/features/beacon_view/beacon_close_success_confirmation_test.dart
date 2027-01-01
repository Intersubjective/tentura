import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/request_close_choices.dart';
import '../../support/request_close_wire.dart';
import '../post_view/support/post_screen_harness.dart';

void main() {
  group('Request result choice', () => closeChoices(card: false));
  for (final (source, review) in [
    ('status', false),
    ('status', true),
    ('HUD', true),
  ]) {
    final branch = review
        ? 'starts final check'
        : 'closes immediately despite the readiness warning';
    for (final taps in [0, 1, 2]) {
      final action = ['untouched', 'checked', 'checked then cleared'][taps];
      testWidgets('$source $branch with the $action result choice', (
        tester,
      ) async {
        final w = CloseWire(tester, card: false);
        await w.mount(review: review);
        await _openClose(w, source, review: review);
        final l = w.l10n;
        for (final line
            in review
                ? [
                    l.beaconCloseSheetReadyReviewTitle,
                    l.beaconCloseSheetBranchWrappingUp,
                    l.beaconCloseSheetActionStartFinalCheck,
                  ]
                : [
                    l.beaconCloseSheetPrematureTitle,
                    l.beaconCloseSheetPrematureBody,
                    l.beaconCloseSheetBranchClosedImmediate,
                    l.beaconCloseSheetActionCloseAnyway,
                    l.beaconCloseSheetActionKeepActive,
                  ]) {
          expect(find.text(line), findsOneWidget);
        }
        await chooseResult(tester, taps);
        disclosure(ru, card: false, review: review);
        await activate(tester, confirmClose);
        w.expectCloses([taps.isOdd]);
      });
    }
  }

  for (final source in ['overflow', 'status', 'HUD']) {
    testWidgets(
      '$source offers an unchecked result choice with unresolved help',
      (tester) async {
        final w = CloseWire(tester, card: false);
        await w.mount(review: true, resolved: false);
        await _openClose(w, source, review: true);
        final l = w.l10n;
        for (final line in [
          l.beaconCloseSheetReviewTitle,
          l.beaconCloseSheetReviewWrappingUpBody,
          l.beaconCloseSheetEvidenceUsefulOrDoneMissing,
          l.beaconCloseSheetActionStartFinalCheckAnyway,
          l.beaconCloseSheetActionNotNow,
        ]) {
          expect(find.text(line), findsOneWidget);
        }
        await chooseResult(tester, 1);
        disclosure(ru, card: false, review: true);
        await activate(tester, confirmClose);
        w.expectCloses([true]);
      },
    );
  }

  testWidgets(
    'the result choice belongs to Request closure, not the shared Post dialog',
    (tester) async {
      final l = lookupL10n(ru);
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureAuthor,
      );
      await tester.tap(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byIcon(Icons.more_vert),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text(l.postActionCloseNow));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(TenturaConfirmDialog), findsOneWidget);
      expect(find.text(l.postCloseNowConfirmTitle), findsOneWidget);
      expect(find.text(l.postActionCloseNow), findsOneWidget);
      expect(find.text(l.buttonCancel), findsOneWidget);
      expectNoChoice();
      await tester.tap(find.text(l.buttonCancel));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(TenturaConfirmDialog), findsNothing);
      await expectAuthorChoice(tester, card: true);
    },
  );
}

Future<void> _openClose(
  CloseWire w,
  String source, {
  required bool review,
}) async {
  switch (source) {
    case 'overflow':
      await w.open();
    case 'status':
      await w.statusRow(review ? 'wrappingUp' : 'closed');
    case 'HUD':
      await activate(
        w.tester,
        find.byKey(
          TestIds.key(TestIds.beaconHudAuthorAction('wrapUpForReview')),
        ),
      );
    default:
      fail('Unknown author action: $source');
  }
}
