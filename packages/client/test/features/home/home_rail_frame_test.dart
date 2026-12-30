// Home's rail beside root routes: five destinations from the shared list, and
// the account avatar at the rail's foot in addition to the Profile destination.

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/app/router/home_tab_branches.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/features/home/ui/widget/account_nav_bar_avatar.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/fake_app_navigator.dart';
import 'ui/rail_expectations.dart';
import 'ui/rail_account_status_expectations.dart';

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
      builder: (_, child) => GetIt.I.isRegistered<ProfileCubit>()
          ? BlocProvider<ProfileCubit>.value(
              value: GetIt.I<ProfileCubit>(),
              child: child,
            )
          : child!,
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

class _SignedIn extends Fake implements AuthCubit {
  @override
  AuthState get state => AuthState(
    updatedAt: DateTime.utc(2026),
    currentAccountId: 'Uviewer000001',
  );

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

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
  for (final size in [regularWindow, expandedWindow, shortWindow]) {
    testWidgets(
      'the rail keeps pausing controls and one Profile entry at $size',
      (tester) async {
        final navigator = registerFakeAppNavigator();
        final viewer = RailStatusProfile(availabilityTodayUtc());
        GetIt.I
          ..registerSingleton<AuthCubit>(_SignedIn())
          ..registerSingleton<ProfileCubit>(viewer);
        addTearDown(() async {
          if (GetIt.I.isRegistered<ProfileCubit>()) {
            await GetIt.I.unregister<ProfileCubit>();
          }
          await GetIt.I.unregister<AuthCubit>();
          await viewer.close();
        });
        await _pump(tester, selectedTab: HomeTab.work, size: size);
        await tester.pumpAndSettle();
        await exerciseRailPausedStatus(tester, viewer, size, navigator);
      },
    );
  }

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
      expectRailAvatar(tester, selected: false);
    },
  );

  for (final size in [regularWindow, expandedWindow]) {
    testWidgets('the one Profile avatar aligns with its rail label at $size', (
      tester,
    ) async {
      await _pump(tester, selectedTab: HomeTab.me, size: size);
      expect(_rail(tester).selectedIndex, 4);
      expectRailAvatar(tester, selected: true);
      final avatar = tester.getRect(inRail(find.byType(AccountNavBarAvatar)));
      final label = tester.getRect(railLabel('Profile'));
      if (size == expandedWindow) {
        expect(avatar.right, lessThan(label.left));
        expect(avatar.center.dy, closeTo(label.center.dy, 1));
      } else {
        expect(avatar.bottom, lessThanOrEqualTo(label.top));
        expect(avatar.center.dx, closeTo(label.center.dx, 1));
      }
    });
  }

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
      tester.getSemantics(railLabel('Profile')),
      isSemantics(isButton: true, isFocusable: true, hasTapAction: true),
    );
    semantics.dispose();
  });

  testWidgets('the fifth destination is the selectable Profile button', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, selectedTab: HomeTab.work);
    final entry = railLabel('Profile');

    final node = tester.getSemantics(entry);
    expect(
      node,
      isSemantics(
        isButton: true,
        hasSelectedState: true,
        isSelected: false,
        hasTapAction: true,
      ),
    );

    expect(node.label, startsWith('Profile'));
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
