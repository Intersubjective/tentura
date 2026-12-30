// Home's rail beside root routes: five destinations from the shared list, and
// the account avatar at the rail's foot in addition to the Profile destination.

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/app/router/home_tab_branches.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/widget/home_rail_account_footer.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'ui/rail_expectations.dart';

Future<void> _pump(
  WidgetTester tester, {
  required HomeTab selectedTab,
  Size size = const Size(1280, 800),
  Locale locale = const Locale('en'),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: HomeRailFrame(
          selectedTab: selectedTab,
          child: const Scaffold(body: Text('route')),
        ),
      ),
    ),
  );
}

NavigationRail _rail(WidgetTester tester) =>
    tester.widget<NavigationRail>(find.byType(NavigationRail));

HomeRailAccountFooter _avatar(WidgetTester tester) =>
    tester.widget<HomeRailAccountFooter>(find.byType(HomeRailAccountFooter));

/// The role Flutter's web engine gives [node]: the button flag, or a tappable
/// node without children, is a button; any other node with children is a
/// group (what #338 saw on Activity and Field).
String _webRole(SemanticsNode node) {
  final data = node.getSemanticsData();
  if (data.flagsCollection.isButton) return 'button';
  if (node.childrenCount > 0) return 'group';
  return data.hasAction(SemanticsAction.tap) ? 'button' : 'generic';
}

const _destinationLabels = [
  'Posts',
  'Requests',
  'Field',
  'Activity',
  'Profile',
];

void main() {
  for (final size in const [Size(760, 800), Size(1280, 800)]) {
    testWidgets(
      'Profile navigation: fifth avatar follows selection at ${size.width}',
      (tester) async {
        for (final tab in [HomeTab.work, HomeTab.me]) {
          await _pump(tester, selectedTab: tab, size: size);
          await tester.pumpAndSettle();
          final nav = _rail(tester);
          expect(
            nav.destinations.map((d) => (d.label as Text).data),
            _destinationLabels,
          );
          expectRailWidth(tester, extended: size.width == 1280);
          for (final label in _destinationLabels) {
            expectLabelInWindow(tester, railLabel(label), size);
          }
          expect(nav.selectedIndex, tab == HomeTab.me ? 4 : 1);
          expectRailAvatar(tester, selected: tab == HomeTab.me);
          expect(tester.takeException(), isNull);
        }
      },
    );
  }
  for (final size in [regularWindow, expandedWindow]) {
    testWidgets(
      'root route rail gives only Field a disk at ${size.width.toInt()} pixels',
      (tester) async {
        await _pump(tester, selectedTab: HomeTab.work, size: size);
        expectRailWidth(tester, extended: size == expandedWindow);
        expectLabelInWindow(tester, inRail(find.text('Field')), size);
        final unselected = expectOnlyFieldRailDisk(tester);
        await _pump(tester, selectedTab: HomeTab.constellation, size: size);
        await tester.pumpAndSettle();
        expect(_rail(tester).selectedIndex, 2);
        expectLabelInWindow(tester, inRail(find.text('Field')), size);
        expect(expectOnlyFieldRailDisk(tester), isNot(unselected));
      },
    );
  }

  group('Root route rail composer accessibility', () {
    for (final (language, name) in [
      ('en', 'New request'),
      ('ru', 'Новый запрос'),
    ]) {
      testWidgets('the create button beside a root route is named $name', (
        tester,
      ) async {
        await _pump(
          tester,
          selectedTab: HomeTab.work,
          size: expandedWindow,
          locale: Locale(language),
        );
        expect(
          tester.getSemantics(railFab),
          isSemantics(
            label: name,
            isButton: true,
            isFocusable: true,
            hasTapAction: true,
          ),
        );
      });
    }

    testWidgets('accessibility focus keeps the create button name', (
      tester,
    ) async {
      await _pump(tester, selectedTab: HomeTab.work, size: expandedWindow);

      final button = tester.getSemantics(railFab);
      final buttonId = button.id;
      final name = button.getSemanticsData().label;
      expect(button, isSemantics(isFocused: false));
      button.owner!.performAction(buttonId, SemanticsAction.focus);
      await tester.pump();

      final focused = tester.getSemantics(railFab);
      expect(focused.id, buttonId);
      expect(focused, isSemantics(isFocused: true));
      expect(
        [name, focused.getSemanticsData().label],
        ['New request', 'New request'],
      );
    });
  });

  testWidgets(
    'Profile navigation: rail shows Posts, Requests, Field, Activity, Profile in order',
    (
      tester,
    ) async {
      await _pump(tester, selectedTab: HomeTab.conversations);

      expect(
        [
          for (final d in _rail(tester).destinations) (d.label as Text).data,
        ],
        ['Posts', 'Requests', 'Field', 'Activity', 'Profile'],
      );
      expect(_rail(tester).selectedIndex, 0);
      expect(_avatar(tester).selected, isFalse);
    },
  );

  testWidgets(
    'Profile navigation: the avatar sits at the rail foot, below every destination',
    (
      tester,
    ) async {
      await _pump(tester, selectedTab: HomeTab.work);

      final avatar = tester.getRect(find.byType(HomeRailAccountFooter));
      expect(railLabel('Profile'), findsOneWidget);
      final people = tester.getRect(railLabel('Profile'));
      expect(avatar.top, greaterThan(people.bottom));
      expect(avatar.bottom, greaterThan(800 - 100));
    },
  );

  testWidgets(
    'Profile navigation: extended rail: a divider, then the avatar with a label',
    (
      tester,
    ) async {
      await _pump(tester, selectedTab: HomeTab.work);

      final footer = find.byType(HomeRailAccountFooter);
      expect(_avatar(tester).extended, isTrue);
      expect(
        find.descendant(of: footer, matching: find.byType(Divider)),
        findsOneWidget,
      );
      // No profile loaded in this harness: the label falls back to «Profile».
      expect(
        find.descendant(of: footer, matching: find.text('Profile')),
        findsOneWidget,
      );
      expect(railLabel('Profile'), findsOneWidget);
      // The label starts where the destinations' labels do.
      expect(
        tester
            .getTopLeft(
              find.descendant(of: footer, matching: find.text('Profile')),
            )
            .dx,
        closeTo(tester.getTopLeft(railLabel('Profile')).dx, 1),
      );
    },
  );

  testWidgets('collapsed rail: the label sits under the avatar', (
    tester,
  ) async {
    await _pump(tester, selectedTab: HomeTab.work, size: const Size(760, 800));

    expect(_avatar(tester).extended, isFalse);
    final footer = find.byType(HomeRailAccountFooter);
    final label = tester.getRect(
      find.descendant(of: footer, matching: find.text('Profile')),
    );
    final glyph = tester.getRect(
      find.descendant(of: footer, matching: find.byType(Icon)),
    );
    expect(label.top, greaterThan(glyph.bottom));
    expect(label.center.dx, closeTo(glyph.center.dx, 1));
  });

  testWidgets(
    'Profile navigation: Profile selects both its destination and the footer',
    (
      tester,
    ) async {
      await _pump(tester, selectedTab: HomeTab.me);

      expect(_rail(tester).selectedIndex, 4);
      expect(_avatar(tester).selected, isTrue);
    },
  );

  for (final tab in HomeTab.values) {
    testWidgets('a root route with $tab selected keeps the rail FAB', (
      tester,
    ) async {
      await _pump(tester, selectedTab: tab, size: expandedWindow);
      expect(find.text('route'), findsOneWidget);
      expectRailFab(tester);
      expect(railFab.hitTestable(), findsOneWidget);
    });
  }

  testWidgets('compact windows get no rail', (tester) async {
    await _pump(tester, selectedTab: HomeTab.work, size: const Size(390, 800));

    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.text('route'), findsOneWidget);
  });

  testWidgets('the account entry is reachable by keyboard and screen reader', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, selectedTab: HomeTab.work);

    expect(
      tester.getSemantics(find.byKey(HomeRailAccountFooter.footerKey)),
      isSemantics(isButton: true, isFocusable: true, hasTapAction: true),
    );
    semantics.dispose();
  });

  testWidgets('semantic focus moves Flutter focus to the account entry', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, selectedTab: HomeTab.work);
    final entry = find.byKey(HomeRailAccountFooter.footerKey);

    final node = tester.getSemantics(entry);
    expect(
      node,
      isSemantics(
        label: 'Profile',
        isButton: true,
        isFocusable: true,
        isFocused: false,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );

    // What the web engine sends when Tab lands on the DOM node.
    node.owner!.performAction(
      node.id,
      SemanticsAction.focus,
    );
    await tester.pump();

    final focused = FocusManager.instance.primaryFocus!.context!;
    expect(
      find.descendant(
        of: entry,
        matching: find.byElementPredicate((e) => e == focused),
      ),
      findsOneWidget,
    );
    expect(
      tester.getSemantics(entry),
      isSemantics(label: 'Profile', isFocusable: true, isFocused: true),
    );
    semantics.dispose();
  });

  // #338: Activity and Field were exposed as unnamed groups beside three
  // buttons. Each destination is one node: a button, tappable, with its
  // selected state and its own label.
  for (final size in const [Size(1280, 800), Size(760, 800)]) {
    testWidgets('#338 every destination is a named button at ${size.width}', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, selectedTab: HomeTab.inbox, size: size);

      for (final label in _destinationLabels) {
        final node = tester.getSemantics(railLabel(label));
        expect(
          node,
          isSemantics(
            isButton: true,
            hasTapAction: true,
            hasSelectedState: true,
            isSelected: label == 'Activity',
          ),
          reason: label,
        );
        expect(node.label, contains(label), reason: label);
        expect(_webRole(node), 'button', reason: label);
      }
      semantics.dispose();
    });
  }
}
