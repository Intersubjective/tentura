import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/home/domain/entity/home_activation.dart';
import 'package:tentura/features/home/domain/port/home_orientation_preferences_port.dart';
import 'package:tentura/features/home/ui/widget/home_orientation_panel.dart';
import 'package:tentura/features/home/ui/screen/home_screen.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/inbox/ui/screen/conversations_screen.dart';
import 'package:tentura/features/inbox/ui/screen/inbox_screen.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/features/notification/domain/entity/notification_permission_status.dart';
import 'package:tentura/features/notification/ui/widget/notification_permission_banner.dart';
import 'package:tentura/features/profile/ui/screen/profile_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/fake_app_navigator.dart';
import '../../support/orientation_rows.dart';
import '../../support/phone_surface.dart';
import '../my_work/requests_setup_test_support.dart';
import '../my_work/requests_title_test_support.dart';
import '../settings/email_discoverability_surfaces_test.dart'
    show EmailPrivacyTestApp;

Future<void> _visitHomeRoots(
  WidgetTester tester,
  void Function(String tab) observe,
) async {
  await usePhoneSurface(tester);
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = kPhoneSurface;
  addTearDown(tester.view.reset);
  final app = EmailPrivacyTestApp.create(tester, enabled: false);
  await app.start(
    notificationPermission: NotificationPermissionStatus.notDetermined,
  );
  await app.waitForEmail();
  final nav = find.byType(HomeBottomNavigationBar);
  final l10n = L10n.of(tester.element(nav))!;
  expect(find.byType(MyWorkScreen), findsOneWidget);
  observe(l10n.myWork);
  for (final (label, screen) in [
    (l10n.inbox, InboxScreen),
    (l10n.activityTabConversations, ConversationsScreen),
    (l10n.profile, ProfileScreen),
    (l10n.myWork, MyWorkScreen),
  ]) {
    final destination = descendantOf(nav, find.text(label)).hitTestable();
    expect(destination, findsOneWidget);
    await tester.tap(destination);
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(screen), findsOneWidget, reason: label);
    expect(tester.takeException(), isNull);
    observe(label);
  }
  await app.stop();
}

class _FirstRun extends Fake implements HomeOrientationPreferencesPort {
  bool dismissed = false;

  @override
  Future<bool> isActivated({required String userId}) async => false;

  @override
  Future<bool> isOrientationDismissed({required String userId}) async =>
      dismissed;

  @override
  Future<void> setOrientationDismissed({required String userId}) async =>
      dismissed = true;

  @override
  Future<OrientationDebugOverride> getDebugOverride() async =>
      OrientationDebugOverride.auto;
}

void main() {
  group('orientation from the first-run Requests panel', () {
    setUpRequestsTitleTests();
    testWidgets(
      'a first-run user can open each current destination and dismiss the panel',
      (tester) async {
        final navigator = registerFakeAppNavigator();
        final preferences = _FirstRun();
        await mountRequests(
          tester,
          stubRequestsDesk(loadedRequests()),
          orientationPreferences: preferences,
          size: kPhoneSurface,
        );
        final panel = find.byType(HomeOrientationPanel);
        expect(panel, findsOneWidget);
        expect(find.text('Welcome to Tentura'), findsOneWidget);
        final expected = <NavIntent>[];
        for (final (label, _, tab) in orientationDestinations) {
          final opener = find.byKey(HomeOrientationPanel.howItWorksKey);
          await tester.ensureVisible(opener);
          await tester.pumpAndSettle();
          await tester.tap(opener.hitTestable());
          await tester.pumpAndSettle();
          expect(orientationContent, findsOneWidget);
          final row = orientationRow(label);
          expect(row, findsOneWidget);
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          await tester.tap(row.hitTestable());
          await tester.pumpAndSettle();
          expected.add(NavIntent('openHomeTab', {'tab': tab}));
          expect(navigator.intents, expected);
          expect(orientationContent, findsNothing);
        }
        final dismiss = find.byKey(TestIds.key(TestIds.orientationDismiss));
        await tester.ensureVisible(dismiss);
        await tester.pumpAndSettle();
        await tester.tap(dismiss.hitTestable());
        await tester.pumpAndSettle();
        expect(preferences.dismissed, isTrue);
        expect(panel, findsNothing);
      },
    );
  });

  group('Profile navigation: setup across signed-in home roots', () {
    testWidgets(
      'no notification banner or prompt frame above any signed-in home root',
      (tester) async {
        final observed = <(String, int, int)>[];
        await _visitHomeRoots(tester, (tab) {
          final home = find.byType(HomeScreen);
          observed.add((
            tab,
            descendantOf(
              home,
              find.byWidgetPredicate(
                (widget) =>
                    widget.runtimeType.toString() ==
                    'NotificationPermissionPromptFrame',
              ),
            ).evaluate().length,
            descendantOf(
              home,
              find.byType(NotificationPermissionBanner),
            ).evaluate().length,
          ));
        });
        expect(observed.length, 5);
        expect(
          observed.where((entry) => entry.$2 != 0 || entry.$3 != 0),
          isEmpty,
        );
      },
    );

    testWidgets('only the Requests tab offers unfinished setup', (
      tester,
    ) async {
      final counts = <int>[];
      await _visitHomeRoots(tester, (_) {
        counts.add(setupChip.evaluate().length);
        expect(setupPanel, findsNothing);
      });
      expect(counts, [1, 0, 0, 0, 1]);
    });
  });
}
