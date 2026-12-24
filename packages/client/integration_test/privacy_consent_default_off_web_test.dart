import 'dart:js_interop';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:mockito/mockito.dart' show Mock;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:logging/logging.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/app/app.dart' show App;
import 'package:tentura/data/service/firebase_service.dart';
import 'package:tentura/env.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/geo/ui/dialog/choose_location_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';
import 'package:tentura/features/settings/ui/screen/settings_screen.dart';

import '../test/support/privacy/geo_picker_dependencies.dart';
import '../test/support/privacy/maps_scripts_web.dart';
import '../test/support/privacy/privacy_choices_contract.dart';

import 'support/e2e_test_helpers.dart';

const _reloadProbe = 'privacy-reload-probe';
const _bootMarker = 'data-privacy-reload-ready';

bool _isFirebaseSdkUrl(String url) {
  final uri = Uri.tryParse(url);
  return uri != null &&
      (uri.path.contains('/firebasejs/') ||
          RegExp(
            r'/firebase-(?:app|messaging)(?:-compat)?\.js$',
          ).hasMatch(uri.path));
}

Set<String> _firebaseSdkResources() {
  final scripts = web.document.querySelectorAll('script[src]');
  return {
    for (final entry
        in web.window.performance.getEntriesByType('resource').toDart)
      if (_isFirebaseSdkUrl(entry.name)) entry.name,
    for (var index = 0; index < scripts.length; index++)
      if ((scripts.item(index)! as web.HTMLScriptElement).src case final url
          when _isFirebaseSdkUrl(url))
        url,
  };
}

Future<void> main() async {
  // The secondary tab must run the same app boot, not the test driver. Its
  // marker is on the document so a hard reload must produce a new one.
  if (Uri.base.queryParameters.containsKey(_reloadProbe)) {
    await app.main();
    final auth = GetIt.I<AuthCubit>();
    if (auth.state.isBootstrapping) {
      await auth.stream.firstWhere((state) => !state.isBootstrapping);
    }
    final settings = GetIt.I<SettingsRepositoryPort>();
    final optedIn = await readMapsChoice(settings);
    web.document.documentElement!.setAttribute(
      _bootMarker,
      optedIn ? 'on' : 'off',
    );
    return;
  }
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // flutter drive starts a fresh browser profile for this target.
  testWidgets(
    'a fresh browser opens Tentura without Maps, Firebase scripts, or a push worker',
    (
      tester,
    ) async {
      await launchApp(app.main);
      await pumpUntil(
        tester,
        () =>
            web.document.readyState == 'complete' &&
            GetIt.I.isRegistered<AuthCubit>() &&
            !GetIt.I<AuthCubit>().state.isBootstrapping,
        label: 'page load and app boot complete',
        timeout: const Duration(seconds: 60),
      );
      final maps = web.document.querySelectorAll(
        'script[src*="maps.googleapis.com"]',
      );
      final workers =
          (await web.window.navigator.serviceWorker.getRegistrations().toDart)
              .toDart;
      final pushScopes = workers
          .map((worker) => Uri.parse(worker.scope).path)
          .where(
            (scope) => scope.startsWith('/firebase-cloud-messaging-push-scope'),
          );
      expect(
        {
          'Maps scripts': maps.length,
          'push worker scopes': pushScopes.toList(),
          'Firebase SDK resources': _firebaseSdkResources().toList(),
        },
        {
          'Maps scripts': 0,
          'push worker scopes': <String>[],
          'Firebase SDK resources': <String>[],
        },
      );
    },
  );

  testWidgets(
    'Maps opt-in loads one configured script and withdrawal stops it on browser reload',
    (
      tester,
    ) async {
      await launchApp(app.main);
      // Let the pending runApp frame install the real root before replacing it
      // with the picker harness; otherwise it can overwrite the test widget.
      await pumpUntilVisible(tester, find.byType(App));
      await pumpUntil(
        tester,
        () => !GetIt.I<AuthCubit>().state.isBootstrapping,
        label: 'auth boot before mounting the picker',
      );
      // Use a non-secret key to observe the script URL; no API response is needed.
      GetIt.I.pushNewScope(scopeName: _reloadProbe);
      addTearDown(() async {
        if (GetIt.I.currentScopeName == _reloadProbe) await GetIt.I.popScope();
      });
      registerGeoPickerDependencies();
      Future<void> render(Widget home) => tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: TenturaTheme.light(),
          home: home,
        ),
      );
      await render(const ChooseLocationDialog());
      final allow = findConsentControl(allowMapsId);
      await pumpUntilVisible(tester, allow);
      final decline = findConsentControl(declineMapsId);

      expect(mapsScriptUrls(), isEmpty);
      expect(
        allow,
        findsOneWidget,
        reason: 'Ask before activating Maps on the web',
      );
      expect(decline, findsOneWidget);
      await tester.tap(allow);
      await pumpUntil(
        tester,
        () => mapsBootstrapUrls().isNotEmpty,
        label: 'opt-in loads the Maps script',
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(mapsBootstrapUrls().map((url) => url.queryParameters['key']), [
        consentTestMapsKey,
      ]);
      expect(await readMapsChoice(GetIt.I<SettingsRepositoryPort>()), isTrue);

      final router = _PrivacySettingsRouter();
      await render(
        TenturaResponsiveScope(
          child: RouterScope(
            controller: router,
            stateHash: 0,
            inheritableObserversBuilder: () => const [],
            child: StackRouterScope(
              controller: router,
              stateHash: 0,
              child: const SettingsScreen(),
            ),
          ),
        ),
      );
      final mapsSwitch = find.descendant(
        of: findConsentControl(mapsChoiceId),
        matching: find.byType(Switch),
        matchRoot: true,
      );
      await pumpUntilVisible(tester, mapsSwitch);
      expect(tester.widget<Switch>(mapsSwitch).value, isTrue);
      await tester.ensureVisible(mapsSwitch);
      await tester.tap(mapsSwitch);
      // A read can see an in-progress transaction. Wait for the control to
      // finish saving before the test tears the database connection down.
      await pumpUntil(tester, () {
        final control = tester.widget<Switch>(mapsSwitch);
        return !control.value && control.onChanged != null;
      }, label: 'Maps withdrawal is saved');
      expect(await readMapsChoice(GetIt.I<SettingsRepositoryPort>()), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      // Release the opener's database before another tab boots against it.
      await GetIt.I.reset();

      final url = Uri.parse(
        web.window.location.href,
      ).replace(queryParameters: {_reloadProbe: '1'}, fragment: '');
      final popup = web.window.open(
        url.toString(),
        '_blank',
        'popup,width=375,height=667',
      );
      expect(
        popup,
        isNotNull,
        reason: 'Chrome opens a same-origin inspection tab',
      );
      final tab = popup!;
      Future<void> observeBoot() async {
        final deadline = DateTime.now().add(const Duration(seconds: 45));
        String? marker;
        while (DateTime.now().isBefore(deadline)) {
          marker = tab.document.documentElement?.getAttribute(_bootMarker);
          if (tab.document.readyState == 'complete' &&
              (marker == 'off' || marker == 'on')) {
            break;
          }
          tab.focus();
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(
          marker,
          'off',
          reason: 'A new app boot reads the saved withdrawal',
        );
        expect(
          tab.document
              .querySelectorAll('script[src*="maps.googleapis.com"]')
              .length,
          0,
        );
      }

      try {
        await observeBoot();
        tab.document.documentElement!.setAttribute(
          _bootMarker,
          'before reload',
        );
        tab.location.reload();
        await observeBoot();
      } finally {
        tab.close();
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets(
    'configured Firebase startup makes no SDK requests before push opt-in',
    (tester) async {
      await launchApp(app.main);
      // The local app env has no Firebase credentials. Exercise the same startup
      // factory with a valid-shaped config and no injected probe or initializer.
      // Catch attempted dynamic imports even when the SDK CDN is unreachable.
      // This is the last case because a document keeps a CSP after node removal.
      final blocked = <String>{};
      final listener = ((web.Event event) {
        final violation = event as web.SecurityPolicyViolationEvent;
        if (violation.blockedURI.startsWith('https://www.gstatic.com') ||
            _isFirebaseSdkUrl(violation.blockedURI)) {
          blocked.add(violation.blockedURI);
        }
      }).toJS;
      web.document.addEventListener('securitypolicyviolation', listener);
      addTearDown(
        () => web.document.removeEventListener(
          'securitypolicyviolation',
          listener,
        ),
      );
      final policy = web.document.createElement('meta') as web.HTMLMetaElement
        ..httpEquiv = 'Content-Security-Policy'
        ..content =
            "script-src 'self' 'unsafe-inline' 'unsafe-eval' blob: data:";
      web.document.head!.appendChild(policy);
      final before = _firebaseSdkResources();
      final service = await FirebaseService.create(
        env: const Env(
          firebaseApiKey: 'AIzaSyExampleKey',
          firebaseAppId: '1:123456789:web:abcdef123456',
          firebaseProjectId: 'tentura-test',
          firebaseMessagingSenderId: '123456789',
        ),
        logger: Logger('firebase-privacy-browser'),
        initTimeout: const Duration(seconds: 3),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        {...blocked, ..._firebaseSdkResources().difference(before)},
        isEmpty,
        reason:
            'Off means no Firebase script request, even with valid configuration',
      );
      expect(service.isInitialized, isFalse);
    },
  );
}

class _PrivacySettingsRouter extends Mock implements StackRouter {
  @override
  PagelessRoutesObserver get pagelessRoutesObserver => PagelessRoutesObserver();

  @override
  bool canPop({
    bool ignoreChildRoutes = false,
    bool ignoreParentRoutes = false,
    bool ignorePagelessRoutes = false,
  }) => false;
}
