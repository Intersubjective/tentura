import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:auto_route/auto_route.dart';
import 'package:drift/drift.dart'
    show ApplyInterceptor, BatchedStatements, QueryExecutor, QueryInterceptor;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/data/database/database.dart' show Database;
import 'package:tentura/data/repository/mock/client_repository_mocks.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/account_case.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/settings/data/repository/settings_repository.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/settings/ui/screen/settings_screen.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/settings_switch_semantics_expectations.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import 'noisy_wall_screen_support.dart';
import 'settings_reset_counters_support.dart';

const _en = (
  title: 'Show activity on the Field',
  hint:
      'Brief impulses show when people act on requests and posts you can see.',
);
const _ru = (
  title: 'Показывать активность на Поле',
  hint:
      'Короткие импульсы показывают, когда люди что-то делают '
      'с запросами и постами, которые вам видны.',
);

void main() {
  late Directory directory;
  setUp(() {
    directory = Directory.systemTemp.createTempSync('field_activity_setting_');
  });
  tearDown(() => directory.deleteSync(recursive: true));

  File storage([String name = 'settings']) =>
      File('${directory.path}/$name.sqlite');
  _Device openDevice() => _Device(storage());

  testWidgets('Settings do not offer Field activity while nothing draws it', (
    tester,
  ) async {
    await _openSettings(tester, openDevice(), available: null);
    expect(find.text(_en.title, skipOffstage: false), findsNothing);
  });

  testWidgets('a fresh SettingsState has Field activity on', (tester) async {
    await _openSettings(tester, openDevice(), hydrate: false);
    _expectSwitch(tester, await _revealRow(tester, _en.title), enabled: true);
  });

  testWidgets('hydration defaults Field activity to on when storage is empty', (
    tester,
  ) async {
    await _openSettings(tester, openDevice());
    _expectSwitch(tester, await _revealRow(tester, _en.title), enabled: true);
  });

  testWidgets(
    'hydration reads the off choice from an existing device database',
    (tester) async {
      final device = openDevice();
      final cubit = await _openSettings(tester, device);
      await _turnOff(tester);
      await _closeSettings(tester, device, cubit);

      // Seed another database with exactly what the real repository wrote,
      // without assuming a settings key, storage format, or accessor name.
      final seeded = storage('existing-choice');
      await tester.runAsync(() => storage().copy(seeded.path));
      await _openSettings(tester, _Device(seeded));
      _expectSwitch(
        tester,
        await _revealRow(tester, _en.title),
        enabled: false,
      );
    },
  );

  testWidgets('turning Field activity off survives a restart', (tester) async {
    final device = openDevice();
    final cubit = await _openSettings(tester, device);
    await _turnOff(tester);
    await _closeSettings(tester, device, cubit);

    await _openSettings(tester, openDevice());
    _expectSwitch(tester, await _revealRow(tester, _en.title), enabled: false);
  });

  testWidgets('turning Field activity back on survives a restart', (
    tester,
  ) async {
    final device = openDevice();
    final first = await _openSettings(tester, device);
    await _turnOff(tester);
    await _closeSettings(tester, device, first);

    final offDevice = openDevice();
    final second = await _openSettings(tester, offDevice);
    final row = await _revealRow(tester, _en.title);
    _expectSwitch(tester, row, enabled: false);
    await tester.tap(_switchIn(row));
    await tester.pumpAndSettle();
    _expectSwitch(tester, row, enabled: true);
    await _closeSettings(tester, offDevice, second);

    await _openSettings(tester, openDevice());
    _expectSwitch(tester, await _revealRow(tester, _en.title), enabled: true);
  });

  testWidgets('a different signed-in account inherits the device choice', (
    tester,
  ) async {
    final device = openDevice();
    device.auth.signInAs('account-a');
    final first = await _openSettings(tester, device);
    await _turnOff(tester);
    await _closeSettings(tester, device, first);

    final otherAccount = openDevice();
    otherAccount.auth.signInAs('account-b');
    await _openSettings(tester, otherAccount);
    _expectSwitch(tester, await _revealRow(tester, _en.title), enabled: false);
  });

  testWidgets(
    'the unstubbed mock preference lets Settings hydrate with Field activity on',
    (tester) async {
      final mock = SettingsRepositoryMock();
      expect(await mock.getFieldActivityEnabled() ?? true, isTrue);
      await _openSettings(
        tester,
        openDevice(),
        repository: _MockForHydration(),
      );
      _expectSwitch(tester, await _revealRow(tester, _en.title), enabled: true);
    },
  );

  test(
    'both ARBs share keys and placeholder metadata for the Field activity copy',
    () {
      Map<String, dynamic> arb(String language) =>
          jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
              as Map<String, dynamic>;
      final en = arb('en');
      final ru = arb('ru');
      for (final (english, russian) in [
        (_en.title, _ru.title),
        (_en.hint, _ru.hint),
      ]) {
        final keys = en.keys.where(
          (key) =>
              !key.startsWith('@') && en[key] == english && ru[key] == russian,
        );
        expect(
          keys,
          isNotEmpty,
          reason: 'One message key for "$english" in both locales',
        );
        for (final key in keys) {
          final enMetadata = en['@$key'] as Map<String, dynamic>?;
          final ruMetadata = ru['@$key'] as Map<String, dynamic>?;
          expect(
            enMetadata?['placeholders'] ?? const <String, Object?>{},
            ruMetadata?['placeholders'] ?? const <String, Object?>{},
          );
        }
      }
    },
  );

  for (final (locale, copy) in [
    (const Locale('en'), _en),
    (const Locale('ru'), _ru),
  ]) {
    testWidgets(
      '${locale.languageCode}: App shows the exact Field activity copy and each tap toggles once',
      (tester) async {
        final cubit = await _openSettings(tester, openDevice(), locale: locale);
        final row = await _revealRow(tester, copy.title);
        final l10n = lookupL10n(locale);
        final app = find.byWidgetPredicate(
          (widget) =>
              widget is TenturaMenuGroup &&
              widget.title == l10n.settingsSectionApp,
        );
        expect(find.descendant(of: app, matching: row), findsOneWidget);
        expect(
          find.descendant(of: row, matching: find.text(copy.hint)),
          findsOneWidget,
        );
        _expectSwitch(tester, row, enabled: true);
        final on = _preferenceState(cubit.state);
        var previous = true;
        final changes = <bool>[];
        final sub = cubit.stream.listen((state) {
          final isOn = _preferenceState(state) == on;
          if (isOn != previous) changes.add(isOn);
          previous = isOn;
        });
        addTearDown(sub.cancel);
        await tester.tap(find.text(copy.title));
        await tester.pumpAndSettle();
        _expectSwitch(tester, row, enabled: false);
        expect(changes, [false]);

        await tester.tap(_switchIn(row));
        await tester.pumpAndSettle();
        _expectSwitch(tester, row, enabled: true);
        expect(changes, [false, true]);
      },
    );
  }

  testWidgets(
    'a failed write restores the switch and reports one error without changing storage',
    (tester) async {
      final device = openDevice();
      final release = Completer<void>();
      final cubit = await _openSettings(tester, device);
      final row = await _revealRow(tester, _en.title);
      final on = _preferenceState(cubit.state);
      final before = (await tester.runAsync(device.readSettings))!;
      _expectSwitch(tester, row, enabled: true);
      device.writes.beforeWrite = (_) async {
        await release.future;
        throw Exception('device storage write failed');
      };
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });

      await tester.tap(find.text(_en.title));
      await tester.pump();
      _expectSwitch(tester, row, enabled: false);
      release.complete();
      await tester.pumpAndSettle();

      _expectSwitch(tester, row, enabled: true);
      expect(_preferenceState(cubit.state), on);
      expect(device.effects.emitted.whereType<ShowError>(), hasLength(1));
      expect(
        await tester.runAsync(device.readSettings),
        unorderedEquals(before),
      );
    },
  );

  testWidgets(
    'three taps during a pending save leave the last choice on screen and on disk',
    (tester) async {
      final device = openDevice();
      final releaseFirst = Completer<void>();
      final releaseSecond = Completer<void>();
      final cubit = await _openSettings(tester, device);
      final row = await _revealRow(tester, _en.title);
      addTearDown(() {
        if (!releaseFirst.isCompleted) releaseFirst.complete();
        if (!releaseSecond.isCompleted) releaseSecond.complete();
      });
      // Let a concurrent third write land before the delayed second write.
      // A serialized or coalescing writer also works with these gates.
      device.writes.beforeWrite = (index) => switch (index) {
        1 => releaseFirst.future,
        2 => releaseSecond.future,
        _ => Future<void>.value(),
      };
      _expectSwitch(tester, row, enabled: true);
      final on = _preferenceState(cubit.state);
      for (final choice in [false, true, false]) {
        await tester.tap(find.text(_en.title));
        await tester.pump();
        _expectSwitch(tester, row, enabled: choice);
      }
      releaseFirst.complete();
      await tester.pumpAndSettle();
      releaseSecond.complete();
      await tester.pumpAndSettle();

      _expectSwitch(tester, row, enabled: false);
      expect(_preferenceState(cubit.state), isNot(on));
      await _closeSettings(tester, device, cubit);
      await _openSettings(tester, openDevice());
      _expectSwitch(
        tester,
        await _revealRow(tester, _en.title),
        enabled: false,
      );
    },
  );

  testWidgets('the Russian row fits a 375×667 phone at 2× text size', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    await _openSettings(
      tester,
      openDevice(),
      locale: const Locale('ru'),
      textScale: 2,
    );
    final row = await _revealRow(tester, _ru.title);
    expect(MediaQuery.textScalerOf(tester.element(row)).scale(16), 32);
    final hint = find.text(_ru.hint);
    expect(hint, findsOneWidget);
    for (final item in [row, find.text(_ru.title), hint, _switchIn(row)]) {
      final bounds = tester.getRect(item);
      expect(bounds.left, greaterThanOrEqualTo(0));
      expect(bounds.right, lessThanOrEqualTo(kPhoneSurface.width));
    }
    expect(
      tester.renderObject<RenderParagraph>(hint).didExceedMaxLines,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'assistive technology sees one named switch that announces on and off',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await _openSettings(tester, openDevice());
        final row = await _revealRow(tester, _en.title);
        final node = expectSingleNamedSwitch(
          tester,
          control: _switchIn(row),
          label: find.text(_en.title),
          name: _en.title,
          value: true,
        );
        activateSwitchSemantics(tester, node);
        await tester.pumpAndSettle();
        expectSingleNamedSwitch(
          tester,
          control: _switchIn(row),
          label: find.text(_en.title),
          name: _en.title,
          value: false,
        );
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'reduced motion leaves the Field activity row enabled and operable',
    (tester) async {
      final cubit = await _openSettings(
        tester,
        openDevice(),
        reducedMotion: true,
      );
      final row = await _revealRow(tester, _en.title);
      expect(MediaQuery.disableAnimationsOf(tester.element(row)), isTrue);
      _expectSwitch(tester, row, enabled: true);
      expect(tester.widget<Switch>(_switchIn(row)).onChanged, isNotNull);

      final on = _preferenceState(cubit.state);
      await tester.tap(find.text(_en.title));
      await tester.pumpAndSettle();
      _expectSwitch(tester, row, enabled: false);
      expect(_preferenceState(cubit.state), isNot(on));
    },
  );
}

// A saving/completion status emission is not another change of preference.
SettingsState _preferenceState(SettingsState state) =>
    state.copyWith(status: const StateIsSuccess());

Future<void> _turnOff(WidgetTester tester) async {
  final row = await _revealRow(tester, _en.title);
  _expectSwitch(tester, row, enabled: true);
  await tester.tap(find.text(_en.title));
  await tester.pumpAndSettle();
  _expectSwitch(tester, row, enabled: false);
}

Future<void> _closeSettings(
  WidgetTester tester,
  _Device device,
  SettingsCubit cubit,
) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.runAsync(() async {
    await cubit.close();
    await device.close();
  });
}

Finder _switchIn(Finder row) =>
    find.descendant(of: row, matching: find.byType(Switch));

void _expectSwitch(WidgetTester tester, Finder row, {required bool enabled}) {
  expect(tester.widget<Switch>(_switchIn(row)).value, enabled);
}

Future<Finder> _revealRow(WidgetTester tester, String title) async {
  final row = find.widgetWithText(TenturaMenuTile, title);
  expect(row, findsOneWidget);
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
  expect(find.text(title).hitTestable(), findsOneWidget);
  return row;
}

Future<SettingsCubit> _openSettings(
  WidgetTester tester,
  _Device device, {
  SettingsRepositoryPort? repository,
  bool hydrate = true,
  Locale locale = const Locale('en'),
  double textScale = 1,
  bool reducedMotion = false,
  bool? available = true,
}) async {
  final cubit = (await tester.runAsync(
    () => device.settingsCubit(repository: repository, hydrate: hydrate),
  ))!;
  GetIt.I.pushNewScope(
    init: (getIt) => getIt
      ..registerSingleton<AuthCubit>(device.auth)
      ..registerSingleton<SettingsCubit>(cubit)
      ..registerSingleton<UiEffectPort>(device.effects),
  );
  addTearDown(GetIt.I.popScope);
  addTearDown(registerNoisyWallForScreenTest());
  addTearDown(registerReconcilePortForScreenTest());

  // Mount the production list without an onboarding redirect or unrelated
  // writes, so hydration can run against a genuinely empty settings table.
  final router = RootStackRouter.build(
    routes: [
      NamedRouteDef(
        name: 'Settings',
        path: '/',
        builder: (_, _) => SettingsScreen(fieldActivityEnabled: available),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    MaterialApp.router(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: reducedMotion,
          textScaler: TextScaler.linear(textScale),
        ),
        child: TenturaResponsiveScope(child: child!),
      ),
      routerConfig: router.config(),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.text(lookupL10n(locale).labelSettings), findsOneWidget);
  return cubit;
}

final class _Device {
  _Device(File file) {
    database = Database(
      env,
      logger,
      NativeDatabase(file).interceptWith(writes),
    );
    repository = SettingsRepository(database);
    addTearDown(close);
  }

  static const env = Env();
  final logger = Logger('test');
  final effects = FakeUiEffectPort();
  final auth = _SignedInAuth();
  final writes = _SettingsWriteGate();
  late final Database database;
  late final SettingsRepository repository;
  Future<void>? _closing;

  Future<void> close() => _closing ??= database.close();

  Future<List<Object?>> readSettings() =>
      database.select(database.settings).get();

  Future<SettingsCubit> settingsCubit({
    required bool hydrate,
    SettingsRepositoryPort? repository,
  }) async {
    final repo = repository ?? this.repository;
    final local = _ActiveAccount(auth);
    final remote = EmptyAuthRemote();
    final platform = _Platform();
    final authCase = AuthCase(
      local,
      remote,
      TestDevicePush(),
      TestAuthPlatformCleanup(),
      repo,
      env: env,
      logger: logger,
    );
    final accountCase = AccountCase(
      local,
      remote,
      platform,
      _ProfileRepository(),
      env: env,
      logger: logger,
    );
    final cubit = hydrate
        ? await SettingsCubit.hydrated(
            env,
            authCase,
            auth,
            accountCase,
            platform,
            repo,
            effects,
          )
        : SettingsCubit(
            authCase: authCase,
            authCubit: auth,
            accountCase: accountCase,
            settingsRepository: repo,
            effects: effects,
          );
    addTearDown(() async {
      if (!cubit.isClosed) await cubit.close();
    });
    return cubit;
  }
}

class _SignedInAuth extends Fake implements AuthCubit {
  @override
  AuthState state = AuthState(
    updatedAt: DateTime(2026),
    currentAccountId: 'account-a',
  );

  @override
  Stream<AuthState> get stream => const Stream.empty();

  void signInAs(String id) => state = state.copyWith(currentAccountId: id);
}

class _ActiveAccount extends EmptyAuthLocal {
  _ActiveAccount(this.auth);

  final _SignedInAuth auth;

  @override
  Future<String> getCurrentAccountId() async => auth.state.currentAccountId;

  @override
  Future<bool> isSessionAccount(String id) async =>
      id == auth.state.currentAccountId;
}

class _Platform extends Fake implements PlatformRepositoryPort {
  @override
  Future<String> getAppVersion() async => '1.0.0';
}

class _ProfileRepository extends Fake implements ProfileRepositoryPort {}

// Leave the Field activity getter inherited and completely unstubbed.
class _MockForHydration extends SettingsRepositoryMock {
  @override
  Future<String?> getChatTintName() async => null;

  @override
  Future<String?> getChatPatternName() async => null;

  @override
  Future<bool?> getIsIntroEnabled() async => null;

  @override
  Future<String?> getThemeModeName() async => null;

  @override
  Future<String?> getLocalePreference() async => null;

  @override
  Future<bool> getAssistantConnectionHintDismissed() async => false;
}

/// Gates the real Drift executor, independent of the preference API/key.
/// Armed only after initial load, on a database used by this setting alone.
class _SettingsWriteGate extends QueryInterceptor {
  Future<void> Function(int)? beforeWrite;
  int _writeCount = 0;

  Future<T> _write<T>(Future<T> Function() execute) async {
    final gate = beforeWrite;
    if (gate != null) await gate(++_writeCount);
    return execute();
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => _write(() => executor.runInsert(statement, args));

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => _write(() => executor.runUpdate(statement, args));

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => _write(() => executor.runDelete(statement, args));

  // Drift can execute a write with RETURNING through the select entry point.
  static final _mutation = RegExp(
    r'^\s*(INSERT|REPLACE|UPDATE|DELETE)\b',
    caseSensitive: false,
  );

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => _mutation.hasMatch(statement)
      ? _write(() => executor.runSelect(statement, args))
      : executor.runSelect(statement, args);

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => _mutation.hasMatch(statement)
      ? _write(() => executor.runCustom(statement, args))
      : executor.runCustom(statement, args);

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) => _write(() => executor.runBatched(statements));
}
