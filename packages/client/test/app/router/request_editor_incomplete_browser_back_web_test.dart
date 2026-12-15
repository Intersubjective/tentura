@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/data/service/unsaved_changes_guard_impl.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/port/unsaved_changes_guard_port.dart';
import 'package:tentura/domain/use_case/beacon_create_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_create/ui/screen/beacon_create_screen.dart';
import 'package:tentura/features/context/data/repository/context_repository.dart';
import 'package:tentura/features/context/domain/entity/context_entity.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_bus.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../features/auth/auth_test_helpers.dart';
import '../../features/beacon_create/fake_beacon_ports.dart';
import '../../support/beacon_create_case_factory.dart';
import '../../support/phone_surface.dart';

const _title = 'Help on the stairs';
const _description = 'Please bring a trolley.';
const _work = 'My work';
const _en = (
  title: 'Discard this request?',
  body: "It's not complete enough to save as a draft yet.",
  discard: 'Discard',
  keep: 'Keep editing',
);
const _ru = (
  title: 'Отменить этот запрос?',
  body: 'Он пока заполнен недостаточно, чтобы сохранить черновик.',
  discard: 'Не сохранять',
  keep: 'Продолжить редактирование',
);

Finder get _screen => find.byType(BeaconCreateScreen);
Finder get _titleField => find.byKey(TestIds.key(TestIds.requestTitle));
Finder get _descriptionField =>
    find.byKey(TestIds.key(TestIds.requestDescription));
Finder get _dialog => find.byType(TenturaConfirmDialog);
Finder _dialogText(String text) =>
    find.descendant(of: _dialog, matching: find.text(text));

void main() {
  for (final (language, copy) in [('en', _en), ('ru', _ru)]) {
    testWidgets(
      'browser Back prompts before leaving a title-only Request ($language)',
      (tester) async {
        final editor = await _openEditor(tester, locale: Locale(language));
        await _deliverBack(tester);

        editor.expectStillEditing(tester);
        expect(_dialogText(copy.title), findsOneWidget);
        expect(_dialogText(copy.body), findsOneWidget);
        expect(_dialogText(copy.discard).hitTestable(), findsOneWidget);
        expect(_dialogText(copy.keep).hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Keep editing preserves the unsaved title without writing a draft',
    (
      tester,
    ) async {
      final editor = await _openEditor(tester);
      await _deliverBack(tester);
      await _keepEditing(tester);

      expect(_dialog, findsNothing);
      editor.expectStillEditing(tester);
    },
  );

  for (final (action, dismiss)
      in <(String, Future<void> Function(WidgetTester))>[
        ('tapping the barrier', (tester) => tester.tapAt(const Offset(8, 8))),
        (
          'pressing Escape',
          (tester) async {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          },
        ),
      ]) {
    testWidgets(
      '$action dismisses the prompt and preserves the unsaved title',
      (
        tester,
      ) async {
        final editor = await _openEditor(tester);
        await _deliverBack(tester);
        expect(_dialogText(_en.title), findsOneWidget);
        await dismiss(tester);
        await tester.pumpAndSettle();

        expect(_dialog, findsNothing);
        editor.expectStillEditing(tester);
      },
    );
  }

  testWidgets('browser Back prompts again after Keep editing', (tester) async {
    final editor = await _openEditor(tester);
    await _deliverBack(tester);
    await _keepEditing(tester);
    expect(_dialog, findsNothing);

    await _deliverBack(tester);
    expect(_dialogText(_en.title), findsOneWidget);
    editor.expectStillEditing(tester);
  });

  testWidgets('Discard reaches My work and clears the guard without saving', (
    tester,
  ) async {
    final editor = await _openEditor(tester);
    final owner = tester.state(_screen);
    await _deliverBack(tester);
    expect(_dialogText(_en.title), findsOneWidget);
    final changesBeforeDiscard = editor.guard.changes.length;
    await tester.tap(_dialogText(_en.discard));
    await tester.pumpAndSettle();

    editor
      ..expectMyWork()
      ..expectNoDraftWrites();
    expect(
      editor.guard.changes.skip(changesBeforeDiscard),
      contains((owner, false)),
    );
  });

  testWidgets('browser Back saves a complete new Request without prompting', (
    tester,
  ) async {
    final editor = await _openEditor(tester);
    await tester.enterText(_descriptionField, _description);
    await tester.pump();
    expect(editor.cubit.keepsDraftOnLeave, isTrue);
    editor.expectNoDraftWrites();

    await _deliverBack(tester);

    editor.expectMyWork();
    expect(editor.store.draftFlags, [true]);
    final written = editor.store.createdFields.single;
    expect((written.title, written.description), (_title, _description));
  });
}

Future<void> _keepEditing(WidgetTester tester) async {
  expect(_dialogText(_en.title), findsOneWidget);
  await tester.tap(_dialogText(_en.keep));
  await tester.pumpAndSettle();
}

Future<void> _deliverBack(WidgetTester tester) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    const JSONMethodCodec().encodeMethodCall(
      const MethodCall('pushRouteInformation', {'location': kPathMyWork}),
    ),
    (_) {},
  );
  await tester.pumpAndSettle();
}

Future<_Editor> _openEditor(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
}) async {
  final store = _DraftStore();
  final guard = _RecordingGuard();
  final effects = UiEffectBus();
  final logger = Logger('IncompleteRequestBrowserBack');
  final router = RootRouter(
    logger,
    _Auth(),
    _Settings(),
    PostJoinNavigationCubit(),
  );
  GetIt.I
    ..registerSingleton<Env>(const Env(googleMapsApiKey: 'test-key'))
    ..registerSingleton<Logger>(logger)
    ..registerSingleton<AppNavigator>(router)
    ..registerSingleton<UiEffectPort>(effects)
    ..registerSingleton<UnsavedChangesGuardPort>(guard)
    ..registerSingleton<BeaconCreateCase>(buildBeaconCreateCase(beacons: store))
    ..registerSingleton<AuthCase>(
      buildTestAuthCase(EmptyAuthLocal(), EmptyAuthRemote()),
    )
    ..registerSingleton<ContextRepository>(_Contexts())
    ..registerSingleton<ImageRepository>(ImageRepository())
    ..registerSingleton<ClipboardImageRepository>(_Clipboard());
  addTearDown(GetIt.I.reset);
  addTearDown(router.dispose);

  // Keep the real editor and router; the destination does not need its data.
  final homePage = HomeRoute.page;
  final workPage = MyWorkRoute.page;
  addTearDown(() {
    HomeRoute.page = homePage;
    MyWorkRoute.page = workPage;
  });
  HomeRoute.page = PageInfo(
    HomeRoute.name,
    builder: (_) => AutoTabsRouter(
      routes: [for (final spec in HomeTabSpec.all) spec.shell()],
      duration: Duration.zero,
      builder: (_, child) => child,
    ),
  );
  MyWorkRoute.page = PageInfo(
    MyWorkRoute.name,
    builder: (_) => const Scaffold(body: Text(_work)),
  );

  await usePhoneSurface(tester);
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = kPhoneSurface;
  addTearDown(tester.view.reset);
  final dispatcher = tester.binding.platformDispatcher
    ..defaultRouteNameTestValue = kPathBeaconNew;
  addTearDown(dispatcher.clearDefaultRouteNameTestValue);
  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(SystemChannels.navigation, (_) async => null);
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.navigation, null),
  );
  await tester.pumpWidget(
    MaterialApp.router(
      routerConfig: router.config(
        deepLinkBuilder: router.deepLinkBuilder,
        deepLinkTransformer: router.deepLinkTransformer,
        includePrefixMatches: false,
      ),
      theme: TenturaTheme.light(),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: (_, child) => UiEffectHandler(
        effects: effects,
        child: TenturaResponsiveScope(child: child!),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(Uri.parse(router.currentUrl), Uri(path: kPathBeaconNew));
  expect(_fieldText(tester, _descriptionField), isEmpty);
  final cubit = tester.element(_titleField).read<BeaconCreateCubit>();
  expect(cubit.hasUnpersistedEdits, isFalse);
  await tester.enterText(_titleField, _title);
  await tester.pump();
  expect(cubit.keepsDraftOnLeave, isFalse);
  expect(guard.changes.last, (tester.state(_screen), true));
  return _Editor(router, store, guard, cubit)..expectStillEditing(tester);
}

String _fieldText(WidgetTester tester, Finder field) => tester
    .widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    )
    .controller
    .text;

final class _Editor {
  const _Editor(this.router, this.store, this.guard, this.cubit);

  final RootRouter router;
  final _DraftStore store;
  final _RecordingGuard guard;
  final BeaconCreateCubit cubit;

  void expectStillEditing(WidgetTester tester) {
    expect(router.stackData.last.name, BeaconCreateRoute.name);
    expect(Uri.parse(router.currentUrl), Uri(path: kPathBeaconNew));
    expect(_screen, findsOneWidget);
    expect(_fieldText(tester, _titleField), _title);
    expect(cubit.hasUnpersistedEdits, isTrue);
    expectNoDraftWrites();
  }

  void expectNoDraftWrites() {
    expect(store.draftFlags, isEmpty);
    expect(store.updatedDraftFields, isEmpty);
  }

  void expectMyWork() {
    expect(_dialog, findsNothing);
    expect(find.text(_work), findsOneWidget);
    expect(_screen, findsNothing);
    expect(Uri.parse(router.currentUrl).path, kPathMyWork);
  }
}

final class _DraftStore extends FakeBeaconWritePort {
  final draftFlags = <bool>[];

  @override
  Future<Beacon> create(Beacon fields, {bool draft = false}) {
    draftFlags.add(draft);
    return super.create(fields, draft: draft);
  }
}

final class _RecordingGuard extends UnsavedChangesGuard {
  final changes = <(Object, bool)>[];

  @override
  void setDirty(Object owner, bool dirty) => changes.add((owner, dirty));
}

final class _Auth extends Fake implements AuthCubit {
  @override
  AuthState get state => AuthState(
    updatedAt: DateTime(2026),
    currentAccountId: 'U-author',
  );

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

final class _Settings extends Fake implements SettingsCubit {
  @override
  SettingsState get state => const SettingsState(introEnabled: false);

  @override
  Stream<SettingsState> get stream => const Stream.empty();
}

final class _Contexts extends Fake implements ContextRepository {
  @override
  Stream<RepositoryEvent<ContextEntity>> get changes => const Stream.empty();

  @override
  Future<Iterable<String>> fetch({bool fromCache = true}) async => [];
}

final class _Clipboard extends Fake implements ClipboardImageRepository {
  @override
  bool get isSupported => true;

  @override
  Future<ClipboardImageReadResult> readImage() async =>
      const ClipboardImageReadResult.notFound();
}
