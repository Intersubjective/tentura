import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

Future<TenturaTokens> _pumpChip(
  WidgetTester tester, {
  required TenturaTone tone,
  String label = 'Helping',
  IconData? icon,
  bool outlined = false,
  String? semanticsLabel,
  double? width,
}) async {
  late TenturaTokens tokens;
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: Builder(
            builder: (context) {
              tokens = context.tt;
              return Center(
                child: SizedBox(
                  width: width,
                  child: TenturaToneChip(
                    label: label,
                    tone: tone,
                    icon: icon,
                    outlined: outlined,
                    semanticsLabel: semanticsLabel,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tokens;
}

BoxDecoration _chipDecoration(WidgetTester tester) {
  final box = tester.widget<DecoratedBox>(
    find.descendant(
      of: find.byType(TenturaToneChip),
      matching: find.byType(DecoratedBox),
    ),
  );
  return box.decoration as BoxDecoration;
}

void main() {
  testWidgets('renders the label', (tester) async {
    await _pumpChip(tester, tone: TenturaTone.good);
    expect(find.text('Helping'), findsOneWidget);
  });

  testWidgets('tones are visually distinct and token-derived', (tester) async {
    final tokens = await _pumpChip(
      tester,
      tone: TenturaTone.good,
    );
    final helping = _chipDecoration(tester).color;

    await _pumpChip(
      tester,
      tone: TenturaTone.info,
      label: 'Following',
    );
    final following = _chipDecoration(tester).color;

    expect(helping, isNot(following));
    expect(helping, tokens.good.withValues(alpha: 0.14));
    expect(following, tokens.info.withValues(alpha: 0.14));
  });

  testWidgets('outlined chip retains tone fill and adds a tone border', (
    tester,
  ) async {
    final tokens = await _pumpChip(tester, tone: TenturaTone.info);
    expect(_chipDecoration(tester).border, isNull);

    await _pumpChip(tester, tone: TenturaTone.info, outlined: true);
    final decoration = _chipDecoration(tester);
    expect(decoration.color, tokens.info.withValues(alpha: 0.14));
    expect(
      decoration.border,
      Border.all(color: tokens.info.withValues(alpha: 0.45)),
    );
  });

  testWidgets('label uses the compact label style', (tester) async {
    await _pumpChip(tester, tone: TenturaTone.info);
    final label = find.text('Helping');
    final tokens = tester.element(label).tt;
    expect(
      tester.widget<Text>(label).style,
      TenturaText.labelSmall(tokens.info),
    );
  });

  testWidgets('exposes the label to semantics once', (tester) async {
    final handle = tester.ensureSemantics();
    await _pumpChip(tester, tone: TenturaTone.good);
    expect(
      find.bySemanticsLabel('Helping'),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets('announces only the custom spoken label when supplied', (
    tester,
  ) async {
    await _pumpChip(
      tester,
      tone: TenturaTone.good,
      semanticsLabel: 'X: Helping',
    );

    expect(find.text('Helping'), findsOneWidget);
    expect(find.bySemanticsLabel('Helping'), findsNothing);
    expect(find.bySemanticsLabel('X: Helping'), findsOneWidget);
  });

  testWidgets('ellipsizes long labels with a leading icon', (tester) async {
    final label = List.filled(30, 'Helping').join(' ');
    await _pumpChip(
      tester,
      tone: TenturaTone.good,
      label: label,
      icon: Icons.favorite,
      width: 120,
    );

    final text = tester.widget<Text>(find.text(label));
    expect(text.maxLines, 1);
    expect(text.overflow, TextOverflow.ellipsis);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders an optional leading icon', (tester) async {
    await _pumpChip(
      tester,
      tone: TenturaTone.good,
      icon: Icons.favorite,
    );
    expect(find.byIcon(Icons.favorite), findsOneWidget);

    await _pumpChip(tester, tone: TenturaTone.good);
    expect(find.text('Helping'), findsOneWidget);
    expect(find.byType(Icon), findsNothing);
  });
}
