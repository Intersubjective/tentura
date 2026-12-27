import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';

import '../support/typography_expectations.dart';

const _content = Key('content');
const _pane = Key('pane');

class _Screen extends StatefulWidget {
  const _Screen();

  @override
  State<_Screen> createState() => _ScreenState();
}

class _ScreenState extends State<_Screen> {
  int _selected = 0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Scaffold(
      body: TenturaFilterPaneLayout(
        pane: TenturaFilterPaneLayout.fits(context, constraints.maxWidth)
            ? TenturaFilterPane<int>(
                key: _pane,
                title: 'Posts',
                reservedSubtitle: '0 active',
                groups: const [
                  (
                    label: null,
                    items: [
                      (value: 0, label: 'Active', count: 0),
                      (value: 1, label: 'Drafts', count: 3),
                    ],
                  ),
                  (
                    label: 'Invitations',
                    items: [(value: 2, label: 'Pending', count: 0)],
                  ),
                ],
                selected: _selected,
                onSelected: (value) => setState(() => _selected = value),
                itemKey: ValueKey<int>.new,
              )
            : null,
        content: const TextField(key: _content),
      ),
    ),
  );
}

Future<void> _pump(WidgetTester tester, double width) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      home: const TenturaResponsiveScope(child: _Screen()),
    ),
  );
}

void main() {
  testWidgets('the content keeps its state as the filters come and go', (
    tester,
  ) async {
    await _pump(tester, 1440);
    await tester.enterText(find.byKey(_content), 'typed');
    for (final (width, beside) in [(800.0, false), (1440.0, true)]) {
      tester.view.physicalSize = Size(width, 900);
      await tester.pumpAndSettle();
      expect(find.byKey(_pane), beside ? findsOneWidget : findsNothing);
      expect(find.text('typed'), findsOneWidget, reason: 'at $width px');
      final content = tester.getRect(find.byKey(_content));
      // Alone it is as wide as any page.
      expect(content.width, beside ? 560 : 720);
      expect(content.center.dx, closeTo(width / 2, 0.5));
    }
  });

  testWidgets('the content stands in the middle however narrow the window', (
    tester,
  ) async {
    await _pump(tester, 1440);
    // 936 is the body of a 1024 px window, 1352 of a 1440 px one.
    for (final (width, paneWidth, contentWidth) in [
      (1352.0, 240.0, 560.0),
      (936.0, 192.0, 488.0),
      (928.0, 192.0, 480.0),
    ]) {
      tester.view.physicalSize = Size(width, 900);
      await tester.pumpAndSettle();
      final pane = tester.getRect(find.byKey(_pane));
      final content = tester.getRect(find.byKey(_content));
      expect(content.center.dx, closeTo(width / 2, 0.5), reason: '$width px');
      expect(content.width, closeTo(contentWidth, 0.5));
      expect(pane.width, closeTo(paneWidth, 0.5));
      expect(pane.left, greaterThanOrEqualTo(8), reason: 'off the rail');
      expect(content.left - pane.right, closeTo(24, 0.5));
    }
    // Narrower cards would be cramped: the filters go above them.
    tester.view.physicalSize = const Size(927, 900);
    await tester.pumpAndSettle();
    expect(find.byKey(_pane), findsNothing);
  });

  testWidgets('choosing a filter moves no row', (tester) async {
    await _pump(tester, 1440);
    List<Rect> rows() => [
      for (var i = 0; i < 3; i++) tester.getRect(find.byKey(ValueKey(i))),
    ];
    bool selected(int i) =>
        tester.widget<TenturaListRow>(find.byKey(ValueKey(i))).selected;
    final before = rows();
    expect(selected(0), isTrue);
    await tester.tap(find.text('Pending'));
    await tester.pumpAndSettle();
    expect(rows(), before);
    expect([selected(0), selected(1), selected(2)], [false, false, true]);
    expect(find.text('3'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Invitations')).dx,
      tester.getTopLeft(find.text('Active')).dx,
    );
  });

  testWidgets('a long Russian filter with a count keeps its word whole', (
    tester,
  ) async {
    await tester.runAsync(loadBundledBodyFont);
    // The narrowest the pane gets: its width of a 1024 px window.
    tester.view.physicalSize = const Size(936, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final label = L10nRu().updatesUnread;
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: TenturaFilterPaneLayout(
              pane: TenturaFilterPane<int>(
                title: '',
                groups: [
                  (
                    label: null,
                    items: [
                      (value: 0, label: 'Все', count: 0),
                      (value: 1, label: label, count: 16),
                    ],
                  ),
                ],
                selected: 0,
                onSelected: (_) {},
              ),
              content: const SizedBox(),
            ),
          ),
        ),
      ),
    );
    expect(
      tester.getSize(find.text(label)).height,
      tester.getSize(find.text('Все')).height,
    );
  });
}
