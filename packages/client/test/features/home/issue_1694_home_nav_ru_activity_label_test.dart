@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/home_navigation_test_support.dart';
import '../my_work/my_work_test_support.dart';
import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import 'ui/rail_expectations.dart';

const _activityRu = 'Активность';

final class _Accounts implements AttentionAccountPort {
  @override
  Stream<String> get currentAccountChanges => const Stream.empty();
}

const _bottomBarMatrix = <(Size, double)>[
  (kPhoneSurface, 1.3),
  (kPhoneSurface, 2.0),
  (kNarrowPhoneSurface, 1.0),
  (kNarrowPhoneSurface, 2.0),
];

void main() {
  setUpAll(loadBundledBodyFont);

  // Regression guards for the compact bottom bar QA sizes; the desktop rail
  // test below is the primary red check on this branch.
  testWidgets(
    'Russian Activity label stays whole in bottom navigation at reported text scales',
    (tester) async {
      final home = HomeAttentionCubit(
        buildStubAttentionCase(),
        _Accounts(),
        Logger('issue-1694-bottom-nav'),
      );
      addTearDown(home.close);

      for (final (size, scale) in _bottomBarMatrix) {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;

        await pumpHomeNavigation(
          tester,
          home,
          locale: const Locale('ru'),
          textScale: scale,
        );
        expect(tester.takeException(), isNull);

        final bar = find.byType(HomeBottomNavigationBar);
        final label = find.descendant(
          of: bar,
          matching: find.text(_activityRu),
        );
        _expectWholeNavLabel(tester, label, _activityRu);
        tester.view.reset();
      }
    },
  );

  testWidgets(
    'Russian Activity label stays whole in the navigation rail at 2.0 text scale',
    (tester) async {
      final home = HomeAttentionCubit(
        buildStubAttentionCase(),
        _Accounts(),
        Logger('issue-1694-rail'),
      );
      addTearDown(home.close);

      tester.view
        ..physicalSize = regularWindow
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await pumpHomeNavigation(
        tester,
        home,
        rail: true,
        locale: const Locale('ru'),
        textScale: 2,
      );
      expect(tester.takeException(), isNull);

      _expectWholeNavLabel(tester, railLabel(_activityRu), _activityRu);
    },
  );

  testWidgets(
    'Russian Activity bottom navigation label fits its slot without overflow on a phone',
    (tester) async {
      final home = HomeAttentionCubit(
        buildStubAttentionCase(),
        _Accounts(),
        Logger('issue-1694-bottom-nav-overflow'),
      );
      addTearDown(home.close);

      await usePhoneSurface(tester);
      await pumpHomeNavigation(
        tester,
        home,
        locale: const Locale('ru'),
        textScale: 2,
      );
      expect(tester.takeException(), isNull);

      final destination = homeNavDestinationContaining(
        find.byIcon(Icons.notifications_outlined),
      );
      final label = find.descendant(
        of: destination,
        matching: find.text(lookupL10n(const Locale('ru')).inbox),
      );
      final destinationBounds = tester.getRect(destination);
      final labelBounds = tester.getRect(label);
      expect(
        destinationBounds.inflate(0.01).intersect(labelBounds),
        labelBounds,
        reason: '«$_activityRu» must fit inside the Activity tab slot',
      );
    },
  );
}

void _expectWholeNavLabel(WidgetTester tester, Finder label, String copy) {
  expect(label, findsOneWidget);
  final paragraph = tester.renderObject<RenderParagraph>(label);
  expect(paragraph.didExceedMaxLines, isFalse, reason: '«$copy» is truncated');
  expect(
    paragraph.getMaxIntrinsicWidth(double.infinity),
    lessThanOrEqualTo(paragraph.size.width + 0.5),
    reason: '«$copy» is ellipsised or clipped',
  );
  for (final match in RegExp('[^ ]+').allMatches(copy)) {
    final word = match.group(0)!;
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: match.start, extentOffset: match.end),
    );
    expect(boxes, isNotEmpty, reason: '«$word» has no painted glyphs');
    expect(
      boxes.map((box) => box.top).toSet(),
      hasLength(1),
      reason: '«$word» in «$copy» must be painted on one line',
    );
    for (final box in boxes) {
      _expectUnclipped(paragraph, box.toRect(), word);
    }
  }
}

void _expectUnclipped(RenderParagraph paragraph, Rect glyphs, String word) {
  _expectInside(
    glyphs,
    Offset.zero & paragraph.size,
    '"$word" must fit its label box',
  );
  RenderObject child = paragraph;
  while (child.parent != null) {
    final parent = child.parent!;
    if (parent.describeApproximatePaintClip(child) case final clip?) {
      _expectInside(
        MatrixUtils.transformRect(paragraph.getTransformTo(parent), glyphs),
        clip,
        '"$word" must not be clipped by ${parent.runtimeType}',
      );
    }
    child = parent;
  }
}

void _expectInside(Rect content, Rect container, String reason) {
  expect(container.inflate(0.01).intersect(content), content, reason: reason);
}
