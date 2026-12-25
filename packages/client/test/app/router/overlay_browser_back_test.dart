import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_account_avatar_button.dart';
import 'package:tentura/features/people_tags/ui/widget/person_menu.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';

import '../../support/overlay_back_checks.dart';
import '../../support/overlay_history.dart';
import '../../support/phone_surface.dart';

const _requestId = 'B1';
const _homeLabel = 'Requests page';
const _detailLabel = 'Packing Request';
const _menuChoice = 'Sort by weight';

final class _Auth extends Fake implements AuthCubit {
  @override
  AuthState get state =>
      AuthState(updatedAt: DateTime(2026), currentAccountId: 'U1');

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

final class _Settings extends Fake implements SettingsCubit {
  @override
  SettingsState get state => const SettingsState(introEnabled: false);

  @override
  Stream<SettingsState> get stream => const Stream.empty();
}

final class _Profile extends Fake implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState();

  @override
  Stream<ProfileState> get stream => const Stream.empty();
}

// Address updates and history traversals need real time, not fake time.
Future<void> _settleBrowser(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _browserBack(WidgetTester tester) async {
  await tester.runAsync(traverseBrowserBack);
  await _settleBrowser(tester);
}

Future<void> _systemBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RootRouter router;

  setUp(() {
    final originalHome = HomeRoute.page;
    final originalWork = MyWorkRoute.page;
    final originalBeacon = BeaconViewRoute.page;
    addTearDown(() {
      HomeRoute.page = originalHome;
      MyWorkRoute.page = originalWork;
      BeaconViewRoute.page = originalBeacon;
    });
    HomeRoute.page = PageInfo(
      HomeRoute.name,
      builder: (_) => AutoTabsRouter(
        routes: [for (final spec in HomeTabSpec.all) spec.shell()],
        duration: Duration.zero,
        transitionBuilder: (_, child, _) => child,
      ),
    );
    MyWorkRoute.page = PageInfo(
      MyWorkRoute.name,
      builder: (_) => const Scaffold(
        body: Center(child: Text(_homeLabel)),
        floatingActionButton: HomeAccountAvatarButton(),
      ),
    );
    BeaconViewRoute.page = PageInfo(
      BeaconViewRoute.name,
      builder: (_) => Scaffold(
        appBar: AppBar(actions: const [PersonMenuButton(personId: 'U2')]),
        floatingActionButton: const HomeAccountAvatarButton(),
        body: Center(
          child: PersonMenuGestures(
            enabled: true,
            personId: 'U2',
            leading: [
              PopupMenuItem<void>(
                // The button opens a sheet without choosing a menu item.
                enabled: false,
                child: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => unawaited(openBackTestSheet(context)),
                    child: const Text('Open packing instructions'),
                  ),
                ),
              ),
            ],
            child: const Text(_detailLabel),
          ),
        ),
      ),
    );

    final auth = _Auth();
    final profile = _Profile();
    GetIt.I
      ..registerSingleton<AuthCubit>(auth)
      ..registerSingleton<ProfileCubit>(profile);
    router = RootRouter(
      Logger('OverlayBackTest'),
      auth,
      _Settings(),
      PostJoinNavigationCubit(),
    );
  });

  tearDown(() async {
    router.dispose();
    await GetIt.I.unregister<ProfileCubit>();
    await GetIt.I.unregister<AuthCubit>();
  });

  Future<void> pumpHome(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
  }) async {
    tester.binding.platformDispatcher.defaultRouteNameTestValue = kPathMyWork;
    addTearDown(
      tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
    );
    await tester.pumpWidget(
      BlocProvider<ProfileCubit>.value(
        value: GetIt.I<ProfileCubit>(),
        child: MaterialApp.router(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: locale,
          routerConfig: router.config(
            deepLinkBuilder: router.deepLinkBuilder,
            deepLinkTransformer: router.deepLinkTransformer,
            reevaluateListenable: router.reevaluateListenable,
            includePrefixMatches: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(_homeLabel).hitTestable(), findsOneWidget);
  }

  Future<BuildContext> openRequest(WidgetTester tester) async {
    unawaited(router.openBeacon(_requestId));
    await tester.pumpAndSettle();
    final detail = find.text(_detailLabel).hitTestable();
    expect(detail, findsOneWidget);
    return tester.element(detail);
  }

  void expectHome() {
    expect(Uri.parse(router.currentUrl).path, kPathMyWork);
    expect(find.text(_homeLabel).hitTestable(), findsOneWidget);
    expect(find.text(_detailLabel), findsNothing);
  }

  void expectRequestAt(String address) {
    expect(browserAddress(), address);
    expect(find.text(_detailLabel).hitTestable(), findsOneWidget);
  }

  void expectHomeAt(String address) {
    expect(browserAddress(), address);
    expectHome();
  }

  const entries = [
    PopupMenuItem<String>(value: 'weight', child: Text(_menuChoice)),
  ];

  // Real browser history. All cases share one test: the web engine binds its
  // history handling to the zone of the first test that navigates, so a later
  // testWidgets in the same page no longer updates the address.
  testWidgets(
    'browser Back closes menus and sheets one at a time before leaving the page',
    (tester) async {
      addTearDown(useBrowserHistory(kPathMyWork));
      addTearDown(tester.view.resetPhysicalSize);
      await pumpHome(tester);
      await _settleBrowser(tester);
      final home = browserAddress();

      Future<void> rowMenuThenSheet() async {
        final previous = home;
        await openRequest(tester);
        await _settleBrowser(tester);
        final address = browserAddress();
        printOnFailure(
          'Opened Request: $address (router: ${router.currentUrl})',
        );
        expect(Uri.parse(address).fragment, router.currentUrl);
        expect(address, isNot(previous));

        final row = find.text(_detailLabel);
        final openSheet = find.text('Open packing instructions');
        final heading = sheetHeading(overlaySheetTitle);
        await tester.tapAt(
          tester.getCenter(row),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await _settleBrowser(tester);
        expect(openSheet.hitTestable(), findsOneWidget);
        expect(browserAddress(), address);
        await tester.tap(openSheet);
        await _settleBrowser(tester);
        expect(heading.hitTestable(), findsOneWidget);
        printOnFailure('Sheet and row menu opened at $address');
        expect(browserAddress(), address);

        Future<void> back() => _browserBack(tester);

        await back();
        printOnFailure(
          'First Back: ${browserAddress()} (router: ${router.currentUrl})',
        );
        expect(browserAddress(), address);
        expect(Uri.parse(browserAddress()).fragment, router.currentUrl);
        expect(heading, findsNothing);
        expect(openSheet.hitTestable(), findsOneWidget);
        expect(row, findsOneWidget);

        await back();
        expect(browserAddress(), address);
        expect(Uri.parse(browserAddress()).fragment, router.currentUrl);
        expect(openSheet, findsNothing);
        expect(heading, findsNothing);
        expect(row.hitTestable(), findsOneWidget);

        await back();
        expect(browserAddress(), previous);
        expectHome();
      }

      await rowMenuThenSheet();

      // Every later case starts on the Requests page and ends there again.
      Future<({BuildContext opener, String address})> openCase(
        String name, {
        Size size = const Size(800, 600),
      }) async {
        printOnFailure('Case: $name');
        tester.view.physicalSize = size * tester.view.devicePixelRatio;
        await tester.pumpAndSettle();
        expectHomeAt(home);
        final opener = await openRequest(tester);
        await _settleBrowser(tester);
        final address = browserAddress();
        expect(address, isNot(home));
        return (opener: opener, address: address);
      }

      Future<void> settle() => _settleBrowser(tester);
      Future<void> back() => _browserBack(tester);

      Future<void> expectOneBackPerOverlay(
        String address,
        Finder overlay,
      ) async {
        expect(overlay.hitTestable(), findsOneWidget);
        expect(browserAddress(), address);
        await back();
        expectRequestAt(address);
        expect(overlay, findsNothing);
        await back();
        expectHomeAt(home);
      }

      for (final size in [const Size(390, 844), const Size(1280, 1100)]) {
        final page = await openCase('adaptive sheet at $size', size: size);
        await checkAdaptiveSheetBack(
          tester,
          page.opener,
          bottomSheet: size.width == 390,
          settle: settle,
          back: back,
          expectPageUnchanged: () => expectRequestAt(page.address),
          expectPreviousPage: () => expectHomeAt(home),
        );
      }

      var page = await openCase('stacked sheets');
      await checkStackedSheetBack(
        tester,
        page.opener,
        settle: settle,
        back: back,
        expectAddressUnchanged: () => expect(browserAddress(), page.address),
        expectPageUnchanged: () => expectRequestAt(page.address),
        expectPreviousPage: () => expectHomeAt(home),
      );

      page = await openCase('unsaved sheet text', size: const Size(390, 844));
      await checkDirtySheetBack(
        tester,
        page.opener,
        settle: settle,
        back: back,
        expectAddressUnchanged: () => expect(browserAddress(), page.address),
        expectPageUnchanged: () => expectRequestAt(page.address),
      );
      await back();
      expectHomeAt(home);

      page = await openCase('anchored menu');
      final values = <String?>[];
      unawaited(
        showAnchoredPopupMenu<String>(
          anchorContext: page.opener,
          items: entries,
        ).then(values.add),
      );
      await settle();
      await expectOneBackPerOverlay(page.address, find.text(_menuChoice));
      expect(values, [null]);

      page = await openCase('row overflow menu');
      final addToTag = find.text(L10n.of(page.opener)!.peopleTagsAddToTag);
      await tester.tap(find.byType(PersonMenuButton));
      await settle();
      await expectOneBackPerOverlay(page.address, addToTag);

      page = await openCase('sheet on the root navigator');
      unawaited(
        showModalBottomSheet<void>(
          context: page.opener,
          useRootNavigator: true,
          builder: (_) => const Text(_menuChoice),
        ),
      );
      await settle();
      await expectOneBackPerOverlay(page.address, find.text(_menuChoice));

      page = await openCase('account menu', size: const Size(390, 844));
      final settings = find.text(L10n.of(page.opener)!.labelSettings);
      await tester.tap(find.byKey(HomeAccountAvatarButton.buttonKey));
      await settle();
      await expectOneBackPerOverlay(page.address, settings);

      for (final method in [
        'choosing an item',
        'an outside tap',
        'Escape',
        'the sheet close button',
      ]) {
        page = await openCase('no leftover Back step after $method');
        final menu = method == 'choosing an item';
        final overlay = menu
            ? find.text(_menuChoice)
            : sheetHeading(overlaySheetTitle);
        for (var round = 0; round < 3; round++) {
          unawaited(
            menu
                ? showAnchoredPopupMenu<String>(
                    anchorContext: page.opener,
                    items: entries,
                  )
                : openBackTestSheet(page.opener),
          );
          await settle();
          expect(overlay.hitTestable(), findsOneWidget);
          if (menu) {
            await tester.tap(overlay);
          } else if (method == 'an outside tap') {
            await tester.tapAt(const Offset(5, 5));
          } else if (method == 'Escape') {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          } else {
            await tester.tap(find.byKey(overlaySheetCloseKey));
          }
          await settle();
          expect(overlay, findsNothing);
          expectRequestAt(page.address);
        }
        await back();
        expectHomeAt(home);
      }

      printOnFailure('Case: a menu entry that navigates');
      unawaited(
        showAnchoredPopupMenu<String>(
          anchorContext: tester.element(find.text(_homeLabel)),
          items: entries,
        ).then((value) {
          if (value != null) unawaited(router.openBeacon(_requestId));
        }),
      );
      await settle();
      await tester.tap(find.text(_menuChoice));
      await settle();
      expect(find.text(_detailLabel).hitTestable(), findsOneWidget);
      expect(browserAddress(), isNot(home));
      await back();
      expectHomeAt(home);
      expect(find.text(_menuChoice), findsNothing);
      expect(tester.takeException(), isNull);
    },
    skip: !kIsWeb,
  );

  for (final anchored in [true, false]) {
    testWidgets(
      'system Back dismisses ${anchored ? 'an anchored' : 'a pointer'} menu before leaving the Request',
      (tester) async {
        await pumpHome(tester);
        final opener = await openRequest(tester);
        final address = router.currentUrl;
        const entries = [
          PopupMenuItem<String>(value: 'weight', child: Text(_menuChoice)),
        ];
        final popup = anchored
            ? showAnchoredPopupMenu<String>(
                anchorContext: opener,
                items: entries,
              )
            : showPointerPopupMenu<String>(
                context: opener,
                globalPosition: tester.getCenter(find.text(_detailLabel)),
                items: entries,
              );
        final values = <String?>[];
        unawaited(popup.then(values.add));
        await tester.pumpAndSettle();
        expect(find.text(_menuChoice).hitTestable(), findsOneWidget);

        await _systemBack(tester);
        expect(router.currentUrl, address);
        expect(find.text(_detailLabel).hitTestable(), findsOneWidget);
        expect(find.text(_menuChoice), findsNothing);
        expect(values, [null]);

        await _systemBack(tester);
        expectHome();
      },
    );
  }

  for (final size in [const Size(390, 844), const Size(1280, 1100)]) {
    testWidgets(
      'system Back dismisses an adaptive sheet at ${size.width.toInt()} × ${size.height.toInt()} before leaving the Request',
      (tester) async {
        tester.view.physicalSize = size * tester.view.devicePixelRatio;
        addTearDown(tester.view.resetPhysicalSize);
        await pumpHome(tester);
        final opener = await openRequest(tester);
        final address = router.currentUrl;
        await checkAdaptiveSheetBack(
          tester,
          opener,
          bottomSheet: size.width == 390,
          settle: tester.pumpAndSettle,
          back: () => _systemBack(tester),
          expectPageUnchanged: () {
            expect(router.currentUrl, address);
            expect(find.text(_detailLabel).hitTestable(), findsOneWidget);
          },
          expectPreviousPage: expectHome,
        );
      },
    );
  }

  testWidgets('system Back dismisses only the topmost sheet', (tester) async {
    await pumpHome(tester);
    final opener = await openRequest(tester);
    final address = router.currentUrl;
    await checkStackedSheetBack(
      tester,
      opener,
      settle: tester.pumpAndSettle,
      back: () => _systemBack(tester),
      expectAddressUnchanged: () => expect(router.currentUrl, address),
      expectPageUnchanged: () {
        expect(router.currentUrl, address);
        expect(find.text(_detailLabel).hitTestable(), findsOneWidget);
      },
      expectPreviousPage: expectHome,
    );
  });

  testWidgets(
    'system Back protects dirty sheet text at phone width in Russian',
    (tester) async {
      await usePhoneSurface(tester);
      await pumpHome(tester, locale: const Locale('ru'));
      final opener = await openRequest(tester);
      final address = router.currentUrl;
      await checkDirtySheetBack(
        tester,
        opener,
        settle: tester.pumpAndSettle,
        back: () => _systemBack(tester),
        expectAddressUnchanged: () => expect(router.currentUrl, address),
        expectPageUnchanged: () {
          expect(router.currentUrl, address);
          expect(find.text(_detailLabel).hitTestable(), findsOneWidget);
        },
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'system Back closes the avatar menu without switching the Home tab',
    (tester) async {
      await usePhoneSurface(tester);
      await pumpHome(tester, locale: const Locale('ru'));
      final avatar = find.byKey(HomeAccountAvatarButton.buttonKey);
      final l10n = L10n.of(tester.element(avatar))!;
      final settings = find.text(l10n.labelSettings);
      final address = router.currentUrl;
      await tester.tap(avatar);
      await tester.pumpAndSettle();
      expect(settings.hitTestable(), findsOneWidget);

      await _systemBack(tester);
      expect(settings, findsNothing);
      expect(router.currentUrl, address);
      expectHome();
      expect(tester.takeException(), isNull);
    },
  );
}
