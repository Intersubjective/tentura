import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

typedef PageTitleBuilder =
    Widget Function({
      required String title,
      String? subtitle,
      Widget? trailing,
      bool reserveSubtitleLine,
    });

const _title = 'Requests';
const _subtitle = '1 needs you · 2 in progress';
const _trailingKey = ValueKey('page-title-trailing');

Future<void> _pumpTitle(WidgetTester tester, Widget body) => tester.pumpWidget(
  MaterialApp(
    theme: TenturaTheme.light(),
    home: TenturaResponsiveScope(child: Scaffold(body: body)),
  ),
);

void registerPageTitleTests({
  required PageTitleBuilder? box,
  required Widget Function({required String title})? sliver,
}) {
  testWidgets(
    'the subtitle is one muted line and the trailing control shares the title row',
    (
      tester,
    ) async {
      await _pumpTitle(
        tester,
        box?.call(
              title: _title,
              subtitle: _subtitle,
              trailing: const Icon(Icons.info_outline, key: _trailingKey),
              reserveSubtitleLine: false,
            ) ??
            const SizedBox.shrink(),
      );

      final title = find.text(_title);
      final subtitle = find.text(_subtitle);
      final trailing = find.byKey(_trailingKey);
      expect(
        (
          title: title.evaluate().length,
          subtitle: subtitle.evaluate().length,
          trailing: trailing.evaluate().length,
        ),
        (title: 1, subtitle: 1, trailing: 1),
        reason:
            'the page heading renders the title, subtitle, and trailing widget',
      );
      final titleWidget = tester.widget<Text>(title);
      expect(titleWidget.style, TenturaText.pageTitle(tester.element(title)));

      final subtitleWidget = tester.widget<Text>(subtitle);
      final scheme = Theme.of(tester.element(subtitle)).colorScheme;
      expect(subtitleWidget.maxLines, 1);
      expect(subtitleWidget.overflow, TextOverflow.ellipsis);
      expect(
        subtitleWidget.style?.fontSize,
        TenturaText.bodySmall(scheme.onSurfaceVariant).fontSize,
      );
      expect(subtitleWidget.style?.color, scheme.onSurfaceVariant);

      final titleRect = tester.getRect(title);
      final trailingRect = tester.getRect(trailing);
      expect(trailingRect.left, greaterThanOrEqualTo(titleRect.right));
      expect(
        trailingRect.center.dy,
        inInclusiveRange(titleRect.top, titleRect.bottom),
      );
      expect(
        tester.getRect(subtitle).center.dy,
        greaterThan(trailingRect.center.dy),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a title with no optional content renders only the title', (
    tester,
  ) async {
    await _pumpTitle(
      tester,
      box?.call(title: _title) ?? const SizedBox.shrink(),
    );

    expect(find.text(_title), findsOneWidget);
    expect(find.byType(Text), findsOneWidget);
    expect(find.byKey(_trailingKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the sliver uses the box title style and scrolls above the viewport',
    (
      tester,
    ) async {
      final title = find.text(_title);
      await _pumpTitle(
        tester,
        box?.call(title: _title, reserveSubtitleLine: false) ??
            const SizedBox.shrink(),
      );
      final boxStyles = tester
          .widgetList<Text>(title)
          .map((text) => text.style)
          .toList();
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await _pumpTitle(
        tester,
        CustomScrollView(
          controller: controller,
          slivers: [
            if (sliver != null) sliver(title: _title),
            const SliverToBoxAdapter(child: SizedBox(height: 1600)),
          ],
        ),
      );

      final viewport = find.byType(CustomScrollView);
      expect(controller.offset, 0);
      final sliverStyles = tester
          .widgetList<Text>(title)
          .map((text) => text.style)
          .toList();
      final titleAtTop = title.hitTestable().evaluate().length;
      await tester.drag(viewport, const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThanOrEqualTo(275));
      expect(
        titleAtTop,
        1,
        reason: 'the page title renders as the first sliver',
      );
      expect(boxStyles, hasLength(1), reason: 'the box also renders a title');
      expect(sliverStyles, boxStyles);
      expect(
        tester.getRect(find.text(_title, skipOffstage: false)).bottom,
        lessThanOrEqualTo(tester.getRect(viewport).top),
        reason: 'the sliver title moves above the viewport with the content',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
