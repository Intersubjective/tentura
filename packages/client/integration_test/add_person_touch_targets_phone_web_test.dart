// Run with --browser-dimension=375x806 to give the app a 375x667 viewport:
// local headless Chrome uses 139 pixels of the outer window for browser chrome.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/friends/ui/widget/people_without_accounts.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import 'support/e2e_test_helpers.dart';
import 'support/phantom_phone_helpers.dart';

const _phone = Size(375, 667);
// Add-person accessibility contract: at least 44 logical pixels of usable
// height, regardless of which design-system token a control uses to reach it.
// A larger target passes; the theme's visual button height is not a hit area.
const _minimumTouchHeight = 44.0;
const _tag = 'Walking';
const _person = 'Anna K.';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final (language, preference) in [
    ('en', kLocalePreferenceEn),
    ('ru', kLocalePreferenceRu),
  ]) {
    testWidgets('phone Add person and invite actions have 44 px touch targets '
        'and copying updates People in place ($language)', (tester) async {
      final email = '${uniqueRunId('add-person-phone')}@test.tentura.local';
      await launchApp(app.main);
      await loginAs(tester, email);
      await GetIt.I<SettingsCubit>().setLocalePreference(preference);
      final existing = await createPhonePlaceholder(email: email, name: 'Max');
      await createPersonTagWithMembers(name: _tag, personIds: [existing]);
      await GetIt.I<PeopleTagsCase>().load();
      unawaited(GetIt.I<AppNavigator>().openPeopleWithoutAccounts());
      final copy = lookupL10n(Locale(language));
      final open = find.byTooltip(copy.personCreateEntry);
      await pumpUntilVisible(tester, open);
      expect(
        Localizations.localeOf(tester.element(open)).languageCode,
        language,
      );
      expect(tester.view.physicalSize / tester.view.devicePixelRatio, _phone);

      // Headless Chrome clipboard permission is not part of this test. Keep
      // the real invite request and UI; replace only the platform copy.
      final clipboard = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') clipboard.add(call.arguments);
          return null;
        });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await tapAndSettle(tester, open);
      final sheet = find.byType(TenturaSheetDismissGuard);
      Finder inSheet(Finder finder) =>
          find.descendant(of: sheet, matching: finder);
      final name = inSheet(
        find.widgetWithText(TextField, copy.personCreateName),
      );
      await pumpUntilVisible(tester, name);
      await tester.enterText(name, _person);
      FocusManager.instance.primaryFocus?.unfocus();
      await pumpSettleBounded(tester);

      Future<Offset> target(String label, Finder finder) =>
          _touchTarget(tester, label, inSheet(finder));
      Future<Offset> checkButtonHitPath(Type type, String label) =>
          target(label, find.widgetWithText(type, label));

      await target(copy.buttonClose, find.byTooltip(copy.buttonClose));
      await checkButtonHitPath(FilterChip, _tag);
      await checkButtonHitPath(ActionChip, copy.peopleTagsNewTag);
      await checkButtonHitPath(TextButton, copy.personCreateNote);
      await checkButtonHitPath(TextButton, copy.personCreateImportContacts);
      final add = await checkButtonHitPath(
        FilledButton,
        copy.personCreateAddToMap,
      );
      await tester.tapAt(add);
      await pumpUntilVisible(
        tester,
        inSheet(find.text(copy.personAddedToMapHeading(_person))),
      );

      await checkButtonHitPath(FilledButton, copy.personCreateSendInvite);
      await checkButtonHitPath(TextButton, copy.personCreateNotNow);
      final copyLink = await checkButtonHitPath(
        OutlinedButton,
        copy.personCopyLink,
      );
      await tester.tapAt(copyLink);
      final done = await checkButtonHitPath(
        FilledButton,
        copy.personCreateDone,
      );
      expect(clipboard, hasLength(1));
      await tester.tapAt(done);
      await pumpUntil(tester, () => !finderHasMatch(sheet));
      final people = find.byType(PeopleWithoutAccounts);
      final row = find.ancestor(
        of: find.descendant(of: people, matching: find.text(_person)),
        matching: find.byType(TenturaListRow),
      );
      final sentToday = find.descendant(
        of: row,
        matching: find.text(copy.personPanelInviteAge(0)),
      );
      await pumpUntilVisible(tester, row);
      await pumpUntilVisible(
        tester,
        sentToday,
        label:
            'the new People row to say the invitation was sent today without reloading',
        timeout: const Duration(seconds: 5),
      );
      expect(tester.takeException(), isNull);
    });
  }
}

/// Check the hit path at the top and bottom of the central 44 px band, not
/// just the layout rectangle (padding can make a short control look taller).
/// Return the lower point for the actions this journey actually touches.
Future<Offset> _touchTarget(
  WidgetTester tester,
  String label,
  Finder finder,
) async {
  await pumpUntilVisible(tester, finder, label: label);
  expect(finder, findsOneWidget, reason: label);
  await tester.ensureVisible(finder);
  await pumpSettleBounded(tester);
  final bounds = tester.getRect(finder);
  expect(
    bounds.height,
    greaterThanOrEqualTo(_minimumTouchHeight),
    reason: label,
  );
  // Probe just inside the required band: a pixel exactly on the bottom
  // boundary can be excluded by Flutter's half-open hit-test rectangles.
  const insideEdge = _minimumTouchHeight / 2 - 0.25;
  for (final dy in [-insideEdge, insideEdge]) {
    expect(
      finder.hitTestable(at: Alignment(0, dy * 2 / bounds.height)),
      findsOneWidget,
      reason: '$label must be tappable at y=${bounds.center.dy + dy}',
    );
  }
  return bounds.center + const Offset(0, insideEdge);
}
