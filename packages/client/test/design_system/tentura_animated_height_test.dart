import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

void main() {
  const below = Key('below');

  Future<void> pump(
    WidgetTester tester, {
    required double? late,
    bool reduceMotion = false,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: Column(
          children: [
            TenturaAnimatedHeight(
              child: late == null
                  ? const SizedBox.shrink()
                  : SizedBox(height: late),
            ),
            const SizedBox(key: below, height: 10),
          ],
        ),
      ),
    ),
  );
  double top(WidgetTester tester) => tester.getTopLeft(find.byKey(below)).dy;

  testWidgets('a late block moves the content below it step by step', (
    tester,
  ) async {
    await pump(tester, late: null);
    expect(top(tester), 0);
    await pump(tester, late: 100);
    await tester.pump(const Duration(milliseconds: 60));
    expect(top(tester), inExclusiveRange(0, 100));
    await tester.pump(TenturaAnimatedHeight.duration);
    expect(top(tester), 100);

    await pump(tester, late: null);
    await tester.pump(const Duration(milliseconds: 60));
    expect(top(tester), inExclusiveRange(0, 100));
    await tester.pumpAndSettle();
    expect(top(tester), 0);
  });

  testWidgets('a block present from the start is not animated', (tester) async {
    await pump(tester, late: 100);
    expect(top(tester), 100);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('reduced motion shows the change at once', (tester) async {
    await pump(tester, late: null, reduceMotion: true);
    await pump(tester, late: 100, reduceMotion: true);
    expect(top(tester), 100);
    expect(find.byType(AnimatedSize), findsNothing);
  });

  testWidgets('a switch whose value is loading keeps its room and no guess', (
    tester,
  ) async {
    Future<Size> row(bool? value) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          home: Scaffold(
            body: TenturaMenuGroup(
              children: [
                TenturaMenuTile(
                  icon: Icons.map_outlined,
                  title: 'Maps',
                  enabled: true,
                  trailing: TenturaMenuSwitch(value: value, onChanged: (_) {}),
                ),
              ],
            ),
          ),
        ),
      );
      return tester.getSize(find.byType(TenturaMenuTile));
    }

    final loading = await row(null);
    expect(find.byType(Switch).hitTestable(), findsNothing);
    expect(await row(true), loading);
    expect(find.byType(Switch).hitTestable(), findsOneWidget);
  });
}
