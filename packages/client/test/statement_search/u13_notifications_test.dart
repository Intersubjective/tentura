// The opt-in for statement reviews in the email digest, on the notification
// settings screen.
//
// Only the HTTP transport is faked: the answer goes through the real remote
// client, repository and cubit into the rendered screen, and every write is
// read back from the request the app sent.

import 'dart:ui' show Tristate;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart' show Mock;

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/notification_settings/data/repository/notification_settings_repository.dart';
import 'package:tentura/features/notification_settings/domain/entity/notification_settings.dart';
import 'package:tentura/features/notification_settings/ui/bloc/notification_settings_cubit.dart';
import 'package:tentura/features/notification_settings/ui/screen/notification_settings_screen.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../support/phone_surface.dart';
import '../support/remote_wire_harness.dart';
import '../ui/effect/fake_ui_effect_port.dart';

const _fetch = 'NotificationPreferencesFetch';
const _update = 'NotificationPreferencesUpdate';
const _field = 'statementReviewDigest';

/// Tall enough for the whole list to be built and tappable at once.
const _wholeScreen = Size(375, 4000);

const _copy = {
  'en': (
    title: 'Statement reviews',
    included:
        'Include new reviews at most once a week. No individual review emails.',
    digestOff: 'Choose Daily or Weekly to include statement reviews.',
  ),
  'ru': (
    title: 'Проверка записей',
    included:
        'Сообщать о новых записях на проверку не чаще раза в неделю. '
        'Отдельных писем о каждой записи не будет.',
    digestOff:
        'Чтобы получать напоминания о записях на проверку, выберите '
        '«Ежедневно» или «Еженедельно».',
  ),
};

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

/// The server's stored preferences. Every value differs from the client's
/// empty defaults, so a write that loses one is visible.
class _Server {
  _Server({required String digest, required bool statements})
    : stored = {
        '__typename': 'NotificationPreferences',
        'accountId': 'Uviewer000001',
        'pushCategories': ['asksOfMe', 'coordination'],
        'emailCategories': ['connections', 'postsSharedWithMe'],
        'mutedInAppEventClasses': ['requestProgress'],
        'quietHoursStart': 23 * 60,
        'quietHoursEnd': 6 * 60,
        'tzOffsetMinutes': 345,
        'emailDigest': digest,
        _field: statements,
        'snoozeUntil': '2027-03-01T10:00:00.000Z',
        'lockScreenSafe': true,
        'locale': 'en',
      };

  final Map<String, dynamic> stored;
  final sent = <WireSent>[];
  final queries = <String>[];
  int updatesToReject = 0;

  List<Map<String, dynamic>> get updates => [
    for (final request in sent)
      if (request.operationName == _update) request.variables,
  ];

  /// An argument the app leaves out keeps the stored value.
  Future<Map<String, dynamic>> answer(WireSent request) async {
    if (request.operationName == _fetch) {
      return {
        'notificationPreferences': {...stored},
      };
    }
    for (final MapEntry(:key, :value) in request.variables.entries) {
      if (value != null && stored.containsKey(key)) stored[key] = value;
    }
    return {
      'notificationPreferencesUpdate': {...stored},
    };
  }

  /// Like a real server, answers only what the operation selects.
  Map<String, dynamic> select(String query, Map<String, dynamic> data) {
    queries.add(query);
    final selection = _selectionOf(query);
    return {
      for (final MapEntry(:key, :value) in data.entries)
        key: {
          for (final field in (value as Map<String, dynamic>).entries)
            if (field.key == '__typename' ||
                RegExp('\\b${field.key}\\b').hasMatch(selection))
              field.key: field.value,
        },
    };
  }
}

/// The fields an operation asks back, without its variables and arguments.
String _selectionOf(String query) =>
    query.substring(query.lastIndexOf(')') + 1);

typedef _Opened = ({NotificationSettingsCubit cubit, FakeUiEffectPort effects});

Future<void> _withServer(
  WidgetTester tester,
  _Server server,
  Future<void> Function(Future<_Opened> Function(String locale) open) body,
) async {
  await withRemoteWire(
    {},
    server.sent,
    (remote) async {
      final repository = NotificationSettingsRepository(remote);
      Future<_Opened> open(String locale) async {
        final effects = FakeUiEffectPort();
        final cubit = NotificationSettingsCubit(
          repository: repository,
          effects: effects,
        );
        addTearDown(cubit.close);
        await tester.runAsync(cubit.fetch);
        expect(effects.emitted, isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
        await _pumpScreen(tester, cubit, locale);
        return (cubit: cubit, effects: effects);
      }

      await body(open);
    },
    responseFor: server.answer,
    selectResponse: server.select,
    errorFor: (request) {
      if (request.operationName == _update && server.updatesToReject > 0) {
        server.updatesToReject--;
        return wireCodeError(1000);
      }
      return null;
    },
  );
}

Future<void> _pumpScreen(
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
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Finder _row(String locale) =>
    find.widgetWithText(SwitchListTile, _copy[locale]!.title);

SwitchListTile _switch(WidgetTester tester, String locale) {
  expect(
    _row(locale),
    findsOneWidget,
    reason: 'Notification settings must offer the statement review switch',
  );
  return tester.widget<SwitchListTile>(_row(locale));
}

void _expectSwitch(
  WidgetTester tester, {
  required bool value,
  bool enabled = true,
  String locale = 'en',
}) {
  final row = _switch(tester, locale);
  expect(row.value, value, reason: 'switch position');
  expect(row.onChanged, enabled ? isNotNull : isNull, reason: 'switch enabled');
}

/// Taps [target] and, when it writes, waits for the server's answer. Waits a
/// little longer either way so that a second write would be seen.
Future<void> _tap(
  WidgetTester tester,
  _Server server,
  Finder target, {
  bool writes = true,
}) async {
  final before = server.updates.length;
  await tester.runAsync(() async {
    await tester.tap(target);
    for (var i = 0; writes && i < 200 && server.updates.length == before; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  });
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Finder _digestChoice(String label) =>
    find.widgetWithText(RadioListTile<NotificationDigestCadence>, label);

L10n _l10n(String locale) => lookupL10n(Locale(locale));

String _clock(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:'
    '${(minutes % 60).toString().padLeft(2, '0')}';

/// Every piece of text in the settings list.
List<String> _screenText(WidgetTester tester) => [
  for (final text in tester.widgetList<RichText>(
    find.descendant(
      of: find.byType(ListView),
      matching: find.byType(RichText),
    ),
  ))
    // Icons are drawn as private-use glyphs, not words.
    if (!text.text.toPlainText().runes.every((r) => r >= 0xE000 && r <= 0xF8FF))
      text.text.toPlainText(),
];

/// The whole settings list: the rows it already had, plus the statement
/// review title and one explanation.
List<String> _expectedScreenText(String locale, String explanation) {
  final l = _l10n(locale);
  return [
    l.notificationSettingsPush,
    for (final (label, description) in [
      (l.notificationCatAsksOfMe, l.notificationCatAsksOfMeDesc),
      (l.notificationCatUnblocksMe, l.notificationCatUnblocksMeDesc),
      (l.notificationCatCoordination, l.notificationCatCoordinationDesc),
      (l.notificationCatConnections, l.notificationCatConnectionsDesc),
      (l.notificationCatAmbient, l.notificationCatAmbientDesc),
    ]) ...[label, description],
    l.notificationSettingsEmail,
    l.notificationCatAsksOfMe,
    l.notificationCatUnblocksMe,
    l.notificationCatCoordination,
    l.notificationCatConnections,
    l.notificationCatAmbient,
    l.notificationCatPostsSharedWithMe,
    l.notificationSettingsInApp,
    l.notificationSettingsInAppMandatory,
    l.notificationSettingsInAppCoordination,
    l.notificationSettingsInAppCoordinationDesc,
    l.notificationSettingsInAppRequestProgress,
    l.notificationSettingsInAppRequestProgressDesc,
    l.notificationDigest,
    l.notificationDigestOff,
    l.notificationDigestDaily,
    l.notificationDigestWeekly,
    _copy[locale]!.title,
    explanation,
    l.notificationQuietHours,
    l.notificationQuietHoursEnable,
    l.notificationQuietHoursFrom,
    _clock(23 * 60),
    l.notificationQuietHoursTo,
    _clock(6 * 60),
    l.notificationLockScreen,
    l.notificationLockScreenDesc,
  ];
}

/// Positions of every switch on the screen except the statement one.
List<bool> _otherSwitches(WidgetTester tester, String locale) {
  final statement = _switch(tester, locale);
  return [
    for (final row in tester.widgetList<SwitchListTile>(
      find.byType(SwitchListTile),
    ))
      if (!identical(row, statement) &&
          (row.title! as Text).data != _copy[locale]!.title)
        row.value,
  ];
}

NotificationDigestCadence? _chosenDigest(WidgetTester tester) => tester
    .widget<RadioGroup<NotificationDigestCadence>>(
      find.byType(RadioGroup<NotificationDigestCadence>),
    )
    .groupValue;

/// Everything the write must carry besides the statement preference.
void _expectOtherPreferencesUnchanged(
  Map<String, dynamic> variables, {
  required String digest,
}) {
  expect(variables['emailDigest'], digest);
  expect(
    variables['pushCategories'],
    unorderedEquals(['asksOfMe', 'coordination']),
  );
  expect(
    variables['emailCategories'],
    unorderedEquals(['connections', 'postsSharedWithMe']),
  );
  expect(variables['mutedInAppEventClasses'], ['requestProgress']);
  expect(variables['quietHoursStart'], 23 * 60);
  expect(variables['quietHoursEnd'], 6 * 60);
  expect(variables['tzOffsetMinutes'], 345);
  expect(variables['snoozeUntil'], '2027-03-01T10:00:00.000Z');
  expect(variables['lockScreenSafe'], isTrue);
  expect(variables['clearQuietHours'], isNot(isTrue));
  expect(variables['clearSnooze'], isNot(isTrue));
  expect(variables['locale'], anyOf(isNull, 'en'));
}

void main() {
  group('the statement review switch shows the saved preference', () {
    for (final statements in [true, false]) {
      testWidgets(
        'in the Email digest section, ${statements ? 'on' : 'off'} as the '
        'server answers',
        (tester) async {
          await tester.binding.setSurfaceSize(_wholeScreen);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final server = _Server(digest: 'weekly', statements: statements);
          await _withServer(tester, server, (open) async {
            await open('en');

            _expectSwitch(tester, value: statements);
            final l = _l10n('en');
            final top = tester.getTopLeft(_row('en')).dy;
            expect(
              top,
              greaterThanOrEqualTo(
                tester
                    .getBottomLeft(_digestChoice(l.notificationDigestWeekly))
                    .dy,
              ),
              reason: 'after the Off/Daily/Weekly choices',
            );
            expect(
              top,
              lessThan(
                tester.getTopLeft(find.text(l.notificationQuietHours)).dy,
              ),
              reason: 'before the next section',
            );
            expect(server.updates, isEmpty);
          });
        },
      );
    }

    testWidgets('after both reading and writing it through GraphQL', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(_wholeScreen);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final server = _Server(digest: 'daily', statements: false);
      await _withServer(tester, server, (open) async {
        await open('en');
        expect(server.queries.single, contains(_field));
        _expectSwitch(tester, value: false);

        await _tap(tester, server, _row('en'));

        expect(server.queries, hasLength(2));
        expect(server.updates.single, contains(_field));
        expect(_selectionOf(server.queries.last), contains(_field));
      });
    });
  });

  group('the explanation says how statement reviews reach email', () {
    for (final locale in ['en', 'ru']) {
      for (final digest in ['daily', 'weekly']) {
        testWidgets('at most once a week with a $digest digest, in $locale', (
          tester,
        ) async {
          await tester.binding.setSurfaceSize(_wholeScreen);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final server = _Server(digest: digest, statements: true);
          await _withServer(tester, server, (open) async {
            await open(locale);

            _expectSwitch(tester, value: true, locale: locale);
            expect(
              find.descendant(
                of: _row(locale),
                matching: find.text(_copy[locale]!.included),
              ),
              findsOneWidget,
            );
            expect(find.text(_copy[locale]!.digestOff), findsNothing);
          });
        });
      }

      for (final statements in [true, false]) {
        testWidgets(
          'and promises nothing while the digest is off, in $locale with the '
          'preference ${statements ? 'kept' : 'unset'}',
          (tester) async {
            await tester.binding.setSurfaceSize(_wholeScreen);
            addTearDown(() => tester.binding.setSurfaceSize(null));
            final server = _Server(digest: 'off', statements: statements);
            await _withServer(tester, server, (open) async {
              await open(locale);

              _expectSwitch(
                tester,
                value: false,
                enabled: false,
                locale: locale,
              );
              expect(
                find.descendant(
                  of: _row(locale),
                  matching: find.text(_copy[locale]!.digestOff),
                ),
                findsOneWidget,
              );
              expect(find.text(_copy[locale]!.included), findsNothing);

              await _tap(tester, server, _row(locale), writes: false);

              expect(server.updates, isEmpty);
              expect(server.stored[_field], statements);
              _expectSwitch(
                tester,
                value: false,
                enabled: false,
                locale: locale,
              );
            });
          },
        );
      }
    }
  });

  group('turning statement reviews on or off saves only that', () {
    for (final digest in ['daily', 'weekly']) {
      for (final initial in [false, true]) {
        testWidgets(
          '${initial ? 'off' : 'on'} with a $digest digest, and it is still so '
          'when the screen is opened again',
          (tester) async {
            await tester.binding.setSurfaceSize(_wholeScreen);
            addTearDown(() => tester.binding.setSurfaceSize(null));
            final server = _Server(digest: digest, statements: initial);
            await _withServer(tester, server, (open) async {
              final opened = await open('en');
              _expectSwitch(tester, value: initial);
              final others = _otherSwitches(tester, 'en');
              final chosen = _chosenDigest(tester);

              await _tap(tester, server, _row('en'));

              expect(server.updates, hasLength(1));
              expect(server.updates.single[_field], !initial);
              _expectOtherPreferencesUnchanged(
                server.updates.single,
                digest: digest,
              );
              _expectSwitch(tester, value: !initial);
              expect(_otherSwitches(tester, 'en'), others);
              expect(_chosenDigest(tester), chosen);
              expect(opened.effects.emitted, isEmpty);

              await open('en');
              _expectSwitch(tester, value: !initial);
            });
          },
        );
      }
    }
  });

  group('changing the email digest keeps the statement preference', () {
    for (final statements in [true, false]) {
      testWidgets(
        'through Off and back to Daily when it is '
        '${statements ? 'on' : 'off'}',
        (tester) async {
          await tester.binding.setSurfaceSize(_wholeScreen);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final server = _Server(digest: 'weekly', statements: statements);
          final l = _l10n('en');
          void expectSent(String digest) {
            expect(server.updates.last['emailDigest'], digest);
            expect(
              server.updates.last[_field],
              statements ? isTrue : isNot(isTrue),
            );
            expect(server.stored[_field], statements);
          }

          await _withServer(tester, server, (open) async {
            await open('en');
            _expectSwitch(tester, value: statements);

            await _tap(
              tester,
              server,
              _digestChoice(l.notificationDigestOff),
            );
            expectSent('off');
            _expectSwitch(tester, value: false, enabled: false);
            expect(find.text(_copy['en']!.digestOff), findsOneWidget);
            expect(find.text(_copy['en']!.included), findsNothing);

            await _tap(
              tester,
              server,
              _digestChoice(l.notificationDigestDaily),
            );
            expectSent('daily');
            _expectSwitch(tester, value: statements);
            expect(find.text(_copy['en']!.included), findsOneWidget);
            expect(find.text(_copy['en']!.digestOff), findsNothing);

            await _tap(
              tester,
              server,
              find.widgetWithText(SwitchListTile, l.notificationLockScreen),
            );
            expect(server.stored[_field], statements);
            _expectSwitch(tester, value: statements);
            expect(server.updates, hasLength(3));
          });
        },
      );
    }
  });

  group('a rejected save', () {
    for (final initial in [true, false]) {
      testWidgets(
        'puts the switch back ${initial ? 'on' : 'off'}, reports one error and '
        'lets the person try again',
        (tester) async {
          await tester.binding.setSurfaceSize(_wholeScreen);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final server = _Server(digest: 'daily', statements: initial)
            ..updatesToReject = 1;
          await _withServer(tester, server, (open) async {
            final opened = await open('en');
            _expectSwitch(tester, value: initial);
            final others = _otherSwitches(tester, 'en');

            await _tap(tester, server, _row('en'));

            expect(server.updates.single[_field], !initial);
            expect(server.stored[_field], initial);
            _expectSwitch(tester, value: initial);
            expect(opened.effects.emitted, hasLength(1));
            expect(opened.effects.emitted.single, isA<ShowError>());
            expect(_otherSwitches(tester, 'en'), others);
            expect(_chosenDigest(tester), NotificationDigestCadence.daily);

            await _tap(tester, server, _row('en'));

            expect(server.updates, hasLength(2));
            expect(server.updates.last[_field], !initial);
            expect(server.stored[_field], !initial);
            _expectSwitch(tester, value: !initial);
            expect(opened.effects.emitted, hasLength(1));
          });
        },
      );
    }
  });

  group('the settings screen previews no email', () {
    for (final (state, digest, statements) in [
      ('statement reviews on', 'weekly', true),
      ('statement reviews off', 'daily', false),
      ('the digest off', 'off', true),
    ]) {
      for (final locale in ['en', 'ru']) {
        testWidgets(
          '$locale with $state: only the title and explanation are added',
          (
            tester,
          ) async {
            await tester.binding.setSurfaceSize(_wholeScreen);
            addTearDown(() => tester.binding.setSurfaceSize(null));
            final server = _Server(digest: digest, statements: statements);
            await _withServer(tester, server, (open) async {
              await open(locale);

              expect(
                _screenText(tester),
                unorderedEquals(
                  _expectedScreenText(
                    locale,
                    digest == 'off'
                        ? _copy[locale]!.digestOff
                        : _copy[locale]!.included,
                  ),
                ),
              );
              expect(server.sent.map((r) => r.operationName), [_fetch]);
            });
          },
        );
      }
    }
  });

  group('on a 375×667 phone', () {
    for (final locale in ['en', 'ru']) {
      for (final (state, digest, statements) in [
        ('on', 'weekly', true),
        ('off', 'weekly', false),
        ('unavailable', 'off', true),
      ]) {
        testWidgets(
          'the $locale row is fully readable and announced once when $state',
          (tester) async {
            await usePhoneSurface(tester);
            final semantics = tester.ensureSemantics();
            final server = _Server(digest: digest, statements: statements);
            final copy = _copy[locale]!;
            final enabled = digest != 'off';
            final explanation = enabled ? copy.included : copy.digestOff;
            await _withServer(tester, server, (open) async {
              await open(locale);

              await tester.scrollUntilVisible(
                find.text(copy.title),
                200,
                scrollable: find.descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                ),
              );
              await Scrollable.ensureVisible(
                tester.element(_row(locale)),
                alignment: 0.5,
              );
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
              expect(_row(locale).hitTestable(), findsOneWidget);

              final row = tester.getRect(_row(locale));
              for (final words in [copy.title, explanation]) {
                expect(find.text(words), findsOneWidget);
                final paragraph = tester.renderObject<RenderParagraph>(
                  find.text(words),
                );
                expect(paragraph.didExceedMaxLines, isFalse, reason: words);
                expect(
                  paragraph.getMaxIntrinsicHeight(paragraph.size.width),
                  lessThanOrEqualTo(paragraph.size.height + 0.5),
                  reason: 'not clipped: $words',
                );
                if (!paragraph.softWrap) {
                  expect(
                    paragraph.getMaxIntrinsicWidth(double.infinity),
                    lessThanOrEqualTo(paragraph.size.width + 0.5),
                    reason: 'not clipped: $words',
                  );
                }
                final rect = tester.getRect(find.text(words));
                expect(rect.left, greaterThanOrEqualTo(row.left));
                expect(rect.right, lessThanOrEqualTo(row.right));
                expect(rect.top, greaterThanOrEqualTo(row.top));
                expect(rect.bottom, lessThanOrEqualTo(row.bottom));
              }
              expect(row.left, greaterThanOrEqualTo(0));
              expect(row.right, lessThanOrEqualTo(kPhoneSurface.width));

              final named = find.semantics.byLabel(RegExp(copy.title));
              expect(named, findsOne);
              final data = tester
                  .getSemantics(find.text(copy.title))
                  .getSemanticsData();
              expect(data.label, startsWith(copy.title));
              expect(
                data.flagsCollection.isToggled,
                enabled && statements ? Tristate.isTrue : Tristate.isFalse,
              );
              expect(
                data.flagsCollection.isEnabled,
                enabled ? Tristate.isTrue : Tristate.isFalse,
              );
            });
            semantics.dispose();
          },
        );
      }
    }
  });
}
