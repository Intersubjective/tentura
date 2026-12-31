import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/port/beacon_write_port.dart';
import 'package:tentura/domain/use_case/beacon_create_case.dart';
import 'package:tentura/domain/use_case/post_publish_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon/data/repository/post_publish_repository.dart';
import 'package:tentura/features/beacon_create/ui/screen/beacon_create_screen.dart';
import 'package:tentura/features/beacon_create/ui/screen/post_create_screen.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_room_hints_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_threads_repository.dart';
import 'package:tentura/features/beacon_threads/domain/room_read_watermark_store.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/context/data/repository/context_repository.dart';
import 'package:tentura/features/context/domain/entity/context_entity.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/use_case/forward_case.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/inbox/data/repository/inbox_repository.dart';
import 'package:tentura/features/inbox/data/repository/posts_repository.dart';
import 'package:tentura/features/inbox/domain/port/posts_repository_port.dart';
import 'package:tentura/features/my_work/data/repository/my_work_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart' show snackbarKey;
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../support/phone_surface.dart';
import '../../support/post_draft_wire.dart' show postDraftWireDraftId;
import '../../support/remote_wire_harness.dart';
import '../../support/test_forward_case.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../beacon/copy_source_picker_test_support.dart';
import '../beacon_threads/fact_origin_test_support.dart'
    show registerFactRepository;
import '../beacon_threads/room_cubit_fakes.dart'
    show FakeBeaconRoomHintsRepository, FakePollingRepository;
import '../beacon_threads/support/room_hint_wire_harness.dart'
    show roomHintWireMessageRow;
import 'fake_beacon_ports.dart' show kTinyPng;

const parcelId = 'Bparcel00001';
const parcelTitle = 'Pick up a parcel';
const parcelDescription = 'At the post office, before 6 pm.';
const postSourceId = 'Bpostsource1';
const postSourceBody = 'hello';
const postRootId = 'Mpostroot001';
const readableFact = 'Ring the bell at the back door';
const publishedScreenText = 'published-screen';
const savedRequestId = 'Brequestdraft';
const savedPostId = postDraftWireDraftId;

const englishCopyActionLabel = 'Copy an existing one';
final copyExistingAction = find.text(
  englishCopyActionLabel,
  findRichText: true,
);

/// The shipped Russian translation of the action, found through the ARB key
/// whose English value is the action label, so neither the key name nor the
/// Russian wording is prescribed here.
String russianCopyActionLabel() {
  Map<String, dynamic> arb(String language) =>
      jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
          as Map<String, dynamic>;
  final keys = arb('en').entries
      .where((entry) => entry.value == englishCopyActionLabel)
      .map((entry) => entry.key);
  expect(
    keys,
    isNotEmpty,
    reason: 'The "$englishCopyActionLabel" label should be localized',
  );
  final label = arb('ru')[keys.first] as String?;
  expect(label, isNotNull, reason: 'The label needs a Russian translation');
  expect(label, isNot(englishCopyActionLabel));
  return label!;
}

final _menuButton = find.byIcon(Icons.more_vert);

/// Both create forms keep the copy action in their «⋮» menu. Opens the menu
/// when the form on screen has one.
Future<bool> openCopyActionPlace(WidgetTester tester) async {
  if (_menuButton.evaluate().isEmpty) return false;
  await tester.tap(_menuButton);
  await settleEditor(tester);
  expect(find.text(_permanentItemLabel(tester)), findsOneWidget);
  return true;
}

/// The entry each menu always has.
String _permanentItemLabel(WidgetTester tester) {
  final l10n = L10n.of(tester.element(_menuButton))!;
  return postBodyField.evaluate().isEmpty
      ? l10n.buttonSaveDraft
      : l10n.postCreateNeedHelp;
}

Future<void> _closeMenu(WidgetTester tester) async {
  final label = _permanentItemLabel(tester);
  await tester.tapAt(const Offset(4, 4));
  await settleEditor(tester);
  expect(find.text(label), findsNothing);
}

/// Exactly one copy action is offered and it can be activated.
Future<void> expectCopyActionOffered(
  WidgetTester tester, [
  Finder? action,
]) async {
  final inMenu = await openCopyActionPlace(tester);
  _expectOneEnabled(tester, action ?? copyExistingAction);
  if (inMenu) await _closeMenu(tester);
}

/// Neither the form nor its menu offers to copy a source.
Future<void> expectNoCopyAction(WidgetTester tester) async {
  expect(copyExistingAction, findsNothing);
  final inMenu = await openCopyActionPlace(tester);
  expect(copyExistingAction, findsNothing);
  if (inMenu) await _closeMenu(tester);
}

void _expectOneEnabled(WidgetTester tester, Finder finder) {
  expect(
    finder,
    findsOneWidget,
    reason: 'The blank form should offer to copy a source',
  );
  expect(
    tester.getSemantics(finder),
    isSemantics(hasTapAction: true),
    reason: 'The copy action should be enabled',
  );
}

final pickerTitle = find.text('Choose a source');
final requestTitleField = find.byKey(TestIds.key(TestIds.requestTitle));
final requestDescriptionField = find.byKey(
  TestIds.key(TestIds.requestDescription),
);
final postBodyField = find.byKey(PostCreateScreen.textFieldKey);
final postNextButton = find.byKey(PostCreateScreen.nextButtonKey);

Finder editorFor(BeaconKind kind) => find.byType(
  kind == BeaconKind.request ? BeaconCreateScreen : PostCreateScreen,
);

String fieldText(WidgetTester tester, Finder field) => tester
    .widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    )
    .controller
    .text;

Future<void> revealEditorControl(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty &&
      find.byType(Scrollable).evaluate().isNotEmpty) {
    await tester.scrollUntilVisible(
      finder,
      140,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 10,
    );
  }
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await settleEditor(tester);
  expect(finder.hitTestable(), findsOneWidget);
}

Future<void> settleEditor(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 25),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 4),
  );
}

void expectEmptyEditor(WidgetTester tester, BeaconKind kind) {
  expect(editorFor(kind), findsOneWidget);
  if (kind == BeaconKind.request) {
    expect(fieldText(tester, requestTitleField), isEmpty);
    expect(fieldText(tester, requestDescriptionField), isEmpty);
  } else {
    expect(fieldText(tester, postBodyField), isEmpty);
    expect(tester.widget<FilledButton>(postNextButton).onPressed, isNull);
  }
}

Future<void> tapCopyAction(WidgetTester tester) async {
  await openCopyActionPlace(tester);
  _expectOneEnabled(tester, copyExistingAction);
  await revealEditorControl(tester, copyExistingAction);
  await tester.tap(copyExistingAction);
  await waitForPicker(tester, pickerTitle);
}

Future<void> pickSource(WidgetTester tester, BeaconKind kind) async {
  await tapCopyAction(tester);
  final row = find.text(
    kind == BeaconKind.request ? parcelTitle : postSourceBody,
  );
  await waitForPicker(tester, row);
  await tester.ensureVisible(row);
  await tester.tap(row);
  // Let the picker close and the editor begin its source read.
  await tester.pump();
}

Future<void> waitForEditorState(
  WidgetTester tester,
  bool Function() ready, {
  required String description,
}) async {
  final timer = Stopwatch()..start();
  do {
    await tester.pump(const Duration(milliseconds: 35));
    if (ready()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  } while (timer.elapsed < const Duration(seconds: 4));
  fail(description);
}

class CopyEditorWire {
  CopyEditorWire({
    this.withFact = false,
    this.postSourceIsDraft = false,
    this.rootMessageMissing = false,
  });

  final bool withFact;

  /// The picked Post is still a draft: its text and lifetime are on the Post
  /// itself. A published one keeps the text in its root message and reports
  /// no lifetime.
  final bool postSourceIsDraft;
  final bool rootMessageMissing;
  final sent = <WireSent>[];
  final mutations = <String>[];
  final picker = PickerWire(
    authored: [
      requestSource(parcelId, parcelTitle),
      requestSource('Bpostinwork1', 'A Post in My Work', kind: BeaconKind.post),
    ],
    posts: [
      postSource(postSourceId, postSourceBody),
      postSource('Bpostinwork1', 'A Post in My Work'),
    ],
  );

  Iterable<WireSent> calls(String name) =>
      sent.where((r) => r.operationName == name);

  Map<String, dynamic> beacon(String id) {
    final isPost = id == postSourceId || id == savedPostId;
    final published = id == postSourceId && !postSourceIsDraft;
    final isDraft =
        id == savedRequestId ||
        id == savedPostId ||
        (id == postSourceId && postSourceIsDraft);
    return {
      ...requestSource(
        id,
        id == parcelId ? parcelTitle : '',
        kind: isPost ? BeaconKind.post : BeaconKind.request,
        status: isDraft ? BeaconStatus.draft : BeaconStatus.open,
      ),
      'description': switch (id) {
        parcelId => parcelDescription,
        postSourceId => published ? '' : postSourceBody,
        _ => '',
      },
      'post_lifetime_hours': id == postSourceId && !published ? 24 : null,
      if (published) 'post_root_message_id': postRootId,
      'viewer_can_forward': id != postSourceId,
    };
  }

  Future<Map<String, dynamic>> respond(WireSent call) async =>
      switch (call.operationName) {
        'BeaconFetchById' => {
          'beacon_by_pk': beacon(call.variables['id'] as String),
          'blocked_request_author': <Object>[],
        },
        'BeaconFactCardList' => {
          'BeaconFactCardList': [
            if (withFact && call.variables['beaconId'] == parcelId)
              {
                '__typename': 'v2_BeaconFactCardRow',
                'id': 'Fparcel00001',
                'beaconId': parcelId,
                'factText': readableFact,
                'visibility': 0,
                'pinnedBy': pickerViewer,
                'pinnedByTitle': 'Viewer',
                'status': 0,
                'createdAt': '2026-10-30T12:00:00Z',
                'attachmentsJson': '[]',
                'revisionSeq': 1,
                'otherEditorCount': 0,
                'historyTruncated': false,
                'savedByMe': false,
              },
          ],
        },
        'BeaconCreate' => {
          'beaconCreate': {'__typename': 'v2_Beacon', 'id': savedPostId},
        },
        'RoomMessageTarget' => {
          'roomMessageTarget':
              rootMessageMissing || call.variables['messageId'] != postRootId
              ? null
              : {
                  ...roomHintWireMessageRow(
                    id: postRootId,
                    authorId: pickerViewer,
                    authorTitle: 'Viewer',
                    body: postSourceBody,
                    createdAt: '2026-10-30T12:00:00Z',
                  ),
                  'beaconId': postSourceId,
                  'editedAt': null,
                  'viaAgent': false,
                },
        },
        // Answered so that a copy sent too early shows up in [mutations].
        'BeaconFork' => {
          'beaconFork': {
            '__typename': 'v2_Beacon',
            'id': call.variables['id'] == postSourceId
                ? savedPostId
                : savedRequestId,
          },
        },
        'PostUpdateDraft' => {
          'postUpdateDraft': {
            '__typename': 'v2_Beacon',
            'id': call.variables['id'],
          },
        },
        'PostSummary' => {
          'postSummary': call.variables['id'] == postSourceId
              ? picker.posts.first
              : null,
        },
        'BeaconInvolvementData' => {
          'beaconInvolvement': {
            '__typename': 'v2_BeaconInvolvement',
            for (final key in [
              'forwardedToIds',
              'helpOfferedIds',
              'withdrawnIds',
              'declinedOfferIds',
              'rejectedIds',
              'watchingIds',
              'onwardForwarderIds',
              'myForwardedRecipients',
            ])
              key: <Object>[],
          },
        },
        'ForwardCandidatesFetch' => {'forwardCandidates': <Object>[]},
        _ => await picker.respond(call),
      };

  Map<String, dynamic> selectResponse(
    String document,
    Map<String, dynamic> data,
  ) {
    if (RegExp(r'^\s*mutation\b', multiLine: true).hasMatch(document)) {
      mutations.add(document);
    }
    return data;
  }
}

class _Auth extends Fake implements AuthCubit {
  @override
  AuthState get state =>
      AuthState(updatedAt: DateTime.utc(2026), currentAccountId: pickerViewer);
  @override
  Stream<AuthState> get stream => const Stream.empty();
}

class _Settings extends Fake implements SettingsCubit {
  @override
  Stream<SettingsState> get stream => const Stream.empty();
}

class _Profile extends Fake implements ProfileCubit {
  @override
  ProfileState get state =>
      const ProfileState(profile: Profile(id: pickerViewer));
  @override
  Stream<ProfileState> get stream => const Stream.empty();
}

class _Presence extends Fake implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};
  @override
  Stream<Map<String, UserPresenceStatus>> get stream => const Stream.empty();
}

class _ContextRepository extends Fake implements ContextRepository {
  @override
  Stream<RepositoryEvent<ContextEntity>> get changes => const Stream.empty();
  @override
  Future<Iterable<String>> fetch({bool fromCache = true}) async => [];
}

class _ImagePicker extends Fake implements ImageRepository {
  @override
  Future<List<ImagePicked>> pickMultipleImages() async => [
    ImagePicked(bytes: Uint8List.fromList(kTinyPng), fileName: 'parcel.png'),
  ];
}

/// Keep the real navigation entry points and editor pages, but not the home
/// tabs or auth guards: this host is already signed in as the source owner.
class _EditorRouter extends RootRouter {
  _EditorRouter(AuthCubit auth)
    : super(
        Logger('copy editor test'),
        auth,
        _Settings(),
        PostJoinNavigationCubit(),
      );

  @override
  List<AutoRoute> get routes => [
    AutoRoute(
      page: PageInfo('TestHome', builder: (_) => const SizedBox.shrink()),
      path: '/',
      initial: true,
    ),
    AutoRoute(
      page: BeaconCreateRoute.page,
      path: kPathBeaconNew,
      keepHistory: false,
      fullscreenDialog: true,
    ),
    AutoRoute(
      page: PostCreateRoute.page,
      path: kPathPostNew,
      keepHistory: false,
      fullscreenDialog: true,
    ),
    // Where a published Post or Request lands; a stand-in for the real screen.
    AutoRoute(
      page: PageInfo(
        BeaconViewRoute.name,
        builder: (_) => const Text(publishedScreenText),
      ),
      path: '$kPathBeaconView/:id',
    ),
    // The Post spelling of the same screen.
    AutoRoute(
      page: PageInfo(
        PostViewRoute.name,
        builder: (_) => const Text(publishedScreenText),
      ),
      path: '$kPathPostView/:id',
    ),
  ];
}

Future<void> withCopyEditor(
  WidgetTester tester,
  CopyEditorWire wire,
  Future<void> Function(RootRouter router) verify, {
  Locale locale = const Locale('en'),
  BeaconWritePort? writePort,
  void Function()? registerMode,
  void Function(WireSent, String)? onOperation,
  bool phone = false,
  Size? surface,
  double textScale = 1,
  bool showFeedback = false,
  void Function(RemoteApiService remote, BeaconRepository beacons)?
  registerRemote,
  Future<http.Response> Function(Uri uri)? downloadFor,
}) async {
  if (surface != null) {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = surface;
    addTearDown(tester.view.reset);
  } else if (phone) {
    // Adaptive sheets consult MediaQuery, not just the layout constraints.
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = kPhoneSurface;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
  } else if (locale.languageCode == 'ru') {
    await usePhoneSurface(tester);
  } else {
    // Show the form and picker without depending on their scroll positions.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1150);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
  }
  if (textScale != 1) {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }
  // Needed by [expectCopyActionOffered], which reads the semantics tree.
  final semantics = tester.ensureSemantics();
  final failure = await tester.runAsync<({Object error, StackTrace stack})?>(
    () async {
      try {
        await withRemoteWire(
          {},
          wire.sent,
          (remote) async {
            final auth = _Auth();
            final router = _EditorRouter(auth);
            final effects = FakeUiEffectPort();
            final realtime = buildTestRealtimeSync();
            final beacons = BeaconRepository(remote, realtime.port);
            final forwards = ForwardRepository(remote, beacons, realtime.port);
            final inbox = InboxRepository(
              remote,
              BeaconRoomHintsRepository(remote),
            );
            final profile = _Profile();
            GetIt.I
              ..registerSingleton<Env>(const Env())
              ..registerSingleton<AuthCase>(
                buildTestAuthCase(EmptyAuthLocal(), EmptyAuthRemote()),
              )
              ..registerSingleton<AuthCubit>(auth)
              ..registerSingleton<AppNavigator>(router)
              ..registerSingleton<UiEffectPort>(effects)
              ..registerSingleton<ContextRepository>(_ContextRepository())
              ..registerSingleton<ImageRepository>(_ImagePicker())
              ..registerSingleton<ClipboardImageRepository>(
                ClipboardImageRepository(),
              )
              ..registerSingleton<BeaconCreateCase>(
                buildBeaconCreateCase(beacons: writePort ?? beacons),
              )
              ..registerSingleton<PostPublishCase>(
                PostPublishCase(PostPublishRepository(remote)),
              )
              ..registerSingleton<ForwardCase>(
                buildTestForwardCase(forwards, accountId: pickerViewer),
              )
              ..registerSingleton<MyWorkRepository>(MyWorkRepository(remote))
              ..registerSingleton<InboxRepository>(inbox)
              ..registerSingleton<PostsRepositoryPort>(PostsRepository(remote));
            final facts = BeaconFactCardRepository(remote);
            registerFactRepository(facts);
            // The Post's root message is read through the real repository.
            final room = BeaconThreadsRepository(remote, realtime.port);
            await GetIt.I.unregister<BeaconThreadsCase>();
            GetIt.I.registerSingleton<BeaconThreadsCase>(
              BeaconThreadsCase(
                room,
                facts,
                FakePollingRepository(),
                FakeBeaconRoomHintsRepository(),
                RoomReadWatermarkStore.testing(),
                realtime.case_,
              ),
            );
            registerMode?.call();
            registerRemote?.call(remote, beacons);
            try {
              await tester.pumpWidget(
                MultiBlocProvider(
                  providers: [
                    BlocProvider<ProfileCubit>.value(value: profile),
                    BlocProvider<PresenceCubit>.value(value: _Presence()),
                    BlocProvider<ScreenCubit>(
                      create: (_) => ScreenCubit.local(effects),
                    ),
                  ],
                  child: MaterialApp.router(
                    routerConfig: router.config(),
                    theme: TenturaTheme.light(),
                    locale: locale,
                    localizationsDelegates: L10n.localizationsDelegates,
                    supportedLocales: L10n.supportedLocales,
                    scaffoldMessengerKey: showFeedback ? snackbarKey : null,
                    builder: (_, child) => TenturaResponsiveScope(
                      child: showFeedback
                          ? UiEffectHandler(effects: effects, child: child!)
                          : child!,
                    ),
                  ),
                ),
              );
              await settleEditor(tester);
              await verify(router);
              expect(tester.takeException(), isNull);
            } finally {
              await tester.pumpWidget(const SizedBox.shrink());
              router.dispose();
              await room.dispose();
              await inbox.dispose();
              await forwards.dispose();
              await beacons.dispose();
              await realtime.port.dispose();
              await GetIt.I.reset();
            }
          },
          onOperation: onOperation,
          downloadFor: downloadFor,
          responseFor: wire.respond,
          selectResponse: wire.selectResponse,
        );
        return null;
      } catch (error, stack) {
        return (error: error, stack: stack);
      }
    },
  );
  semantics.dispose();
  if (failure != null) Error.throwWithStackTrace(failure.error, failure.stack);
}

/// The control the user taps to leave the editor: whatever the top bar shows
/// in its leading slot, with any icon.
Finder editorCloseControl(WidgetTester tester) {
  final leading = tester
      .widget<TenturaTopBar>(find.byType(TenturaTopBar))
      .leading;
  expect(leading, isNotNull, reason: 'The editor needs a way to close it');
  return find.byWidget(leading!);
}

Future<void> openNewEditor(
  WidgetTester tester,
  RootRouter router,
  BeaconKind kind,
) async {
  unawaited(
    kind == BeaconKind.request ? router.createBeacon() : router.createPost(),
  );
  await settleEditor(tester);
  expectEmptyEditor(tester, kind);
}
