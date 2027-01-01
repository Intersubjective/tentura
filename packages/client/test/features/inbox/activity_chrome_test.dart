import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/data/repository/attention_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/attention/entity/activity_offer_sort_row.dart';
import 'package:tentura/domain/attention/entity/attention_clear.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/attention/entity/attention_summary.dart';
import 'package:tentura/domain/attention/feed_session_registry.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/domain/attention/port/attention_repository_port.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_room_hints_repository.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/help_offer_event.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/inbox/data/repository/inbox_repository.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_item.dart';
import 'package:tentura/features/inbox/domain/enum.dart';
import 'package:tentura/features/inbox/domain/use_case/inbox_case.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_cubit.dart';
import 'package:tentura/features/inbox/ui/screen/inbox_screen.dart';
import 'package:tentura/features/inbox/ui/widget/activity_filter_pane.dart';
import 'package:tentura/features/inbox/ui/widget/activity_stream_view.dart';
import 'package:tentura/features/inbox/ui/widget/request_attention_card.dart';
import 'package:tentura/features/inbox/ui/widget/for_you_empty_state.dart';
import 'package:tentura/ui/widget/caught_up_panel.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/compact_account_chrome.dart';
import '../../support/filled_button_emphasis.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/updates/domain/use_case/invite_accepted_setup_case.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../support/typography_expectations.dart';
import '../../support/attention_case_factory.dart';
import '../../support/attention_repository_fake_base.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/noop_posts_case.dart';
import '../block/support/controllable_block_case.dart';
import '../updates/support/noop_invite_setup_port.dart';
import 'inbox_case_test.dart'
    show FakeInboxRepository, buildTestBeaconThreadsCase, buildTestInboxCase;
import '../../support/noop_attention_actor_profiles.dart';
import '../../support/popup_menu_geometry.dart';

class _HarnessRouter extends Mock implements StackRouter {
  PageRouteInfo? lastPush;

  @override
  Future<T?> push<T extends Object?>(
    PageRouteInfo route, {
    OnNavigationFailure? onFailure,
  }) async {
    lastPush = route;
    return null;
  }
}

class _TestInboxCubit extends Cubit<InboxState> implements InboxCubit {
  _TestInboxCubit(super.initial);

  @override
  void clearPendingMovedNudge() {}

  @override
  Future<bool> fetch({bool showLoading = true, bool showError = true}) async =>
      true;

  @override
  Future<void> setWatching(String beaconId) async {}

  @override
  Future<void> stopWatching(String beaconId) async {}

  @override
  void Function() takeOut(String beaconId) => () {};

  @override
  Future<void> reject(String beaconId, {String message = ''}) async {}

  @override
  Future<void> unreject(String beaconId) async {}

  @override
  Future<void> dismissTombstone(String beaconId) async {}
}

class _TestProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: 'viewer', displayName: 'Viewer'),
  );

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);

  @override
  bool get isClosed => false;

  @override
  Future<void> close() async {}
}

class _Accounts implements AttentionAccountPort {
  final _changes = StreamController<String>.broadcast();

  @override
  Stream<String> get currentAccountChanges => _changes.stream;

  void emit(String accountId) => _changes.add(accountId);

  Future<void> close() => _changes.close();
}

final class _ForwardRepo implements ForwardRepository {
  final _helpOfferChanges = StreamController<HelpOfferEvent>.broadcast();
  final _forwardChanges = StreamController<String>.broadcast();
  final _forwardCommandCompleted = StreamController<String>.broadcast();

  @override
  Stream<HelpOfferEvent> get helpOfferChanges => _helpOfferChanges.stream;

  @override
  Stream<String> get forwardChanges => _forwardChanges.stream;

  @override
  Stream<String> get forwardCommandCompleted => _forwardCommandCompleted.stream;

  @override
  Future<void> dispose() async {
    await _helpOfferChanges.close();
    await _forwardChanges.close();
    await _forwardCommandCompleted.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ChromeAttentionRepo extends AttentionRepositoryFake {
  _ChromeAttentionRepo({
    this.activityUnread = 0,
    this.sweepEligible = false,
    this.forYouDot = false,
    this.dismissAllResult,
    this.undoResult,
    this.wireCommands,
    this.offers = const [],
    this.updates = const [],
  });

  int activityUnread;

  /// CHANGES IN U16c-1: the header control is the **clear** axis (D02), so it
  /// is gated on this and not on [activityUnread] (the read axis) and not on
  /// [forYouDot] (which counts the pinned decision zone the sweep refuses to
  /// touch — owner decision A).
  bool sweepEligible;
  bool forYouDot;

  AttentionDismissAllResult? dismissAllResult;
  AttentionUndoResult? undoResult;
  final AttentionRepository? wireCommands;
  final List<InboxItem> offers;
  final List<AttentionReceipt> updates;

  AttentionSurface? lastMarkAllSurface;
  final dismissAllOperationIds = <String>[];
  String? lastUndoOperationId;
  String? lastUndoToken;

  @override
  Future<AttentionSurfaceSummary> surfaceSummary() async =>
      AttentionSurfaceSummary(
        forYouDot: forYouDot,
        forYouSweepEligible: sweepEligible,
      );

  @override
  Future<AttentionDismissAllResult> dismissAll({
    required String operationId,
    int? maxBatches,
    bool includeOutcomes = true,
  }) async {
    dismissAllOperationIds.add(operationId);
    sweepEligible = false;
    final wire = wireCommands;
    if (wire != null) {
      return wire.dismissAll(
        operationId: operationId,
        maxBatches: maxBatches,
        includeOutcomes: includeOutcomes,
      );
    }
    final canned = dismissAllResult;
    return canned == null
        ? AttentionDismissAllResult(
            operationId: operationId,
            status: AttentionOperationStatus.complete,
            appliedCount: 2,
          )
        : canned.copyWith(operationId: operationId);
  }

  @override
  Future<AttentionUndoResult> undo({
    required String operationId,
    required String undoToken,
  }) async {
    lastUndoOperationId = operationId;
    lastUndoToken = undoToken;
    final wire = wireCommands;
    if (wire != null) {
      return wire.undo(operationId: operationId, undoToken: undoToken);
    }
    return undoResult ??
        AttentionUndoResult(
          operationId: operationId,
          status: AttentionOperationStatus.complete,
          restoredReceiptIds: const ['r1', 'r2'],
        );
  }

  @override
  Future<AttentionFeed> fetch({
    required AttentionView view,
    String? cursor,
    String? search,
    int limit = 50,
    AttentionSurface? surface,
  }) async => AttentionFeed(
    summary: const AttentionSummary(),
    page: AttentionFeedPage(
      items: surface == AttentionSurface.activity ? updates : const [],
    ),
  );

  @override
  Future<ActivityOfferPage> activityOffers({
    String? cursor,
    int limit = 20,
    String? beaconId,
  }) async => ActivityOfferPage(
    totalCount: offers.length,
    items: [
      for (final item in offers)
        if (beaconId == null || item.beaconId == beaconId)
          ActivityOfferSortRow(
            beaconId: item.beaconId,
            listPositionAt: item.latestForwardAt,
            effectiveActivityAt: item.latestForwardAt,
            latestForwardAt: item.latestForwardAt,
            unseen: false,
            eventTotal: 1,
            eventUnseenCount: 0,
          ),
    ],
  );

  @override
  Future<Set<String>> unreadForBeacons(Set<String> beaconIds) async => {};

  @override
  Future<Set<String>> liveObligationBeacons() async => const {};

  @override
  Future<int> markAllSeen({AttentionSurface? surface}) async {
    lastMarkAllSurface = surface;
    activityUnread = 0;
    return 0;
  }

  @override
  Future<int> markSeen(List<String> ids) async => 0;

  @override
  Future<int> markUnseen(List<String> ids) async => 0;

  @override
  Future<int> settle({required String receiptId, required String kind}) async =>
      0;
}

Future<void> _pumpInbox(
  WidgetTester tester, {
  required AttentionRepositoryPort attentionRepo,
  required _HarnessRouter router,
  InboxRepository? wireInbox,
  Size logicalSize = const Size(800, 800),
  Locale locale = const Locale('en'),
  ThemeMode themeMode = ThemeMode.light,
  TextScaler textScaler = TextScaler.noScaling,
  List<InboxItem> watching = const [],
}) async {
  tester.view.physicalSize = logicalSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final accounts = _Accounts();
  final sync = buildTestRealtimeSync();
  registerNoopPostsCase(sync.case_);
  final attention = buildAttentionCase(
    repository: attentionRepo,
    accounts: accounts,
    realtimeSyncCase: sync.case_,
    blockCase: noopBlockCase(),
    feedSessions: FeedSessionRegistry(),
    logger: Logger('activity-chrome-test'),
  );
  accounts.emit('viewer');
  for (var i = 0; i < 12; i++) {
    await Future<void>.microtask(() {});
  }

  final inboxRepo =
      wireInbox ??
      (FakeInboxRepository()
        ..activityOffersPages = attentionRepo is _ChromeAttentionRepo
            ? attentionRepo.offers
            : const []);
  final inboxCase = buildTestInboxCase(
    inboxRepo,
    buildTestBeaconThreadsCase(),
    forwardRepository: _ForwardRepo(),
  );

  if (GetIt.I.isRegistered<AttentionCase>()) {
    GetIt.I.unregister<AttentionCase>();
  }
  GetIt.I.registerSingleton<AttentionCase>(attention);
  ensureNoopAttentionActorProfilesRegistered();
  GetIt.I.registerSingleton(inboxCase);
  GetIt.I.registerSingleton<InviteAcceptedSetupPort>(
    NoopInviteAcceptedSetupPort(),
  );
  GetIt.I.registerSingleton<RealtimeSyncCase>(sync.case_);
  if (!GetIt.I.isRegistered<Logger>()) {
    GetIt.I.registerSingleton<Logger>(Logger('activity-chrome-test'));
  }
  addTearDown(() async {
    await attention.dispose();
    await accounts.close();
    await sync.port.dispose();
    if (GetIt.I.isRegistered<AttentionCase>()) {
      GetIt.I.unregister<AttentionCase>();
    }
    if (GetIt.I.isRegistered<InboxCase>()) {
      GetIt.I.unregister<InboxCase>();
    }
    if (GetIt.I.isRegistered<InviteAcceptedSetupPort>()) {
      GetIt.I.unregister<InviteAcceptedSetupPort>();
    }
    if (GetIt.I.isRegistered<RealtimeSyncCase>()) {
      GetIt.I.unregister<RealtimeSyncCase>();
    }
    if (GetIt.I.isRegistered<Logger>()) {
      GetIt.I.unregister<Logger>();
    }
  });

  final inboxCubit = _TestInboxCubit(
    InboxState(projectionLoaded: true, items: watching),
  );
  final homeAttention = HomeAttentionCubit(
    attention,
    accounts,
    Logger('activity-chrome-test'),
  );

  addTearDown(inboxCubit.close);
  addTearDown(homeAttention.close);

  await tester.pumpWidget(
    StackRouterScope(
      controller: router,
      stateHash: 0,
      child: MultiBlocProvider(
        providers: [
          BlocProvider<InboxCubit>.value(value: inboxCubit),
          BlocProvider<HomeAttentionCubit>.value(value: homeAttention),
          BlocProvider(create: (_) => HomeTabReselectCubit()),
          BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
          BlocProvider(create: (_) => ScreenCubit.local()),
        ],
        child: MaterialApp(
          locale: locale,
          theme: TenturaTheme.light(),
          darkTheme: TenturaTheme.dark(),
          themeMode: themeMode,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: textScaler),
            child: child!,
          ),
          home: const TenturaResponsiveScope(child: InboxScreen()),
        ),
      ),
    ),
  );
  await tester.pump();
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

const _oldDismissAllKey = Key('inbox-dismiss-all');
const _mobileSize = Size(390, 844);
const _desktopSize = Size(1440, 900);

final _activityBar = find.byType(AppBar);
Finder _inBar(Finder matching) =>
    find.descendant(of: _activityBar, matching: matching);

Finder _overflow([L10n? l10n]) => _inBar(
  find.byTooltip((l10n ?? L10nEn()).inboxOverflowMenuTooltip),
);

Finder _titleText(String text) => find.descendant(
  of: find.byType(TenturaPageTitle),
  matching: find.text(text),
);

Finder _menuItem(String label) => overflowMenuRowFor(label);

String _dismissMenuLabel(L10n l10n) {
  expect(
    overflowMenuDividers,
    findsOneWidget,
    reason: 'Bulk dismiss has its own section in the Activity overflow',
  );
  final label = l10n.inboxDismissAllMenuItem;
  expect(
    label,
    l10n.localeName == 'ru' ? 'Скрыть все обновления' : 'Dismiss all updates',
  );
  return label;
}

String? _expectActivitySubtitle(
  WidgetTester tester,
  L10n l10n, {
  required int forYou,
  required int updates,
}) {
  final title = find.widgetWithText(TenturaPageTitle, l10n.inbox);
  expect(title, findsOneWidget);
  final subtitle = tester.widget<TenturaPageTitle>(title).subtitle;
  if (forYou == 0 && updates == 0) {
    expect(subtitle, isNull, reason: 'Zero counts hide the subtitle');
    return null;
  }
  expect(subtitle, isNotNull, reason: 'Nonzero counts are summarized');
  final parts = [
    if (forYou > 0) l10n.activitySubtitleForYou(forYou),
    if (updates > 0) l10n.activitySubtitleUpdates(updates),
  ];
  final expected = parts.join(' · ');
  expect(subtitle, expected);
  expect(_titleText(expected), findsOneWidget);
  return expected;
}

Finder _snackText(String text) => find.descendant(
  of: find.byType(SnackBar),
  matching: find.text(text, findRichText: true),
);

Future<void> _openOverflow(WidgetTester tester, {L10n? l10n}) async {
  expect(_overflow(l10n).hitTestable(), findsOneWidget);
  await tester.tap(_overflow(l10n));
  await tester.pumpAndSettle(
    const Duration(milliseconds: 50),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 2),
  );
}

_ChromeAttentionRepo _countedActivity({
  required int forYou,
  required int updates,
}) {
  final at = DateTime.utc(2026, 6, 20, 12);
  return _ChromeAttentionRepo(
    offers: [
      for (var i = 0; i < forYou; i++)
        InboxItem(
          beaconId: 'offer-$i',
          latestForwardAt: at,
          beacon: Beacon(
            id: 'offer-$i',
            title: 'Garden',
            author: const Profile(id: 'anna', displayName: 'Anna'),
            createdAt: at,
            updatedAt: at,
          ),
        ),
    ],
    updates: [
      for (var i = 0; i < updates; i++)
        AttentionReceipt(
          id: 'update-$i',
          category: 'requestProgress',
          kind: 'relayReceived',
          priority: 'normal',
          title: 'Update ${i + 1}',
          body: 'New activity',
          actionUrl: '/#/',
          createdAt: at.subtract(Duration(minutes: i)),
          collapsedCount: 1,
          presentationPayloadJson: '{}',
          surface: AttentionSurface.activity,
          beaconId: 'updated-request-$i',
        ),
    ],
  );
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// The text is laid out whole: one line, nothing ellipsised or clipped.
void _expectWholeLine(WidgetTester tester, String text) {
  final finder = find.text(text);
  expect(finder, findsWidgets);
  for (final element in finder.evaluate()) {
    final paragraph = element.renderObject! as RenderParagraph;
    expect(paragraph.didExceedMaxLines, isFalse, reason: text);
    expect(
      paragraph.getMaxIntrinsicWidth(double.infinity),
      lessThanOrEqualTo(paragraph.size.width + 0.5),
      reason: '«$text» is clipped',
    );
  }
}

Future<void> _tapDismissAll(WidgetTester tester) async {
  await _openOverflow(tester);
  final dismiss = _menuItem(_dismissMenuLabel(L10nEn()));
  expect(dismiss.hitTestable(), findsOneWidget);
  await tester.tap(dismiss);
  await _settle(tester);
}

Future<void> _checkSweepUndo(WidgetTester tester, {required bool tap}) async {
  final sent = <WireSent>[];
  await withRemoteWire(
    {},
    sent,
    (remote) async {
      const locale = Locale('ru');
      final l10n = await L10n.delegate.load(locale);
      final repo = _ChromeAttentionRepo(
        sweepEligible: true,
        wireCommands: AttentionRepository(remote),
      );
      await _pumpInbox(
        tester,
        attentionRepo: repo,
        router: _HarnessRouter(),
        logicalSize: kPhoneSurface,
        locale: locale,
      );
      final bar = find.byType(SnackBar);
      final previous = find.text('Earlier feedback', findRichText: true);
      if (tap) {
        showSnackBar(tester.element(_overflow(l10n)), text: 'Earlier feedback');
        await tester.pumpAndSettle();
        expect(previous, findsOneWidget);
      }

      await _openOverflow(tester, l10n: l10n);
      final dismiss = _menuItem(_dismissMenuLabel(l10n));
      expect(dismiss.hitTestable(), findsOneWidget);
      await tester.tap(dismiss);
      await tester.pumpAndSettle();
      expect(repo.dismissAllOperationIds, hasLength(1));
      final sweep = sent.singleWhere(
        (request) => request.operationName == 'AttentionDismissAll',
      );
      final cleared = find.descendant(
        of: bar,
        matching: find.text(l10n.inboxDismissAllCleared(3), findRichText: true),
      );
      final undo = find.widgetWithText(
        SnackBarAction,
        l10n.inboxDismissAllUndo,
      );
      expect(bar, findsOneWidget);
      expect(previous, findsNothing);
      expect(cleared, findsOneWidget);
      expect(undo.hitTestable(), findsOneWidget);

      // A timer started before this frame by at most one settle step.
      // Measure from the frame on which the Undo action is fully visible.
      // Let a prematurely expiring bar finish its exit before the 9.9 s check.
      await tester.pump(const Duration(milliseconds: 5100));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 4500));
      expect(cleared, findsOneWidget, reason: 'Undo stays available for 10 s');
      final undoRequests = sent.where(
        (r) => r.operationName == 'AttentionUndo',
      );
      if (tap) {
        await tester.tap(undo);
        await tester.tap(undo);
        await tester.pumpAndSettle();
        expect(undoRequests, hasLength(1));
        expect(undoRequests.single.variables, {
          'operationId': sweep.variables['operationId'],
          'undoToken': 'sweep-token',
        });
        expect(
          find.text(l10n.inboxDismissAllUndone(2), findRichText: true),
          findsOneWidget,
        );
      } else {
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
        expect(bar, findsNothing);
        expect(undoRequests, isEmpty);
      }
    },
    responseFor: (request) async {
      final operationId = request.variables['operationId'];
      final undo = request.operationName == 'AttentionUndo';
      expect(
        request.operationName,
        isIn(['AttentionDismissAll', 'AttentionUndo']),
      );
      return {
        '__typename': 'mutation_root',
        if (undo)
          'attentionUndo': {
            '__typename': 'v2_AttentionUndoResult',
            'operationId': operationId,
            'restoredReceiptIds': ['r1', 'r2'],
            'restoredOutcomeBeaconIds': <String>[],
            'restoredCount': 2,
            'skipped': <Map<String, Object?>>[],
            'failed': <Map<String, Object?>>[],
            'status': 'complete',
            'refusal': null,
          }
        else
          'attentionDismissAll': {
            '__typename': 'v2_AttentionDismissAllResult',
            'operationId': operationId,
            'appliedReceiptIds': ['r1', 'r2', 'r3'],
            'appliedOutcomeBeaconIds': <String>[],
            'appliedCount': 3,
            'pendingCount': 0,
            'skipped': <Map<String, Object?>>[],
            'failed': <Map<String, Object?>>[],
            'status': 'complete',
            'undoToken': 'sweep-token',
            'undoDeadline': DateTime.now()
                .add(const Duration(seconds: 30))
                .toUtc()
                .toIso8601String(),
          },
      };
    },
  );
}

const _forwardedBeaconId = 'Bactivity0001';
const _forwardedTitle = 'Borrow a cargo bike';
const _forwarderName = 'Joris Bakker';
const _forwardNote = 'Could you lend yours?';
const _forwardedAt = '2026-12-08T10:00:00Z';
const _requestCreatedAt = '2026-12-06T12:00:00Z';

Map<String, Map<String, dynamic>> _forwardedRequestResponses({
  required bool withNote,
}) => {
  'ActivityOffersV2': {
    '__typename': 'query_root',
    'activityOffers': {
      '__typename': 'v2_ActivityOfferPage',
      'totalCount': 1,
      'nextCursor': null,
      'items': [
        {
          '__typename': 'v2_ActivityOfferSortRow',
          'beaconId': _forwardedBeaconId,
          'listPositionAt': _forwardedAt,
          'effectiveActivityAt': _forwardedAt,
          'latestForwardAt': _forwardedAt,
          'unseen': true,
          'declinedInvite': false,
          'eventTotal': 0,
          'eventUnseenCount': 0,
          'eventsPreview': <Object?>[],
        },
      ],
    },
  },
  'ActivityOffersHydrate': {
    '__typename': 'query_root',
    'inbox_item': [
      {
        '__typename': 'inbox_item',
        'beacon_id': _forwardedBeaconId,
        'context': '',
        'forward_count': withNote ? 1 : 2,
        'latest_forward_at': _forwardedAt,
        'latest_note_preview': withNote ? _forwardNote : '',
        'status': 0,
        'private_note': '',
        'rejection_message': '',
        'inbox_provenance_data': jsonEncode({
          'totalDistinctSenders': withNote ? 1 : 2,
          'strongestNotePreview': withNote ? _forwardNote : '',
          'senders': [
            {
              'id': 'Ujoris0000001',
              'displayName': _forwarderName,
              'mr': 1,
              'notePreview': withNote ? _forwardNote : '',
            },
            if (!withNote)
              {
                'id': 'Uvera00000001',
                'displayName': 'Vera Smits',
                'mr': 0.5,
                'notePreview': '',
              },
          ],
          'latestNoteForward': withNote
              ? {
                  'forwardId': 'Factivity0001',
                  'senderId': 'Ujoris0000001',
                  'displayName': _forwarderName,
                  'notePreview': _forwardNote,
                  'forwardedAt': _forwardedAt,
                }
              : null,
        }),
        'beacon': {
          '__typename': 'beacon',
          'id': _forwardedBeaconId,
          'cover_source': 0,
          'title': _forwardedTitle,
          'description': '',
          'needs': 'transport',
          'primary_need_slug': 'transport',
          'created_at': _requestCreatedAt,
          'updated_at': _requestCreatedAt,
          'status': 0,
          'tags': '',
          'beacon_images': <Object?>[],
          'author': {
            '__typename': 'user',
            'id': 'Uanna00000001',
            'display_name': 'Anna Visser',
            'description': '',
          },
          'help_offers_aggregate': {
            '__typename': 'beacon_help_offer_aggregate',
            'aggregate': null,
          },
          'unanswered_help_offers': {
            '__typename': 'beacon_help_offer_aggregate',
            'aggregate': null,
          },
          'admitted_helpers_aggregate': {
            '__typename': 'beacon_admitted_helper_aggregate',
            'aggregate': null,
          },
          'active_help_offers': <Object?>[],
          'participant_help_offers': <Object?>[],
          'is_discoverable': false,
          'kind': 0,
          'forward_policy': 1,
          'last_activity_at': _requestCreatedAt,
          'viewer_can_forward': true,
          'can_read_content': true,
          'can_read_involvement': true,
          'can_read_admitted_helpers': true,
          'my_forward_edges': <Object?>[],
        },
      },
    ],
  },
  'InboxRoomContextBatch': {
    '__typename': 'query_root',
    'InboxRoomContextBatch': <Object?>[],
  },
  'AttentionFeed': {
    '__typename': 'query_root',
    'attentionFeed': {
      '__typename': 'v2_AttentionFeed',
      'summary': {
        '__typename': 'v2_AttentionSummary',
        'unreadTotal': 0,
        'needsYouTotal': 0,
      },
      'page': {
        '__typename': 'v2_AttentionPage',
        'nextCursor': null,
        'items': <Object?>[],
      },
    },
  },
  'AttentionSurfaceSummary': {
    '__typename': 'query_root',
    'attentionSurfaceSummary': {
      '__typename': 'v2_AttentionSurfaceSummary',
      'unreadTotal': 0,
      'needsYouTotal': 0,
      'myDeskDot': false,
      'myDeskCount': 0,
      'forYouDot': true,
      'forYouSweepEligible': false,
      'forYouReceiptSweepEligible': false,
    },
  },
  'AttentionMarkers': {
    'attentionMarkers': {
      'unreadBeaconIds': [_forwardedBeaconId],
    },
  },
  'AttentionLiveObligations': {'liveObligationBeacons': <String>[]},
};

Future<void> _waitForWireWidget(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 20 && finder.evaluate().isEmpty; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void _forwardedRequestScreenTests() {
  for (final (size, locale, scale, themeMode, withNote) in [
    for (final size in [_mobileSize, _desktopSize])
      for (final mode in [ThemeMode.light, ThemeMode.dark])
        (size, const Locale('en'), 1.0, mode, true),
    (kPhoneSurface, const Locale('ru'), 1.3, ThemeMode.light, true),
    (_mobileSize, const Locale('en'), 1.0, ThemeMode.light, false),
  ]) {
    testWidgets(
      withNote
          ? 'wire forward renders the decision card without overflow at '
                '${size.width.toInt()}×${size.height.toInt()} ${locale.languageCode}, '
                '${themeMode.name}, ${scale}x text'
          : 'a note-less wire forward shows the first sender and latest '
                'forward age above the title',
      (tester) async {
        if (size == kPhoneSurface) await usePhoneSurface(tester);
        final now = DateTime.parse(_forwardedAt).add(const Duration(hours: 2));
        RelativeTimestampTicker.debugClock = () => now;
        addTearDown(() => RelativeTimestampTicker.debugClock = null);
        final sent = <WireSent>[];
        await tester.runAsync(
          () => withRemoteWire(
            _forwardedRequestResponses(withNote: withNote),
            sent,
            (
              remote,
            ) async {
              final inbox = InboxRepository(
                remote,
                BeaconRoomHintsRepository(remote),
              );
              try {
                await _pumpInbox(
                  tester,
                  attentionRepo: AttentionRepository(remote),
                  router: _HarnessRouter(),
                  wireInbox: inbox,
                  logicalSize: size,
                  locale: locale,
                  themeMode: themeMode,
                  textScaler: TextScaler.linear(scale),
                );
                final card = find.byType(RequestAttentionCard);
                await _waitForWireWidget(tester, card);
                expect(tester.takeException(), isNull);
                expect(card, findsOneWidget, reason: 'wire operations: $sent');
                expect(
                  tester.widget<RequestAttentionCard>(card).variant,
                  RequestAttentionCardVariant.pinned,
                );
                final hydrate = sent.firstWhere(
                  (op) => op.operationName == 'ActivityOffersHydrate',
                );
                expect(hydrate.variables['beaconIds'], [_forwardedBeaconId]);
                final context = tester.element(card);
                expect(MediaQuery.sizeOf(context), size);
                expect(
                  MediaQuery.textScalerOf(context).scale(10),
                  closeTo(10 * scale, 0.001),
                );
                expect(Localizations.localeOf(context), locale);
                expect(
                  Theme.of(context).brightness,
                  themeMode == ThemeMode.dark
                      ? Brightness.dark
                      : Brightness.light,
                );

                Finder inside(Finder matching) =>
                    find.descendant(of: card, matching: matching);
                final title = inside(find.text(_forwardedTitle));
                expect(title.hitTestable(), findsOneWidget);
                final l10n = L10n.of(context)!;
                final filled = inside(find.bySubtype<FilledButton>());
                expect(filled, findsOneWidget);
                final offer = find.descendant(
                  of: filled,
                  matching: find.text(l10n.labelOfferHelp),
                );
                expect(offer, findsOneWidget);
                expect(
                  tester.renderObject<RenderParagraph>(offer).didExceedMaxLines,
                  isFalse,
                );

                final forwarder = inside(
                  find.textContaining(_forwarderName, findRichText: true),
                );
                expect(forwarder, findsOneWidget);
                final age = inside(
                  find.textContaining(
                    l10n.relativeTimeCompactHours(2),
                    findRichText: true,
                  ),
                );
                expect(age, findsOneWidget, reason: 'age of latest_forward_at');
                expect(
                  tester.getTopLeft(forwarder).dy,
                  lessThan(tester.getTopLeft(title).dy),
                );
                // Under the name, at the start of its column.
                expect(
                  tester.getTopLeft(age).dy,
                  greaterThanOrEqualTo(tester.getBottomLeft(forwarder).dy),
                );
                expect(
                  tester.getTopLeft(age).dx,
                  closeTo(tester.getTopLeft(forwarder).dx, 0.5),
                );
                if (!withNote) {
                  expect(inside(find.text(_forwardNote)), findsNothing);
                  expect(inside(find.byType(TenturaInsetBox)), findsOneWidget);
                }
                const tonal = FilledButton.tonal(
                  onPressed: null,
                  child: SizedBox(),
                );
                expect(
                  filledButtonEmphasis(
                    tester.widget<FilledButton>(filled),
                    tester.element(filled),
                  ),
                  isNot(filledButtonEmphasis(tonal, tester.element(filled))),
                );
              } finally {
                await tester.pumpWidget(const SizedBox.shrink());
                await inbox.dispose();
              }
            },
          ),
        );
      },
    );
  }
}

void main() {
  testWidgets(
    'an empty For You stream shows a single nothing-here panel',
    (tester) async {
      // The positive assert: a fixture that renders nothing would satisfy any
      // "did not overflow" check, so this pins the keyed title and the exact
      // sentence — and pins that it is the *nothing here* voice, because this
      // harness has no pinned decision zone.
      await _pumpInbox(
        tester,
        attentionRepo: _ChromeAttentionRepo(),
        router: _HarnessRouter(),
      );

      final l10n = L10nEn();
      expect(find.byType(ForYouEmptyState), findsOneWidget);
      expect(find.byKey(ForYouEmptyState.titleKey), findsOneWidget);
      expect(find.text(l10n.forYouEmptyNothingHere), findsOneWidget);
      expect(
        find.text(l10n.forYouEmptyNothingNew),
        findsNothing,
        reason: 'nothing was cleared here, so nothing was "cleared"',
      );
    },
  );

  testWidgets('notification history opens from the Activity overflow', (
    tester,
  ) async {
    final router = _HarnessRouter();
    await _pumpInbox(
      tester,
      attentionRepo: _ChromeAttentionRepo(),
      router: router,
    );

    final l10n = L10nEn();
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    expect(find.text(l10n.notificationHistoryTitle), findsOneWidget);

    await tester.tap(find.text(l10n.notificationHistoryTitle));
    await tester.pumpAndSettle();
    expect(router.lastPush, isA<UpdatesRoute>());
  });

  group('Activity page chrome', _activityChromeTests);
}

void _activityChromeTests() {
  for (final locale in const [Locale('en'), Locale('ru')]) {
    testWidgets(
      '$locale desktop Activity moves overflow to heading when large text displaces pane',
      (tester) async {
        final l10n = lookupL10n(locale);
        await _pumpInbox(
          tester,
          attentionRepo: _countedActivity(forYou: 1, updates: 5),
          router: _HarnessRouter(),
          logicalSize: _desktopSize,
          locale: locale,
          textScaler: const TextScaler.linear(3),
        );
        expect(_activityBar, findsNothing);
        expect(find.byKey(ActivityFilterPane.paneKey), findsNothing);
        await tester.tap(find.byTooltip(l10n.inboxOverflowMenuTooltip));
        await tester.pumpAndSettle();
        expect(_menuItem(l10n.inboxRejectedTitle), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
    for (final size in const [Size(375, 667), Size(1440, 900)]) {
      testWidgets(
        '$locale $size Activity chrome offers its archive controls, not Request creation',
        (tester) async {
          final l10n = lookupL10n(locale);
          await _pumpInbox(
            tester,
            locale: locale,
            attentionRepo: _countedActivity(forYou: 1, updates: 5),
            router: _HarnessRouter(),
            logicalSize: size,
            watching: [
              InboxItem(
                beaconId: 'followed-request',
                latestForwardAt: DateTime.utc(2026, 6, 20),
                status: InboxItemStatus.watching,
              ),
            ],
          );
          expect(
            _activityBar,
            size == _desktopSize ? findsNothing : findsOneWidget,
          );
          expect(_inBar(find.byTooltip(l10n.newBeacon)), findsNothing);
          expect(_inBar(find.bySemanticsLabel(l10n.newBeacon)), findsNothing);
          expect(find.byType(ActivityStreamView), findsOneWidget);
          expect(find.text('Garden'), findsOneWidget);

          if (size.width < 600) {
            await _openOverflow(tester, l10n: l10n);
            expect(_menuItem('${l10n.inboxWatching} (1)'), findsOneWidget);
            expect(_menuItem(l10n.inboxRejectedTitle), findsOneWidget);
            expect(_menuItem(l10n.notificationHistoryTitle), findsOneWidget);
            expect(_menuItem(l10n.inboxDismissAllMenuItem), findsOneWidget);
          } else {
            final pane = find.byKey(ActivityFilterPane.paneKey);
            expect(pane, findsOneWidget);
            for (final label in [
              l10n.activityFilterCurrent,
              l10n.inboxWatching,
              l10n.inboxRejectedTitle,
              l10n.notificationHistoryScreenTitle,
            ]) {
              expect(
                find
                    .descendant(of: pane, matching: find.text(label))
                    .hitTestable(),
                findsOneWidget,
              );
            }
            expect(
              find.descendant(
                of: pane,
                matching: find.text(l10n.inboxDismissAllMenuItem),
              ),
              findsOneWidget,
            );
          }
        },
      );
    }
  }
  group('Activity sweep undo', () {
    testWidgets(
      'replaces earlier feedback and undoes the same sweep once',
      (
        tester,
      ) => _checkSweepUndo(tester, tap: true),
    );
    testWidgets(
      'expires after ten seconds without undoing the sweep',
      (
        tester,
      ) => _checkSweepUndo(tester, tap: false),
    );
  });

  for (final (forYou, updates, englishCopy) in [
    (1, 5, '1 for you · 5 updates'),
    (0, 5, '5 updates'),
    (1, 0, '1 for you'),
    (0, 0, null),
  ]) {
    testWidgets(
      'page heading summarizes $forYou decisions and $updates updates',
      (
        tester,
      ) async {
        await _pumpInbox(
          tester,
          attentionRepo: _countedActivity(forYou: forYou, updates: updates),
          router: _HarnessRouter(),
        );
        final subtitle = _expectActivitySubtitle(
          tester,
          L10nEn(),
          forYou: forYou,
          updates: updates,
        );
        expect(subtitle, englishCopy);
        if (forYou != 0) expect(find.text('Garden'), findsOneWidget);
        if (updates == 0) {
          expect(
            find.descendant(
              of: find.byType(TenturaPageTitle),
              matching: find.textContaining('updates'),
            ),
            findsNothing,
          );
        }
        // Even an empty stream exposes its disabled action only in the menu.
        expect(_inBar(find.byKey(_oldDismissAllKey)), findsNothing);
      },
    );
  }

  testWidgets('overflow ends with the bulk action after the archive links', (
    tester,
  ) async {
    final l10n = L10nEn();
    await _pumpInbox(
      tester,
      attentionRepo: _ChromeAttentionRepo(sweepEligible: true),
      router: _HarnessRouter(),
      watching: [
        InboxItem(
          beaconId: 'followed-request',
          latestForwardAt: DateTime.utc(2026, 6, 20),
          status: InboxItemStatus.watching,
        ),
      ],
    );

    expect(find.byIcon(Icons.done_all), findsNothing);
    expect(find.byIcon(Icons.clear_all), findsNothing);
    expect(find.byType(ActivityStreamView), findsOneWidget);
    await _openOverflow(tester);

    // Preserve the localized labels of the existing archive links.
    final ordered = [
      _menuItem('${l10n.inboxWatching} (1)'),
      _menuItem(l10n.inboxRejectedTitle),
      _menuItem(l10n.notificationHistoryTitle),
      overflowMenuDividers,
      _menuItem(_dismissMenuLabel(l10n)),
    ];
    expect(overflowMenuRows, findsNWidgets(ordered.length - 1));
    var previousY = double.negativeInfinity;
    for (final entry in ordered) {
      expect(entry, findsOneWidget);
      final y = tester.getCenter(entry).dy;
      expect(y, greaterThan(previousY));
      previousY = y;
    }
  });

  testWidgets('disabled bulk action does not clear an unanswered decision', (
    tester,
  ) async {
    // Neither a lit decision dot nor unread activity makes a sweep eligible.
    final repo = _ChromeAttentionRepo(
      activityUnread: 7,
      forYouDot: true,
    );
    await _pumpInbox(tester, attentionRepo: repo, router: _HarnessRouter());
    await _openOverflow(tester);

    final dismiss = _menuItem(_dismissMenuLabel(L10nEn()));
    expect(dismiss, findsOneWidget);
    expect(overflowMenuRowEnabled(tester, dismiss), isFalse);
    await tester.tap(dismiss);
    await _settle(tester);
    expect(dismiss, findsOneWidget);
    expect(repo.dismissAllOperationIds, isEmpty);
  });

  testWidgets('bulk action is enabled for dismissible updates even if read', (
    tester,
  ) async {
    await _pumpInbox(
      tester,
      attentionRepo: _ChromeAttentionRepo(sweepEligible: true),
      router: _HarnessRouter(),
    );
    await _openOverflow(tester);

    final dismiss = _menuItem(_dismissMenuLabel(L10nEn()));
    expect(dismiss, findsOneWidget);
    expect(overflowMenuRowEnabled(tester, dismiss), isTrue);
  });

  testWidgets('bulk dismissal clears once and never marks seen', (
    tester,
  ) async {
    final repo = _ChromeAttentionRepo(activityUnread: 3, sweepEligible: true);
    await _pumpInbox(tester, attentionRepo: repo, router: _HarnessRouter());

    await _tapDismissAll(tester);

    expect(repo.dismissAllOperationIds, hasLength(1));
    expect(
      repo.lastMarkAllSurface,
      isNull,
      reason: 'clearing is not reading (§3) — the sweep must not mark seen',
    );
  });

  testWidgets('a completed sweep reports the cleared count and can be undone', (
    tester,
  ) async {
    // §4: "an explicit dismissal can be undone for a short window."
    final repo = _ChromeAttentionRepo(
      sweepEligible: true,
      dismissAllResult: AttentionDismissAllResult(
        operationId: 'placeholder',
        status: AttentionOperationStatus.complete,
        appliedCount: 3,
        appliedReceiptIds: const ['r1', 'r2', 'r3'],
        undoToken: 'undo-token',
        undoDeadline: DateTime.now().add(const Duration(seconds: 30)),
      ),
    );
    await _pumpInbox(tester, attentionRepo: repo, router: _HarnessRouter());

    await _tapDismissAll(tester);

    final l10n = L10nEn();
    // The count is now stated twice on purpose — once in the transient snack
    // bar that carries Undo, once on the cleared state D18 rewards — so this
    // pins the snack bar's copy specifically.
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text(
          l10n.inboxDismissAllCleared(3),
          findRichText: true,
        ),
      ),
      findsOneWidget,
    );
    expect(repo.dismissAllOperationIds, hasLength(1));
    final undo = find.widgetWithText(SnackBarAction, l10n.inboxDismissAllUndo);
    expect(undo, findsOneWidget);

    await tester.tap(undo);
    await _settle(tester);

    expect(repo.lastUndoOperationId, repo.dismissAllOperationIds.single);
    expect(repo.lastUndoToken, 'undo-token');
    expect(
      find.text(l10n.inboxDismissAllUndone(2), findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('a sweep with no undo token offers no undo', (
    tester,
  ) async {
    final repo = _ChromeAttentionRepo(
      sweepEligible: true,
      dismissAllResult: const AttentionDismissAllResult(
        operationId: 'placeholder',
        status: AttentionOperationStatus.complete,
        appliedCount: 1,
      ),
    );
    await _pumpInbox(tester, attentionRepo: repo, router: _HarnessRouter());

    await _tapDismissAll(tester);

    final l10n = L10nEn();
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text(
          l10n.inboxDismissAllCleared(1),
          findRichText: true,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.text(l10n.inboxDismissAllUndo),
      findsNothing,
      reason: 'an undo affordance with no token is a lie',
    );
  });

  testWidgets(
    'a partial sweep reports its count and continues the same sweep',
    (
      tester,
    ) async {
      // §4 _Avoid_: celebrating "all clear" after a partial sweep.
      final repo = _ChromeAttentionRepo(
        sweepEligible: true,
        dismissAllResult: const AttentionDismissAllResult(
          operationId: 'placeholder',
          status: AttentionOperationStatus.partial,
          appliedCount: 5,
          pendingCount: 4,
        ),
      );
      await _pumpInbox(tester, attentionRepo: repo, router: _HarnessRouter());

      await _tapDismissAll(tester);

      final l10n = L10nEn();
      expect(
        _snackText(l10n.inboxDismissAllPartial(5)),
        findsOneWidget,
      );
      expect(
        find.text(l10n.inboxDismissAllCleared(5), findRichText: true),
        findsNothing,
        reason: 'a bounded sweep that did not finish must not read as done',
      );

      await tester.tap(find.text(l10n.inboxDismissAllContinue));
      await _settle(tester);

      expect(
        repo.dismissAllOperationIds,
        hasLength(2),
        reason: 'resume is a second call…',
      );
      expect(
        repo.dismissAllOperationIds.toSet(),
        hasLength(1),
        reason: '…with the *same* operation id, or the server captures twice',
      );
    },
  );

  testWidgets('a denied sweep reports an error instead of cleared updates', (
    tester,
  ) async {
    final repo = _ChromeAttentionRepo(
      sweepEligible: true,
      dismissAllResult: const AttentionDismissAllResult(
        operationId: 'placeholder',
        status: AttentionOperationStatus.denied,
      ),
    );
    await _pumpInbox(tester, attentionRepo: repo, router: _HarnessRouter());

    await _tapDismissAll(tester);

    final l10n = L10nEn();
    expect(
      _snackText(l10n.inboxDismissAllFailed),
      findsOneWidget,
    );
    expect(
      find.text(l10n.inboxDismissAllCleared(0), findRichText: true),
      findsNothing,
    );
  });

  testWidgets('a refused undo says so and restores nothing', (
    tester,
  ) async {
    final repo = _ChromeAttentionRepo(
      sweepEligible: true,
      dismissAllResult: AttentionDismissAllResult(
        operationId: 'placeholder',
        status: AttentionOperationStatus.complete,
        appliedCount: 2,
        undoToken: 'undo-token',
        undoDeadline: DateTime.now().add(const Duration(seconds: 30)),
      ),
      undoResult: const AttentionUndoResult(
        operationId: 'placeholder',
        status: AttentionOperationStatus.denied,
        refusal: AttentionUndoRefusal.expired,
      ),
    );
    await _pumpInbox(tester, attentionRepo: repo, router: _HarnessRouter());

    await _tapDismissAll(tester);
    final l10n = L10nEn();
    await tester.tap(find.text(l10n.inboxDismissAllUndo));
    await _settle(tester);

    expect(
      find.text(l10n.inboxDismissAllUndoFailed, findRichText: true),
      findsOneWidget,
    );
    expect(
      find.text(l10n.inboxDismissAllUndone(0), findRichText: true),
      findsNothing,
    );
  });

  testWidgets(
    'a completed sweep leaves the cleared panel with the actual count',
    (tester) async {
      // D18 — "after an explicit sweep, show the actual number cleared". The
      // sweep runs from the overflow and the empty state is in the body, so
      // this is also the proof the two are actually connected.
      final repo = _ChromeAttentionRepo(
        sweepEligible: true,
        dismissAllResult: const AttentionDismissAllResult(
          operationId: 'placeholder',
          status: AttentionOperationStatus.complete,
          appliedCount: 5,
        ),
      );
      await _pumpInbox(tester, attentionRepo: repo, router: _HarnessRouter());

      final l10n = L10nEn();
      expect(
        find.text(l10n.forYouEmptyNothingHere),
        findsOneWidget,
        reason: 'before the sweep this surface has never had anything',
      );

      await _tapDismissAll(tester);

      expect(find.byType(ForYouEmptyState), findsOneWidget);
      expect(find.byKey(CaughtUpPanel.illustrationKey), findsOneWidget);
      expect(find.text(l10n.forYouEmptyNothingNew), findsOneWidget);
      expect(find.text(l10n.forYouEmptyNothingNewHint), findsOneWidget);
      expect(
        find.text(l10n.inboxDismissAllCleared(5)),
        findsWidgets,
        reason: 'the number on the panel is the number the sweep applied',
      );
      expect(
        find.text(l10n.forYouEmptyNothingHere),
        findsNothing,
        reason:
            'somebody who just cleared five rows was not told they never '
            'had any',
      );
    },
  );

  testWidgets(
    'a partial sweep does not show the cleared-state reward',
    (tester) async {
      final repo = _ChromeAttentionRepo(
        sweepEligible: true,
        dismissAllResult: const AttentionDismissAllResult(
          operationId: 'placeholder',
          status: AttentionOperationStatus.partial,
          appliedCount: 5,
          pendingCount: 4,
        ),
      );
      await _pumpInbox(tester, attentionRepo: repo, router: _HarnessRouter());

      await _tapDismissAll(tester);

      final l10n = L10nEn();
      // The positive first: a screen that rendered nothing satisfies every
      // absence below on its own.
      expect(find.byType(ForYouEmptyState), findsOneWidget);
      expect(find.byKey(ForYouEmptyState.titleKey), findsOneWidget);
      expect(find.text(l10n.forYouEmptyNothingNew), findsOneWidget);
      expect(find.byKey(CaughtUpPanel.illustrationKey), findsNothing);
      expect(find.byKey(CaughtUpPanel.clearedKey), findsNothing);
    },
  );

  testWidgets('a sweep that clears nothing says so without offering undo', (
    tester,
  ) async {
    final l10n = L10nEn();
    final repo = _ChromeAttentionRepo(
      sweepEligible: true,
      dismissAllResult: const AttentionDismissAllResult(
        operationId: 'placeholder',
        status: AttentionOperationStatus.complete,
      ),
    );
    await _pumpInbox(tester, attentionRepo: repo, router: _HarnessRouter());
    await _tapDismissAll(tester);

    expect(repo.dismissAllOperationIds, hasLength(1));
    expect(_snackText(l10n.inboxDismissAllNothing), findsOneWidget);
    expect(
      find.widgetWithText(SnackBarAction, l10n.inboxDismissAllUndo),
      findsNothing,
    );
  });

  for (final locale in const [Locale('en'), Locale('ru')]) {
    testWidgets(
      'Activity shows the complete paused date and can resume in $locale',
      (tester) async {
        final viewer = registerPausedToolbarProfile();
        await _pumpInbox(
          tester,
          attentionRepo: _countedActivity(forYou: 1, updates: 5),
          router: _HarnessRouter(),
          logicalSize: const Size(375, 667),
          locale: locale,
        );
        await expectCompactPausedToolbar(
          tester,
          bar: _activityBar,
          title: _titleText(lookupL10n(locale).inbox),
          viewer: viewer,
        );
      },
    );
  }

  const tabletSize = Size(768, 1024);
  for (final size in [
    const Size(375, 667),
    const Size(390, 800),
    _mobileSize,
    tabletSize,
    _desktopSize,
  ]) {
    for (final theme in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        'heading and toolbar without an account action fit at ${size.width.toInt()} px in ${theme.name} theme',
        (tester) async {
          await _pumpInbox(
            tester,
            attentionRepo: _countedActivity(forYou: 1, updates: 5)
              ..sweepEligible = true,
            router: _HarnessRouter(),
            logicalSize: size,
            themeMode: theme,
          );

          expect(tester.takeException(), isNull);
          expect(
            find.widgetWithText(TenturaPageTitle, 'Activity'),
            findsOneWidget,
          );
          final beside = size == _desktopSize;
          expect(_overflow(), beside ? findsNothing : findsOneWidget);
          expect(
            find.byKey(ActivityFilterPane.paneKey),
            beside ? findsOneWidget : findsNothing,
          );
          expect(_inBar(find.byKey(_oldDismissAllKey)), findsNothing);
          expect(_inBar(find.text('Dismiss all')), findsNothing);
          if (!beside) expect(_overflow().hitTestable(), findsOneWidget);
          if (beside) {
            expect(_activityBar, findsNothing);
          } else {
            expectNoToolbarAccount(_activityBar, L10nEn());
          }
          // The pane is the same for every section and sums up none of them.
          if (!beside) {
            _expectActivitySubtitle(tester, L10nEn(), forYou: 1, updates: 5);
          }
        },
      );
    }
  }

  testWidgets('tablet page heading and first section share a left edge', (
    tester,
  ) async {
    await _pumpInbox(
      tester,
      attentionRepo: _countedActivity(forYou: 1, updates: 5),
      router: _HarnessRouter(),
      logicalSize: tabletSize,
    );

    final title = find.widgetWithText(TenturaPageTitle, 'Activity');
    final heading = find.byType(TenturaSectionHeader).first;
    expect(title, findsOneWidget);
    expect(heading, findsOneWidget);
    expect(
      tester.getTopLeft(title).dx,
      closeTo(tester.getTopLeft(heading).dx, 1),
    );
  });

  testWidgets('tablet overflow is inside the centered activity column', (
    tester,
  ) async {
    await _pumpInbox(
      tester,
      attentionRepo: _countedActivity(forYou: 1, updates: 5),
      router: _HarnessRouter(),
      logicalSize: tabletSize,
    );

    final title = find.widgetWithText(TenturaPageTitle, 'Activity');
    final viewport = find.ancestor(
      of: title,
      matching: find.byType(Scrollable),
    );
    final column = find.ancestor(
      of: viewport,
      matching: find.byType(TenturaContentColumn),
    );
    expect(viewport, findsOneWidget);
    expect(column, findsOneWidget);
    expect(_overflow(), findsOneWidget);
    // The column widget itself can include the surrounding Align. Measure its
    // constrained scroll viewport, which actually contains the section rows.
    final content = tester.getRect(viewport);
    final bar = tester.getRect(_activityBar);
    final action = tester.getRect(_overflow());
    expect(content.width, lessThan(tester.getSize(_activityBar).width));
    expect(action.left, greaterThanOrEqualTo(bar.left));
    expect(action.right, lessThanOrEqualTo(bar.right + 1));
  });

  // Keep the app-font checks last: its registration persists in this run.
  group('localized chrome with the app font', () {
    setUpAll(loadBundledBodyFont);

    group('Forwarded Request in Activity', _forwardedRequestScreenTests);

    testWidgets(
      'Russian subtitle and overflow fit on a small phone at 130% text',
      (
        tester,
      ) async {
        const locale = Locale('ru');
        final l10n = lookupL10n(locale);
        await _pumpInbox(
          tester,
          attentionRepo: _countedActivity(forYou: 1, updates: 5),
          router: _HarnessRouter(),
          logicalSize: kPhoneSurface,
          locale: locale,
          textScaler: const TextScaler.linear(1.3),
        );

        final context = tester.element(find.byType(InboxScreen));
        expect(MediaQuery.sizeOf(context), kPhoneSurface);
        expect(MediaQuery.textScalerOf(context).scale(10), closeTo(13, 0.001));
        expect(tester.takeException(), isNull);
        final expected = _expectActivitySubtitle(
          tester,
          l10n,
          forYou: 1,
          updates: 5,
        )!;
        final parts = expected.split(' · ');
        expect(parts, hasLength(2));
        final cyrillic = matches(RegExp('[А-Яа-яЁё]'));
        expect(parts.first, allOf(contains('1'), cyrillic));
        expect(parts.last, allOf(contains('5'), cyrillic));
        _expectWholeLine(tester, expected);
        await _openOverflow(tester, l10n: l10n);
        final dismissLabel = _dismissMenuLabel(l10n);
        expect(_menuItem(dismissLabel), findsOneWidget);
        _expectWholeLine(tester, dismissLabel);
        expect(tester.takeException(), isNull);
      },
    );

    for (final size in [const Size(1024, 768), const Size(1440, 900)]) {
      testWidgets('the counts stand under the title of the filters at '
          '${size.width}', (tester) async {
        const locale = Locale('ru');
        final l10n = lookupL10n(locale);
        await _pumpInbox(
          tester,
          attentionRepo: _countedActivity(forYou: 1, updates: 5),
          router: _HarnessRouter(),
          logicalSize: size,
          locale: locale,
        );
        final expected = _expectActivitySubtitle(
          tester,
          l10n,
          forYou: 1,
          updates: 5,
        )!;
        expect(
          find.descendant(
            of: find.byKey(ActivityFilterPane.paneKey),
            matching: find.text(expected),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }

    for (final (locale, size, label) in [
      (const Locale('ru'), kPhoneSurface, 'RU 375×667'),
      (const Locale('en'), kPhoneSurface, 'EN 375×667'),
      (const Locale('ru'), const Size(1280, 800), 'RU desktop'),
      (const Locale('en'), const Size(1280, 800), 'EN desktop'),
    ]) {
      for (final eligible in [true, false]) {
        testWidgets(
          '$label: bulk dismissal label fits when ${eligible ? 'enabled' : 'disabled'}',
          (tester) async {
            await _pumpInbox(
              tester,
              attentionRepo: _ChromeAttentionRepo(sweepEligible: eligible),
              router: _HarnessRouter(),
              logicalSize: size,
              locale: locale,
            );
            final l10n = lookupL10n(locale);
            expect(find.byIcon(Icons.clear_all), findsNothing);
            _expectWholeLine(tester, l10n.inbox);

            if (size.width >= 840) {
              final action = find.widgetWithText(
                TenturaTextAction,
                l10n.inboxDismissAllMenuItem,
              );
              expect(
                tester.widget<TenturaTextAction>(action).onPressed,
                eligible ? isNotNull : isNull,
              );
              expect(
                find.ancestor(
                  of: action,
                  matching: find.byKey(ActivityFilterPane.paneKey),
                ),
                findsOneWidget,
              );
              expect(tester.takeException(), isNull);
              return;
            }
            await _openOverflow(tester, l10n: l10n);
            final dismissLabel = _dismissMenuLabel(l10n);
            final action = _menuItem(dismissLabel);
            expect(action, findsOneWidget);
            expect(
              overflowMenuRowEnabled(tester, action),
              eligible,
            );
            _expectWholeLine(tester, dismissLabel);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });
}
