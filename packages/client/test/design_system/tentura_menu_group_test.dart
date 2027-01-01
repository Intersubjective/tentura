import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../support/phone_surface.dart';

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
      TenturaMenuGroup.section(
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
    expect(find.text('Account'), findsOneWidget);
    final heading = tester.getTopLeft(find.text('Account'));
    final card = tester.getTopLeft(find.byType(Card));
    expect(heading.dx, closeTo(card.dx, .5));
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

  testWidgets(
    'Account separates only visible rows after a seed lookup finds none',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final l10n = lookupL10n(const Locale('ru'));
      final seedLookup = Completer<String?>();
      final account = find.byType(TenturaMenuGroup);
      await _pump(
        tester,
        TenturaMenuGroup.section(
          title: l10n.settingsSectionAccount,
          children: [
            // Settings now omits the row before building the group. Reproduce
            // the original composition: the lookup lives inside the first row,
            // so its widget stays in the group even when there is no seed.
            FutureBuilder<String?>(
              future: seedLookup.future,
              builder: (context, snapshot) {
                final seed = snapshot.data;
                if (seed == null || seed.isEmpty)
                  return const SizedBox.shrink();
                return TenturaMenuTile(
                  icon: Icons.remove_red_eye_outlined,
                  title: l10n.showSeed,
                );
              },
            ),
            TenturaMenuTile(
              icon: Icons.key_outlined,
              title: l10n.signInsAndAccess,
            ),
            TenturaMenuTile(
              icon: Icons.notifications_outlined,
              title: l10n.notificationSettings,
            ),
          ],
        ),
      );
      seedLookup.complete(null);
      await tester.pumpAndSettle();

      final signIn = find.widgetWithText(ListTile, l10n.signInsAndAccess);
      final notifications = find.widgetWithText(
        ListTile,
        l10n.notificationSettings,
      );
      expect(find.text(l10n.showSeed), findsNothing);
      expect(signIn, findsOneWidget);
      expect(notifications, findsOneWidget);
      expect(tester.takeException(), isNull);

      final dividers = find.descendant(
        of: account,
        matching: find.byType(Divider),
      );
      final dividerTops = [
        for (var i = 0; i < dividers.evaluate().length; i++)
          tester.getTopLeft(dividers.at(i)).dy,
      ];
      expect(
        dividerTops,
        everyElement(greaterThanOrEqualTo(tester.getBottomLeft(signIn).dy)),
        reason: 'No divider should appear above the first visible row',
      );
      expect(dividers, findsOneWidget);
      expect(
        tester.getBottomLeft(dividers).dy,
        lessThanOrEqualTo(tester.getTopLeft(notifications).dy),
        reason: 'The divider should separate the two visible rows',
      );
    },
  );

  testWidgets('dividers start where the titles do', (tester) async {
    for (final leadingIcons in [true, false]) {
      await _pump(
        tester,
        TenturaMenuGroup(
          leadingIcons: leadingIcons,
          children: [
            for (final title in ['A', 'B'])
              if (leadingIcons)
                TenturaMenuTile(icon: Icons.info_outline, title: title)
              else
                ListTile(title: Text(title)),
          ],
        ),
      );
      final divider = tester.widget<Divider>(find.byType(Divider));
      expect(
        tester.getTopLeft(find.byType(Divider)).dx + divider.indent!,
        tester.getTopLeft(find.text('B')).dx,
      );
    }
  });
}
