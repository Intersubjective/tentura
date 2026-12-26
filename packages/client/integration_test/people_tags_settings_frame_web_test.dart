import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/home/domain/port/home_orientation_preferences_port.dart';
import 'package:tentura/features/home/ui/widget/home_rail_account_footer.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/features/people_tags/ui/screen/people_tags_screen.dart';
import 'package:tentura/features/settings/ui/bloc/email_discoverability_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/settings/ui/screen/settings_screen.dart';
import 'package:tentura/features/settings/ui/widget/email_discoverability_control.dart';
import 'package:tentura/features/settings/ui/widget/noisy_wall_tile.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/navigation/home_tab.dart';
import 'package:tentura/ui/widget/auto_leading_with_fallback.dart';

import '../test/support/people_tags_screen_wire_fixture.dart';
import '../test/support/settings_switch_semantics_expectations.dart';
import 'support/e2e_test_helpers.dart';

const _phone = Size(375, 667);
const _desktop = Size(1440, 900);
const _ru = Locale('ru');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Retry on a Russian phone replaces the error with the loaded tags',
    (tester) async {
      _size(tester, _phone);
      _reportPhoneErrors();
      final fixture = PeopleTagsScreenWireFixture()..rejectTags = true;
      await fixture.run(tester, () async {
        await fixture.pumpScreen(tester);
        await pumpBounded(tester);
        _expectPhone(tester);
        expect(fixture.tagReads, 1);
        final retry = PeopleTagsScreenWireFixture.retry.hitTestable();
        expect(retry, findsOneWidget);
        fixture.rejectTags = false;
        await tapAndSettle(tester, retry);
        await pumpUntilVisible(
          tester,
          find.text(PeopleTagsScreenWireFixture.names.last),
        );
        expect(fixture.tagReads, 2);
        expect(PeopleTagsScreenWireFixture.error, findsNothing);
        expect(PeopleTagsScreenWireFixture.ownRows, findsNWidgets(2));
        expect(tester.takeException(), isNull);
      });
    },
  );

  testWidgets('Add tag on an empty Russian phone screen opens the tag editor', (
    tester,
  ) async {
    _size(tester, _phone);
    _reportPhoneErrors();
    final fixture = PeopleTagsScreenWireFixture()..tags = [];
    await fixture.run(tester, () async {
      await fixture.pumpScreen(tester);
      await pumpBounded(tester);
      _expectPhone(tester);
      expect(PeopleTagsScreenWireFixture.empty, findsOneWidget);
      final add = find.text(PeopleTagsScreenWireFixture.addLabel).hitTestable();
      expect(add, findsOneWidget);
      await tapAndSettle(tester, add);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.byKey(const ValueKey('tag-editor-name')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  for (final (kind, initial) in [(1, false), (2, true), (null, true)]) {
    testWidgets(
      'one screen-reader switch changes ${kind == null ? 'Suggest tags' : 'the filter preference on automatic tag $kind'}',
      (tester) async {
        _size(tester, _desktop);
        final fixture = PeopleTagsScreenWireFixture()
          ..filterValues = [false, true];
        await fixture.run(tester, () async {
          await fixture.pumpScreen(tester);
          final l10n = lookupL10n(_ru);
          final name = kind == null
              ? l10n.peopleTagsSuggestEnable
              : l10n.peopleTagsShowInFilters;
          final control = find.byKey(
            Key(
              kind == null
                  ? 'people-tags-suggestions-switch'
                  : 'people-tags-auto-switch-$kind',
            ),
          );
          await pumpUntilVisible(tester, control);
          final row = find.ancestor(
            of: control,
            matching: find.byType(ListTile),
          );
          final label = find.descendant(of: row, matching: find.text(name));
          SemanticsNode verify(bool value) => _browserSwitch(
            tester,
            control: control,
            label: label,
            name: name,
            value: value,
            hasSeparateDetailsAction: kind != null,
          );
          activateSwitchSemantics(tester, verify(initial));
          await pumpUntil(
            tester,
            () => tester.widget<Switch>(control).value != initial,
            label: '$name changes from its initial value',
          );
          await pumpBounded(tester);
          verify(!initial);
          expect(fixture.filterValues, [kind == 1, kind != 2]);
          expect(fixture.suggestionsDisabled, kind == null);
        });
      },
    );
  }

  for (final source in ['Settings', 'Field', 'direct URL']) {
    testWidgets('People tags uses the settings rail and Back from $source', (
      tester,
    ) async {
      _size(tester, _desktop);
      await _signIn(tester, 'people-tags-frame');
      await goToPath(tester, kPathSettings);
      await pumpUntilVisible(tester, find.byType(SettingsScreen));
      await pumpBounded(tester);
      final settingsDestinations = _expectMeRail(tester);

      switch (source) {
        case 'Settings':
          final tile = find.byKey(const Key('settings.people_tags'));
          await tester.ensureVisible(tile);
          await tapAndSettle(tester, tile.hitTestable());
        case 'Field':
          await goToPath(tester, kPathConstellation);
          await pumpUntilVisible(tester, find.byType(ConstellationScreen));
          unawaited(GetIt.I<AppNavigator>().openPeopleTags());
        case 'direct URL':
          // Start a new router from the address bar path, rather than pushing
          // it onto the old stack (which would incorrectly give it a parent).
          await tester.pumpWidget(const SizedBox.shrink());
          await pumpBounded(tester, frames: 8);
          web.window.history.replaceState(null, '', '/settings/people-tags');
          final dispatcher = tester.binding.platformDispatcher
            ..defaultRouteNameTestValue = '/settings/people-tags';
          addTearDown(dispatcher.clearDefaultRouteNameTestValue);
          await launchApp(app.main);
      }
      final tags = find.byType(PeopleTagsScreen);
      await pumpUntilVisible(tester, tags);
      await pumpBounded(tester);
      expect(currentAppUrl(), '/settings/people-tags');
      expect(_expectMeRail(tester), settingsDestinations);
      final back = find
          .descendant(
            of: tags,
            matching: find.descendant(
              of: find.byType(AutoLeadingWithFallback),
              matching: find.byType(IconButton),
            ),
          )
          .hitTestable();
      // The page is beside the Settings list, whose Back leaves Settings.
      expect(find.byType(SettingsListPane), findsOneWidget);
      expect(back, findsOneWidget);
      await tapAndSettle(tester, back);
      await pumpUntil(
        tester,
        () => switch (source) {
          'Settings' => !currentAppUrl().startsWith(kPathSettings),
          'Field' => currentAppUrl() == kPathConstellation,
          _ => currentAppUrl() == kPathProfile,
        },
        label: 'Back out of Settings opened from $source',
      );
      expect(tags, findsNothing);
      expect(find.byType(SettingsScreen), findsNothing);
      if (source == 'Field') {
        expect(find.byType(ConstellationScreen), findsOneWidget);
      }
    });
  }

  for (final setting in [
    'noisy wall',
    'email in Settings',
    'email in My Work setup',
  ]) {
    testWidgets('one browser switch announces and changes $setting', (
      tester,
    ) async {
      _size(tester, _desktop);
      await _signIn(tester, 'people-settings-switch');
      final l10n = lookupL10n(_ru);
      final noisy = setting == 'noisy wall';
      final inSetup = setting == 'email in My Work setup';
      final surface = find.byType(
        noisy ? NoisyWallTile : EmailDiscoverabilityControl,
      );
      final email = noisy ? null : GetIt.I<EmailDiscoverabilityCubit>();
      if (inSetup) {
        await goToPath(tester, kPathMyWork);
        await pumpUntilVisible(tester, find.byType(MyWorkScreen));
        final chip = find.byType(TenturaSetupChip).hitTestable();
        await pumpUntilVisible(tester, chip);
        await tapAndSettle(tester, chip);
      } else {
        await goToPath(tester, kPathSettings);
      }
      final control = find.descendant(
        of: surface,
        matching: find.byType(Switch),
      );
      await pumpUntilVisible(tester, control);
      await tester.ensureVisible(control);
      await pumpBounded(tester);
      final name = noisy
          ? l10n.settingsNoisyWall
          : inSetup
          ? l10n.emailDiscoverabilityExplainerTitle
          : l10n.settingsEmailDiscoverability;
      final label = find.descendant(of: surface, matching: find.text(name));
      final initial = tester.widget<Switch>(control).value;
      SemanticsNode verify(bool value) => _browserSwitch(
        tester,
        control: control,
        label: label,
        name: name,
        value: value,
      );
      activateSwitchSemantics(tester, verify(initial));
      if (email != null) {
        await pumpUntil(
          tester,
          () =>
              email.state?.enabled == !initial && email.state?.saving == false,
          label: 'the email choice is saved',
        );
      } else {
        await pumpUntil(
          tester,
          () => tester.widget<Switch>(control).value == !initial,
          label: 'the noisy wall switch changes',
        );
      }
      await pumpBounded(tester);
      // My Work closes the setup panel if this answered the last open choice.
      if (inSetup && !finderHasMatch(control)) {
        await goToPath(tester, kPathSettings);
        await pumpUntilVisible(tester, control);
        await tester.ensureVisible(control);
        await pumpBounded(tester);
        _browserSwitch(
          tester,
          control: control,
          label: find.descendant(
            of: surface,
            matching: find.text(l10n.settingsEmailDiscoverability),
          ),
          name: l10n.settingsEmailDiscoverability,
          value: !initial,
        );
      } else {
        verify(!initial);
      }
    });
  }
}

void _size(WidgetTester tester, Size size) {
  expect(kIsWeb, isTrue);
  tester.view.physicalSize = size * tester.view.devicePixelRatio;
  addTearDown(tester.view.resetPhysicalSize);
}

void _reportPhoneErrors() {
  final previous = e2eDrainExceptions;
  e2eDrainExceptions = false;
  addTearDown(() => e2eDrainExceptions = previous);
}

void _expectPhone(WidgetTester tester) {
  final context = tester.element(find.byType(PeopleTagsScreen));
  expect(MediaQuery.sizeOf(context), _phone);
  expect(Localizations.localeOf(context).languageCode, 'ru');
  expect(tester.takeException(), isNull);
}

Future<void> _signIn(WidgetTester tester, String prefix) async {
  await launchApp(app.main);
  await pumpSettleBounded(tester);
  final fixture = await bootstrapFixture(runId: uniqueRunId(prefix));
  await logout(tester);
  await loginAs(tester, fixture.authorEmail);
  await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceRu);
  final accountId = GetIt.I<AuthCubit>().state.currentAccountId;
  final orientation = GetIt.I<HomeOrientationPreferencesPort>();
  await orientation.setActivated(userId: accountId);
  await orientation.setOrientationDismissed(userId: accountId);
  await pumpBounded(tester);
}

List<String> _expectMeRail(WidgetTester tester) {
  final frame = find.byType(HomeRailFrame);
  expect(frame, findsOneWidget);
  expect(tester.widget<HomeRailFrame>(frame).selectedTab, HomeTab.me);
  final rail = find.byType(NavigationRail);
  expect(rail, findsOneWidget);
  expect(find.descendant(of: frame, matching: rail), findsOneWidget);
  expect(find.byType(NavigationBar), findsNothing);
  expect(find.byType(BottomNavigationBar), findsNothing);
  expect(MediaQuery.sizeOf(tester.element(rail)), _desktop);
  final footer = find.descendant(
    of: rail,
    matching: find.byType(HomeRailAccountFooter),
  );
  expect(footer, findsOneWidget);
  expect(tester.widget<HomeRailAccountFooter>(footer).selected, isTrue);
  final widget = tester.widget<NavigationRail>(rail);
  expect(
    widget.selectedIndex,
    isNull,
    reason: 'Me is selected in the account footer',
  );
  return [
    for (final destination in widget.destinations)
      (destination.label as Text).data!,
  ];
}

SemanticsNode _browserSwitch(
  WidgetTester tester, {
  required Finder control,
  required Finder label,
  required String name,
  required bool value,
  bool hasSeparateDetailsAction = false,
}) {
  final node = expectSingleNamedSwitch(
    tester,
    control: control,
    label: label,
    name: name,
    value: value,
    hasSeparateDetailsAction: hasSeparateDetailsAction,
  );
  final element = web.document.getElementById('flt-semantic-node-${node.id}');
  expect(element?.getAttribute('role'), 'switch', reason: name);
  expect(element?.getAttribute('aria-checked'), '$value', reason: name);
  return node;
}
