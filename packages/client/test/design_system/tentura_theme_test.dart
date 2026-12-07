import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import '../support/typography_expectations.dart';

void main() {
  for (final (width, windowClass, pageSize, pageLine, detailSize, detailLine)
      in const [
        (375.0, WindowClass.compact, 36.0, 40.0, 28.0, 34.0),
        (720.0, WindowClass.regular, 44.0, 48.0, 36.0, 42.0),
        (1024.0, WindowClass.expanded, 44.0, 48.0, 36.0, 42.0),
      ]) {
    testWidgets(
      'Roboto Flex typography supplies every theme role at ${windowClass.name} width',
      (tester) async {
        late TextTheme text;
        await tester.pumpWidget(
          MaterialApp(
            theme: TenturaTheme.light(),
            home: MediaQuery(
              data: MediaQueryData(size: Size(width, 667)),
              child: TenturaResponsiveScope(
                child: Builder(
                  builder: (context) {
                    expect(context.windowClass, windowClass);
                    text = Theme.of(context).textTheme;
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          ),
        );
        for (final (role, style, size, lineHeight, weight) in [
          ('displaySmall', text.displaySmall, pageSize, pageLine, 700),
          ('headlineSmall', text.headlineSmall, detailSize, detailLine, 650),
          ('displayLarge', text.displayLarge, 57.0, 64.0, 400),
          ('displayMedium', text.displayMedium, 45.0, 52.0, 400),
          ('headlineLarge', text.headlineLarge, 32.0, 40.0, 650),
          ('headlineMedium', text.headlineMedium, 28.0, 36.0, 650),
          ('titleLarge', text.titleLarge, 20.0, 26.0, 650),
          ('titleMedium', text.titleMedium, 18.0, 24.0, 600),
          ('titleSmall', text.titleSmall, 16.0, 22.0, 600),
          ('bodyLarge', text.bodyLarge, 18.0, 26.0, 400),
          ('bodyMedium', text.bodyMedium, 16.0, 24.0, 400),
          ('bodySmall', text.bodySmall, 14.0, 20.0, 400),
          ('labelLarge', text.labelLarge, 14.0, 20.0, 600),
          ('labelMedium', text.labelMedium, 12.0, 16.0, 600),
          ('labelSmall', text.labelSmall, 12.0, 16.0, 650),
        ]) {
          expectRobotoFlexStyle(
            style,
            size: size,
            lineHeight: lineHeight,
            weight: weight,
            role: role,
            letterSpacing: role == 'labelSmall' ? 0.5 : null,
          );
        }
      },
    );
  }

  testWidgets('TenturaTheme exposes TenturaTokens extension', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: Builder(
          builder: (context) {
            final tt = context.tt;
            return Scaffold(
              body: Text(
                'x',
                style: TenturaText.status(tt.info),
              ),
            );
          },
        ),
      ),
    );
    expect(find.text('x'), findsOneWidget);
  });

  testWidgets('TenturaStatusText renders', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: const Scaffold(
          body: TenturaStatusText('active', tone: TenturaTone.good),
        ),
      ),
    );
    expect(find.text('active'), findsOneWidget);
  });

  testWidgets('NavigationBar selected label uses onSurface (light)', (
    tester,
  ) async {
    late ColorScheme scheme;
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: Builder(
          builder: (context) {
            scheme = Theme.of(context).colorScheme;
            return Scaffold(
              bottomNavigationBar: NavigationBar(
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.inbox_outlined),
                    selectedIcon: Icon(Icons.inbox),
                    label: 'A',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.work_outline),
                    selectedIcon: Icon(Icons.work),
                    label: 'B',
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );

    final barFinder = find.byType(NavigationBar);
    expect(barFinder, findsOneWidget);

    final selectedLabel = tester.widget<Text>(
      find.descendant(of: barFinder, matching: find.text('A')),
    );
    final unselectedLabel = tester.widget<Text>(
      find.descendant(of: barFinder, matching: find.text('B')),
    );

    expect(selectedLabel.style?.color, scheme.onSurface);
    expect(unselectedLabel.style?.color, scheme.onSurfaceVariant);

    final selectedIconCtx = tester.element(
      find.descendant(of: barFinder, matching: find.byIcon(Icons.inbox)),
    );
    // Same tonal indicator in both modes (UI review #196).
    expect(IconTheme.of(selectedIconCtx).color, scheme.onPrimaryContainer);
  });

  testWidgets('NavigationBar selected label uses onSurface (dark)', (
    tester,
  ) async {
    late ColorScheme scheme;
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.dark(),
        home: Builder(
          builder: (context) {
            scheme = Theme.of(context).colorScheme;
            return Scaffold(
              bottomNavigationBar: NavigationBar(
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.inbox_outlined),
                    selectedIcon: Icon(Icons.inbox),
                    label: 'A',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.work_outline),
                    selectedIcon: Icon(Icons.work),
                    label: 'B',
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );

    final barFinder = find.byType(NavigationBar);
    expect(barFinder, findsOneWidget);

    final selectedLabel = tester.widget<Text>(
      find.descendant(of: barFinder, matching: find.text('A')),
    );
    final unselectedLabel = tester.widget<Text>(
      find.descendant(of: barFinder, matching: find.text('B')),
    );

    expect(selectedLabel.style?.color, scheme.onSurface);
    expect(unselectedLabel.style?.color, scheme.onSurfaceVariant);

    final selectedIconCtx = tester.element(
      find.descendant(of: barFinder, matching: find.byIcon(Icons.inbox)),
    );
    expect(
      IconTheme.of(selectedIconCtx).color,
      scheme.onPrimaryContainer,
    );
  });
}
