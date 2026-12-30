import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/domain/entity/request_thread.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/beacon_view/data/gql/_g/beacon_help_offer_accept.req.gql.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/friends/ui/screen/friends_screen.dart';
import 'package:tentura/features/home/ui/widget/home_account_avatar_button.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/features/profile/ui/screen/profile_screen.dart';
import 'package:tentura/features/people_tags/ui/widget/person_menu.dart';
import 'package:tentura/features/profile_view/ui/screen/profile_view_screen.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';

import '../test/support/overlay_back_checks.dart';
import 'support/browser_history.dart';
import 'support/e2e_test_helpers.dart';

const _wide = Size(1280, 1100);
const _compact = Size(390, 844);

/// Wider windows show the Requests filters as a pane, not as a menu.
const _filterMenu = Size(800, 1100);
const _peoplePath = '/home/profile/people';
Finder get _people => find.byType(FriendsScreen);
Finder get _work => find.byType(MyWorkScreen);

Future<void> _ensureChromeViewport(WidgetTester tester, Size size) async {
  final width = size.width.round();
  final height = size.height.round();
  if (web.window.innerWidth == width && web.window.innerHeight == height) {
    return;
  }
  await tester.pumpWidget(const SizedBox.shrink());
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  await binding
      .takeScreenshot('request-phone-viewport', {
        'width': width,
        'height': height,
      })
      .timeout(const Duration(seconds: 10));
  await tester.pump();
  expect(web.window.innerWidth, width);
  expect(web.window.innerHeight, height);
}

void _browserTest(
  String description,
  Future<void> Function(WidgetTester, IntegrationFixture) journey, {
  Size window = _wide,
  Size? chromeViewport,
}) {
  testWidgets(
    description,
    (tester) async {
      if (chromeViewport != null) {
        await _ensureChromeViewport(tester, chromeViewport);
      }
      tester.view.physicalSize = window * tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
      await launchApp(app.main);
      await logout(tester);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('overlay-back'),
      );
      await loginAs(tester, fixture.authorEmail);
      await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceEn);
      await journey(tester, fixture);
    },
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

Future<Uri> _visit(WidgetTester tester, String path, Finder screen) async {
  await goToPath(tester, path);
  await pumpUntil(tester, () => browserRoute().path == path, label: path);
  await pumpUntilVisible(tester, screen);
  await pumpSettleBounded(tester);
  return browserRoute();
}

Future<void> _back(WidgetTester tester) async {
  await browserBack(tester);
  await pumpSettleBounded(tester);
}

Future<void> _forwardToWork(WidgetTester tester, Uri address) async {
  web.window.history.forward();
  await pumpUntil(
    tester,
    () => browserRoute() == address && finderHasMatch(_work),
    label: 'Forward to Requests',
  );
  await pumpSettleBounded(tester);
  _expectOn(address, _work);
}

void _expectOn(Uri address, Finder screen) {
  expect(browserRoute(), address);
  expect(screen, findsOneWidget);
}

Finder _personButton(String id) => find.byWidgetPredicate(
  (widget) => widget is PersonMenuButton && widget.personId == id,
);

Future<Finder> _personRow(WidgetTester tester, String id) async {
  final person = find.byWidgetPredicate(
    (widget) => widget is PersonMenuGestures && widget.personId == id,
  );
  final row = find.descendant(
    of: person,
    matching: find.byType(TenturaListRow),
  );
  await pumpUntilVisible(tester, row.hitTestable());
  return row;
}

Finder _personItem(L10n l10n) => find.text(l10n.peopleTagsAddToTag);

Future<Finder> _openFilter(WidgetTester tester) async {
  final context = tester.element(_work);
  expect(MediaQuery.sizeOf(context), _filterMenu);
  final l10n = L10n.of(context)!;
  final trigger = find.descendant(
    of: _work,
    matching: find.widgetWithIcon(TextButton, Icons.arrow_drop_down),
  );
  await tapAndSettle(tester, trigger);
  final item = find.text(l10n.myWorkScopeNone);
  expect(item.hitTestable(), findsOneWidget);
  return item;
}

Future<void> _expectBrowserDismissal(
  WidgetTester tester, {
  required Finder overlay,
  required Finder screen,
  required Uri address,
}) async {
  await pumpUntilVisible(tester, overlay.hitTestable());
  _expectOn(address, screen);
  await _back(tester);
  _expectOn(address, screen);
  expect(overlay, findsNothing);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  _browserTest(
    'Browser Back from My People returns to the Profile that opened it',
    (tester, _) async {
      final profile = find.byType(ProfileScreen);
      final address = await _visit(tester, kPathProfile, profile);
      final people = find.descendant(
        of: profile,
        matching: find.text(L10n.of(tester.element(profile))!.profileMyPeople),
      );
      await tester.ensureVisible(people);
      await pumpSettleBounded(tester);
      await tester.tap(people);
      await pumpUntilVisible(tester, _people);
      await pumpUntil(
        tester,
        () => browserRoute().path == _peoplePath,
        label: _peoplePath,
      );
      await _back(tester);
      _expectOn(address, profile);
    },
  );

  _browserTest(
    'browser Back closes the Requests filter before returning to People',
    (tester, _) async {
      final previous = await _visit(tester, _peoplePath, _people);
      final address = await _visit(tester, kPathMyWork, _work);
      final menuItem = await _openFilter(tester);
      await _expectBrowserDismissal(
        tester,
        overlay: menuItem,
        screen: _work,
        address: address,
      );
      await _back(tester);
      _expectOn(previous, _people);
      expect(menuItem, findsNothing);
      await _forwardToWork(tester, address);
      expect(menuItem, findsNothing);
    },
    window: _filterMenu,
  );

  for (final method in ['right click', 'touch long press', 'overflow button']) {
    _browserTest('browser Back closes the People row menu opened by $method', (
      tester,
      fixture,
    ) async {
      final previous = await _visit(tester, kPathMyWork, _work);
      final address = await _visit(tester, _peoplePath, _people);
      final row = await _personRow(tester, fixture.helperUserId);
      final item = _personItem(L10n.of(tester.element(row))!);
      switch (method) {
        case 'right click':
          await tester.tapAt(
            tester.getCenter(row),
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryMouseButton,
          );
        case 'touch long press':
          await tester.longPress(row);
        case 'overflow button':
          await tapAndSettle(tester, _personButton(fixture.helperUserId));
      }
      await _expectBrowserDismissal(
        tester,
        overlay: item,
        screen: _people,
        address: address,
      );
      expect(row.hitTestable(), findsOneWidget);
      await _back(tester);
      _expectOn(previous, _work);
      expect(item, findsNothing);
    });
  }

  _browserTest(
    'browser Back dismisses the overflow without leaving the open Request',
    (tester, _) async {
      final id = await createPublishedBeacon(
        title: uniqueRequestTitle('Packing Request'),
      );
      await _visit(tester, _peoplePath, _people);
      final screen = find.byWidgetPredicate(
        (widget) => widget is BeaconViewScreen && widget.id == id,
      );
      await _visit(tester, '$kPathBeaconView/$id', screen);
      final trigger = find
          .descendant(
            of: screen,
            matching: find.byKey(TestIds.key(TestIds.beaconOverflowMenu)),
          )
          .hitTestable();
      await pumpUntilVisible(tester, trigger);
      final address = browserRoute();
      final item = find.text(
        L10n.of(tester.element(trigger))!.beaconCreateFromAction,
      );
      await tapAndSettle(tester, trigger);
      await _expectBrowserDismissal(
        tester,
        overlay: item,
        screen: screen,
        address: address,
      );
      expect(trigger, findsOneWidget);
    },
  );

  for (final size in [_compact, _wide]) {
    _browserTest(
      'browser Back closes Add to tag at ${size.width.toInt()} × ${size.height.toInt()} before changing Home tabs',
      (tester, fixture) async {
        final previous = await _visit(tester, kPathMyWork, _work);
        final address = await _visit(tester, _peoplePath, _people);
        final row = await _personRow(tester, fixture.helperUserId);
        final context = tester.element(row);
        expect(MediaQuery.sizeOf(context), size);
        final item = _personItem(L10n.of(context)!);
        await tapAndSettle(tester, _personButton(fixture.helperUserId));
        await tapAndSettle(tester, item);
        // New tag is available in the sheet, not the originating popup.
        final newTag = find.text(L10n.of(context)!.peopleTagsNewTag);
        await _expectBrowserDismissal(
          tester,
          overlay: newTag,
          screen: _people,
          address: address,
        );
        expect(item, findsNothing);
        expect(row.hitTestable(), findsOneWidget);
        await _back(tester);
        _expectOn(previous, _work);
      },
      window: size,
    );
    _browserTest(
      'browser Back dismisses the ${size == _compact ? 'bottom' : 'centred'} sheet with no selection before leaving the page',
      (tester, fixture) async {
        final previous = await _visit(tester, kPathMyWork, _work);
        final address = await _visit(tester, _peoplePath, _people);
        final row = await _personRow(tester, fixture.helperUserId);
        await checkAdaptiveSheetBack(
          tester,
          tester.element(row),
          bottomSheet: size == _compact,
          settle: () => pumpSettleBounded(tester),
          back: () => _back(tester),
          expectPageUnchanged: () => _expectOn(address, _people),
          expectPreviousPage: () => _expectOn(previous, _work),
        );
      },
      window: size,
    );
  }

  _browserTest(
    'browser Back closes message actions while keeping Chat and its messages',
    (tester, _) async {
      final id = await createPublishedBeacon(
        title: uniqueRequestTitle('Packing Request'),
      );
      final chat = GetIt.I<BeaconThreadsCase>();
      const messages = ['The boxes are ready', 'The shelves are next'];
      final ids = <String>[];
      for (final text in messages) {
        final messageId = await chat.createMessage(beaconId: id, body: text);
        expect(
          messageId,
          isNotNull,
          reason: 'the Request author can post to Chat',
        );
        ids.add(messageId!);
      }
      await _visit(tester, _peoplePath, _people);
      // Open a warm Request/Chat route, retaining People as the previous page.
      unawaited(
        GetIt.I<AppNavigator>().openBeacon(
          id,
          viewTab: kBeaconViewTabThreads,
          threadId: RequestThread.generalId,
        ),
      );
      final screen = find.byWidgetPredicate(
        (widget) => widget is BeaconViewScreen && widget.id == id,
      );
      Finder message(int i) => find.descendant(
        of: find.byWidgetPredicate(
          (widget) => widget is RoomMessageTile && widget.message.id == ids[i],
        ),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is RichText &&
              widget.text.toPlainText(includePlaceholders: false) ==
                  messages[i],
        ),
      );
      await pumpUntilVisible(tester, message(1).hitTestable());
      await pumpSettleBounded(tester);
      expect(message(0), findsOneWidget);
      expect(browserRoute().path, '$kPathBeaconView/$id');
      final address = browserRoute();
      final l10n = L10n.of(tester.element(message(1)))!;
      await tester.tapAt(
        tester.getCenter(message(1)),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await _expectBrowserDismissal(
        tester,
        overlay: sheetHeading(l10n.beaconRoomMessageActionsTitle),
        screen: screen,
        address: address,
      );
      expect(message(0), findsOneWidget);
      expect(message(1).hitTestable(), findsOneWidget);
    },
  );

  _browserTest(
    'browser Back closes the account menu and keeps the selected Home tab',
    (tester, _) async {
      await _visit(tester, _peoplePath, _people);
      final address = await _visit(tester, kPathMyWork, _work);
      final avatar = find
          .byKey(HomeAccountAvatarButton.buttonKey)
          .hitTestable();
      final l10n = L10n.of(tester.element(avatar))!;
      await tapAndSettle(tester, avatar);
      await _expectBrowserDismissal(
        tester,
        overlay: find.text(l10n.accountMenuViewProfile),
        screen: _work,
        address: address,
      );
    },
    window: _compact,
  );

  _browserTest(
    'browser Back dismisses nested sheets one at a time before leaving',
    (tester, fixture) async {
      final previous = await _visit(tester, kPathMyWork, _work);
      final address = await _visit(tester, _peoplePath, _people);
      final row = await _personRow(tester, fixture.helperUserId);
      await checkStackedSheetBack(
        tester,
        tester.element(row),
        settle: () => pumpSettleBounded(tester),
        back: () => _back(tester),
        expectAddressUnchanged: () => _expectOn(address, _people),
        expectPageUnchanged: () {
          _expectOn(address, _people);
          expect(row.hitTestable(), findsOneWidget);
        },
        expectPreviousPage: () => _expectOn(previous, _work),
      );
    },
  );

  _browserTest(
    'browser Back asks before discarding a draft and asks again after Keep editing',
    (tester, fixture) async {
      await _visit(tester, kPathMyWork, _work);
      final address = await _visit(tester, _peoplePath, _people);
      final row = await _personRow(tester, fixture.helperUserId);
      await checkDirtySheetBack(
        tester,
        tester.element(row),
        settle: () => pumpSettleBounded(tester),
        back: () => _back(tester),
        expectAddressUnchanged: () => _expectOn(address, _people),
        expectPageUnchanged: () {
          _expectOn(address, _people);
          expect(row.hitTestable(), findsOneWidget);
        },
      );
    },
    window: _compact,
  );

  for (final method in [
    'a non-navigating item',
    'an outside tap',
    'Escape',
    'the sheet close button',
  ]) {
    _browserTest(
      'dismissing by $method leaves no extra Back or Forward stop',
      window: method == 'a non-navigating item' ? _filterMenu : _wide,
      (
        tester,
        _,
      ) async {
        final previous = await _visit(tester, _peoplePath, _people);
        final address = await _visit(tester, kPathMyWork, _work);
        Finder overlay;
        if (method == 'a non-navigating item') {
          overlay = await _openFilter(tester);
          for (var i = 0; i < 3; i++) {
            if (i > 0) overlay = await _openFilter(tester);
            _expectOn(address, _work);
            await tapAndSettle(tester, overlay);
            expect(overlay, findsNothing);
            _expectOn(address, _work);
          }
        } else {
          overlay = sheetHeading(overlaySheetTitle);
          for (var i = 0; i < 3; i++) {
            unawaited(openBackTestSheet(tester.element(_work)));
            await pumpSettleBounded(tester);
            expect(overlay.hitTestable(), findsOneWidget);
            _expectOn(address, _work);
            if (method == 'an outside tap') {
              const outside = Alignment(0, 0.8);
              final barrier = find
                  .byWidgetPredicate(
                    (widget) => widget is ModalBarrier && widget.dismissible,
                  )
                  .hitTestable(at: outside);
              expect(barrier, findsOneWidget);
              await tester.tapAt(outside.withinRect(tester.getRect(barrier)));
            } else if (method == 'Escape') {
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            } else {
              await tester.tap(find.byKey(overlaySheetCloseKey).hitTestable());
            }
            await pumpSettleBounded(tester);
            expect(overlay, findsNothing);
            _expectOn(address, _work);
          }
        }
        expect(overlay, findsNothing);
        _expectOn(address, _work);
        await _back(tester);
        _expectOn(previous, _people);

        await _forwardToWork(tester, address);
        expect(overlay, findsNothing);
      },
    );
  }

  _browserTest(
    'a Chat author menu opens Profile and Back skips the closed menu',
    (tester, _) async {
      // People rows open Profile on the row tap; their menus do not offer
      // Profile. The Chat author's picture opens the same menu on a long press
      // and supplies a real Profile action.
      final fixture = await bootstrapClosureFixture(
        runId: uniqueRunId('author-menu-profile'),
      );
      final id = fixture.beaconId;
      final admission = await postGraphQlAsUser(
        email: fixture.authorEmail,
        restoreEmail: fixture.authorEmail,
        request: GAcceptHelpOfferReq(
          (b) => b.vars
            ..beaconId = id
            ..offerUserId = fixture.helperUserIds.first,
        ),
      );
      expect((admission['data'] as Map)['acceptHelpOffer'], isNotNull);
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      final messageId = await GetIt.I<BeaconThreadsCase>().createMessage(
        beaconId: id,
        body: 'The boxes are ready for pickup',
      );
      expect(messageId, isNotNull);
      await logout(tester);
      await loginAs(tester, fixture.helperEmails.first);

      final previous = await _visit(tester, _peoplePath, _people);
      unawaited(
        GetIt.I<AppNavigator>().openBeacon(
          id,
          viewTab: kBeaconViewTabThreads,
          threadId: RequestThread.generalId,
        ),
      );
      final message = find.byWidgetPredicate(
        (widget) => widget is RoomMessageTile && widget.message.id == messageId,
      );
      final picture = find.descendant(
        of: message,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is PersonMenuGestures &&
              widget.personId == fixture.authorUserId,
        ),
      );
      await pumpUntilVisible(tester, picture.hitTestable());
      await pumpSettleBounded(tester);
      final address = browserRoute();
      final l10n = L10n.of(tester.element(picture))!;
      // A long press opens the menu as a sheet on compact Chrome.
      final profileItem = find.text(l10n.profile);
      final tagItem = _personItem(l10n);
      await tester.longPress(picture);
      await pumpSettleBounded(tester);
      expect(tagItem.hitTestable(), findsOneWidget);
      _expectOn(address, message);
      await tapAndSettle(tester, profileItem);
      final profile = find.byWidgetPredicate(
        (widget) =>
            widget is ProfileViewScreen && widget.id == fixture.authorUserId,
      );
      await pumpUntilVisible(tester, profile);
      await pumpSettleBounded(tester);
      expect(browserRoute().path, '$kPathProfileView/${fixture.authorUserId}');
      expect(profile, findsOneWidget);
      expect(tagItem, findsNothing);

      await _back(tester);
      _expectOn(address, message);
      expect(profile, findsNothing);
      expect(profileItem, findsNothing);
      expect(tagItem, findsNothing);
      await _back(tester);
      _expectOn(previous, _people);
    },
    window: _compact,
    chromeViewport: _compact,
  );
}
