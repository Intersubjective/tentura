// What shared Request cards, headers and graph nodes show about a Request that
// still carries old categories: none of them, anywhere. A card without a photo
// draws the icon and color its author chose.
//
// Every test feeds a GraphQL response through the real transport, mapper,
// repository and cubit into the widget the user sees; only HTTP is faked.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/data/repository/mock/client_repository_mocks.dart'
    show ClosureRepositoryMock;
import 'package:tentura/data/service/bookkeeping_refresh_signal.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon/data/repository/beacon_hierarchy_repository.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon/ui/bloc/beacon_cubit.dart';
import 'package:tentura/features/beacon/ui/bloc/involved_beacon_cubit.dart';
import 'package:tentura/features/beacon/ui/screen/beacon_screen.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_state.dart';
import 'package:tentura/features/beacon_create/ui/widget/cover_symbol_sheet.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_room_hints_repository.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_child_request_card.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_hierarchy_parent_link.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_app_bar_title.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/graph/data/repository/graph_repository.dart';
import 'package:tentura/features/graph/domain/entity/graph_edge_colors.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/ui/bloc/graph_cubit.dart';
import 'package:tentura/features/graph/ui/widget/graph_node_widget.dart';
import 'package:tentura/features/inbox/data/repository/inbox_repository.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_room_card_hints.dart';
import 'package:tentura/features/inbox/domain/use_case/inbox_case.dart';
import 'package:tentura/features/inbox/ui/bloc/activity_feedback_host.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_cubit.dart';
import 'package:tentura/features/inbox/ui/screen/inbox_watching_screen.dart';
import 'package:tentura/features/inbox/ui/widget/inbox_watchlist_row.dart';
import 'package:tentura/features/my_work/data/repository/my_work_repository.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_cards.dart';
import 'package:tentura/features/profile/data/repository/profile_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/presenter/beacon_phase_presenter.dart';
import 'package:tentura/ui/util/beacon_card_deadline.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';
import 'package:tentura/ui/widget/beacon_request_preview_identity.dart';

import '../domain/use_case/fake_beacon_hierarchy_ports.dart';
import '../features/beacon_create/fake_beacon_ports.dart' show kTinyPng;
import '../features/block/support/controllable_block_case.dart'
    show noopBlockCase;
import '../features/contacts/contacts_case_test.dart' show StreamingAuthLocal;
import '../features/beacon_view/beacon_view_case_test_support.dart';
import '../features/beacon_view/beacon_view_screen_harness.dart'
    show unregisterBeaconViewHarnessGetIt;
import '../features/my_work/my_work_test_support.dart';
import '../support/beacon_create_case_factory.dart';
import '../support/fake_app_navigator.dart';
import '../support/mock_stack_router_scope.dart';
import '../support/profile_screen_harness.dart' show LoadedOwnProfile;
import '../support/profile_shared_requests_wire.dart';
import '../support/remote_wire_harness.dart';
import '../support/request_cover_harness.dart' show isTinted;
import '../support/test_realtime_sync.dart';
import '../support/typography_expectations.dart' show loadBundledBodyFont;
import '../ui/effect/fake_ui_effect_port.dart';

const _viewer = 'Uviewer000001';
const _other = 'Uauthor000001';
const _at = '2026-06-30T12:00:00Z';
const _phone = Size(375, 667);
const _tall = Size(375, 2400);

/// The categories older clients stored.
const _oldNeeds = [CapabilityTag.software, CapabilityTag.transport];
final _categoryWords = RegExp(
  'software|transport|софт|транспорт',
  caseSensitive: false,
);

String _glyph(IconData icon) => String.fromCharCode(icon.codePoint);
final _campaign = _glyph(Icons.campaign_outlined);
final _heart = _glyph(Icons.favorite);

// ---------------------------------------------------------------- wire rows

Map<String, dynamic> _image(String id, String authorId) => {
  '__typename': 'image',
  'id': id,
  'hash': '',
  'height': 1,
  'width': 1,
  'author_id': authorId,
  'created_at': _at,
};

/// A `beacon` row. [legacy] adds the categories older clients stored.
Map<String, dynamic> _row(
  String id,
  String title, {
  bool legacy = true,
  String? icon,
  String? color,
  String? photo,
  int? coverSource,
  bool readable = true,
  BeaconStatus status = BeaconStatus.open,
  String authorId = _viewer,
  Map<String, Object?> extra = const {},
}) => {
  ...sharedRequestWireRow(id, title),
  'status': status.smallintValue,
  'needs': legacy ? _oldNeeds.map((t) => t.slug).join(',') : '',
  'primary_need_slug': legacy ? _oldNeeds.first.slug : null,
  'hero_icon_id': icon,
  'hero_color_id': color,
  'cover_source': coverSource ?? 0,
  'cover_image_id': photo,
  'can_read_content': readable,
  'author': {
    '__typename': 'user',
    'id': authorId,
    'display_name': 'Анна',
    'description': '',
  },
  'beacon_images': [
    if (photo != null)
      {'__typename': 'beacon_image', 'image': _image(photo, authorId)},
  ],
  'help_offers_aggregate': {
    '__typename': 'beacon_help_offer_aggregate',
    'aggregate': null,
  },
  'active_help_offers': <Object>[],
  ...extra,
};

Map<String, dynamic> _inboxAnswer(List<Map<String, dynamic>> rows) => {
  'inbox_item': [
    for (final row in rows)
      {
        '__typename': 'inbox_item',
        'beacon_id': row['id'],
        'context': '',
        'forward_count': 1,
        'latest_forward_at': _at,
        'latest_note_preview': '',
        'status': 1,
        'private_note': '',
        'rejection_message': '',
        'beacon': {...row, 'viewer_can_forward': true},
      },
  ],
};

Map<String, dynamic> _myWorkRow(Map<String, dynamic> row) => {
  ...row,
  'kind': 0,
  'post_draft_attachments': <Object>[],
  'admitted_helpers': <Object>[],
  'decision_admitted_helpers': <Object>[],
  'help_offers': <Object>[],
};

Map<String, dynamic> _myWorkAnswer(List<Map<String, dynamic>> rows) => {
  'authoredNonArchived': rows.map(_myWorkRow).toList(),
  'helpOfferedNonArchived': <Object>[],
  'obligationBeacons': <Object>[],
  'archivedIdHints': <Object>[],
};

// ------------------------------------------------------------------ harness

/// A running session: the real transport over a fake HTTP server.
typedef _Session = ({
  RemoteApiService remote,
  List<WireSent> sent,
  List<String> documents,
  FakeAppNavigator navigator,
});

/// Runs [body] in real time so Ferry and image downloads can complete, and
/// hands its failures back to the test.
Future<void> _onWire(
  WidgetTester tester,
  Map<String, dynamic> Function(WireSent call) respond,
  Future<void> Function(_Session session) body, {
  Size size = _tall,
  bool photosLoad = true,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final sent = <WireSent>[];
  final documents = <String>[];
  final failure = await tester.runAsync<({Object error, StackTrace stack})?>(
    () async {
      try {
        await withRemoteWire(
          {},
          sent,
          (remote) async {
            final navigator = FakeAppNavigator();
            GetIt.I.pushNewScope(
              init: (scope) => scope
                ..registerSingleton<Env>(const Env())
                ..registerSingleton<RemoteApiService>(remote)
                ..registerSingleton<AppNavigator>(navigator)
                // Active Requests cards look up their closure actions.
                ..registerSingleton<ClosureRepository>(ClosureRepositoryMock()),
            );
            try {
              await body((
                remote: remote,
                sent: sent,
                documents: documents,
                navigator: navigator,
              ));
              expect(tester.takeException(), isNull);
            } finally {
              await tester.pumpWidget(const SizedBox.shrink());
              await GetIt.I.popScope();
            }
          },
          // Side reads of the lists have nothing to add.
          responseFor: (call) async => switch (call.operationName) {
            'InboxRoomContextBatch' => {'InboxRoomContextBatch': <Object>[]},
            'MyWorkLastActivityEvent' => {
              'myWorkLastActivityEvent': <Object>[],
            },
            _ => respond(call),
          },
          onOperation: (_, document) => documents.add(document),
          downloadFor: (_) async => photosLoad
              ? http.Response.bytes(kTinyPng, 200)
              : http.Response('Not found', 404),
        );
        return null;
      } catch (error, stack) {
        return (error: error, stack: stack);
      }
    },
  );
  if (failure != null) {
    Error.throwWithStackTrace(failure.error, failure.stack);
  }
}

/// Pumps until [ready], giving real I/O time to finish.
Future<void> _until(
  WidgetTester tester,
  bool Function() ready,
  String what,
) async {
  for (var i = 0; i < 150; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (ready()) {
      await tester.pump(const Duration(milliseconds: 400));
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('Timed out waiting for $what');
}

Widget _app(
  Widget home, {
  Locale locale = const Locale('en'),
  StackRouter? router,
}) {
  final app = TenturaResponsiveScope(child: home);
  return MaterialApp(
    locale: locale,
    theme: TenturaTheme.light(),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    home: router == null
        ? app
        : wrapWithMockStackRouter(app, router: router as MockStackRouterScope),
  );
}

/// Records what a card's X removes; the removal itself has its own tests.
class _Removals extends Fake implements ActivityFeedbackHost {
  final removed = <String>[];

  @override
  Future<void> removeForward({
    required String beaconId,
    required TakeOut takeOut,
    required Future<void> Function() reload,
    String? privateNote,
  }) async => removed.add(beaconId);
}

class _Router extends MockStackRouterScope {
  _Router() : super(poppable: false);

  final pushed = <PageRouteInfo>[];

  @override
  Future<T?> push<T extends Object?>(
    PageRouteInfo route, {
    OnNavigationFailure? onFailure,
  }) async {
    pushed.add(route);
    return null;
  }

  List<String> get openedRequests => [
    for (final route in pushed)
      if (route.args case final BeaconViewRouteArgs args) args.id,
  ];
}

/// The profile's Requests list.
Future<void> _showProfileList(
  WidgetTester tester,
  _Session session, {
  Locale locale = const Locale('en'),
}) async {
  final sync = buildTestRealtimeSync();
  final auth = StreamingAuthLocal(_other);
  final viewer = LoadedOwnProfile(const Profile(id: _other));
  final beacons = BeaconRepository(session.remote, sync.port);
  final effects = FakeUiEffectPort();
  final screen = ScreenCubit(effects);
  final authored = BeaconCubit(
    profileId: _viewer,
    beaconRepository: beacons,
    authLocalRepository: auth,
    effects: effects,
  );
  final involved = InvolvedBeaconCubit(
    authorId: _viewer,
    beaconRepository: beacons,
    authLocalRepository: auth,
    effects: effects,
  );
  addTearDown(() async {
    await authored.close();
    await involved.close();
    await screen.close();
    await viewer.close();
    await beacons.dispose();
    await auth.dispose();
    await sync.port.dispose();
  });
  await tester.pumpWidget(
    _app(
      MultiBlocProvider(
        providers: [
          BlocProvider.value(value: authored),
          BlocProvider.value(value: involved),
          BlocProvider.value(value: screen),
          BlocProvider<ProfileCubit>.value(value: viewer),
        ],
        child: const BeaconScreen(id: _viewer),
      ),
      locale: locale,
      router: _Router(),
    ),
  );
  await _until(
    tester,
    () => find.byType(BeaconCardShell).evaluate().isNotEmpty,
    'the Requests list',
  );
}

class _Forwards extends FakeForwardRepository {
  @override
  Stream<String> get forwardCommandCompleted => const Stream.empty();
}

/// The Watching screen.
Future<_Router> _showWatching(
  WidgetTester tester,
  _Session session, {
  Locale locale = const Locale('en'),
}) async {
  final sync = buildTestRealtimeSync();
  final repository = InboxRepository(
    session.remote,
    BeaconRoomHintsRepository(session.remote),
  );
  final effects = FakeUiEffectPort();
  final cubit = InboxCubit(
    userId: _viewer,
    inboxCase: InboxCase(
      repository,
      buildTestBeaconThreadsCase(FakeRoomHints()),
      _Forwards(),
      sync.case_,
      BookkeepingRefreshSignal(),
      noopBlockCase(),
    ),
    effects: effects,
  );
  final viewer = LoadedOwnProfile(const Profile(id: _viewer));
  final screen = ScreenCubit.local(effects);
  addTearDown(() async {
    await cubit.close();
    await screen.close();
    await viewer.close();
    await repository.dispose();
    await sync.port.dispose();
  });
  unawaited(cubit.fetch());
  final router = _Router();
  await tester.pumpWidget(
    _app(
      MultiBlocProvider(
        providers: [
          BlocProvider.value(value: cubit),
          BlocProvider.value(value: screen),
          BlocProvider<ProfileCubit>.value(value: viewer),
        ],
        child: const InboxWatchingScreen(),
      ),
      locale: locale,
      router: router,
    ),
  );
  await _until(
    tester,
    () => find.byType(InboxWatchlistRow).evaluate().isNotEmpty,
    'the Watching list',
  );
  return router;
}

/// The viewer's own cards on the Requests list.
Future<void> _showRequests(
  WidgetTester tester,
  _Session session, {
  Locale locale = const Locale('en'),
  Map<String, int> unread = const {},
}) async {
  final sync = buildTestRealtimeSync();
  final hints = FakeRoomHints()
    ..hintsByBeaconId = {
      for (final entry in unread.entries)
        entry.key: InboxRoomCardHints(
          isRoomMember: true,
          roomUnreadCount: entry.value,
        ),
    };
  final cubit = MyWorkCubit(
    userId: _viewer,
    myWorkCase: buildTestMyWorkCase(
      repo: MyWorkRepository(session.remote),
      roomHints: hints,
      realtimeSyncCase: sync.case_,
    ),
  );
  final effects = FakeUiEffectPort();
  final viewer = LoadedOwnProfile(const Profile(id: _viewer));
  final screen = ScreenCubit.local(effects);
  addTearDown(() async {
    await cubit.close();
    await screen.close();
    await viewer.close();
    await sync.port.dispose();
  });
  await cubit.fetch();
  expect(cubit.state.loadError, isNull);
  expect(cubit.state.nonArchivedCards, isNotEmpty);
  await tester.pumpWidget(
    _app(
      MultiBlocProvider(
        providers: [
          BlocProvider.value(value: cubit),
          BlocProvider.value(value: screen),
          BlocProvider<ProfileCubit>.value(value: viewer),
        ],
        child: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                for (final vm in cubit.state.nonArchivedCards)
                  MyWorkCardRouter(key: ValueKey(vm.beaconId), vm: vm),
              ],
            ),
          ),
        ),
      ),
      locale: locale,
      router: _Router(),
    ),
  );
  await tester.pump(const Duration(milliseconds: 400));
}

/// The three lists that draw a Request card with an identity tile.
enum _Surface {
  profile,
  watching,
  requests;

  String get label => switch (this) {
    profile => 'profile',
    watching => 'Watching',
    requests => 'Requests',
  };

  Map<String, dynamic> answer(
    WireSent call,
    List<Map<String, dynamic>> rows,
  ) => switch (this) {
    profile => {'beacon': rows},
    // Nobody watches their own Request.
    watching =>
      call.operationName == 'InboxFetch'
          ? _inboxAnswer([
              for (final row in rows)
                {
                  ...row,
                  'author': {
                    ...row['author'] as Map<String, dynamic>,
                    'id': _other,
                  },
                },
            ])
          : const {},
    requests =>
      call.operationName == 'MyWorkInit' ? _myWorkAnswer(rows) : const {},
  };

  Future<void> show(WidgetTester tester, _Session session) async {
    switch (this) {
      case profile:
        await _showProfileList(tester, session);
      case watching:
        await _showWatching(tester, session);
      case requests:
        await _showRequests(tester, session);
    }
  }
}

// ------------------------------------------------------------------ looking

Finder _card(String title) => find.ancestor(
  of: find.text(title, findRichText: true),
  matching: find.byType(BeaconCardShell),
);

/// What an identity tile shows: a drawn glyph on a fill, or a decoded photo.
typedef _Look = ({String? glyph, Color? fill, bool photo});

_Look _look(WidgetTester tester, Finder place) {
  final frame = find.descendant(
    of: place,
    matching: find.byType(TenturaIdentityTileFrame),
  );
  expect(frame, findsOneWidget, reason: 'One identity tile in $place');
  String? glyph;
  Color? fill;
  final texts = find.descendant(of: frame, matching: find.byType(RichText));
  for (final element in texts.evaluate()) {
    final text = (element.widget as RichText).text.toPlainText();
    if (text.runes.length != 1) continue;
    glyph = text;
    final edge = frame.evaluate().single;
    element.visitAncestorElements((ancestor) {
      fill = switch (ancestor.widget) {
        ColoredBox(:final color) => color,
        DecoratedBox(decoration: BoxDecoration(:final color)) => color,
        DecoratedBox(decoration: ShapeDecoration(:final color)) => color,
        Material(:final color) => color,
        _ => null,
      };
      if (fill?.a == 0) fill = null;
      return fill == null && ancestor != edge;
    });
    break;
  }
  final photo = tester
      .widgetList<RawImage>(
        find.descendant(of: frame, matching: find.byType(RawImage)),
      )
      .any((image) => image.image != null);
  return (glyph: glyph, fill: fill, photo: photo);
}

/// How the composer's cover preview draws the same choice.
Future<_Look> _composerLook(
  WidgetTester tester, {
  CoverIcon? icon,
  CoverColor? color,
}) async {
  await tester.pumpWidget(
    _app(
      Scaffold(
        body: Builder(
          builder: (context) => coverPreview(
            context,
            BeaconCreateState(heroIcon: icon, heroColor: color),
          ),
        ),
      ),
    ),
  );
  final look = _look(tester, find.byType(Scaffold));
  await tester.pumpWidget(const SizedBox.shrink());
  return look;
}

Color _neutralFill(WidgetTester tester) => Theme.of(
  tester.element(find.byType(Scaffold).first),
).colorScheme.surfaceContainerHighest;

void _expectNeutral(WidgetTester tester, Finder place) {
  expect(_look(tester, place), (
    glyph: _campaign,
    fill: _neutralFill(tester),
    photo: false,
  ));
}

/// Nothing inside [place] shows or speaks a category.
void _expectNoCategoryCue(WidgetTester tester, Finder place) {
  expect(place, findsWidgets);
  Finder within(Finder finder) =>
      find.descendant(of: place, matching: finder, matchRoot: true);
  for (final tag in _oldNeeds) {
    expect(within(find.byIcon(tag.icon)), findsNothing, reason: tag.slug);
  }
  expect(
    within(find.textContaining(_categoryWords, findRichText: true)),
    findsNothing,
  );
  expect(within(find.textContaining(RegExp(r'^\+\d+$'))), findsNothing);
  expect(
    within(
      find.byWidgetPredicate(
        (widget) =>
            widget is Tooltip && _categoryWords.hasMatch(widget.message ?? ''),
      ),
    ),
    findsNothing,
  );
  expect(
    within(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            _categoryWords.hasMatch(
              '${widget.properties.label} ${widget.properties.value} '
              '${widget.properties.tooltip}',
            ),
      ),
    ),
    findsNothing,
  );
  expect(find.bySemanticsLabel(_categoryWords), findsNothing);
}

Rect _within(WidgetTester tester, Finder card, Finder part) {
  expect(part, findsOneWidget);
  return tester.getRect(part).shift(-tester.getTopLeft(card));
}

/// Where the title, menu and buttons of a card stand, from its own corner.
({Size size, Offset title, Rect menu, List<Rect> buttons}) _geometry(
  WidgetTester tester,
  String title,
) {
  final card = _card(title);
  expect(card, findsOneWidget);
  final buttons = find.descendant(
    of: card,
    matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
  );
  return (
    size: tester.getSize(card),
    title: _within(
      tester,
      card,
      find.text(title, findRichText: true),
    ).topLeft,
    menu: _within(
      tester,
      card,
      find.descendant(of: card, matching: find.byType(BeaconOverflowMenu)),
    ),
    buttons: [
      for (var i = 0; i < buttons.evaluate().length; i++)
        tester.getRect(buttons.at(i)).shift(-tester.getTopLeft(card)),
    ],
  );
}

void _expectSamePlaces(
  WidgetTester tester,
  String withNeeds,
  String without,
) {
  final a = _geometry(tester, withNeeds);
  final b = _geometry(tester, without);
  expect(a.size, b.size, reason: 'no gap where the categories were');
  expect(a.title, b.title);
  expect(a.menu, b.menu);
  expect(a.buttons, b.buttons);
}

/// Every line of text on the card, apart from its title.
List<String> _lines(WidgetTester tester, String title) => [
  for (final text in tester.widgetList<RichText>(
    find.descendant(of: _card(title), matching: find.byType(RichText)),
  ))
    if (text.text.toPlainText() != title) text.text.toPlainText(),
];

// Same length, so the two cards of a pair lay out alike.
const _old = 'Bring a ladder';
const _plain = 'Bring a barrow';

void main() {
  setUpAll(loadBundledBodyFont);

  group('full profile card', () {
    testWidgets(
      'shows no category strip and takes no more room than a card without '
      'categories',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _onWire(
          tester,
          (call) => {
            'beacon': [
              _row('Bold00000001', _old),
              _row('Bplain000001', _plain, legacy: false),
            ],
          },
          (session) async {
            await _showProfileList(tester, session);
            _expectNoCategoryCue(tester, _card(_old));
            _expectNeutral(tester, _card(_old));
            _expectSamePlaces(tester, _old, _plain);
            // The tile adds no name of its own: the title is spoken once.
            expect(find.bySemanticsLabel(RegExp(_old)), findsOneWidget);
          },
          size: _phone,
        );
        semantics.dispose();
      },
    );
  });

  group('cover choice on card placeholders', () {
    for (final surface in [_Surface.profile, _Surface.watching]) {
      testWidgets(
        'a ${surface.label} card draws the chosen icon and color as the composer '
        'does',
        (tester) async {
          final both = await _composerLook(
            tester,
            icon: CoverIcon.heart,
            color: CoverColor.green,
          );
          expect(both.glyph, _heart);
          expect(both.fill, isTinted('Green'));

          await _onWire(
            tester,
            (call) => surface.answer(call, [
              _row('Bboth0000001', 'Both', icon: 'heart', color: 'green'),
              _row('Bicon0000001', 'Icon only', icon: 'heart'),
              _row('Bcolor000001', 'Color only', color: 'green'),
              _row('Bnone0000001', 'No choice', coverSource: 1),
              _row('Bunknown0001', 'Unknown', icon: 'rocket', color: 'teal'),
            ]),
            (session) async {
              await surface.show(tester, session);
              expect(_look(tester, _card('Both')), both);
              expect(_look(tester, _card('Icon only')), (
                glyph: _heart,
                fill: _neutralFill(tester),
                photo: false,
              ));
              expect(_look(tester, _card('Color only')), (
                glyph: _campaign,
                fill: both.fill,
                photo: false,
              ));
              for (final title in ['No choice', 'Unknown']) {
                _expectNeutral(tester, _card(title));
                _expectNoCategoryCue(tester, _card(title));
              }
            },
          );
        },
      );
    }

    testWidgets(
      'a Requests card draws the choice, and a finished one stays neutral',
      (tester) async {
        final both = await _composerLook(
          tester,
          icon: CoverIcon.heart,
          color: CoverColor.green,
        );
        await _onWire(
          tester,
          (call) => call.operationName == 'MyWorkInit'
              ? _myWorkAnswer([
                  _row('Bboth0000001', 'Both', icon: 'heart', color: 'green'),
                  _row('Bicon0000001', 'Icon only', icon: 'heart'),
                  _row('Bcolor000001', 'Color only', color: 'green'),
                  _row('Bnone0000001', 'No choice', coverSource: 1),
                  _row(
                    'Bdone0000001',
                    'Finished',
                    icon: 'heart',
                    color: 'green',
                    status: BeaconStatus.closed,
                    photo: 'Ifinished',
                  ),
                ])
              : {},
          (session) async {
            await _showRequests(tester, session);
            expect(_look(tester, _card('Both')), both);
            expect(_look(tester, _card('Icon only')), (
              glyph: _heart,
              fill: _neutralFill(tester),
              photo: false,
            ));
            expect(_look(tester, _card('Color only')), (
              glyph: _campaign,
              fill: both.fill,
              photo: false,
            ));
            _expectNeutral(tester, _card('No choice'));
            _expectNoCategoryCue(tester, _card('No choice'));
            expect(_look(tester, _card('Finished')), (
              glyph: _campaign,
              fill: tester.element(_card('Finished')).tt.finishedTile,
              photo: false,
            ));
          },
        );
      },
    );

    for (final surface in _Surface.values) {
      testWidgets(
        'every icon and color looks on a ${surface.label} '
        'card as it does in the composer',
        (tester) async {
          final looks = <String, _Look>{};
          final rows = <Map<String, dynamic>>[];
          // Each icon and each color once, paired by position (both lists
          // have the same length); not the full cross product.
          expect(CoverColor.values, hasLength(CoverIcon.values.length));
          for (var i = 0; i < CoverIcon.values.length; i++) {
            final icon = CoverIcon.values[i];
            final color = CoverColor.values[i];
            final title = 'Choice $i';
            looks[title] = await _composerLook(
              tester,
              icon: icon,
              color: color,
            );
            rows.add(
              _row('Bchoice0000$i', title, icon: icon.name, color: color.name),
            );
          }

          await _onWire(
            tester,
            (call) => surface.answer(call, rows),
            (session) async {
              await surface.show(tester, session);
              for (final MapEntry(key: title, value: look) in looks.entries) {
                expect(_look(tester, _card(title)), look, reason: title);
              }
            },
          );
        },
      );
    }
  });

  group('photo override', () {
    for (final (surface, loads) in [
      for (final surface in _Surface.values) ...[
        (surface, true),
        (surface, false),
      ],
    ]) {
      final card = surface.label;

      testWidgets(
        loads
            ? 'a selected photo is shown on a $card card instead of the icon'
            : 'a photo that cannot load on a $card card falls back to the '
                  'choice, or to the neutral glyph without one',
        (tester) async {
          final both = await _composerLook(
            tester,
            icon: CoverIcon.heart,
            color: CoverColor.green,
          );
          final suffix = '$card-$loads';
          await _onWire(
            tester,
            (call) => surface.answer(call, [
              _row(
                'Bboth0000001',
                'With choice',
                icon: 'heart',
                color: 'green',
                photo: 'Iboth-$suffix',
              ),
              _row('Bnone0000001', 'No choice', photo: 'Inone-$suffix'),
            ]),
            (session) async {
              await surface.show(tester, session);
              if (loads) {
                await _until(
                  tester,
                  () => _look(tester, _card('With choice')).photo,
                  'the photo',
                );
                expect(_look(tester, _card('With choice')).glyph, isNull);
                _expectNoCategoryCue(tester, _card('With choice'));
              } else {
                await _until(
                  tester,
                  () => _look(tester, _card('No choice')).glyph != null,
                  'the fallback',
                );
                _expectNeutral(tester, _card('No choice'));
                await _until(
                  tester,
                  () => _look(tester, _card('With choice')).glyph != null,
                  'the fallback',
                );
                expect(_look(tester, _card('With choice')), both);
              }
            },
            photosLoad: loads,
          );
          if (!loads) return;
          // And it is the photo selection, not the stored choice, that wins.
          await _onWire(
            tester,
            (call) => surface.answer(call, [
              _row(
                'Bboth0000001',
                'With choice',
                icon: 'heart',
                color: 'green',
                photo: 'Iboth-unselected',
                coverSource: 1,
              ),
            ]),
            (session) async {
              await surface.show(tester, session);
              expect(_look(tester, _card('With choice')), both);
            },
          );
        },
      );
    }
  });

  group('Watching', () {
    Map<String, dynamic> answer(WireSent call) =>
        call.operationName == 'InboxFetch'
        ? _inboxAnswer([
            _row(
              'Bold00000001',
              _old,
              authorId: _other,
              extra: {'end_at': '2030-05-06T21:00:00Z'},
            ),
            _row(
              'Bplain000001',
              _plain,
              legacy: false,
              authorId: _other,
              extra: {'end_at': '2030-05-06T21:00:00Z'},
            ),
          ])
        : {};

    testWidgets(
      'shows no category strip and keeps status, deadline, actions and opening',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _onWire(tester, answer, (session) async {
          final router = await _showWatching(tester, session);
          _expectNoCategoryCue(tester, _card(_old));
          _expectNeutral(tester, _card(_old));
          _expectSamePlaces(tester, _old, _plain);
          expect(_geometry(tester, _old).buttons, isNotEmpty);

          final deadline = beaconCardCalendarDeadlineStatus(
            lookupL10n(const Locale('en')),
            DateTime.parse('2030-05-06T21:00:00Z'),
          )!.text;
          expect(
            find.descendant(of: _card(_old), matching: find.text(deadline)),
            findsOneWidget,
          );
          expect(_lines(tester, _old), _lines(tester, _plain));

          await tester.tap(find.text(_old));
          await tester.pump();
          expect(router.openedRequests, ['Bold00000001']);
        });
        semantics.dispose();
      },
    );

    testWidgets(
      'a Request the viewer cannot read shows the neutral glyph whatever the '
      'response carries',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _onWire(
          tester,
          (call) => call.operationName == 'InboxFetch'
              ? _inboxAnswer([
                  _row(
                    'Bhidden00001',
                    'Hidden',
                    authorId: _other,
                    icon: 'heart',
                    color: 'green',
                    photo: 'Ihidden',
                    readable: false,
                  ),
                  _row(
                    'Bopen0000001',
                    'Readable',
                    authorId: _other,
                    icon: 'heart',
                    color: 'green',
                  ),
                ])
              : {},
          (session) async {
            await _showWatching(tester, session);
            expect(_look(tester, _card('Readable')).glyph, _heart);
            _expectNeutral(tester, _card('Hidden'));
            _expectNoCategoryCue(tester, _card('Hidden'));
          },
        );
        semantics.dispose();
      },
    );
  });

  group('restored draft', () {
    testWidgets(
      'shows its stored choice or the neutral placeholder, and Edit opens it',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final both = await _composerLook(
          tester,
          icon: CoverIcon.heart,
          color: CoverColor.green,
        );
        await _onWire(
          tester,
          (call) => call.operationName == 'MyWorkInit'
              ? _myWorkAnswer([
                  _row(
                    'Bdraft000001',
                    'Old draft',
                    status: BeaconStatus.draft,
                  ),
                  _row(
                    'Bdraft000002',
                    'New draft',
                    status: BeaconStatus.draft,
                    icon: 'heart',
                    color: 'green',
                  ),
                ])
              : {},
          (session) async {
            await _showRequests(tester, session);
            _expectNeutral(tester, _card('Old draft'));
            _expectNoCategoryCue(tester, _card('Old draft'));
            expect(_look(tester, _card('New draft')), both);

            await tester.tap(
              find.descendant(
                of: _card('Old draft'),
                matching: find.text(
                  lookupL10n(const Locale('en')).myWorkEditDraft,
                ),
              ),
            );
            await tester.pump();
            expect(session.navigator.named('createBeacon'), [
              const NavIntent('createBeacon', {'draftId': 'Bdraft000001'}),
            ]);
          },
        );
        semantics.dispose();
      },
    );
  });

  group('nested Requests', () {
    Map<String, dynamic> summary(
      String id,
      String? title, {
      String? icon,
      String? color,
      String? photo,
      bool tombstone = false,
    }) => {
      'beaconId': id,
      'title': title,
      'description': tombstone ? null : 'About $title',
      'status': tombstone
          ? BeaconStatus.deleted.smallintValue
          : BeaconStatus.open.smallintValue,
      'publishedAt': _at,
      'statusChangedAt': null,
      'isTombstone': tombstone,
      'coverSource': 0,
      'coverImageId': photo,
      'coverThumbImageId': null,
      'primaryNeedSlug': 'software',
      'needs': 'software,transport',
      'heroIconId': icon,
      'heroColorId': color,
      'admittedHelperCount': 0,
      'owner': tombstone
          ? null
          : {'id': _other, 'displayName': 'Борис', 'avatarImageId': null},
      'admittedHelperPreviews': <Object>[],
    };

    Map<String, dynamic> answer(WireSent call) => switch (call.operationName) {
      'BeaconHierarchyCapabilities' => {
        'beaconHierarchyCapabilities': {
          'canListChildren': true,
          'canCreateChild': false,
          'denialCode': null,
        },
      },
      'BeaconParentReference' => {
        'beaconParentReference': {
          'state': 'unavailable',
          'beaconId': null,
          'title': null,
          'isPost': false,
        },
      },
      'BeaconChildren' => {
        'beaconChildren': {
          'nextCursor': null,
          'summaries': switch (call.variables['group']) {
            'active' => [
              summary('Bchoice00001', 'Chosen', icon: 'heart', color: 'green'),
              summary(
                'Bphoto000001',
                'Pictured',
                icon: 'heart',
                color: 'green',
                photo: 'Ichild',
              ),
              summary('Bnone0000001', 'Unchosen'),
            ],
            'deleted' => [
              summary(
                'Bgone0000001',
                null,
                icon: 'heart',
                color: 'green',
                photo: 'Igone',
                tombstone: true,
              ),
            ],
            _ => <Object>[],
          },
        },
      },
      _ => {},
    };

    Future<void> showChildren(
      WidgetTester tester,
      _Session session,
      Locale locale,
    ) async {
      final sync = buildTestRealtimeSync();
      final beacons = BeaconRepository(session.remote, sync.port);
      final cubit = BeaconHierarchyCubit(
        beaconId: 'Bparent00001',
        hierarchyCase: buildBeaconHierarchyCaseForTest(
          BeaconHierarchyRepository(session.remote),
          createCase: buildBeaconCreateCase(beacons: beacons),
          beacons: beacons,
          commandStore: InMemoryBeaconChildCommandStore(),
          realtimeSyncCase: sync.case_,
        ),
      );
      addTearDown(() async {
        await cubit.close();
        await beacons.dispose();
        await sync.port.dispose();
      });
      await cubit.load();
      await cubit.loadParentReference();
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: ListView(
              children: [
                BeaconHierarchyParentLink(
                  reference: cubit.state.parentReference!,
                ),
                for (final child in [
                  ...cubit.state.active.items,
                  ...cubit.state.deleted.items,
                ])
                  BeaconChildRequestCard(
                    key: ValueKey(child.beaconId),
                    summary: child,
                    currentUserId: _viewer,
                  ),
              ],
            ),
          ),
          locale: locale,
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets(
      'a child draws its own choice or photo, keeps its details and opens',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final both = await _composerLook(
          tester,
          icon: CoverIcon.heart,
          color: CoverColor.green,
        );
        await _onWire(tester, answer, (session) async {
          await showChildren(tester, session, const Locale('en'));
          final document = session.documents.firstWhere(
            (d) => d.contains('query BeaconChildren'),
          );
          expect(document, contains('heroIconId'));
          expect(document, contains('heroColorId'));

          expect(_look(tester, _card('Chosen')), both);
          _expectNeutral(tester, _card('Unchosen'));
          await _until(
            tester,
            () => _look(tester, _card('Pictured')).photo,
            'the child photo',
          );
          final l10n = lookupL10n(const Locale('en'));
          final status = phaseStatusForHierarchyStatus(
            l10n,
            BeaconStatus.open,
            now: DateTime.now(),
          );
          for (final title in ['Chosen', 'Pictured', 'Unchosen']) {
            _expectNoCategoryCue(tester, _card(title));
            for (final line in [
              'About $title',
              l10n.requestCardAuthorLine('Борис'),
              status.slot1,
            ]) {
              expect(
                find.descendant(
                  of: _card(title),
                  matching: find.textContaining(line, findRichText: true),
                ),
                findsOneWidget,
              );
            }
          }

          await tester.tap(find.text('Chosen'));
          await tester.pump();
          expect(session.navigator.named('openBeacon'), [
            const NavIntent('openBeacon', {'id': 'Bchoice00001'}),
          ]);
        });
        semantics.dispose();
      },
    );

    for (final (code, parentCopy, deletedCopy) in [
      ('en', 'Parent request unavailable', 'Deleted request'),
      ('ru', 'Родительский запрос недоступен', 'Удалённый запрос'),
    ]) {
      testWidgets(
        'an unavailable parent and a deleted child reveal nothing beside a '
        'child that shows its choice ($code)',
        (tester) async {
          final semantics = tester.ensureSemantics();
          await _onWire(tester, answer, (session) async {
            await showChildren(tester, session, Locale(code));
            expect(_look(tester, _card('Chosen')).glyph, _heart);

            final parent = find.byType(BeaconHierarchyParentLink);
            final deleted = find.byKey(const ValueKey('Bgone0000001'));
            for (final (place, copy) in [
              (parent, parentCopy),
              (deleted, deletedCopy),
            ]) {
              expect(
                tester
                    .widgetList<RichText>(
                      find.descendant(
                        of: place,
                        matching: find.byType(RichText),
                      ),
                    )
                    .map((t) => t.text.toPlainText())
                    .where((t) => t.runes.length > 1),
                [copy],
              );
              expect(
                find.descendant(
                  of: place,
                  matching: find.byType(TenturaIdentityTileFrame),
                ),
                findsNothing,
              );
              expect(
                find.descendant(of: place, matching: find.byType(Image)),
                findsNothing,
              );
              expect(
                find.descendant(
                  of: place,
                  matching: find.byIcon(Icons.favorite),
                ),
                findsNothing,
              );
              _expectNoCategoryCue(tester, place);
              await tester.tap(
                find.descendant(of: place, matching: find.text(copy)),
                warnIfMissed: false,
              );
              await tester.pump();
            }
            expect(session.navigator.intents, isEmpty);
          });
          semantics.dispose();
        },
      );
    }
  });

  group('Request header', () {
    testWidgets(
      'a Request read by id has no requirement tags and no empty line for them',
      (tester) async {
        final semantics = tester.ensureSemantics();
        addTearDown(unregisterBeaconViewHarnessGetIt);
        Map<String, dynamic> byId(String id, {required bool legacy}) => {
          'blocked_request_author': <Object>[],
          'beacon_by_pk': _myWorkRow(
            _row(
              id,
              'Move the shelves',
              legacy: legacy,
              extra: {
                'access_level': BeaconAccessLevel.author.value,
                'access_reasons': BeaconAccessReason.author.bit,
                'can_read_involvement': true,
                'can_read_admitted_helpers': true,
              },
            ),
          ),
        };
        await _onWire(
          tester,
          (call) => switch (call.operationName) {
            'BeaconFetchById' => byId(
              call.variables['id'] as String,
              legacy: call.variables['id'] == 'Bold00000001',
            ),
            'BeaconAdmittedHelpersRoster' => {
              'beacon_by_pk': {
                '__typename': 'beacon',
                'id': call.variables['id'],
                'admitted_helpers': <Object>[],
              },
            },
            _ => {},
          },
          (session) async {
            Future<double> headerHeight(String id) async {
              final sync = buildTestRealtimeSync();
              final repository = BeaconRepository(session.remote, sync.port);
              final cubit = BeaconViewCubit(
                id: id,
                myProfile: const Profile(id: _viewer),
                beaconViewCase: buildTestBeaconViewCase(
                  beaconRepo: repository,
                  realtimeSyncCase: sync.case_,
                ),
                effects: FakeUiEffectPort(),
              );
              addTearDown(() async {
                await cubit.close();
                await repository.dispose();
                await sync.port.dispose();
              });
              await _until(
                tester,
                () => cubit.state.beaconContextLoaded,
                'the Request',
              );
              await tester.pumpWidget(
                _app(
                  Scaffold(
                    body: Align(
                      alignment: Alignment.topCenter,
                      child: BeaconDetailHeader(
                        beacon: cubit.state.beacon,
                        phaseStatus: const BeaconPhaseStatusPresentation(
                          slot1: 'Open',
                          slot1Tone: TenturaTone.neutral,
                        ),
                      ),
                    ),
                  ),
                ),
              );
              await tester.pump(const Duration(milliseconds: 100));
              expect(find.text('Move the shelves'), findsOneWidget);
              _expectNoCategoryCue(tester, find.byType(BeaconDetailHeader));
              return tester.getSize(find.byType(BeaconDetailHeader)).height;
            }

            final plain = await headerHeight('Bplain000001');
            await tester.pumpWidget(const SizedBox.shrink());
            expect(await headerHeight('Bold00000001'), plain);
          },
          size: _phone,
        );
        semantics.dispose();
      },
    );
  });

  group('graph node', () {
    for (final (name, icon, color, photo)
        in <(String, String?, String?, String?)>[
          ('without a choice shows the neutral glyph', null, null, null),
          ('with a stored choice draws it', 'heart', 'green', null),
          ('with a photo shows the photo', 'heart', 'green', 'Igraph'),
        ]) {
      testWidgets('a Request $name and no category', (tester) async {
        final semantics = tester.ensureSemantics();
        final both = await _composerLook(
          tester,
          icon: CoverIcon.heart,
          color: CoverColor.green,
        );
        const id = 'Bgraph000001';
        await _onWire(
          tester,
          (call) => switch (call.operationName) {
            'GraphFetch' => {
              'graph': [
                {
                  '__typename': 'graph_score',
                  'src': _viewer,
                  'dst': id,
                  'src_score': 1.0,
                  'dst_score': 1.0,
                  'src_total_neighbor_count': 1,
                  'dst_total_neighbor_count': 1,
                  'user': null,
                },
              ],
              'beacon_by_pk': _row(
                id,
                'Graph request',
                icon: icon,
                color: color,
                photo: photo,
              ),
            },
            'GraphEdgesBetween' => {'graph_edges_between': <Object>[]},
            _ => {},
          },
          (session) async {
            final sync = buildTestRealtimeSync();
            final beacons = BeaconRepository(session.remote, sync.port);
            final profiles = ProfileRepository(session.remote);
            final cubit = GraphCubit(
              me: const Profile(id: _viewer),
              focus: id,
              graphSourceRepository: GraphRepository(
                remoteApiService: session.remote,
                log: Logger('CardGraph'),
              ),
              beaconRepository: beacons,
              profileRepository: profiles,
              edgeColors: GraphEdgeColors.fromTokens(
                TenturaTheme.light().extension<TenturaTokens>()!,
              ),
              effects: FakeUiEffectPort(),
            );
            addTearDown(() async {
              await cubit.close();
              await beacons.dispose();
              await profiles.dispose();
              await sync.port.dispose();
            });
            await _until(
              tester,
              () => cubit.graphController.nodes
                  .whereType<BeaconNode>()
                  .isNotEmpty,
              'the Request node',
            );
            await tester.pumpWidget(
              _app(
                Scaffold(
                  body: Center(
                    child: GraphNodeWidget(
                      nodeDetails: cubit.graphController.nodes
                          .whereType<BeaconNode>()
                          .single,
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();
            final node = find.byType(GraphNodeWidget);
            if (photo != null) {
              await _until(
                tester,
                () => _look(tester, node).photo,
                'the node photo',
              );
              expect(_look(tester, node).glyph, isNull);
            } else if (icon != null) {
              expect(_look(tester, node), both);
            } else {
              _expectNeutral(tester, node);
            }
            _expectNoCategoryCue(tester, node);
          },
        );
        semantics.dispose();
      });
    }
  });

  group('phone width', () {
    for (final code in ['en', 'ru']) {
      testWidgets(
        'a Requests card with old categories and unread messages lays out as '
        'one without, and its actions work ($code)',
        (tester) async {
          final semantics = tester.ensureSemantics();
          final l10n = lookupL10n(Locale(code));
          const oldDraft = 'Paint the fence';
          const plainDraft = 'Paint the bench';
          await _onWire(
            tester,
            (call) => call.operationName == 'MyWorkInit'
                ? _myWorkAnswer([
                    _row('Bold00000001', _old),
                    _row('Bplain000001', _plain, legacy: false),
                    _row(
                      'Bdraft000001',
                      oldDraft,
                      status: BeaconStatus.draft,
                    ),
                    _row(
                      'Bdraft000002',
                      plainDraft,
                      status: BeaconStatus.draft,
                      legacy: false,
                    ),
                  ])
                : {},
            (session) async {
              await _showRequests(
                tester,
                session,
                locale: Locale(code),
                unread: {'Bold00000001': 3, 'Bplain000001': 3},
              );
              Future<void> reveal(String title) async {
                await tester.ensureVisible(_card(title));
                await tester.pump();
              }

              await reveal(_old);
              final old = _geometry(tester, _old);
              final unread = find.descendant(
                of: _card(_old),
                matching: find.text(l10n.myWorkUnreadCount(3)),
              );
              expect(unread.hitTestable(), findsOneWidget);
              final unreadAt = _within(tester, _card(_old), unread);
              final lines = _lines(tester, _old);
              expect(
                find
                    .descendant(
                      of: _card(_old),
                      matching: find.text(
                        l10n.beaconPhaseLookingForHelpers,
                        findRichText: true,
                      ),
                    )
                    .hitTestable(),
                findsOneWidget,
              );
              _expectNoCategoryCue(tester, _card(_old));
              _expectNeutral(tester, _card(_old));
              expect(old.menu.width, greaterThanOrEqualTo(48));
              expect(old.menu.height, greaterThanOrEqualTo(48));

              await tester.tap(find.text(_old, findRichText: true));
              await tester.pump();
              final opened = session.navigator.intents.single;
              expect(opened.args['id'], 'Bold00000001');

              await reveal(_plain);
              final plain = _geometry(tester, _plain);
              expect(
                (old.size, old.title, old.menu),
                (
                  plain.size,
                  plain.title,
                  plain.menu,
                ),
              );
              expect(
                _within(
                  tester,
                  _card(_plain),
                  find.descendant(
                    of: _card(_plain),
                    matching: find.text(l10n.myWorkUnreadCount(3)),
                  ),
                ),
                unreadAt,
              );
              expect(_lines(tester, _plain), lines);

              await reveal(oldDraft);
              final draft = _geometry(tester, oldDraft);
              _expectNoCategoryCue(tester, _card(oldDraft));
              expect(draft.buttons, hasLength(greaterThanOrEqualTo(2)));
              for (final label in [
                l10n.myWorkEditDraft,
                l10n.myWorkSendDraft,
              ]) {
                final button = find.ancestor(
                  of: find.descendant(
                    of: _card(oldDraft),
                    matching: find.text(label),
                  ),
                  matching: find.byWidgetPredicate(
                    (w) => w is ButtonStyleButton,
                  ),
                );
                expect(button.hitTestable(), findsOneWidget, reason: label);
                expect(tester.getSize(button).width, greaterThanOrEqualTo(48));
                expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
                await tester.tap(button);
                await tester.pump();
              }
              final creations = session.navigator.named('createBeacon');
              expect(
                creations.map((i) => i.args['draftId']),
                ['Bdraft000001', 'Bdraft000001'],
              );
              expect(creations.first.args['initialTab'], isNull);
              expect(creations.last.args['initialTab'], isNotNull);

              await reveal(plainDraft);
              final other = _geometry(tester, plainDraft);
              expect(
                (draft.size, draft.title, draft.menu),
                (other.size, other.title, other.menu),
              );
              expect(draft.buttons, other.buttons);
            },
            size: _phone,
          );
          semantics.dispose();
        },
      );

      testWidgets(
        'a Watching card with old categories lays out as one without, and its '
        'actions work ($code)',
        (tester) async {
          final semantics = tester.ensureSemantics();
          await _onWire(
            tester,
            (call) => call.operationName == 'InboxFetch'
                ? _inboxAnswer([
                    _row('Bold00000001', _old, authorId: _other),
                    _row(
                      'Bplain000001',
                      _plain,
                      legacy: false,
                      authorId: _other,
                    ),
                  ])
                : {},
            (session) async {
              final removals = _Removals();
              GetIt.I.registerSingleton<ActivityFeedbackHost>(removals);
              final router = await _showWatching(
                tester,
                session,
                locale: Locale(code),
              );
              _expectNoCategoryCue(tester, _card(_old));
              final old = _geometry(tester, _old);
              expect(old.menu.width, greaterThanOrEqualTo(48));
              expect(old.menu.height, greaterThanOrEqualTo(48));
              final buttons = find.descendant(
                of: _card(_old),
                matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
              );
              expect(buttons, findsAtLeastNWidgets(2));
              for (var i = 0; i < buttons.evaluate().length; i++) {
                expect(buttons.at(i).hitTestable(), findsOneWidget);
                expect(
                  tester.getSize(buttons.at(i)).height,
                  greaterThanOrEqualTo(48),
                );
                expect(
                  tester.getSize(buttons.at(i)).width,
                  greaterThanOrEqualTo(48),
                );
              }
              final lines = _lines(tester, _old);

              await tester.tap(find.text(_old));
              await tester.pump();
              expect(router.openedRequests, ['Bold00000001']);

              await tester.tap(
                find.descendant(
                  of: _card(_old),
                  matching: find.byIcon(Icons.close),
                ),
              );
              await tester.pump(const Duration(milliseconds: 400));
              // It removes at once, without asking.
              expect(removals.removed, ['Bold00000001']);
              expect(find.byType(Dialog), findsNothing);

              await tester.scrollUntilVisible(
                find.text(_plain),
                200,
                scrollable: find.byType(Scrollable).first,
              );
              await tester.ensureVisible(_card(_plain));
              await tester.pump();
              final plain = _geometry(tester, _plain);
              expect(
                (old.size, old.title, old.menu),
                (plain.size, plain.title, plain.menu),
              );
              expect(old.buttons, plain.buttons);
              expect(_lines(tester, _plain), lines);
            },
            size: _phone,
          );
          semantics.dispose();
        },
      );
    }
  });
}
