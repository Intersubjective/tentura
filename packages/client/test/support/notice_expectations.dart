import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

import 'phone_surface.dart';
import 'typography_expectations.dart';

// Keep caller tests runnable before the shared component is exported.
Finder findNotice() => find.byWidgetPredicate(
  (widget) => widget.runtimeType.toString() == 'TenturaNotice',
  description: 'TenturaNotice',
);

Future<void> useRussianNoticePhone(WidgetTester tester) async {
  await usePhoneSurface(tester);
  await tester.runAsync(loadBundledBodyFont);
}

Widget noticePhoneMediaQuery(BuildContext context, Widget? child) => MediaQuery(
  data: MediaQuery.of(context).copyWith(
    size: kPhoneSurface,
    textScaler: const TextScaler.linear(1.3),
  ),
  child: child!,
);

void expectNoticeCopyFits(WidgetTester tester, Finder scope) {
  expectRussianPhoneTypography(tester, scope);
  final paragraphs = find.descendant(
    of: scope,
    matching: find.byType(RichText),
  );
  expect(paragraphs, findsWidgets);
  for (final paragraph in tester.renderObjectList<RenderParagraph>(
    paragraphs,
  )) {
    expect(
      paragraph.didExceedMaxLines,
      isFalse,
      reason: paragraph.text.toPlainText(),
    );
  }
}

Finder expectWrappedNotice(
  WidgetTester tester, {
  required Finder message,
  required Type wrapper,
  required TenturaTone tone,
  IconData? icon,
}) {
  final notice = find.ancestor(of: message, matching: findNotice());
  expect(notice, findsOneWidget);
  expectNoticeWrapper(notice, message: message, wrapper: wrapper);
  // A statically typed reference would prevent the red baseline from loading.
  final widget = tester.widget(notice) as dynamic;
  // ignore: avoid_dynamic_calls
  expect(widget.tone, tone);
  if (icon != null) {
    final leadingIcon = find.descendant(
      of: notice,
      matching: find.byIcon(icon),
    );
    expect(leadingIcon, findsOneWidget);
    expect(
      tester.widget<Icon>(leadingIcon).color,
      tenturaToneColor(tester.element(leadingIcon).tt, tone),
    );
  }

  void expectNoLiveRegion(SemanticsNode node) {
    expect(node.getSemanticsData().flagsCollection.isLiveRegion, isFalse);
    node.visitChildren((child) {
      expectNoLiveRegion(child);
      return true;
    });
  }

  expectNoLiveRegion(tester.getSemantics(notice));
  return notice;
}

void expectNoticeWrapper(
  Finder notice, {
  required Finder message,
  required Type? wrapper,
}) {
  for (final surfaceType in [TenturaTechCard, TenturaInsetBox]) {
    final surface = find.byType(surfaceType);
    final ancestors = find.ancestor(of: notice, matching: surface);
    final descendants = find.descendant(of: notice, matching: surface);
    if (surfaceType == wrapper) {
      final enclosingDescendants = find.ancestor(
        of: message,
        matching: descendants,
      );
      expect(
        ancestors.evaluate().length + enclosingDescendants.evaluate().length,
        1,
        reason: 'One ${surfaceType} should enclose the notice copy.',
      );
    } else {
      expect(ancestors, findsNothing);
      expect(descendants, findsNothing);
    }
  }
}
