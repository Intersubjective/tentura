import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/post_view/ui/widget/post_info_sheet.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import 'support/post_details_harness.dart';
import 'support/post_screen_harness.dart';

void _expectLastGlyphRenders(
  WidgetTester tester,
  Finder paragraphFinder,
  String fullText,
) {
  expect(paragraphFinder, findsOneWidget);
  final paragraph = tester.renderObject<RenderParagraph>(paragraphFinder);
  expect(paragraph.text.toPlainText(), contains(fullText));
  expect(paragraph.overflow, isNot(TextOverflow.ellipsis));
  expect(paragraph.didExceedMaxLines, isFalse);
  final last = TextSelection(
    baseOffset: fullText.length - 1,
    extentOffset: fullText.length,
  );
  expect(
    paragraph.getBoxesForSelection(last),
    isNotEmpty,
    reason: '«$fullText» must not clip its last glyph',
  );
}

void _expectNoPaintOutsideParent(RenderBox parent) {
  void walk(RenderObject? object) {
    if (object == null || !identical(object.parent, parent)) {
      if (object == null) return;
      object.visitChildren(walk);
      return;
    }
    if (object is RenderBox && object.hasSize) {
      final childRect = MatrixUtils.transformRect(
        object.getTransformTo(parent),
        Offset.zero & object.size,
      );
      expect(
        childRect.left,
        greaterThanOrEqualTo(-0.01),
        reason: '$object past the left of $parent',
      );
      expect(
        childRect.right,
        lessThanOrEqualTo(parent.size.width + 0.01),
        reason: '$object overflows $parent by '
            '${childRect.right - parent.size.width}px',
      );
    }
    object.visitChildren(walk);
  }

  parent.visitChildren(walk);
}

void main() {
  setUpAll(loadBundledBodyFont);

  testWidgets(
    'RU 375×667 closed post About sheet fits within the phone width',
    (tester) async {
      final layoutErrors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.toString().contains('overflowed')) {
          layoutErrors.add(details);
        }
        previousOnError?.call(details);
      };
      addTearDown(() => FlutterError.onError = previousOnError);

      await usePhoneSurface(tester);
      final l10n = L10nRu();
      await showFixturePostDetails(
        tester,
        surface: kPhoneSurface,
        locale: const Locale('ru'),
        beacon: fixturePost().copyWith(
          status: BeaconStatus.closed,
          expiresAt: postFixtureCreatedAt.subtract(const Duration(days: 1)),
        ),
        viewer: postFixtureReader,
      );

      expect(find.byType(PostInfoSheet), findsOneWidget);
      expect(layoutErrors, isEmpty);
      expect(tester.takeException(), isNull);

      final quickActions = tester.renderObject<RenderBox>(
        find.byKey(PostInfoSheet.quickActionsKey),
      );
      _expectNoPaintOutsideParent(quickActions);

      for (final label in [
        l10n.postInfoActionMute,
        l10n.postInfoActionPin,
        l10n.postInfoActionField,
      ]) {
        _expectLastGlyphRenders(
          tester,
          inPostDetails(find.text(label)),
          label,
        );
      }

      final lifetimeFinder = inPostDetails(
        find.byWidgetPredicate(
          (w) =>
              w is Text && w.data?.contains('архиве') == true && w.data!.length > 12,
        ),
      );
      expect(lifetimeFinder, findsOneWidget);
      final lifetimeParagraph =
          tester.renderObject<RenderParagraph>(lifetimeFinder);
      final lifetimeText = lifetimeParagraph.text.toPlainText();
      _expectLastGlyphRenders(tester, lifetimeFinder, lifetimeText);

      var maxRight = 0.0;
      void walkGlobal(RenderObject? object) {
        if (object == null) return;
        if (object is RenderBox && object.hasSize) {
          final right =
              object.localToGlobal(Offset.zero).dx + object.size.width;
          maxRight = maxRight < right ? right : maxRight;
        }
        object.visitChildren(walkGlobal);
      }

      walkGlobal(tester.renderObject(find.byType(PostInfoSheet)));
      expect(
        maxRight,
        lessThanOrEqualTo(kPhoneSurface.width),
        reason: 'widest painted box in the About sheet',
      );
    },
  );
}
