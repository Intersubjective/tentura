@Tags(['repo-files'])
library;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/notification/ui/bloc/fcm_cubit.dart';
import 'package:tentura/features/notification/ui/bloc/fcm_state.dart';
import 'package:tentura/features/notification_settings/data/repository/notification_settings_repository.dart';
import 'package:tentura/features/notification_settings/ui/bloc/notification_settings_cubit.dart';
import 'package:tentura/features/notification_settings/ui/screen/notification_settings_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

class _Router extends Mock implements StackRouter {
  @override
  PagelessRoutesObserver get pagelessRoutesObserver => PagelessRoutesObserver();

  @override
  bool canPop({
    bool ignoreChildRoutes = false,
    bool ignoreParentRoutes = false,
    bool ignorePagelessRoutes = false,
  }) => false;
}

class _PermissionCubit extends Fake implements FcmCubit {
  int requests = 0;

  @override
  FcmState get state => const FcmState(
    permissionStatus: NotificationPermissionStatus.notDetermined,
  );

  @override
  Stream<FcmState> get stream => const Stream.empty();

  @override
  Future<void> requestPermissionFromUser() async => requests++;
}

Future<void> _pumpSettings(
  WidgetTester tester,
  NotificationSettingsCubit cubit,
  String locale,
) async {
  final router = _Router();
  await tester.pumpWidget(
    MaterialApp(
      locale: Locale(locale),
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: RouterScope(
          controller: router,
          stateHash: 0,
          inheritableObserversBuilder: () => const [],
          child: StackRouterScope(
            controller: router,
            stateHash: 0,
            child: BlocProvider.value(
              value: cubit,
              child: const NotificationSettingsScreen(),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  expect(tester.takeException(), isNull);
}

Future<SwitchListTile> _emailRow(
  WidgetTester tester,
  NotificationSettingsCubit cubit,
  String locale,
) async {
  await _pumpSettings(tester, cubit, locale);
  final title = locale == 'en'
      ? 'Posts shared with me'
      : 'Посты, которыми поделились со мной';
  final l10n = L10n.of(
    tester.element(find.byType(NotificationSettingsScreen)),
  )!;
  final emailHeading = find.text(
    l10n.notificationSettingsEmail,
  );
  // The navigation rail can have its own Scrollable beside the settings list.
  final settingsScrollable = find.descendant(
    of: find.byType(ListView),
    matching: find.byType(Scrollable),
  );
  await tester.scrollUntilVisible(
    emailHeading,
    200,
    scrollable: settingsScrollable,
    maxScrolls: 10,
  );
  await Scrollable.ensureVisible(
    tester.element(emailHeading),
  );
  await tester.pump();
  // The email section is now in view. If push also exposes this
  // category, its row precedes the email row in document order.
  final rows = find.widgetWithText(
    SwitchListTile,
    title,
    skipOffstage: false,
  );
  expect(
    rows,
    findsAtLeastNWidgets(1),
    reason:
        'Notification settings must expose a separate shared Post email switch',
  );
  return tester.widget<SwitchListTile>(rows.last);
}

Map<String, dynamic> _serverPreferences(
  String locale, {
  int? quietHoursStart,
  int? quietHoursEnd,
}) {
  // The server's first-use defaults, as its default projection prints
  // them (packages/server/test/support/notification_preferences_defaults_response.dart).
  // Not run as a subprocess: the client CI shards have no server codegen.
  final response = <String, dynamic>{
    'notificationPreferences': <String, dynamic>{
      '__typename': 'NotificationPreferences',
      'accountId': 'Uviewer000001',
      'pushCategories': [
        'asksOfMe',
        'unblocksMe',
        'coordination',
        'connections',
      ],
      'emailCategories': [
        'asksOfMe',
        'connections',
        'coordination',
        'postsSharedWithMe',
      ],
      'mutedInAppEventClasses': <String>[],
      'quietHoursStart': quietHoursStart,
      'quietHoursEnd': quietHoursEnd,
      'tzOffsetMinutes': 0,
      'emailDigest': 'daily',
      'statementReviewDigest': false,
      'snoozeUntil': null,
      'lockScreenSafe': false,
      'locale': locale,
    },
  };
  return response;
}

void main() {
  testWidgets('notification settings expose every section title as a heading', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final l10n = lookupL10n(const Locale('ru'));
    final permission = _PermissionCubit();
    GetIt.I.registerSingleton<FcmCubit>(permission);
    addTearDown(() => GetIt.I.unregister<FcmCubit>());
    await withRemoteWire(
      {
        'NotificationPreferencesFetch': _serverPreferences(
          'ru',
          quietHoursStart: 22 * 60,
          quietHoursEnd: 7 * 60,
        ),
      },
      <WireSent>[],
      (remote) async {
        final cubit = NotificationSettingsCubit(
          repository: NotificationSettingsRepository(remote),
          effects: FakeUiEffectPort(),
        );
        addTearDown(cubit.close);
        await tester.runAsync(cubit.fetch);
        await _pumpSettings(tester, cubit, 'ru');

        final scroll = find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        );
        final labels = [
          l10n.notificationSettingsPush,
          l10n.notificationSettingsEmail,
          l10n.notificationSettingsInApp,
          l10n.notificationDigest,
          l10n.notificationQuietHours,
        ];
        final sharedHeadings = <String>[];
        final semanticHeadings = <String>[];
        for (final label in labels) {
          final title = find.text(label);
          await tester.scrollUntilVisible(
            title,
            200,
            scrollable: scroll,
            maxScrolls: 15,
          );
          expect(title, findsOneWidget);
          if (find
                  .ancestor(
                    of: title,
                    matching: find.byType(TenturaSectionHeader),
                  )
                  .evaluate()
                  .length ==
              1) {
            sharedHeadings.add(label);
          }
          if (tester
              .getSemantics(title)
              .getSemanticsData()
              .flagsCollection
              .isHeader) {
            semanticHeadings.add(label);
          }

          if (label == l10n.notificationSettingsPush) {
            final row = find.widgetWithText(
              ListTile,
              l10n.notificationPermissionDeviceTitle,
            );
            final allow = find.descendant(
              of: row,
              matching: find.text(l10n.notificationPromptAllow),
            );
            await tester.ensureVisible(allow);
            await tester.pump();
            expect(allow.hitTestable(), findsOneWidget);
            expect(permission.requests, 0);
            await tester.tap(allow);
            await tester.pumpAndSettle();
            // The row explains first; the sheet's Turn on asks the system.
            expect(permission.requests, 0);
            await tester.tap(
              find.descendant(
                of: find.byWidgetPredicate(
                  (widget) => widget is BottomSheet || widget is Dialog,
                ),
                matching: find.text(l10n.notificationPromptAllow),
              ),
            );
            expect(permission.requests, 1);
            await tester.pumpAndSettle();
          }

          if (label == l10n.notificationQuietHours) {
            for (final (rowLabel, displayTime, time) in [
              (
                l10n.notificationQuietHoursFrom,
                '22:00',
                const TimeOfDay(hour: 22, minute: 0),
              ),
              (
                l10n.notificationQuietHoursTo,
                '07:00',
                const TimeOfDay(hour: 7, minute: 0),
              ),
            ]) {
              final row = find.widgetWithText(ListTile, rowLabel);
              final trailingTime = find.descendant(
                of: row,
                matching: find.text(displayTime),
              );
              await tester.ensureVisible(trailingTime);
              await tester.pump();
              expect(trailingTime.hitTestable(), findsOneWidget);
              await tester.tap(trailingTime);
              await tester.pumpAndSettle();
              final picker = find.byType(TimePickerDialog);
              expect(picker, findsOneWidget);
              expect(tester.widget<TimePickerDialog>(picker).initialTime, time);
              final cancel = MaterialLocalizations.of(
                tester.element(picker),
              ).cancelButtonLabel;
              await tester.tap(
                find.descendant(of: picker, matching: find.text(cancel)),
              );
              await tester.pumpAndSettle();
              expect(picker, findsNothing);
            }
          }
        }
        expect(
          sharedHeadings,
          labels,
          reason: 'each title uses the shared heading',
        );
        expect(
          semanticHeadings,
          labels,
          reason: 'each title is exposed as a heading',
        );
      },
    );
  });

  for (final locale in ['en', 'ru']) {
    testWidgets(
      '$locale first-use server preferences show shared Post email enabled',
      (tester) async {
        await usePhoneSurface(tester);
        final response = _serverPreferences(locale);
        final sent = <WireSent>[];
        await withRemoteWire({'NotificationPreferencesFetch': response}, sent, (
          remote,
        ) async {
          final effects = FakeUiEffectPort();
          final cubit = NotificationSettingsCubit(
            repository: NotificationSettingsRepository(remote),
            effects: effects,
          );
          addTearDown(cubit.close);
          await tester.runAsync(cubit.fetch);
          expect(effects.emitted, isEmpty);
          expect(cubit.state.isLoading, isFalse);
          expect(sent.single.operationName, 'NotificationPreferencesFetch');
          final row = await _emailRow(tester, cubit, locale);
          expect(
            row.value,
            isTrue,
            reason:
                'First-use server defaults must display an enabled shared Post email switch',
          );
          expect(row.onChanged, isNotNull);
          expect(tester.takeException(), isNull);
        });
      },
    );
    for (final initiallyEnabled in [true, false]) {
      testWidgets(
        initiallyEnabled
            ? '$locale shared Post email is enabled on load and can be disabled independently'
            : '$locale shared Post email remains visible when opted out and can be enabled independently',
        (tester) async {
          await usePhoneSurface(tester);
          final sent = <WireSent>[];
          var savedEmail = <String>[
            'asksOfMe',
            'connections',
            'coordination',
            if (initiallyEnabled) 'postsSharedWithMe',
          ];
          Map<String, dynamic> preferences() => {
            '__typename': 'NotificationPreferences',
            'accountId': 'Uviewer000001',
            'pushCategories': ['asksOfMe', 'coordination'],
            'emailCategories': savedEmail,
            'mutedInAppEventClasses': <String>[],
            'quietHoursStart': null,
            'quietHoursEnd': null,
            'tzOffsetMinutes': 0,
            'emailDigest': 'daily',
            'statementReviewDigest': false,
            'snoozeUntil': null,
            'lockScreenSafe': false,
            'locale': locale,
          };
          await withRemoteWire(
            {},
            sent,
            (remote) async {
              final repository = NotificationSettingsRepository(remote);
              final effects = FakeUiEffectPort();
              final cubit = NotificationSettingsCubit(
                repository: repository,
                effects: effects,
              );
              addTearDown(cubit.close);
              await tester.runAsync(cubit.fetch);
              expect(cubit.state.isLoading, isFalse);
              expect(effects.emitted, isEmpty);
              expect(sent.single.operationName, 'NotificationPreferencesFetch');
              final row = await _emailRow(tester, cubit, locale);
              expect(
                row.value,
                initiallyEnabled,
                reason:
                    'A category absent from saved preferences is off; server defaults supply first-use opt-in',
              );
              expect(row.onChanged, isNotNull);
              // Invoke the settings control's public action. Browser touch/scroll
              // behavior is deliberately outside this structural widget test.
              await tester.runAsync(() async {
                row.onChanged!(!initiallyEnabled);
                for (
                  var i = 0;
                  i < 100 &&
                      !sent.any(
                        (r) =>
                            r.operationName == 'NotificationPreferencesUpdate',
                      );
                  i++
                ) {
                  await Future<void>.delayed(const Duration(milliseconds: 10));
                }
              });
              await tester.pump();
              final update = sent.singleWhere(
                (r) => r.operationName == 'NotificationPreferencesUpdate',
              );
              expect(
                update.variables['emailCategories'],
                unorderedEquals([
                  'asksOfMe',
                  'connections',
                  'coordination',
                  if (!initiallyEnabled) 'postsSharedWithMe',
                ]),
              );
              expect(
                update.variables['pushCategories'],
                unorderedEquals(['asksOfMe', 'coordination']),
              );
              expect(effects.emitted, isEmpty);
              // A fresh cubit fetches the saved transport response, proving the
              // option survives a reload rather than only an optimistic repaint.
              final reopened = NotificationSettingsCubit(
                repository: repository,
                effects: effects,
              );
              addTearDown(reopened.close);
              await tester.runAsync(reopened.fetch);
              expect(
                reopened.state.settings.emailCategories.map((c) => c.name),
                unorderedEquals([
                  'asksOfMe',
                  'connections',
                  'coordination',
                  if (!initiallyEnabled) 'postsSharedWithMe',
                ]),
              );
              expect(tester.takeException(), isNull);
            },
            responseFor: (request) async {
              if (request.operationName == 'NotificationPreferencesUpdate') {
                savedEmail = List<String>.from(
                  request.variables['emailCategories'] as List,
                );
                return {'notificationPreferencesUpdate': preferences()};
              }
              return {'notificationPreferences': preferences()};
            },
          );
        },
      );
    }
  }
}
