// The app as the owner of a profile sees it: the real RootRouter starting on
// the own-profile tab, the real UiEffectHandler (ScreenCubit navigation) and
// the real BeaconFactCardRepository over a stubbed HTTP transport
// (HTTP -> Ferry -> repository -> BeaconThreadsCase -> widgets).
//
// Only the Home shell and the Request / Post page bodies are stubbed, so the
// screen behind the «My facts» entry is reached the way a user reaches it,
// whatever its class or route is called.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile/ui/screen/profile_screen.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_statements_case.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_bus.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../features/beacon_threads/fact_origin_test_support.dart';
import '../features/profile/ui/own_profile_screen_fixture.dart';
import 'no_profile_statements.dart';

export '../features/beacon_threads/fact_origin_test_support.dart'
    show pumpRealAsync, registerFactRepository, routerLocation;

const kMyFactsEn = 'My facts';
const kMyFactsRu = 'Мои факты';

String myFactsLabel(Locale locale) =>
    locale.languageCode == 'ru' ? kMyFactsRu : kMyFactsEn;

/// The saved-list row of a fact the viewer may read.
Map<String, Object?> savedRow(
  String id,
  String text, {
  String beaconId = 'Brequest00001',
  int beaconKind = 0,
  String attachmentsJson = '[]',
}) => {
  '__typename': 'v2_BeaconFactCardSavedRow',
  'factCardId': id,
  'available': true,
  'beaconId': beaconId,
  'beaconKind': beaconKind,
  'factText': text,
  'attachmentsJson': attachmentsJson,
};

/// The saved-list row of a fact the viewer can no longer read.
Map<String, Object?> unavailableRow(String id) => {
  '__typename': 'v2_BeaconFactCardSavedRow',
  'factCardId': id,
  'available': false,
  'beaconId': null,
  'beaconKind': null,
  'factText': null,
  'attachmentsJson': null,
};

/// A file followed by two photos.
String photoAttachments({
  required String author,
  required String firstPhoto,
  required String secondPhoto,
}) => jsonEncode([
  {
    'id': 'file',
    'kind': BeaconRoomMessageAttachmentKind.file,
    'position': 0,
    'mime': 'application/pdf',
    'sizeBytes': 100,
    'fileName': 'note.pdf',
  },
  for (final (position, id) in [(1, firstPhoto), (2, secondPhoto)])
    {
      'id': 'attachment-$position',
      'kind': BeaconRoomMessageAttachmentKind.image,
      'position': position,
      'mime': 'image/jpeg',
      'sizeBytes': 100,
      'imageId': id,
      'imageAuthorId': author,
      'width': 120,
      'height': 80,
    },
]);

/// The server's saved list; an unsave removes the row unless
/// [failUnsave]. [unsavedFactText] is a fact the viewer can read but has not
/// saved: search finds it, the saved list does not. Every operation and its variables are recorded.
final class SavedFactsWire {
  SavedFactsWire._(this.rows);

  final List<Map<String, Object?>> rows;
  late final BeaconFactCardRepository repository;

  final sent = <String>[];
  final unsaveVariables = <Map<String, dynamic>>[];
  bool failList = false;
  bool failUnsave = false;
  String? unsavedFactText;

  /// Whether a fact removed in its chat stays in the saved list as no longer
  /// available, instead of leaving it.
  bool keepRemovedRow = true;

  /// While set, the saved list is not answered until it completes.
  Completer<void>? holdList;

  static Future<SavedFactsWire> start(
    WidgetTester tester, {
    List<Map<String, Object?>> rows = const [],
    bool failList = false,
    bool failUnsave = false,
    String? unsavedFactText,
  }) async {
    final wire = SavedFactsWire._(List.of(rows))
      ..unsavedFactText = unsavedFactText
      ..failList = failList
      ..failUnsave = failUnsave;
    late RemoteApiService remote;
    await tester.runAsync(
      () => http.runWithClient(() async {
        remote = RemoteApiService(
          const Env(),
          const WebSocketClientRealtimeSocketFactory(),
        );
        await remote.setSessionAuth();
        await remote.getAuthToken();
        wire.repository = BeaconFactCardRepository(remote);
      }, () => MockClient(wire._answer)),
    );
    addTearDown(() => tester.runAsync(remote.close));
    return wire;
  }

  Future<http.Response> _answer(http.Request request) async {
    http.Response json(Object body) => http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
    Object failure() => {
      'data': null,
      'errors': [
        {'message': 'boom'},
      ],
    };
    if (request.url.path.endsWith('/session/access-token')) {
      return json({
        'subject': 'Uown000000001',
        'access_token': 'test-token',
        'expires_in': 3600,
      });
    }
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final name = body['operationName'] as String;
    final vars = (body['variables'] as Map).cast<String, dynamic>();
    sent.add(name);
    switch (name) {
      case 'BeaconFactCardSavedList':
        // A held answer names the facts as they were when it was asked for.
        final listed = List.of(rows);
        await holdList?.future;
        if (failList) return json(failure());
        return json({
          'data': {
            '__typename': 'query_root',
            'BeaconFactCardSavedList': listed,
          },
        });
      case 'BeaconFactCardSearch' when unsavedFactText != null:
        return json({
          'data': {
            '__typename': 'query_root',
            'BeaconFactCardSearch': [
              {
                '__typename': 'v2_BeaconFactCardSearchRow',
                'factCardId': 'Funsaved00001',
                'beaconId': 'Brequest00001',
                'beaconKind': 0,
                'factText': unsavedFactText,
                'attachmentsJson': '[]',
                'saved': false,
              },
            ],
          },
        });
      case 'BeaconFactCardCorrect':
        final row = rows.indexWhere(
          (r) => r['factCardId'] == vars['factCardId'],
        );
        rows[row] = {...rows[row], 'factText': vars['newText']};
        return json({
          'data': {
            '__typename': 'mutation_root',
            'BeaconFactCardCorrect': 2,
          },
        });
      case 'BeaconFactCardRemove':
        final row = rows.indexWhere(
          (r) => r['factCardId'] == vars['factCardId'],
        );
        if (keepRemovedRow) {
          rows[row] = unavailableRow(vars['factCardId'] as String);
        } else {
          rows.removeAt(row);
        }
        return json({
          'data': {
            '__typename': 'mutation_root',
            'BeaconFactCardRemove': true,
          },
        });
      case 'BeaconFactCardUnsave':
        unsaveVariables.add(vars);
        if (failUnsave) return json(failure());
        rows.removeWhere((r) => r['factCardId'] == vars['factCardId']);
        return json({
          'data': {
            '__typename': 'mutation_root',
            'BeaconFactCardUnsave': true,
          },
        });
      default:
        return json(failure());
    }
  }
}

/// Text put on the clipboard by the app during this test.
List<String> recordClipboard(WidgetTester tester) {
  final copied = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return copied;
}

final class _Auth extends Fake implements AuthCubit {
  @override
  AuthState get state =>
      AuthState(updatedAt: DateTime(2026), currentAccountId: ownProfile.id);

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

final class _Settings extends Fake implements SettingsCubit {
  @override
  SettingsState get state => const SettingsState(introEnabled: false);

  @override
  Stream<SettingsState> get stream => const Stream.empty();
}

void _register<T extends Object>(T value) {
  final getIt = GetIt.instance..registerSingleton<T>(value);
  addTearDown(() {
    // ignore: discarded_futures -- best-effort unregister.
    getIt.unregister<T>();
  });
}

/// Pumps the app on the own-profile tab over [wire].
Future<RootRouter> pumpOwnProfileApp(
  WidgetTester tester, {
  required SavedFactsWire wire,
  required Size size,
  Locale locale = const Locale('en'),
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  registerFactRepository(wire.repository);
  if (!GetIt.I.isRegistered<Logger>()) {
    _register<Logger>(Logger('MyFacts'));
  }
  final viewer = registerOwnProfile();
  _register<ProfileStatementsCase>(noProfileStatements());

  final homePage = HomeRoute.page;
  final beaconPage = BeaconViewRoute.page;
  final postPage = PostViewRoute.page;
  addTearDown(() {
    HomeRoute.page = homePage;
    BeaconViewRoute.page = beaconPage;
    PostViewRoute.page = postPage;
  });
  HomeRoute.page = PageInfo(
    HomeRoute.name,
    builder: (_) => const AutoRouter(),
  );
  BeaconViewRoute.page = PageInfo(
    BeaconViewRoute.name,
    builder: (_) => const Scaffold(body: Text('request-page')),
  );
  PostViewRoute.page = PageInfo(
    PostViewRoute.name,
    builder: (_) => const Scaffold(body: Text('post-page')),
  );

  final router = RootRouter(
    Logger('MyFactsRouter'),
    _Auth(),
    _Settings(),
    PostJoinNavigationCubit(),
  );
  addTearDown(router.dispose);
  final effects = UiEffectBus();
  final screenCubit = ScreenCubit(effects);
  addTearDown(screenCubit.close);
  _register<UiEffectPort>(effects);
  _register<ScreenCubit>(screenCubit);
  _register<AppNavigator>(router);

  tester.binding.platformDispatcher.defaultRouteNameTestValue = '/home/profile';
  addTearDown(tester.binding.platformDispatcher.clearDefaultRouteNameTestValue);

  await tester.pumpWidget(
    MaterialApp.router(
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      locale: locale,
      builder: (_, child) => MultiBlocProvider(
        providers: [
          BlocProvider<ProfileCubit>.value(value: viewer),
          BlocProvider<ScreenCubit>.value(value: screenCubit),
        ],
        child: UiEffectHandler(
          effects: effects,
          child: TenturaResponsiveScope(child: child!),
        ),
      ),
      routerConfig: router.config(
        deepLinkBuilder: router.deepLinkBuilder,
        deepLinkTransformer: router.deepLinkTransformer,
        reevaluateListenable: router.reevaluateListenable,
        includePrefixMatches: false,
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.byType(ProfileScreen), findsOneWidget);
  return router;
}

/// The profile's menu tile for the saved facts.
Finder myFactsEntry(Locale locale) =>
    find.widgetWithText(TenturaMenuTile, myFactsLabel(locale));

/// Taps the profile's «My facts» entry and lets the list load.
Future<void> openMyFacts(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
}) async {
  expect(
    myFactsEntry(locale),
    findsOneWidget,
    reason: 'the own profile offers «${myFactsLabel(locale)}»',
  );
  await tester.ensureVisible(myFactsEntry(locale));
  await tester.pumpAndSettle();
  await tester.tap(myFactsEntry(locale));
  await pumpRealAsync(tester);
}

/// The list row (ListTile) that shows [text].
Finder factRow(String text) =>
    find.ancestor(of: find.text(text), matching: find.byType(ListTile)).first;

Finder inFactRow(String text, Finder what) =>
    find.descendant(of: factRow(text), matching: what);
