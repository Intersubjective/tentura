import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

Future<void> _pump(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      home: TenturaResponsiveScope(
        child: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

// Invoke the public constructor dynamically so the baseline reaches the
// rendered assertions while the optional named arguments are being added.
TenturaMenuTile _customTile(
  Map<Symbol, Object> options, {
  required VoidCallback onTap,
}) {
  final arguments = <Symbol, Object>{
    #icon: Icons.info_outline,
    #title: 'T',
    #subtitle: 'S',
    #onTap: onTap,
  };
  try {
    return Function.apply(TenturaMenuTile.new, [], {...arguments, ...options})
        as TenturaMenuTile;
  } on NoSuchMethodError {
    return Function.apply(TenturaMenuTile.new, [], arguments)
        as TenturaMenuTile;
  }
}

void main() {
  testWidgets(
    'a custom spoken label names one actionable button',
    (
      tester,
    ) async {
      var taps = 0;
      await _pump(
        tester,
        _customTile({#semanticsLabel: 'X'}, onTap: () => taps++),
      );

      expect(find.text('T'), findsOneWidget);
      expect(find.text('S'), findsOneWidget);
      final nodes = find.semantics.byLabel('X').evaluate();
      expect(nodes, hasLength(1));
      expect(find.semantics.byLabel('T').evaluate(), isEmpty);
      expect(find.semantics.byLabel('S').evaluate(), isEmpty);
      final node = nodes.single;
      expect(node.childrenCount, 0);
      final data = node.getSemanticsData();
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      node.owner!.performAction(node.id, SemanticsAction.tap);
      await tester.pump();
      expect(taps, 1);
    },
  );

  testWidgets(
    'subtitle tones preserve the muted default',
    (
      tester,
    ) async {
      const defaultSubtitle = 'Default supporting text';
      await _pump(
        tester,
        TenturaMenuGroup(
          children: [
            TenturaMenuTile(
              icon: Icons.info_outline,
              title: 'Default',
              subtitle: defaultSubtitle,
              onTap: () {},
            ),
            _customTile({#subtitleTone: TenturaTone.info}, onTap: () {}),
          ],
        ),
      );

      final context = tester.element(find.text(defaultSubtitle));
      final muted = tester.widget<Text>(find.text(defaultSubtitle));
      final toned = tester.widget<Text>(find.text('S'));
      expect(find.byIcon(Icons.chevron_right), findsNWidgets(2));
      expect(muted.style?.color, context.tt.textMuted);
      expect(toned.style?.color, context.tt.info);
      expect(toned.style?.color, isNot(muted.style?.color));
    },
  );

  testWidgets('rows meet the touch target and share one text keyline', (
    tester,
  ) async {
    await _pump(
      tester,
      TenturaMenuGroup(
        title: 'Account',
        children: [
          TenturaMenuTile(
            key: const Key('a'),
            icon: Icons.key_outlined,
            title: 'Sign-in methods',
            onTap: () {},
          ),
          TenturaMenuTile(
            key: const Key('b'),
            icon: Icons.notifications_outlined,
            title: 'Notification settings',
            subtitle: 'Push, in app and email',
            onTap: () {},
          ),
        ],
      ),
    );

    for (final key in ['a', 'b']) {
      expect(
        tester.getSize(find.byKey(Key(key))).height,
        greaterThanOrEqualTo(kMinInteractiveDimension),
      );
    }
    expect(
      tester.getTopLeft(find.text('Sign-in methods')).dx,
      tester.getTopLeft(find.text('Notification settings')).dx,
    );
    expect(
      tester.getTopLeft(find.text('Push, in app and email')).dx,
      tester.getTopLeft(find.text('Notification settings')).dx,
    );
    // Navigation rows say they open a page; one divider between two rows.
    expect(find.byIcon(Icons.chevron_right), findsNWidgets(2));
    expect(find.byType(Divider), findsOneWidget);
    expect(find.text('ACCOUNT'), findsOneWidget);
  });

  testWidgets('destructive rows are error-coloured and show no chevron', (
    tester,
  ) async {
    await _pump(
      tester,
      TenturaMenuGroup(
        children: [
          TenturaMenuTile(
            icon: Icons.person_off_outlined,
            title: 'Request profile deletion',
            destructive: true,
            onTap: () {},
          ),
        ],
      ),
    );

    final context = tester.element(find.byType(TenturaMenuTile));
    final title = tester.widget<Text>(find.text('Request profile deletion'));
    expect(title.style?.color, context.tt.danger);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
  });
}
