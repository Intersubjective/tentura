// The close-card action of a help-offer obligation, from the card on the
// desk through the real use case and repository to the GraphQL transport (only
// HTTP is faked), and back into what the card shows.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/consts.dart' show kBeaconViewTabHelpOffers;
import 'package:tentura/data/repository/attention_repository.dart';
import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/feed_session_registry.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/commitment_stake_state.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_cards.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_obligation_block.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/attention_case_factory.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../block/support/controllable_block_case.dart';
import 'my_work_offer_wire_support.dart';
import 'my_work_test_support.dart';
import 'requests_title_test_support.dart';

const _viewerId = 'author-1';
const _beaconId = 'beacon-1';

final _beacon = Beacon.empty.copyWith(
  id: _beaconId,
  title: 'Garden',
  status: BeaconStatus.open,
  author: const Profile(id: _viewerId, displayName: 'Me'),
);

final class _Accounts implements AttentionAccountPort {
  @override
  Stream<String> get currentAccountChanges => const Stream.empty();
}

final class _TestProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: _viewerId, displayName: 'Me'),
  );

  @override
  Stream<ProfileState> get stream =>
      Stream<ProfileState>.value(state).asBroadcastStream();
}

Map<String, dynamic> _receipt() => {
  '__typename': 'v2_AttentionReceipt',
  'id': 'offer-receipt',
  'category': 'coordination',
  'kind': 'helpOfferSubmitted',
  'priority': 'normal',
  'title': 'Anna',
  'body': 'I can sew',
  'actionUrl': '/#/',
  'createdAt': '2026-11-11T12:00:00Z',
  'collapsedCount': 1,
  'beaconId': _beaconId,
  'targetEntityId': 'offerer-1',
  'presentationKey': 'help_offer_submitted',
  'presentationPayloadJson': jsonEncode({'eventType': 'helpOfferSubmitted'}),
  'requiresAction': true,
  'surface': 'myWork',
  'itemKind': 'receipt',
};

final class _Server {
  bool settled = false;

  Future<Map<String, dynamic>> respond(WireSent request) async {
    switch (request.operationName) {
      case 'MyWorkAttention':
        return {
          '__typename': 'query_root',
          'myWorkAttention': [
            {
              '__typename': 'v2_MyWorkBeaconAttention',
              'beaconId': _beaconId,
              'unseenCount': settled ? 0 : 1,
              'needsYouAt': null,
              'firstEntryAt': null,
              'latestUnseen': null,
              'liveObligations': [if (!settled) _receipt()],
            },
          ],
        };
      case 'AttentionSettle':
        settled = true;
        return {'attentionSettle': 1};
      case 'AttentionLiveObligations':
        return {
          'liveObligationBeacons': settled ? <String>[] : [_beaconId],
        };
      case 'AttentionMarkers':
        return {
          'attentionMarkers': {'unreadBeaconIds': <String>[]},
        };
      default:
        return {};
    }
  }
}

Future<MyWorkCubit> _cubit(RemoteRequestClient remote) async {
  final attention = buildAttentionCase(
    repository: AttentionRepository(remote),
    accounts: _Accounts(),
    realtimeSyncCase: buildTestRealtimeSync().case_,
    blockCase: noopBlockCase(),
    feedSessions: FeedSessionRegistry(),
    logger: Logger('close-card-wire'),
  );
  final repo = FakeMyWorkRepository()
    ..initResult = (
      authoredNonArchived: const <Beacon>[],
      helpOfferedNonArchived: [
        (
          beacon: _beacon,
          offerHelpMessage: 'I can sew',
          helpType: null,
          authorResponseType: CoordinationResponseType.useful,
          stakeState: CommitmentStakeState.acknowledged,
          forwarderSenders: const <Profile>[],
          helpOfferRowUpdatedAt: DateTime(2026, 9, 4),
          authorCoordinationUpdatedAt: DateTime(2026, 9, 5),
          coordinationAuthor: null,
        ),
      ],
      obligationBeacons: [(beacon: _beacon, viewerArchived: false)],
      archivedCountHint: 0,
    );
  final cubit = MyWorkCubit(
    userId: _viewerId,
    myWorkCase: buildTestMyWorkCase(repo: repo, attentionCase: attention),
  );
  addTearDown(cubit.close);
  await cubit.stream.firstWhere((s) => s.isSuccess && s.attentionLoaded);
  return cubit;
}

Future<void> _pumpDesk(WidgetTester tester, MyWorkCubit cubit) async {
  tester.view
    ..physicalSize = const Size(400, 1600)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: MultiBlocProvider(
          providers: [
            BlocProvider<MyWorkCubit>.value(value: cubit),
            BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
            BlocProvider<ScreenCubit>(create: (_) => ScreenCubit.local()),
          ],
          child: Scaffold(
            body: BlocBuilder<MyWorkCubit, MyWorkState>(
              builder: (context, state) => ListView(
                children: [
                  for (final vm in state.nonArchivedCards)
                    MyWorkCardRouter(vm: vm),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

final _close = find.byKey(
  const ValueKey<String>('my-work-obligation-close:offer-receipt'),
);

Future<void> _tapClose(WidgetTester tester) async {
  await tester.tap(_close);
  // Already inside runAsync: this wait is real time for the HTTP fake.
  await Future<void>.delayed(const Duration(milliseconds: 200));
  await tester.pumpAndSettle();
}

void main() {
  _needsYouOfferTests();

  setUp(() {
    if (!GetIt.I.isRegistered<Logger>()) {
      GetIt.I.registerSingleton<Logger>(Logger('close-card-wire'));
    }
  });

  tearDown(GetIt.I.reset);

  testWidgets('closing an admitted offer card settles it on the server and '
      'removes the row', (tester) async {
    final server = _Server();
    final sent = <WireSent>[];
    await tester.runAsync(
      () => withRemoteWire({}, sent, (remote) async {
        final cubit = await _cubit(remote);
        await _pumpDesk(tester, cubit);
        expect(find.textContaining('I can sew'), findsOneWidget);

        await _tapClose(tester);

        expect(
          sent.where((r) => r.variables['receiptId'] == 'offer-receipt'),
          hasLength(1),
        );
        expect(find.textContaining('I can sew'), findsNothing);
        expect(
          cubit.state.attentionByBeacon[_beaconId]?.liveObligations ?? const [],
          isEmpty,
        );
      }, responseFor: server.respond),
    );
  });

  testWidgets('a transport error keeps the obligation on the card and says '
      'so', (tester) async {
    final server = _Server();
    final sent = <WireSent>[];
    await tester.runAsync(
      () => withRemoteWire(
        {},
        sent,
        (remote) async {
          final cubit = await _cubit(remote);
          await _pumpDesk(tester, cubit);

          await _tapClose(tester);

          expect(
            sent.where((r) => r.variables['receiptId'] == 'offer-receipt'),
            isNotEmpty,
          );
          expect(find.byType(SnackBar), findsOneWidget);
          expect(find.textContaining('I can sew'), findsOneWidget);
          expect(
            cubit.state.attentionByBeacon[_beaconId]?.liveObligations,
            hasLength(1),
          );
        },
        responseFor: server.respond,
        errors: {'AttentionSettle': wireCodeError(1001)},
      ),
    );
  });

  testWidgets('the block renders nothing once its only obligation is closed', (
    tester,
  ) async {
    final server = _Server();
    final sent = <WireSent>[];
    await tester.runAsync(
      () => withRemoteWire({}, sent, (remote) async {
        final cubit = await _cubit(remote);
        await _pumpDesk(tester, cubit);

        await _tapClose(tester);

        final block = find.byType(MyWorkObligationBlock);
        expect(
          block.evaluate().isEmpty || tester.getSize(block) == Size.zero,
          isTrue,
        );
        expect(find.textContaining('I can sew'), findsNothing);
        expect(_close, findsNothing);
      }, responseFor: server.respond),
    );
  });
}

// Read the actual menu, rather than assuming a hidden inline button also
// means the destructive operation disappeared from the card's overflow.
Future<List<String>> _deskDestructiveChoices(WidgetTester tester) async {
  final menu = find.descendant(
    of: wireOfferCard,
    matching: find.byKey(TestIds.key(TestIds.beaconOverflowMenu)),
  );
  if (menu.evaluate().isEmpty) return [];
  final context = tester.element(menu);
  final l10n = L10n.of(context)!;
  await tester.tap(menu);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
  final choices = [
    for (final label in [
      l10n.deleteBeacon,
      l10n.cancelBeacon,
      l10n.closeBeacon,
    ])
      if (find
          .widgetWithText(PopupMenuItem<String>, label)
          .evaluate()
          .isNotEmpty)
        label,
  ];
  if (find.byType(PopupMenuItem<String>).evaluate().isNotEmpty) {
    Navigator.of(context).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }
  return choices;
}

void _needsYouOfferTests() {
  group('Needs you offer refresh', () {
    setUpRequestsTitleTests();

    for (final count in [1, 2, 3]) {
      testWidgets('$count actionable offer groups determine the preview and '
          'review destination despite duplicates and stale receipts', (
        tester,
      ) async {
        final nav = registerFakeAppNavigator();
        final server = mixedDeskOffers(count);
        await withOfferDesk(tester, server, (_, sent, _, _) async {
          expect(wireOfferCard, findsOneWidget);
          expect(wireNeedsYou, findsOneWidget);
          final label = count == 1 ? 'Review offer' : 'Review offers ($count)';
          final action = descendantOf(
            wireOfferCard,
            find.widgetWithText(FilledButton, label),
          );
          expect(action, findsOneWidget);
          expect(
            descendantOf(wireOfferCard, find.byType(FilledButton)),
            findsOneWidget,
          );
          expect(
            descendantOf(wireOfferCard, find.text('Respond')),
            findsNothing,
          );
          final inset = descendantOf(
            wireOfferCard,
            find.byType(TenturaInsetBox),
          );
          expect(
            descendantOf(inset, find.textContaining(secondDeskQuote)),
            findsOneWidget,
          );
          for (final otherQuote in [
            firstDeskQuote,
            'I can bring a ladder',
            'Already answered',
            'Already withdrawn',
          ]) {
            expect(
              descendantOf(wireOfferCard, find.textContaining(otherQuote)),
              findsNothing,
            );
          }
          if (count > 1) {
            expect(
              descendantOf(
                inset,
                find.text(count == 2 ? '+1 more offer' : '+2 more offers'),
              ),
              findsOneWidget,
            );
          } else {
            expect(
              descendantOf(inset, find.textContaining('more offer')),
              findsNothing,
            );
          }
          await tester.ensureVisible(action);
          await tester.tap(action);
          await tester.pump();
          if (count == 1) {
            final standby = find.byKey(
              TestIds.key(TestIds.helpOfferKeepStandby(secondDeskHelper.id)),
            );
            await waitForOfferDesk(
              tester,
              () => standby.evaluate().isNotEmpty,
              reason: 'single review opens the sheet for the eligible backup',
            );
            expect(nav.intents, isEmpty);
            expect(
              sent
                  .where((r) => r.operationName == 'HelpOffersWithCoordination')
                  .map((r) => r.variables['beaconId']),
              contains(offerDeskId),
            );
          } else {
            final intent = nav.named('openBeacon').single;
            expect(intent.args, containsPair('id', offerDeskId));
            expect(
              intent.args,
              containsPair('viewTab', kBeaconViewTabHelpOffers),
            );
            expect(intent.args, containsPair('peopleTabAttention', '1'));
          }
        });
      });
    }

    for (final attentionFirst in [true, false]) {
      final firstRead = attentionFirst ? 'MyWorkAttention' : 'MyWorkInit';
      final secondRead = attentionFirst ? 'MyWorkInit' : 'MyWorkAttention';
      final order = attentionFirst
          ? 'attention before the newer Request'
          : 'Request before the newer attention';
      testWidgets('$order cannot restore a decision superseded while busy', (
        tester,
      ) async {
        final server = DeskOfferWireServer()..helper = firstDeskHelper;
        await withOfferDesk(tester, server, (desk, _, _, _) async {
          final decision = descendantOf(
            wireOfferCard,
            find.textContaining(
              RegExp(r'^(?:Review (?:help )?offers?\b|Respond$)'),
            ),
          );
          expect(wireOfferCard, findsOneWidget);
          expect(find.textContaining(firstDeskQuote), findsOneWidget);
          final seen = <MyWorkState>[];
          final sub = desk.stream.listen(seen.add);
          final first = Completer<void>();
          final second = Completer<void>();
          final premature = <String>[];
          void checkPending(String point) {
            if (decision.evaluate().isNotEmpty) premature.add(point);
          }

          try {
            server
              ..helper = secondDeskHelper
              ..quote = secondDeskQuote
              ..holds[firstRead] = first;
            server.invalidate(RealtimeEntityKind.helpOffer);
            await waitForOfferDesk(
              tester,
              () => server.capturedGates.contains(first),
              reason: 'the first refresh has captured its pending-offer reply',
            );

            // The helper withdraws while that reply is in flight. Separate
            // gates keep the late pending reply and the next complementary
            // read from landing in the same frame. A queued refresh is fine.
            server
              ..status = BeaconStatus.needsMoreHelp
              ..withdrawn = true
              ..holds[secondRead] = second;
            server.invalidate(RealtimeEntityKind.helpOffer);
            server.invalidate(RealtimeEntityKind.beacon);
            await tester.pump(const Duration(milliseconds: 100));
            checkPending('while the older $firstRead reply is held');
            first.complete();
            await waitForOfferDesk(
              tester,
              () =>
                  server.releasedGates.contains(first) &&
                  server.capturedGates.contains(second),
              reason:
                  'deliver the older $firstRead reply before the held $secondRead reply',
            );
            checkPending('after $firstRead but before $secondRead');
            second.complete();
            await waitForOfferDesk(
              tester,
              () {
                final card = desk.state.nonArchivedCards.single;
                return server.releasedGates.contains(second) &&
                    card.beacon.status == BeaconStatus.needsMoreHelp &&
                    card.beacon.helpOfferUsers.isEmpty &&
                    desk.state.attentionLoaded &&
                    (desk
                            .state
                            .attentionByBeacon[offerDeskId]
                            ?.liveObligations
                            .isEmpty ??
                        true);
              },
              reason:
                  'the newest Request and attention agree the offer was withdrawn',
            );
            expect(server.releasedGates, [first, second]);
            expect(wireOfferCard, findsOneWidget);
            expect(wireNeedsYou, findsNothing);
            expect(decision, findsNothing);
            expect(find.textContaining(secondDeskQuote), findsNothing);
            expect(
              premature,
              isEmpty,
              reason: 'no pending review while newer data is unresolved',
            );
            for (final state in seen.where((s) => s.attentionLoaded)) {
              final card = state.nonArchivedCards.single;
              final liveOfferIds =
                  state.attentionByBeacon[offerDeskId]?.liveObligations.map(
                    (receipt) => receipt.targetEntityId,
                  ) ??
                  const [];
              expect(
                card.beacon.helpOfferUsers.map((profile) => profile.id),
                containsAll(liveOfferIds),
                reason:
                    'published decisions belong to the same Request snapshot as the offer roster',
              );
            }
          } finally {
            if (!first.isCompleted) first.complete();
            if (!second.isCompleted) second.complete();
            await sub.cancel();
          }
        });
      });
    }

    testWidgets('a failed refresh preserves the preview and allows retry', (
      tester,
    ) async {
      final server = DeskOfferWireServer()..helper = firstDeskHelper;
      await withOfferDesk(tester, server, (_, sent, _, _) async {
        expect(wireOfferCard, findsOneWidget);
        expect(wireNeedsYou, findsOneWidget);
        expect(find.textContaining(firstDeskQuote), findsOneWidget);
        final before = sent.length;

        server
          ..helper = secondDeskHelper
          ..quote = secondDeskQuote
          ..failInit = true;
        server.invalidate(RealtimeEntityKind.helpOffer);
        await waitForOfferDesk(
          tester,
          () => sent.skip(before).any((r) => r.operationName == 'MyWorkInit'),
          reason: 'the invalidation must attempt a desk refresh',
        );
        final retry = find.descendant(
          of: find.byType(SnackBar),
          matching: find.byType(SnackBarAction),
        );
        await waitForOfferDesk(
          tester,
          () => retry.evaluate().isNotEmpty,
          reason: 'refresh failure should expose a retry action',
        );
        expect(wireOfferCard, findsOneWidget);
        expect(wireNeedsYou, findsOneWidget);
        expect(find.textContaining(firstDeskQuote), findsOneWidget);
        expect(find.textContaining(secondDeskQuote), findsNothing);
        expect(wireReviewOffer, findsOneWidget);

        server.failInit = false;
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(retry);
        await waitForOfferDesk(
          tester,
          () => find.textContaining(secondDeskQuote).evaluate().isNotEmpty,
          reason: 'retry replaces the preview with the current offer',
        );
        expect(find.textContaining(firstDeskQuote), findsNothing);
        expect(wireNeedsYou, findsOneWidget);
        expect(wireReviewOffer, findsOneWidget);
      });
    });

    for (final heldRead in ['MyWorkInit', 'MyWorkAttention']) {
      testWidgets('review waits for both reads when $heldRead is late and a '
          'newer change resolves the offer', (tester) async {
        final server = DeskOfferWireServer()..helper = firstDeskHelper;
        await withOfferDesk(tester, server, (desk, sent, _, _) async {
          expect(wireOfferCard, findsOneWidget);
          expect(find.textContaining(firstDeskQuote), findsOneWidget);
          expect(await _deskDestructiveChoices(tester), isNotEmpty);
          final action = find.descendant(
            of: wireOfferCard,
            matching: find.textContaining(
              RegExp(r'^Review (?:help )?offers?\b|^Respond$'),
            ),
          );
          final close = find.byKey(
            TestIds.key(
              TestIds.myWorkObligationClose(
                'receipt-${firstDeskHelper.id}',
              ),
            ),
          );
          final seen = <MyWorkState>[];
          final sub = desk.stream.listen(seen.add);
          final gate = Completer<void>();
          try {
            final before = sent.length;
            server
              ..helper = secondDeskHelper
              ..quote = secondDeskQuote;
            server.holds[heldRead] = gate;
            server.invalidate(RealtimeEntityKind.helpOffer);
            await waitForOfferDesk(
              tester,
              () =>
                  !server.holds.containsKey(heldRead) &&
                  sent.skip(before).any((r) => r.operationName == heldRead),
              reason: 'first refresh must have a response in flight',
            );
            final actionsWhileWaiting =
                action.evaluate().length + close.evaluate().length;
            final destructiveWhileWaiting = await _deskDestructiveChoices(
              tester,
            );

            server.resolved = true;
            server.invalidate(RealtimeEntityKind.helpOffer);
            // Give the newer invalidation a turn while the first response is
            // still held. We allow either a queued or a superseding read.
            await Future<void>.delayed(const Duration(milliseconds: 100));
            await tester.pump();
            final actionsAfterInvalidation =
                action.evaluate().length + close.evaluate().length;
            gate.complete();

            await waitForOfferDesk(tester, () {
              final reread = sent
                  .skip(before)
                  .where((r) => r.operationName == heldRead);
              return reread.length >= 2 &&
                  desk.state.attentionLoaded &&
                  desk.state.nonArchivedCards.any(
                    (card) =>
                        card.beaconId == offerDeskId &&
                        card.beacon.helpOfferUsers.any(
                          (user) => user.id == secondDeskHelper.id,
                        ),
                  ) &&
                  wireNeedsYou.evaluate().isEmpty &&
                  find.textContaining(secondDeskQuote).evaluate().isEmpty;
            }, reason: 'the newest resolved offer must leave Needs you');
            expect(wireOfferCard, findsOneWidget);
            expect(action, findsNothing);
            expect(close, findsNothing);
            expect(find.textContaining(firstDeskQuote), findsNothing);
            expect(
              actionsWhileWaiting,
              0,
              reason: 'do not act on partial refresh data',
            );
            expect(
              actionsAfterInvalidation,
              0,
              reason: 'do not act on a superseded offer',
            );
            expect(
              destructiveWhileWaiting,
              isEmpty,
              reason:
                  'the overflow cannot delete, cancel or close against unresolved data',
            );
            var sawResolution = false;
            for (final state in seen) {
              final card = state.nonArchivedCards.singleWhere(
                (c) => c.beaconId == offerDeskId,
              );
              final idsWithOfferRows = card.beacon.helpOfferUsers
                  .map((p) => p.id)
                  .toSet();
              final receiptIds =
                  state.attentionByBeacon[offerDeskId]?.liveObligations
                      .map((r) => r.targetEntityId)
                      .toSet() ??
                  const <String?>{};
              expect(
                idsWithOfferRows,
                containsAll(receiptIds),
                reason:
                    'an attention receipt must never be shown against another offerer',
              );
              if (sawResolution) {
                expect(
                  receiptIds,
                  isEmpty,
                  reason: 'a superseded reply restored a decision',
                );
              }
              if (state.attentionLoaded &&
                  idsWithOfferRows.contains(secondDeskHelper.id) &&
                  card.beacon.unansweredHelpOfferCount == 0 &&
                  receiptIds.isEmpty) {
                sawResolution = true;
              }
            }
            expect(sawResolution, isTrue);
            expect(
              desk.state.attentionByBeacon[offerDeskId]?.liveObligations ??
                  const [],
              isEmpty,
            );
          } finally {
            if (!gate.isCompleted) gate.complete();
            await sub.cancel();
          }
        });
      });
    }

    for (final status in [BeaconStatus.open, BeaconStatus.needsMoreHelp]) {
      testWidgets('a pending backup in ${status.name} can be reviewed and '
          'leaves Needs you when kept as standby', (tester) async {
        final server = DeskOfferWireServer()
          ..status = status
          ..helper = firstDeskHelper
          ..backup = true;
        await withOfferDesk(tester, server, (desk, sent, _, _) async {
          expect(wireNeedsYou, findsOneWidget);
          expect(wireReviewOffer, findsOneWidget);
          expect(find.textContaining(firstDeskQuote), findsOneWidget);
          await tester.ensureVisible(wireReviewOffer);
          await tester.tap(wireReviewOffer);
          final keepStandby = find.byKey(
            TestIds.key(TestIds.helpOfferKeepStandby(firstDeskHelper.id)),
          );
          await waitForOfferDesk(
            tester,
            () => keepStandby.evaluate().isNotEmpty,
            reason: 'review must open this backup offer’s existing sheet',
          );
          await tester.ensureVisible(keepStandby);
          await waitForOfferDesk(
            tester,
            () => keepStandby.hitTestable().evaluate().isNotEmpty,
            reason: 'the sheet must finish entering before tapping its action',
          );
          await tester.tap(keepStandby);
          await waitForOfferDesk(
            tester,
            () =>
                server.resolved &&
                wireNeedsYou.evaluate().isEmpty &&
                keepStandby.evaluate().isEmpty,
            reason: 'the resolved backup must not count as a decision',
          );
          expect(
            sent
                .where((r) => r.operationName == 'BeaconHelpOfferKeepStandby')
                .map((r) => r.variables['offerUserId']),
            [firstDeskHelper.id],
          );
          expect(wireOfferCard, findsOneWidget);
          expect(wireReviewOffer, findsNothing);
          expect(find.textContaining(firstDeskQuote), findsNothing);
          expect(
            desk.state.attentionByBeacon[offerDeskId]?.liveObligations ??
                const [],
            isEmpty,
          );
        });
      });
    }

    testWidgets('Enough help parks an unanswered backup without a decision', (
      tester,
    ) async {
      final server = DeskOfferWireServer()
        ..status = BeaconStatus.enoughHelp
        ..helper = firstDeskHelper
        ..backup = true;
      await withOfferDesk(tester, server, (_, _, _, _) async {
        expect(wireOfferCard, findsOneWidget);
        expect(wireNeedsYou, findsNothing);
        expect(wireReviewOffer, findsNothing);
        expect(find.textContaining(firstDeskQuote), findsNothing);
      });
    });

    for (final exclusion in [
      'withdrawn',
      'resolved',
      'admitted',
      'no author permission',
    ]) {
      testWidgets(
        'a $exclusion offer cannot restore a decision from a stale receipt',
        (tester) async {
          final server = DeskOfferWireServer()
            ..helper = firstDeskHelper
            ..liveReceiptOverride = true
            ..withdrawn = exclusion == 'withdrawn'
            ..resolved = exclusion == 'resolved'
            ..admitted = exclusion == 'admitted'
            ..viewerIsAuthor = exclusion != 'no author permission';
          await withOfferDesk(tester, server, (_, _, _, _) async {
            expect(wireNeedsYou, findsNothing);
            expect(wireReviewOffer, findsNothing);
            expect(find.textContaining(firstDeskQuote), findsNothing);
            if (server.viewerIsAuthor) expect(wireOfferCard, findsOneWidget);
          });
        },
      );
    }
  });
}
