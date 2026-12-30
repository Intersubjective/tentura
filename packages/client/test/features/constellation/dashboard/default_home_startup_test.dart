import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/app/router/unknown_hash_route_notice.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart'
    show AuthCubit, GetIt;
import 'package:tentura/features/auth/ui/screen/auth_login_screen.dart';
import 'package:tentura/features/auth/ui/screen/recover_screen.dart';
import 'package:tentura/features/constellation/ui/dashboard/field_overview.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../../../support/field_search_wire.dart';
import '../../../support/forward_outcome_wire.dart';
import '../../../support/home_navigation_test_support.dart';
import '../../../support/phone_surface.dart';
import '../../../support/profile_shared_requests_wire.dart';
import '../../../support/statement_activity_wire.dart';
import '../../../support/statement_app_harness.dart';

const _title = 'Help carry the library boxes';
final _overview = find.byType(FieldOverview);
final _errorPanel = find.byType(ScreenLoadErrorPanel);
final _bottomBar = find.byType(HomeBottomNavigationBar);
final _rail = find.byType(NavigationRail);
final _nodes = find.byWidgetPredicate(
  (widget) => switch (widget.key) {
    ValueKey<String>(:final value) => value.startsWith('graph.node.'),
    _ => false,
  },
  description: 'graph nodes',
);

FieldSearchServer _serveRequests(StatementApp app, [bool withRequest = true]) =>
    FieldSearchServer(app.peer)
      ..parts = {
        'requests': [if (withRequest) fieldRequest('B-library', _title)],
      };

void _expectFieldSelected(WidgetTester tester, StatementApp app) {
  expect(app.address, kPathConstellation);
  final index = _rail.evaluate().isNotEmpty
      ? tester.widget<NavigationRail>(_rail).selectedIndex
      : tester.widget<HomeBottomNavigationBar>(_bottomBar).selectedIndex;
  expect(index, 2);
}

/// Record each rendered frame, including the first pumpWidget and retry.
/// Don't throw from a frame callback, and don't schedule an extra frame.
Future<void> _withoutGraphOrRequests(
  WidgetTester tester,
  Future<void> Function() body,
) async {
  final badFrames = <String>[];
  var observing = true;
  void sample(Duration _) {
    if (!observing) return;
    if (find.byType(MyWorkScreen, skipOffstage: false).evaluate().isNotEmpty) {
      badFrames.add('Requests was built');
    }
    if (_nodes.evaluate().isNotEmpty) {
      badFrames.add('a graph node was visible');
    }
    tester.binding.addPostFrameCallback(sample);
  }

  tester.binding.addPostFrameCallback(sample);
  try {
    await body();
  } finally {
    observing = false;
  }
  expect(badFrames.toSet(), isEmpty);
}

void main() {
  for (final (language, compact) in [('en', false), ('ru', true)]) {
    statementTest(
      'An unknown cold hash shows one notice on the Home Field ($language)',
      (tester, app) async {
        UnknownHashRouteNotice.instance.resetForTest();
        addTearDown(UnknownHashRouteNotice.instance.resetForTest);
        _serveRequests(app);
        if (compact) {
          await usePhoneSurface(tester);
        } else {
          tester.view.physicalSize = const Size(1440, 900);
        }
        tester.platformDispatcher.textScaleFactorTestValue = 1;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await app.openAt('/#/nonexistent/route', locale: Locale(language));
        _expectFieldSelected(tester, app);
        final notice = find.byType(SnackBar);
        expect(notice, findsOneWidget);
        expect(
          find.descendant(
            of: notice,
            matching: find.text(
              compact ? 'Эта ссылка недоступна' : "This link isn't available",
              findRichText: true,
            ),
          ),
          findsOneWidget,
        );
        snackbarKey.currentState!.hideCurrentSnackBar();
        await app.settle();
        expect(notice, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final withRequest in [true, false]) {
    statementTest(
      withRequest
          ? 'bare Home paints Overview with the Request returned by Field'
          : 'bare Home paints the empty Overview when Field has no Requests',
      (tester, app) async {
        final server = _serveRequests(app, withRequest);
        await _withoutGraphOrRequests(tester, () async {
          await app.openAt(kPathHome);
          final copy = find.descendant(
            of: _overview,
            matching: find.text(
              withRequest ? _title : 'No open requests in your network yet',
            ),
          );
          if (app.address != kPathConstellation) return;
          await app.until(
            'the Field response is shown',
            () => copy.evaluate().isNotEmpty,
          );
          expect(copy, findsWidgets);
        });
        _expectFieldSelected(tester, app);
        expect(
          server.fieldVariables,
          isNotEmpty,
          reason: 'ConstellationFieldFetch was sent',
        );
        expect(_overview, findsOneWidget);
      },
    );
  }

  statementTest(
    'bare Home shows the Field load error and retries into Overview',
    (
      tester,
      app,
    ) async {
      final server = _serveRequests(app);
      final working = app.peer.surroundings['constellationField'];
      Never refuseField(String _) => throw const PeerRejection(1500);
      app.peer.surroundings['constellationField'] = refuseField;
      await _withoutGraphOrRequests(tester, () async {
        await app.openAt(kPathHome);
        _expectFieldSelected(tester, app);
        await app.until(
          'the shared load error panel opens',
          () => _errorPanel.evaluate().isNotEmpty,
        );
        expect(server.fieldVariables, isNotEmpty);
        final attempts = server.fieldVariables.length;
        app.peer.surroundings['constellationField'] = working;
        final l10n = L10n.of(tester.element(_errorPanel))!;
        await tester.tap(
          find.descendant(
            of: _errorPanel,
            matching: find.text(l10n.myWorkRetry),
          ),
        );
        await app.until(
          'the retried Request is shown in Overview',
          () => find
              .descendant(of: _overview, matching: find.text(_title))
              .evaluate()
              .isNotEmpty,
        );
        expect(_errorPanel, findsNothing);
        expect(server.fieldVariables.length, greaterThan(attempts));
        _expectFieldSelected(tester, app);
      });
    },
  );

  statementTest(
    'an authenticated session on the login route opens Field Overview',
    (
      tester,
      app,
    ) async {
      _serveRequests(app);
      await app.openAt(kPathSignIn);
      expect(find.byType(AuthLoginScreen), findsOneWidget);
      await app.switchTo(accountA);
      _expectFieldSelected(tester, app);
      await app.until(
        'Overview appears after sign-in',
        () => _overview.evaluate().isNotEmpty,
      );
    },
    signedIn: false,
    arrange: (app) => app.peer.session = '',
  );

  statementTest(
    'submitting a valid seed without an invite opens Field Overview',
    (tester, app) async {
      final server = _serveRequests(app);
      await app.openAt(kPathRecover);
      final recovery = find.byType(RecoverScreen);
      expect(app.address, kPathRecover);
      expect(recovery, findsOneWidget);
      final l10n = L10n.of(tester.element(recovery))!;
      final seed = base64UrlEncode(List.filled(kSeedLength, 7));
      await tester.enterText(
        find.descendant(of: recovery, matching: find.byType(TextField)),
        seed,
      );
      final submit = find.widgetWithText(
        FilledButton,
        l10n.recoverFromSeedAction,
      );
      await tester.ensureVisible(submit);
      await tester.pump();
      await tester.tap(submit);
      await app.until(
        'the submitted seed signs in to the recovered account',
        () => GetIt.I<AuthCubit>().state.currentAccountId == accountA.id,
      );
      expect(server.mutations, contains('signIn'));
      await app.settle();
      _expectFieldSelected(tester, app);
      await app.until(
        'Overview appears after recovery',
        () => _overview.evaluate().isNotEmpty,
      );
      expect(recovery, findsNothing);
    },
    signedIn: false,
    arrange: (app) {
      app.peer.session = '';
      Map<String, Object?> signIn(PeerRequest _) {
        app.peer.session = accountA.id;
        return {
          '__typename': 'v2_AuthResponse',
          'subject': accountA.id,
          'access_token': 'token-${accountA.id}',
          'expires_in': 3600,
        };
      }

      app.peer.surroundings['signIn'] = signIn;
    },
  );

  statementTest(
    'opening Home and reading Field news leave personal attention intact',
    (
      tester,
      app,
    ) async {
      final server = _serveRequests(app);
      List<String> attentionWrites() => server.mutations.where((name) {
        final lower = name.toLowerCase();
        return lower.startsWith('attentionmark') ||
            lower.startsWith('attentionclear') ||
            lower.contains('dismiss') ||
            lower.contains('settle') ||
            lower.contains('undo');
      }).toList();
      await app.openAt(kPathHome);
      _expectFieldSelected(tester, app);
      final news = find.byType(DashboardNews);
      final headline = find.descendant(
        of: news,
        matching: find.textContaining(_title, findRichText: true),
      );
      final activityDot = find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.identifier == 'activity-surface-unread-dot',
      );
      void expectPersonalIndicators() {
        expect(
          requestsMarkers(tester),
          showsRequestsMarkers(count: 2, unread: true),
        );
        expect(activityDot, findsOneWidget);
      }

      await app.until(
        'both personal dots and new Field news are shown',
        () =>
            activityDot.evaluate().isNotEmpty &&
            requestsCount.evaluate().isNotEmpty &&
            headline.evaluate().isNotEmpty,
      );
      expectPersonalIndicators();
      expect(attentionWrites(), isEmpty);
      await app.followLink(kPathInbox);
      expect(app.address, kPathInbox);
      expectPersonalIndicators();
      await app.followLink(kPathConstellation);
      expect(headline, findsOneWidget);
      expectPersonalIndicators();
      final l10n = L10n.of(tester.element(news))!;
      await tester.tap(
        find.descendant(
          of: news,
          matching: find.byTooltip(l10n.dashboardMarkAll),
        ),
      );
      await app.until(
        'the Field news row is no longer new',
        () => headline.evaluate().isEmpty,
      );
      expect(headline, findsNothing);
      expectPersonalIndicators();
    },
    arrange: (app) {
      const summary = {
        '__typename': 'v2_AttentionSurfaceSummary',
        'unreadTotal': 2,
        'needsYouTotal': 2,
        'myDeskDot': true,
        'myDeskCount': 2,
        'forYouDot': true,
        'forYouSweepEligible': false,
        'forYouReceiptSweepEligible': false,
      };
      const ownRequestId = 'Bdeskunread01';
      app.peer.surroundings.addAll({
        ...activitySurroundings(
          rows: (_) => [
            attentionStreamRowWire(
              id: 'notice-activity',
              itemKind: 'receipt',
              beaconId: '',
              kind: 'reviewReady',
              title: 'Personal update',
              createdAt: '2026-12-19T10:00:00Z',
            ),
          ],
          unread: (_) => 1,
        ),
        'beacon': (PeerRequest request) => [
          if (request.field.alias?.value == 'authoredNonArchived')
            {
              ...sharedRequestWireRow(ownRequestId, 'Organize the tool shed'),
              'author': {
                '__typename': 'user',
                'id': accountA.id,
                'display_name': accountA.displayName,
                'description': '',
              },
              'admitted_helpers': <Object?>[],
              'help_offers': <Object?>[],
            },
        ],
        'beacon_help_offer': const <Object?>[],
        'beacon_archived': const <Object?>[],
        'attentionMarkers': (PeerRequest request) => {
          '__typename': 'v2_AttentionMarkers',
          'unreadBeaconIds': [
            if ((request.variables['beaconIds'] as List).contains(ownRequestId))
              ownRequestId,
          ],
        },
        'attentionSurfaceSummary': summary,
        'attentionReconcile': {
          '__typename': 'v2_AttentionReconcileResult',
          'createdObligationCount': 0,
          'settledObligationCount': 0,
          'unrepairableObligationCount': 0,
          'summary': summary,
        },
      });
    },
  );

  for (final compact in [true, false]) {
    statementTest(
      'Russian default Home shows five ordered destinations on ${compact ? 'phone' : 'desktop'}',
      (
        tester,
        app,
      ) async {
        _serveRequests(app);
        tester.view.physicalSize = compact
            ? const Size(375, 667)
            : const Size(1280, 800);
        addTearDown(tester.view.resetPhysicalSize);
        tester.platformDispatcher.textScaleFactorTestValue = compact ? 1.3 : 1;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await app.openAt(kPathHome, locale: const Locale('ru'));
        const labels = ['Посты', 'Запросы', 'Поле', 'Активность', 'Профиль'];
        if (compact) {
          expect(_rail, findsNothing);
          expect(
            tester
                .widget<HomeBottomNavigationBar>(_bottomBar)
                .destinations
                .map((destination) => destination.label),
            labels,
          );
        } else {
          expect(_bottomBar, findsNothing);
          expect(
            tester
                .widget<NavigationRail>(_rail)
                .destinations
                .map((destination) => (destination.label as Text).data),
            labels,
          );
        }
        expect(tester.takeException(), isNull);
        _expectFieldSelected(tester, app);
        await app.until(
          'Overview is visible',
          () => _overview.evaluate().isNotEmpty,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
