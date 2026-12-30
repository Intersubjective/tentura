import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/field_overview.dart';
import 'package:tentura/features/constellation/ui/screen/field_dashboard_screen.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:web/web.dart' as web;

import 'support/e2e_test_helpers.dart';

const _reloadProbe = 'home-overview-reload-probe';
const _result = 'homeOverviewReloadResult';
final _overview = find.byType(FieldOverview);

// Reload a child document: reloading flutter drive's own document would
// discard the test and its result channel. The child uses the real app main.
Future<void> _inspectReload() async {
  final navigation =
      web.window.performance.getEntriesByType('navigation').toDart.single
          as web.PerformanceNavigationTiming;
  if (navigation.type != 'reload') {
    web.window.setProperty(_result.toJS, 'ready'.toJS);
    return;
  }
  await app.main();
  final deadline = DateTime.now().add(const Duration(seconds: 45));
  while (DateTime.now().isBefore(deadline)) {
    // app.main schedules the root widget; Flutter finders require it to be
    // mounted before their first traversal in this fresh document.
    if (WidgetsBinding.instance.rootElement != null &&
        _overview.evaluate().isNotEmpty) {
      web.window.setProperty(_result.toJS, currentAppUrl().toJS);
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  web.window.setProperty(
    _result.toJS,
    'Overview missing at ${currentAppUrl()}'.toJS,
  );
}

Future<void> main() async {
  if (Uri.base.queryParameters.containsKey(_reloadProbe)) {
    await _inspectReload();
    return;
  }
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'login opens Field, all destinations work, and Back and reload return to Overview',
    (tester) async {
      await launchApp(app.main);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('home-overview-history'),
      );
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      await createPublishedBeacon(
        title: uniqueRequestTitle('Field history Request'),
      );
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      await pumpUntil(
        tester,
        () => currentAppUrl() == kPathConstellation,
        label: 'login destination is Field',
      );
      await pumpUntilVisible(tester, _overview);
      final l10n = L10n.of(tester.element(_overview))!;
      final rail = find.byType(NavigationRail);
      final nav = rail.evaluate().isNotEmpty
          ? rail
          : find.byType(HomeBottomNavigationBar);
      for (final (label, path) in [
        (l10n.activityTabConversations, kPathConversations),
        (l10n.myWork, kPathMyWork),
        (l10n.inbox, kPathInbox),
        (l10n.profile, kPathProfile),
        (l10n.constellationNavLabel, kPathConstellation),
      ]) {
        await tapAndSettle(
          tester,
          find.descendant(of: nav, matching: find.text(label)),
        );
        await pumpUntil(
          tester,
          () => currentAppUrl() == path,
          label: '$label opens $path',
        );
      }
      final month = find.descendant(
        of: _overview,
        matching: find.text(l10n.dashboardMonth),
      );
      await pumpUntilVisible(tester, month);
      await tester.ensureVisible(month);
      final dashboard = tester.element(_overview).read<FieldDashboardCubit>();
      await tapAndSettle(tester, month);
      expect(
        tester
            .widget<FieldDashboardScreen>(find.byType(FieldDashboardScreen))
            .section,
        'month',
      );
      expect(currentAppUrl(), '$kPathConstellation/overview/month');
      web.window.history.back();
      await pumpUntil(
        tester,
        () =>
            currentAppUrl() == kPathConstellation &&
            _overview.evaluate().isNotEmpty,
        label: 'browser Back uncovers Overview',
      );
      expect(
        tester.element(_overview).read<FieldDashboardCubit>(),
        same(dashboard),
      );

      final frame = web.HTMLIFrameElement()
        ..style.cssText =
            'position:fixed;inset:0;width:100%;height:100%;border:0;pointer-events:none'
        ..src = Uri.base
            .replace(
              queryParameters: {_reloadProbe: '1'},
              fragment: kPathConstellation,
            )
            .toString();
      web.document.body!.appendChild(frame);
      addTearDown(() {
        if (frame.isConnected) frame.remove();
      });
      const timeout = Duration(seconds: 60);
      String? result() =>
          frame.contentWindow?.getProperty<JSString?>(_result.toJS)?.toDart;
      await pumpUntil(
        tester,
        () => result() == 'ready',
        timeout: timeout,
        label: 'reload probe ready',
      );
      frame.contentWindow!.location.reload();
      await pumpUntil(
        tester,
        () => result() != null && result() != 'ready',
        timeout: timeout,
        label: 'real reload reports its destination',
      );
      expect(result(), kPathConstellation);
    },
  );
}
