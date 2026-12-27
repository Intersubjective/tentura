import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/data/service/op_id_service.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/data/service/unsaved_changes_guard_impl.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/port/unsaved_changes_guard_port.dart';
import 'package:tentura/domain/use_case/author_invite_case.dart';
import 'package:tentura/domain/use_case/beacon_hierarchy_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon/data/repository/author_invite_repository.dart';
import 'package:tentura/features/beacon/data/repository/beacon_hierarchy_repository.dart';
import 'package:tentura/features/beacon_plan/data/repository/beacon_plan_repository.dart';
import 'package:tentura/features/beacon_plan/domain/use_case/beacon_plan_case.dart';
import 'package:tentura/features/beacon_threads/data/service/beacon_room_composer_draft_store.dart';
import 'package:tentura/features/beacon_threads/domain/coordination_item_room_sync.dart';
import 'package:tentura/features/beacon_threads/domain/entity/request_thread.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/beacon_view/domain/use_case/beacon_view_case.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_showcase_surface.dart';
import 'package:tentura/features/inbox/domain/use_case/inbox_case.dart';
import 'package:tentura/features/post_view/data/repository/beacon_kind_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../../domain/use_case/fake_beacon_hierarchy_ports.dart'
    show InMemoryBeaconChildCommandStore;
import '../../support/beacon_create_case_factory.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/graphql_round_trip_server.dart';
import '../../support/phone_surface.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_threads/support/room_body_harness.dart'
    show RoomBodyHarnessPresenceCubit;
import '../inbox/inbox_case_test.dart'
    show FakeInboxRepository, buildTestInboxCase;
import 'beacon_view_case_test_support.dart' show quietTestPresenceRepository;
import 'request_context_expectations.dart';
import 'request_open_round_trips_support.dart';
import 'request_reading_finders.dart';

const _locale = Locale('ru');
const _helper = Profile(id: kOpenRoundsHelperId, displayName: 'Ирина');
const _message = 'Лестница уже на месте';
const _otherHelperId = 'UcontextVolunteer';
const _forwardId = 'FcontextInvite';
const _offerText = 'Могу помочь';
const _membershipRead = 'BeaconParticipantList';
const _ownOfferRead = 'MyHelpOffer';
const _offersRead = 'HelpOffersWithCoordination';
const _forwardsRead = 'ForwardEdgesFetch';
const _closureRead = 'ClosureState';
const _discussionEmpty = Key('beaconRoomEmptyState');
const _busy = {
  'data': null,
  'errors': [
    {
      'message': 'Database busy',
      'extensions': {'code': '1704'},
    },
  ],
};

class _SignedInHelper extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(profile: _helper);

  @override
  Stream<ProfileState> get stream => Stream.value(state);
}

class _RequestRouter extends RootStackRouter {
  @override
  List<AutoRoute> get routes => [
    AutoRoute(
      usesPathAsKey: true,
      page: BeaconViewRoute.page,
      path: '$kPathBeaconView/:id',
      initial: true,
      children: [
        AutoRoute(
          page: BeaconViewOperationalRoute.page,
          path: '',
          initial: true,
        ),
      ],
    ),
  ];
}

/// The Request grants member access independently of the participants read.
/// Both batched and individual replies can hold or fail particular reads.
class _RequestWire {
  _RequestWire({
    required this.hasMessage,
    this.longHistory = false,
    this.hasMember = true,
    this.hasOffer = false,
    this.hasOtherOffer = false,
    this.hasForward = false,
    this.status = BeaconStatus.open,
    this.holds = const {},
  });

  final bool hasMessage;
  final bool longHistory;

  /// The Request this wire answers for; switch it to open another Request.
  String beaconId = kOpenRoundsBeaconId;
  final bool hasMember;
  bool outsider = false;
  final bool hasOffer;
  final bool hasOtherOffer;
  final bool hasForward;
  String get offererId => hasOtherOffer ? _otherHelperId : _helper.id;
  final BeaconStatus status;
  final Map<String, Completer<void>> holds;
  final failReads = <String>{};
  final busyReplies = <String>[];
  late final GraphqlRoundTripServer server = GraphqlRoundTripServer(
    viewerId: _helper.id,
    overrides: (type, field, operation) => switch ((type, field)) {
      ('beacon', 'id') => beaconId,
      ('beacon', 'status') => status.smallintValue,
      ('beacon', 'kind') || ('beacon', 'forward_policy') => 0,
      ('beacon', 'title') => 'Перенести лестницу',
      ('beacon', 'description') when longHistory => List.filled(
        12,
        'Собираемся у входа в библиотеку.',
      ).join('\n'),
      ('query_root', 'beaconDisplayStatuses' || 'myPendingAuthorInvites') =>
        const [],
      ('v2_BeaconDisplayStatus', 'phase') => 'coordinating',
      ('beacon', 'access_level') =>
        outsider
            ? BeaconAccessLevel.observer.value
            : BeaconAccessLevel.member.value,
      ('beacon', 'access_reasons') =>
        outsider
            ? BeaconAccessReason.discovered.bit
            : BeaconAccessReason.admitted.bit,
      ('beacon', 'viewer_can_forward') when outsider => true,
      ('beacon', 'can_read_content') ||
      ('beacon', 'can_read_involvement') ||
      ('beacon', 'can_read_admitted_helpers') ||
      ('beacon', 'is_discoverable') => true,
      ('user', 'id') when operation == _forwardsRead => _helper.id,
      ('user', 'id') => kOpenRoundsAuthorId,
      ('user', 'display_name') => 'Анна',
      ('query_root', 'beaconThreads') => GraphqlRoundTripServer.oneRow,
      ('v2_BeaconThreadRow', 'threadId') => RequestThread.generalId,
      ('v2_BeaconThreadRow', 'threadKind') => 'general',
      ('v2_BeaconThreadRow', 'messageCount') when longHistory => 32,
      ('v2_BeaconThreadRow', 'messageCount') => hasMessage ? 1 : 0,
      ('v2_BeaconThreadRow', 'lastSeenAt') => '2026-10-21T00:00:00Z',
      ('v2_BeaconThreadRow', 'unreadCount') => 0,
      ('query_root', 'BeaconFactCardList') => const [],
      ('query_root', 'BeaconActivityEventList') => const [],
      ('query_root', 'BeaconParentReference') => null,
      ('v2_BeaconThreadRow', 'lastMessagePreview') => null,
      ('query_root', 'BeaconParticipantList') =>
        hasMember ? GraphqlRoundTripServer.oneRow : const [],
      ('query_root', 'helpOffersWithCoordination') =>
        hasOffer || hasOtherOffer ? GraphqlRoundTripServer.oneRow : const [],
      ('query_root', 'beacon_forward_edge') =>
        hasForward && operation == _forwardsRead
            ? GraphqlRoundTripServer.oneRow
            : const [],
      ('query_root', 'blocked_sent_edges') => const [],
      ('beacon_forward_edge', 'id') => _forwardId,
      ('beacon_forward_edge', 'beacon_id') => beaconId,
      ('beacon_forward_edge', 'note') => 'Принеси лестницу',
      ('beacon_forward_edge', 'recipient') => const {
        '__typename': 'user',
        'id': 'UcontextRecipient',
        'display_name': 'Олег',
        'description': '',
        'scores': <Object?>[],
      },
      ('query_root', 'myHelpOffer') when !hasOffer => null,
      ('v2_ClosureState', 'epoch') => 3,
      ('v2_ClosureState', 'role') => 'voter',
      (_, 'members' || 'outcomes' || 'split' || 'mySupport' || 'myMarks')
          when operation == _closureRead =>
        const [],
      ('v2_BeaconParticipantRow', 'beaconId') ||
      ('v2_HelpOfferWithCoordinationRow', 'beaconId') ||
      ('v2_RoomMessageRow', 'beaconId') ||
      ('v2_BeaconRoomStateRow', 'beaconId') => beaconId,
      ('v2_BeaconParticipantRow', 'userId') => _helper.id,
      ('v2_HelpOfferWithCoordinationRow', 'userId') => offererId,
      ('v2_HelpOfferWithCoordinationRow', 'roomAccess') ||
      ('v2_BeaconParticipantRow', 'roomAccess') => RoomAccessBits.admitted,
      ('v2_BeaconParticipantRow', 'role') => BeaconParticipantRoleBits.helper,
      ('v2_BeaconParticipantRow', 'userTitle') => _helper.displayName,
      ('v2_HelpOfferWithCoordinationRow', 'message') => _offerText,
      ('v2_user', 'id')
          when operation == 'HelpOffersWithCoordination' ||
              operation == 'MyHelpOffer' =>
        offererId,
      ('v2_user', 'displayName') => _helper.displayName,
      ('query_root', 'RoomMessageList') =>
        hasMessage ? GraphqlRoundTripServer.oneRow : const [],
      ('v2_RoomMessageRow', 'id') => 'Mladder',
      ('v2_RoomMessageRow', 'body') => _message,
      ('v2_RoomMessageRow', 'authorId') => kOpenRoundsAuthorId,
      ('v2_RoomMessageRow', 'authorTitle') => 'Анна',
      ('v2_RoomMessageRow', 'mentions') => const [],
      (
        'v2_RoomMessageRow',
        'quotedFact' || 'semanticMarker' || 'systemMessageKind',
      ) =>
        null,
      ('v2_RoomMessageRow', final String f)
          when f.startsWith('linked') ||
              f.startsWith('replyTo') ||
              f == 'threadItemId' ||
              f == 'promotedChildBeaconId' =>
        null,
      _ => GraphqlRoundTripServer.auto,
    },
  );

  int readsOf(String operation) => server.calls
      .expand((call) => call.operationNames)
      .where((name) => name == operation)
      .length;

  http.Client createClient() {
    final inner = server.client;
    return MockClient((request) async {
      final forwarded = http.Request(request.method, request.url)
        ..headers.addAll(request.headers)
        ..bodyBytes = request.bodyBytes;
      final reply = await http.Response.fromStream(await inner.send(forwarded));
      if (request.url.path.endsWith('/session/access-token')) return reply;
      final requestBody = jsonDecode(request.body);
      final operations = requestBody is List ? requestBody : [requestBody];
      final names = [
        for (final operation in operations)
          (operation as Map<String, dynamic>)['operationName'] as String,
      ];
      await Future.wait([
        for (final name in names)
          if (holds[name] case final hold?) hold.future,
      ]);
      if (longHistory && names.contains('RoomMessageList')) {
        // Expand the schema-generated row before Ferry deserializes it. Keep
        // all the other operations in this HTTP batch untouched.
        final body = jsonDecode(utf8.decode(reply.bodyBytes));
        for (final envelope in body is List ? body : [body]) {
          final data = (envelope as Map)['data'] as Map;
          if (data['RoomMessageList'] case final List<dynamic> rows) {
            final row = rows.single as Map<String, dynamic>;
            data['RoomMessageList'] = [
              for (var i = 0; i < 32; i++)
                {
                  ...row,
                  'id': 'Mladder$i',
                  'body': '$_message $i',
                  'createdAt': DateTime.utc(
                    2026,
                    10,
                    20,
                    12,
                    i,
                  ).toIso8601String(),
                },
            ];
          }
        }
        return http.Response(jsonEncode(body), 200, headers: reply.headers);
      }
      if (!names.any(failReads.contains)) return reply;
      final response = jsonDecode(reply.body);
      Object? answer(String name, Object? success) {
        if (!failReads.contains(name)) return success;
        busyReplies.add(name);
        return _busy;
      }

      final result = response is List
          ? [
              for (var i = 0; i < names.length; i++)
                answer(names[i], response[i]),
            ]
          : answer(names.single, response);
      return http.Response(jsonEncode(result), 200, headers: reply.headers);
    });
  }

  Future<void> settle(WidgetTester tester) => server.drain(
    wait: () => tester.pump(const Duration(milliseconds: 10)),
  );
}

Future<void> _withRequest(
  WidgetTester tester,
  _RequestWire wire,
  Future<void> Function(BeaconViewCubit cubit) check, {
  bool openDiscussion = false,
  bool split = false,
}) => http.runWithClient(() async {
  // Give MediaQuery and the render view the same logical dimensions, so
  // the window-class decisions match the pane constraints.
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = split ? const Size(1280, 900) : kPhoneSurface;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final effects = FakeUiEffectPort();
  final screen = ScreenCubit(effects);
  final presenceRepository = quietTestPresenceRepository();
  final presence = RoomBodyHarnessPresenceCubit();
  final realtime = buildTestRealtimeSync();
  final router = _RequestRouter();
  final remote = RemoteApiService(
    const Env(),
    const WebSocketClientRealtimeSocketFactory(),
  );
  await GetIt.I.reset();
  try {
    await tester.runAsync(remote.setSessionAuth);
    final wired = buildWiredBeaconViewCase(remote, realtime);
    final images = ImageRepository();
    final profile = _SignedInHelper();
    registerFakeAppNavigator();
    GetIt.I
      ..registerSingleton<UiEffectPort>(effects)
      ..registerSingleton<ProfileCubit>(profile)
      ..registerSingleton<ScreenCubit>(screen)
      ..registerSingleton<ImageRepository>(images)
      ..registerSingleton<ClipboardImageRepository>(ClipboardImageRepository())
      ..registerSingleton<BeaconKindRepository>(BeaconKindRepository(remote))
      ..registerSingleton<BeaconViewCase>(wired.viewCase)
      ..registerSingleton<InboxCase>(
        buildTestInboxCase(FakeInboxRepository(), wired.threadsCase),
      )
      ..registerSingleton<BeaconThreadsCase>(wired.threadsCase)
      ..registerSingleton<CoordinationItemRoomSync>(
        CoordinationItemRoomSync(),
        dispose: (sync) => sync.dispose(),
      )
      ..registerSingleton<PresenceRepository>(presenceRepository)
      ..registerSingleton<UnsavedChangesGuardPort>(UnsavedChangesGuard())
      ..registerSingleton<BeaconHierarchyCase>(
        BeaconHierarchyCase(
          BeaconHierarchyRepository(remote),
          buildBeaconCreateCase(beacons: wired.beacons, images: images),
          wired.beacons,
          InMemoryBeaconChildCommandStore(),
          realtime.case_,
          OpIdService(),
        ),
      )
      ..registerSingleton<BeaconPlanCase>(
        BeaconPlanCase(
          BeaconPlanRepository(remote, realtime.port),
          env: const Env(),
          logger: Logger('request-context-wire'),
        ),
      )
      ..registerSingleton<AuthorInviteCase>(
        AuthorInviteCase(AuthorInviteRepository(remote)),
      );
    final path =
        '$kPathBeaconView/$kOpenRoundsBeaconId'
        '${openDiscussion ? '?tab=threads' : ''}';
    await tester.pumpWidget(
      MaterialApp.router(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: _locale,
        builder: (context, child) => MultiBlocProvider(
          providers: [
            BlocProvider<ScreenCubit>.value(value: screen),
            BlocProvider<ProfileCubit>.value(value: profile),
            BlocProvider<PresenceCubit>.value(value: presence),
          ],
          child: child!,
        ),
        routerConfig: router.config(
          deepLinkBuilder: (_) => DeepLink.path(path),
        ),
      ),
    );
    await wire.settle(tester);
    final element = tester.element(find.byType(BeaconViewScreen));
    await check(element.read<BeaconViewCubit>());
  } finally {
    for (final held in wire.holds.values) {
      if (!held.isCompleted) held.complete();
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    router.dispose();
    await realtime.port.dispose();
    await tester.runAsync(remote.close);
    await screen.close();
    await GetIt.I.reset();
  }
}, wire.createClient);

void _expectNoDiscussionVerdict(L10n l10n) {
  expect(find.byKey(_discussionEmpty), findsNothing);
  expect(find.text(l10n.beaconRoomEmptyTitle), findsNothing);
  expect(find.text(l10n.beaconRoomNoAdmission), findsNothing);
  expect(find.text(l10n.beaconRoomWaitingForApproval), findsNothing);
  expect(find.text(l10n.beaconItemsEmptyPlaceholder), findsNothing);
}

Finder _retry(L10n l10n) => find.descendant(
  of: find.byType(ScreenLoadErrorPanel),
  matching: find.text(l10n.myWorkRetry),
);

Finder _offerHelp(L10n l10n) => find.text(
  l10n.labelOfferHelp,
  findRichText: true,
);

Finder _discussionMessage() =>
    find.textContaining(_message, findRichText: true);

Future<void> _loadForwards(
  WidgetTester tester,
  _RequestWire wire,
  BeaconViewCubit cubit,
) async {
  await _awaitWire(tester, wire, cubit.loadForwards());
  expect(
    wire.readsOf(_forwardsRead),
    greaterThan(0),
    reason: wire.server.describe(),
  );
}

Future<void> _awaitWire(
  WidgetTester tester,
  _RequestWire wire,
  Future<void> read,
) async {
  var done = false;
  final completion = read.whenComplete(() => done = true);
  for (var i = 0; i < 10 && !done; i++) {
    // A real transport callback can outlive a fake-clock HTTP round.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await wire.settle(tester);
  }
  expect(
    done,
    isTrue,
    reason: 'Read did not complete:\n${wire.server.describe()}',
  );
  await completion;
}

void main() {
  final l10n = lookupL10n(_locale);

  group('Request reading session', () {
    setUp(resetBeaconRoomComposerDraftStoreForTest);
    tearDown(resetBeaconRoomComposerDraftStoreForTest);

    for (final revoke in [false, true]) {
      testWidgets(
        revoke
            ? 'loss of membership leaves no draft or reading position for readmission, another Request or re-entry'
            : 'the loaded Request title returns to the start and preserves the unsent reply and message',
        (tester) async {
          await usePhoneSurface(tester);
          final wire = _RequestWire(hasMessage: true, longHistory: true);
          await _withRequest(tester, wire, (cubit) async {
            Future<void> tap(Finder target) async {
              await tester.tap(target);
              await wire.settle(tester);
              await settleReading(tester);
            }

            // Leaving Chat at the newest message flushes the read marker over
            // the real transport as the room closes; the reopened room waits
            // for that round trip, which can outlive a fake-clock round.
            Future<void> reopenDiscussion() async {
              await tap(discussionTab);
              for (var i = 0; i < 10 && composer.evaluate().isEmpty; i++) {
                await tester.runAsync(
                  () => Future<void>.delayed(const Duration(milliseconds: 20)),
                );
                await wire.settle(tester);
              }
              await settleReading(tester);
            }

            expect(wire.readsOf('BeaconFetchById'), greaterThan(0));
            expect(cubit.state.beacon.accessLevel, BeaconAccessLevel.member);
            final title = toolbarTitle('Перенести лестницу');
            expect(title, findsNothing, reason: 'Overview shows it itself');
            await tester.drag(overview, const Offset(0, -180));
            await settleReading(tester);
            expect(title, findsOneWidget);
            final overviewY = readingPosition(tester, overview).pixels;
            expect(overviewY, greaterThan(0));
            await tap(discussionTab);
            expect(wire.readsOf('RoomMessageList'), greaterThan(0));
            expect(messageVisible(tester, 'Mladder31'), isTrue);
            const draft = 'Помогу перевезти';
            await tester.enterText(composer, draft);
            await tester.pump();
            expect(draftText(tester), draft);
            final anchor = await readOlderMessages(tester);
            expect(messageVisible(tester, 'Mladder31'), isFalse);
            if (revoke) {
              await tap(overviewTab);
              expect(
                readingPosition(tester, overview).pixels,
                closeTo(overviewY, 1),
              );
              wire.outsider = true;
              await _awaitWire(tester, wire, cubit.retryInitialLoad());
              expect(
                cubit.state.beacon.accessLevel,
                BeaconAccessLevel.observer,
              );
              expect(find.byType(BeaconShowcaseSurface), findsOneWidget);
              expect(discussionTab, findsNothing);
              expect(composer, findsNothing);
              wire.outsider = false;
              await _awaitWire(tester, wire, cubit.retryInitialLoad());
              expect(cubit.state.beacon.accessLevel, BeaconAccessLevel.member);
              await settleReading(tester);
            } else {
              await tap(title);
            }
            expectOverviewStart(tester);
            await reopenDiscussion();
            expect(draftText(tester), revoke ? '' : draft);
            if (revoke) {
              expect(messageVisible(tester, 'Mladder31'), isTrue);
              expect(messageVisible(tester, anchor.id), isFalse);
              // Another Request (same message ids) and then this Request
              // again: nothing from the lost session comes back.
              for (final id in ['Bsecondladder', kOpenRoundsBeaconId]) {
                final reads = wire.readsOf('BeaconFetchById');
                wire.beaconId = id;
                unawaited(
                  tester
                      .element(find.byType(BeaconViewScreen))
                      .router
                      .replacePath('$kPathBeaconView/$id'),
                );
                BeaconViewState shown() => tester
                    .element(find.byType(BeaconViewScreen).last)
                    .read<BeaconViewCubit>()
                    .state;
                bool opened() =>
                    shown().beacon.id == id && shown().status is StateIsSuccess;
                await wire.settle(tester);
                for (var i = 0; i < 10 && !opened(); i++) {
                  // A real transport callback can outlive a fake-clock round.
                  await tester.runAsync(
                    () => Future<void>.delayed(Duration.zero),
                  );
                  await wire.settle(tester);
                }
                await settleReading(tester);
                expect(
                  wire.readsOf('BeaconFetchById'),
                  greaterThan(reads),
                  reason: 'Opening $id must read it from the server',
                );
                expect(shown().status, isA<StateIsSuccess>());
                expect(shown().beacon.id, id);
                expect(shown().beacon.accessLevel, BeaconAccessLevel.member);
                expectOverviewStart(tester);
                await reopenDiscussion();
                expect(
                  draftText(tester),
                  '',
                  reason: 'No draft carried to $id',
                );
                expect(messageVisible(tester, 'Mladder31'), isTrue);
                expect(
                  messageVisible(tester, anchor.id),
                  isFalse,
                  reason: 'No reading anchor carried to $id',
                );
                await tap(overviewTab);
              }
            } else {
              expectReadingAnchor(tester, anchor);
            }
            expect(wire.readsOf('RoomMessageCreate'), 0);
            expect(tester.takeException(), isNull);
          });
        },
      );
    }
  });

  testWidgets(
    'the first pending context shows neither Offer help nor a Discussion verdict',
    (tester) async {
      final holds = {
        _membershipRead: Completer<void>(),
        _ownOfferRead: Completer<void>(),
        _offersRead: Completer<void>(),
      };
      final wire = _RequestWire(hasMessage: false, holds: holds);
      await _withRequest(
        tester,
        wire,
        (cubit) async {
          expect(wire.readsOf(_membershipRead), greaterThan(0));
          expect(wire.readsOf(_offersRead), greaterThan(0));
          expect(cubit.state.beaconContentLoaded, isTrue);
          expect(holds.values.every((hold) => !hold.isCompleted), isTrue);
          expect(_offerHelp(l10n), findsNothing);
          _expectNoDiscussionVerdict(l10n);
          expect(
            _retry(l10n),
            findsNothing,
            reason: 'pending is not a failure',
          );
          expect(tester.takeException(), isNull);
          expect(contextPhase(cubit.state, ContextRead.gate), 'loading');
          expect(wire.readsOf(_ownOfferRead), greaterThan(0));
        },
        openDiscussion: true,
        split: true,
      );
    },
  );

  testWidgets(
    'busy membership is failed, not a Discussion admission or empty verdict',
    (tester) async {
      final wire = _RequestWire(hasMessage: true, hasOffer: true)
        ..failReads.add(_membershipRead);
      await _withRequest(tester, wire, (cubit) async {
        expect(wire.busyReplies, contains(_membershipRead));
        expect(tester.takeException(), isNull);
        _expectNoDiscussionVerdict(l10n);
        expect(_offerHelp(l10n), findsNothing);
        expect(_discussionMessage(), findsNothing);
        expect(
          (
            contextPhase(cubit.state, ContextRead.membership),
            contextPhase(cubit.state, ContextRead.gate),
            _retry(l10n).evaluate().length,
          ),
          ('failed', 'failed', 1),
          reason: '1704 leaves membership unknown, not empty or pending',
        );
        expect(cubit.state.roomParticipantsLoaded, isFalse);
        final visibleRetry = tester.getRect(_retry(l10n));
        expect(visibleRetry.left, greaterThanOrEqualTo(0));
        expect(visibleRetry.right, lessThanOrEqualTo(kPhoneSurface.width));
      }, openDiscussion: true);
    },
  );

  testWidgets(
    'Try again after busy membership restores the admitted helper’s Discussion',
    (tester) async {
      final wire = _RequestWire(hasMessage: true, hasOffer: true)
        ..failReads.add(_membershipRead);
      await _withRequest(tester, wire, (cubit) async {
        expect(wire.busyReplies, contains(_membershipRead));
        final readsBeforeRetry = wire.readsOf(_membershipRead);
        final retry = _retry(l10n);
        expect(retry, findsOneWidget, reason: 'busy membership is retryable');
        wire.failReads.clear();
        final restored = cubit.stream.firstWhere(
          (state) => state.beaconContextLoaded,
        );
        await tester.tap(retry);
        // Tap schedules the retry. Wait for its publication, not just for a
        // quiet HTTP round: the room and detail share some in-flight reads.
        await _awaitWire(tester, wire, restored.then<void>((_) {}));
        await _loadForwards(tester, wire, cubit);

        expect(wire.readsOf(_membershipRead), greaterThan(readsBeforeRetry));
        expect(cubit.state.roomParticipants.map((member) => member.userId), [
          _helper.id,
        ]);
        expect(cubit.state.isHelpOffered, isTrue);
        expect(find.byType(ScreenLoadErrorPanel), findsNothing);
        _expectNoDiscussionVerdict(l10n);
        expect(_discussionMessage(), findsOneWidget);
        expect(tester.takeException(), isNull);
        for (final read in [
          ContextRead.gate,
          ContextRead.membership,
          ContextRead.ownOffer,
          ContextRead.offers,
        ]) {
          expect(contextPhase(cubit.state, read), 'loaded', reason: read.name);
        }
        expect(cubit.state.forwardsLoaded, isTrue);
      }, openDiscussion: true);
    },
  );

  testWidgets(
    'empty first reads enable Offer help and the normal empty Discussion',
    (tester) async {
      final wire = _RequestWire(hasMessage: false, hasMember: false);
      await _withRequest(tester, wire, (cubit) async {
        expect(wire.busyReplies, isEmpty);
        expect(wire.readsOf(_membershipRead), greaterThan(0));
        expect(wire.readsOf(_offersRead), greaterThan(0));
        expect(_retry(l10n), findsNothing);
        await _loadForwards(tester, wire, cubit);
        final state = cubit.state;
        expect(state.roomParticipants, isEmpty);
        expect(state.myActiveHelpOffer, isNull);
        expect(state.isHelpOffered, isFalse);
        expect(state.helpOffers, isEmpty);
        expect(state.myForwards, isEmpty);
        expect(_offerHelp(l10n), findsOneWidget);

        final discussionTab = find.text(l10n.labelBeaconTabChat);
        expect(discussionTab, findsOneWidget);
        await tester.tap(discussionTab);
        await wire.settle(tester);
        expect(wire.readsOf('RoomMessageList'), greaterThan(0));
        expect(find.byKey(_discussionEmpty), findsOneWidget);
        expect(find.text(l10n.beaconRoomEmptyTitle), findsOneWidget);
        expect(find.text(l10n.beaconRoomNoAdmission), findsNothing);
        expect(tester.takeException(), isNull);
        expect(authoritativeHelpOffered(state), isFalse);
        const slices = [
          ContextRead.membership,
          ContextRead.ownOffer,
          ContextRead.offers,
          ContextRead.forwards,
        ];
        expect(
          {
            for (final read in slices)
              read.name: contextSliceLoadedEmpty(state, read),
          },
          {for (final read in slices) read.name: true},
          reason: 'successful empty responses are authoritative for each slice',
        );
        expect(contextPhase(state, ContextRead.gate), 'loaded');
      });
    },
  );

  group('Incoming Request', () {
    testWidgets('Offer help waits for outsider access and a confirmed empty '
        'own offer while Request context loads', (tester) async {
      final membershipReply = Completer<void>();
      final offerReply = Completer<void>();
      final holds = {_membershipRead: membershipReply};
      final wire = _RequestWire(
        hasMessage: false,
        hasMember: false,
        holds: holds,
      );
      await _withRequest(tester, wire, (cubit) async {
        expect(wire.readsOf(_membershipRead), greaterThan(0));
        expect(cubit.state.beaconContentLoaded, isTrue);
        expect(_offerHelp(l10n), findsNothing);
        expect(_retry(l10n), findsNothing);

        // Membership is only queried with member-level Request access. While
        // that read is still pending, a reload sees the corrected outsider
        // access projection. Hold the own offer read for this newer context.
        final ownOfferReads = wire.readsOf(_ownOfferRead);
        holds[_ownOfferRead] = offerReply;
        wire.outsider = true;
        final refreshed = cubit.retryInitialLoad();
        await wire.settle(tester);
        expect(cubit.state.beacon.accessLevel, BeaconAccessLevel.observer);
        expect(wire.readsOf(_ownOfferRead), greaterThan(ownOfferReads));
        expect(_offerHelp(l10n), findsNothing);

        membershipReply.complete();
        await wire.settle(tester);
        expect(
          _offerHelp(l10n),
          findsNothing,
          reason: 'an empty membership reply does not settle the own offer',
        );
        expect(_retry(l10n), findsNothing);

        offerReply.complete();
        await _awaitWire(tester, wire, refreshed);
        expect(find.byType(BeaconShowcaseSurface), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(
          find.widgetWithText(FilledButton, l10n.labelOfferHelp),
          findsOneWidget,
        );
        expect(find.bySubtype<FilledButton>(), findsOneWidget);
        expect(
          find.widgetWithText(TextButton, l10n.labelForward),
          findsOneWidget,
        );
      });
    });

    testWidgets('busy member context offers Retry instead of an empty '
        'Discussion; retrying as an outsider offers help', (tester) async {
      final wire = _RequestWire(hasMessage: false)
        ..failReads.add(_membershipRead);
      await _withRequest(tester, wire, (cubit) async {
        expect(wire.busyReplies, contains(_membershipRead));
        expect(_retry(l10n), findsOneWidget);
        expect(_offerHelp(l10n), findsNothing);
        _expectNoDiscussionVerdict(l10n);

        // The retry reads the Request again. Its server access projection now
        // confirms outsider access, which does not authorize a roster query.
        wire.outsider = true;
        wire.failReads.clear();
        final ownOfferReads = wire.readsOf(_ownOfferRead);
        final resolved = cubit.stream.firstWhere((s) => s.beaconContextLoaded);
        await tester.tap(_retry(l10n));
        await _awaitWire(tester, wire, resolved.then<void>((_) {}));

        expect(wire.readsOf(_ownOfferRead), greaterThan(ownOfferReads));
        expect(_retry(l10n), findsNothing);
        expect(find.byType(BeaconShowcaseSurface), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(
          find.widgetWithText(FilledButton, l10n.labelOfferHelp),
          findsOneWidget,
        );
        expect(find.bySubtype<FilledButton>(), findsOneWidget);
        expect(
          find.widgetWithText(TextButton, l10n.labelForward),
          findsOneWidget,
        );
      }, openDiscussion: true);
    });
  });

  // Offer help is intentionally only available while open; a real closure
  // snapshot is read only in final check or when closed. Exercise each on
  // the status where it can be visible, with Discussion in both cases.
  for (final status in [BeaconStatus.open, BeaconStatus.reviewOpen]) {
    final isOpen = status == BeaconStatus.open;
    testWidgets(
      isOpen
          ? 'an open Request keeps Offer help and Discussion through failed refresh reads'
          : 'a final check keeps its closure snapshot and Discussion through failed refresh reads',
      (tester) async {
        final wire = _RequestWire(
          hasMessage: true,
          // Access comes from the Request itself. The open case specifically
          // shows a viewer with no offer or participant row yet.
          hasMember: !isOpen,
          hasOffer: !isOpen,
          hasOtherOffer: isOpen,
          hasForward: true,
          status: status,
        );
        await _withRequest(
          tester,
          wire,
          (cubit) async {
            await _loadForwards(tester, wire, cubit);
            if (isOpen) {
              expect(_offerHelp(l10n), findsOneWidget);
              await tester.tap(find.text(l10n.labelBeaconTabChat));
              await wire.settle(tester);
            }
            expect(_discussionMessage(), findsOneWidget);
            final before = cubit.state;
            expect(before.roomParticipants.map((member) => member.userId), [
              if (!isOpen) _helper.id,
            ]);
            if (!isOpen) expect(before.closureState?.epoch, 3);
            expect(
              before.helpOffers.map((offer) => (offer.user.id, offer.message)),
              [(wire.offererId, _offerText)],
            );
            expect(before.myForwards.map((edge) => edge.id), [_forwardId]);

            wire.failReads.addAll({
              _membershipRead,
              _offersRead,
              _forwardsRead,
              if (!isOpen) _closureRead,
            });
            await _awaitWire(tester, wire, cubit.refreshAfterClosureReview());
            expect(wire.busyReplies, containsAll(wire.failReads));
            expect(_retry(l10n), findsNothing);
            _expectNoDiscussionVerdict(l10n);
            expect(_discussionMessage(), findsOneWidget);
            if (isOpen) {
              await tester.tap(find.text(l10n.labelBeaconTabNow));
              await wire.settle(tester);
              expect(_offerHelp(l10n), findsOneWidget);
            }
            expect(tester.takeException(), isNull);
            final after = cubit.state;
            expect(
              after.helpOffers.map((offer) => (offer.user.id, offer.message)),
              before.helpOffers.map((offer) => (offer.user.id, offer.message)),
            );
            expect(after.roomParticipants, before.roomParticipants);
            expect(after.closureState, before.closureState);
            expect(after.myForwards, before.myForwards);
            expect(after.forwardsLoaded, isTrue);
            expect(contextPhase(after, ContextRead.offers), 'lastGood');
            expect(contextPhase(after, ContextRead.gate), 'loaded');
          },
          openDiscussion: !isOpen,
        );
      },
    );
  }
}
