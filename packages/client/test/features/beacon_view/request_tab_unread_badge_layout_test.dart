import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_threads/domain/entity/request_thread.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/count_badge_expectations.dart';
import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import 'beacon_view_screen_harness.dart';

void main() {
  setUpAll(loadBundledBodyFont);
  tearDown(unregisterBeaconViewHarnessGetIt);

  for (final (size, locale, scale, withPlan) in const [
    (kNarrowPhoneSurface, Locale('en'), 2.0, false),
    (kNarrowPhoneSurface, Locale('ru'), 2.0, false),
    (kNarrowPhoneSurface, Locale('ru'), 1.3, true),
    (kPhoneSurface, Locale('ru'), 2.0, false),
  ]) {
    testWidgets(
      'Discussion unread badge leaves People and Discussion legible at '
      '${size.width.toInt()}×${size.height.toInt()} ${locale.languageCode} '
      '$scale×${withPlan ? ' with a Plan tab' : ''}',
      (tester) async {
        final threads = beaconViewHarnessThreadsState();
        await pumpBeaconViewHarness(
          tester,
          size: size,
          plan: withPlan ? kBeaconViewHarnessOneStepPlan : null,
          locale: locale,
          textScaler: TextScaler.linear(scale),
          beaconState: beaconViewHarnessAuthorState(),
          threadsState: threads.copyWith(
            resolvedUnreadByThreadId: {RequestThread.generalId: 23},
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final discussion = find.byKey(TestIds.key(TestIds.beaconTabRoom));
        final badge = find.descendant(
          of: discussion,
          matching: countBadgeWithLabel('23'),
        );
        expect(badge, findsOneWidget);
        final badgeRect = tester.getRect(countBadgePill(badge));
        final l10n = lookupL10n(locale);
        for (final (tabId, label) in [
          (TestIds.beaconTabPeople, l10n.labelBeaconTabPeople),
          (TestIds.beaconTabRoom, l10n.labelBeaconTabChat),
        ]) {
          final text = find.descendant(
            of: find.byKey(TestIds.key(tabId)),
            matching: find.text(label, findRichText: true),
          );
          expect(text, findsOneWidget);
          final paragraph = tester.renderObject<RenderParagraph>(text);
          final boxes = paragraph.getBoxesForSelection(
            TextSelection(baseOffset: 0, extentOffset: label.length),
          );
          expect(boxes, isNotEmpty);
          for (final box in boxes) {
            final rect = MatrixUtils.transformRect(
              paragraph.getTransformTo(null),
              box.toRect(),
            );
            expect(
              badgeRect.overlaps(rect),
              isFalse,
              reason:
                  'Discussion unread badge $badgeRect covers «$label» $rect',
            );
          }
          expect(
            paragraph.didExceedMaxLines,
            isFalse,
            reason: '«$label» is cut',
          );
        }
      },
    );
  }
}
