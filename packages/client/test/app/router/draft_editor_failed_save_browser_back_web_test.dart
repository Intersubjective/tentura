@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/data/service/unsaved_changes_guard_impl.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/port/unsaved_changes_guard_port.dart';
import 'package:tentura/domain/use_case/beacon_create_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_create/ui/screen/beacon_create_screen.dart';
import 'package:tentura/features/beacon_create/ui/screen/post_create_screen.dart';
import 'package:tentura/features/context/data/repository/context_repository.dart';
import 'package:tentura/features/context/domain/entity/context_entity.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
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

const _draftId = 'draft-1';
const _saved = 'Принесите тележку.';
const _revised = 'Принесите две тележки.';
const _work = 'Моя работа';

void main() {
  for (final isPost in [false, true]) {
    final editor = isPost ? 'Post composer' : 'Request editor';
    final editorRoute = isPost ? PostCreateRoute.name : BeaconCreateRoute.name;
    final path = isPost ? kPathPostNew : kPathBeaconNew;
    final draftUrl = Uri(
      path: path,
      queryParameters: {kQueryBeaconDraftId: _draftId},
    );
    testWidgets(
      '$editor keeps the revised draft and shows a save error after browser Back',
      (tester) async {
        final store = _DraftStore(
          Beacon.empty.copyWith(
            id: _draftId,
            kind: isPost ? BeaconKind.post : BeaconKind.request,
            status: BeaconStatus.draft,
            title: 'Помощь на лестнице',
            description: _saved,
          ),
        );
        final guard = _RecordingGuard();
        final effects = UiEffectBus();
        final logger = Logger('DraftBrowserBack');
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
          ..registerSingleton<BeaconCreateCase>(
            buildBeaconCreateCase(beacons: store),
          )
          ..registerSingleton<AuthCase>(
            buildTestAuthCase(EmptyAuthLocal(), EmptyAuthRemote()),
          )
          ..registerSingleton<ContextRepository>(_Contexts())
          ..registerSingleton<ImageRepository>(ImageRepository())
          ..registerSingleton<ClipboardImageRepository>(_Clipboard());
        addTearDown(GetIt.I.reset);
        addTearDown(router.dispose);

        final homePage = HomeRoute.page;
        final workPage = MyWorkRoute.page;
        final postPage = PostCreateRoute.page;
        addTearDown(() {
          HomeRoute.page = homePage;
          MyWorkRoute.page = workPage;
          PostCreateRoute.page = postPage;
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
        // Keep the actual composer and draft cubit; omit recipient loading,
        // which is unrelated to editing the first step of a Post.
        PostCreateRoute.page = PageInfo(
          PostCreateRoute.name,
          builder: (data) {
            final id = data.queryParams.getString(kQueryBeaconDraftId);
            return MultiBlocProvider(
              providers: [
                BlocProvider(
                  create: (_) => BeaconCreateCubit(
                    kind: BeaconKind.post,
                    draftBeaconIdToLoad: id,
                  ),
                ),
                BlocProvider(
                  create: (_) => ForwardCubit(
                    beaconId: '',
                    embedded: true,
                    debugSkipInitialLoad: true,
                  ),
                ),
                BlocProvider<ProfileCubit>.value(value: _Profile()),
              ],
              child: PostCreateScreen(draftId: id),
            );
          },
        );

        await usePhoneSurface(tester);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = kPhoneSurface;
        addTearDown(tester.view.reset);
        final dispatcher = tester.binding.platformDispatcher;
        dispatcher.defaultRouteNameTestValue = draftUrl.toString();
        addTearDown(dispatcher.clearDefaultRouteNameTestValue);
        // Only simulate the inbound platform event in this harness. The
        // integration test below this layer observes the actual URL/history.
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          SystemChannels.navigation,
          (_) async => null,
        );
        addTearDown(
          () => messenger.setMockMethodCallHandler(
            SystemChannels.navigation,
            null,
          ),
        );
        await tester.pumpWidget(
          MaterialApp.router(
            routerConfig: router.config(
              deepLinkBuilder: router.deepLinkBuilder,
              deepLinkTransformer: router.deepLinkTransformer,
              includePrefixMatches: false,
            ),
            theme: TenturaTheme.light(),
            locale: const Locale('ru'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            builder: (_, child) => UiEffectHandler(
              effects: effects,
              child: TenturaResponsiveScope(child: child!),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final screen = isPost
            ? find.byType(PostCreateScreen)
            : find.byType(BeaconCreateScreen);
        final field = find.byKey(
          isPost
              ? PostCreateScreen.textFieldKey
              : TestIds.key(TestIds.requestDescription),
        );
        Finder textInField(String text) =>
            find.descendant(of: field, matching: find.text(text));
        expect(textInField(_saved), findsOneWidget);
        expect(Uri.parse(router.currentUrl), draftUrl);
        final cubit = tester.element(field).read<BeaconCreateCubit>();
        final owner = tester.state(screen);
        expect(cubit.hasUnpersistedEdits, isFalse);

        await tester.enterText(field, _revised);
        await tester.pump();
        expect(cubit.hasUnpersistedEdits, isTrue);
        expect(guard.changes.last, (owner, true));
        expect(
          store.attempts,
          isEmpty,
          reason: 'Back, not the debounce, must start the save',
        );
        final dirtySince = guard.changes.length;
        final failure = Completer<void>();
        store.hold = failure;
        await _deliverBack(tester);
        expect(store.attempts, [(_draftId, _revised)]);
        expect(
          router.stackData.last.name,
          editorRoute,
          reason: 'the save is still pending',
        );
        failure.completeError(const ConnectionUplinkException());
        await tester.pumpAndSettle();

        final error = find.descendant(
          of: screen,
          matching: find.descendant(
            of: find.byType(SnackBar),
            matching: find.text(
              // Post reports the wrapped save failure; Request reports its
              // ConnectionUplinkException cause and gets the offline copy.
              isPost
                  ? 'Что-то пошло не так. Попробуйте ещё раз.'
                  : 'Нет соединения с интернетом',
              findRichText: true,
            ),
          ),
        );
        final afterBack = (
          top: router.stackData.last.name,
          url: Uri.parse(router.currentUrl),
          revisedFields: textInField(_revised).evaluate().length,
          snackbars: error.hitTestable().evaluate().length,
          unsaved: cubit.hasUnpersistedEdits,
          guardCleared: guard.changes.skip(dirtySince).contains((
            owner,
            false,
          )),
        );
        printOnFailure('After rejected Back: $afterBack');
        expect(
          afterBack,
          (
            top: editorRoute,
            url: draftUrl,
            revisedFields: 1,
            snackbars: 1,
            unsaved: true,
            guardCleared: false,
          ),
          reason:
              'a rejected write must leave the author on the same dirty draft with the save error',
        );
        expect(store.beacon.description, _saved);

        store.hold = null;
        await _deliverBack(tester);
        await tester.pumpAndSettle();
        expect(find.text(_work), findsOneWidget);
        expect(screen, findsNothing);
        expect(Uri.parse(router.currentUrl).path, kPathMyWork);
        expect(store.attempts, [(_draftId, _revised), (_draftId, _revised)]);
        expect(store.beacon.description, _revised);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}

/// Deliver the same route information the engine sends after browser Back.
Future<void> _deliverBack(WidgetTester tester) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    const JSONMethodCodec().encodeMethodCall(
      const MethodCall('pushRouteInformation', {'location': kPathMyWork}),
    ),
    (_) {},
  );
  await tester.pump();
}

final class _DraftStore extends FakeBeaconWritePort {
  _DraftStore(Beacon beacon) : super(beacon: beacon);

  final attempts = <(String, String)>[];
  Completer<void>? hold;

  @override
  Future<Beacon> updateDraft(Beacon fields) async {
    attempts.add((fields.id, fields.description));
    await hold?.future;
    return super.updateDraft(fields);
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

final class _Profile extends Fake implements ProfileCubit {
  @override
  Stream<ProfileState> get stream => const Stream.empty();

  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: 'U-author', displayName: 'Олег'),
  );
}
