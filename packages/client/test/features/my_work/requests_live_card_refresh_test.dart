import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/data/repository/attention_repository.dart';
import 'package:tentura/design_system/components/tentura_section_header.dart';
import 'package:tentura/design_system/components/tentura_sheet_body.dart';
import 'package:tentura/domain/attention/feed_session_registry.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_view/data/repository/coordination_repository.dart';
import 'package:tentura/features/beacon_view/domain/use_case/beacon_view_case.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/widget/my_work_navbar_item.dart';
import 'package:tentura/features/my_work/data/repository/my_work_repository.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/attention_case_factory.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_view/beacon_view_case_test_support.dart';
import '../block/support/controllable_block_case.dart';
import 'my_work_offer_wire_support.dart';
import 'my_work_test_support.dart';
import 'requests_title_test_support.dart';

class _SignedInAccount implements AttentionAccountPort {
  final changes = StreamController<String>.broadcast();

  @override
  Stream<String> get currentAccountChanges => changes.stream;
}

class _RequestsServer extends DeskOfferWireServer {
  int busyDeskReads = 0;

  void changeStatus(BeaconStatus next) {
    status = next;
    updatedAt = DateTime.now().toUtc().toIso8601String();
    invalidate(RealtimeEntityKind.beacon);
  }

  @override
  Map<String, dynamic>? errorFor(WireSent request) {
    if (request.operationName == 'MyWorkInit' && busyDeskReads > 0) {
      busyDeskReads--;
      return {
        'message': 'Database busy',
        'extensions': {'code': '1704', 'retryAfterMs': 10},
      };
    }
    return super.errorFor(request);
  }

  @override
  Future<Map<String, dynamic>> respond(WireSent request) async {
    switch (request.operationName) {
      case 'AttentionFeed':
        return {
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
              'items': <Object>[],
            },
          },
        };
      case 'AttentionSurfaceSummary':
        final count = helper != null && !withdrawn && !resolved ? 1 : 0;
        return {
          'attentionSurfaceSummary': {
            '__typename': 'v2_AttentionSurfaceSummary',
            'unreadTotal': count,
            'needsYouTotal': count,
            'myDeskDot': count > 0,
            'myDeskCount': count,
            'forYouDot': false,
            'forYouSweepEligible': false,
            'forYouReceiptSweepEligible': false,
          },
        };
      case 'BeaconCloseNow':
        final ok =
            request.variables['beaconId'] == offerDeskId &&
            request.variables['expectedEpoch'] == 1 &&
            status == BeaconStatus.reviewOpen;
        if (ok) changeStatus(BeaconStatus.closed);
        return {'beaconCloseNow': ok};
      case 'BeaconOfferHelp':
        final ok =
            request.variables['beaconId'] == offerDeskId &&
            (helper == null || withdrawn);
        if (ok) {
          helper = firstDeskHelper;
          quote = request.variables['message'] as String;
          backup = false;
          withdrawn = false;
          resolved = false;
          invalidate(RealtimeEntityKind.helpOffer);
        }
        return {'beaconOfferHelp': ok};
      case 'BeaconWithdraw':
        final ok =
            request.variables['beaconId'] == offerDeskId &&
            helper != null &&
            !withdrawn;
        if (ok) {
          withdrawn = true;
          invalidate(RealtimeEntityKind.helpOffer);
        }
        return {'beaconWithdraw': ok};
      default:
        return super.respond(request);
    }
  }
}

typedef _Session = ({
  ClosureRepository closure,
  CoordinationRepository coordination,
  ForwardRepository helper,
});

Future<void> _withRequests(
  WidgetTester tester,
  _RequestsServer server,
  Future<void> Function(_Session) check, {
  bool phone = false,
}) async {
  if (phone) await usePhoneSurface(tester);
  registerFakeAppNavigator();
  GetIt.I.registerSingleton<UiEffectPort>(FakeUiEffectPort());
  final realtime = buildTestRealtimeSync();
  final accounts = _SignedInAccount();
  final showRequests = ValueNotifier(true);
  addTearDown(realtime.port.dispose);
  addTearDown(accounts.changes.close);
  addTearDown(showRequests.dispose);
  server.invalidate = (kind) => realtime.port.emitChange(
    RealtimeEntityChange(
      kind: kind,
      operation: RealtimeOperation.update,
      source: RealtimeChangeSource.serverInvalidation,
      aggregateId: offerDeskId,
    ),
  );
  await tester.runAsync(
    () => withRemoteWire(
      {},
      [],
      (remote) async {
        final beacons = BeaconRepository(remote, realtime.port);
        final forwards = ForwardRepository(remote, beacons, realtime.port);
        final otherRealtime = buildTestRealtimeSync();
        final coordination = CoordinationRepository(remote);
        final attention = buildAttentionCase(
          repository: AttentionRepository(remote),
          accounts: accounts,
          realtimeSyncCase: realtime.case_,
          blockCase: noopBlockCase(),
          feedSessions: FeedSessionRegistry(),
          logger: Logger('requests-live-attention'),
        );
        final home = HomeAttentionCubit(
          attention,
          accounts,
          Logger('requests-live-home'),
        );
        GetIt.I.registerSingleton<BeaconViewCase>(
          buildTestBeaconViewCase(
            beaconRepo: beacons,
            coordinationRepo: coordination,
            realtimeSyncCase: realtime.case_,
            attentionCase: attention,
          ),
        );
        accounts.changes.add(requestsTestViewerId);
        final desk = MyWorkCubit(
          userId: requestsTestViewerId,
          myWorkCase: buildTestMyWorkCase(
            repo: MyWorkRepository(remote),
            beaconRepo: beacons,
            forwardRepo: forwards,
            realtimeSyncCase: realtime.case_,
            attentionCase: attention,
          ),
        );
        try {
          final initial = await desk.stream
              .firstWhere((state) => state.firstLoadDone || state.hasError)
              .timeout(const Duration(seconds: 6));
          expect(initial.loadError, isNull);
          await mountRequests(
            tester,
            desk,
            size: phone ? kPhoneSurface : requestsDesktop,
            locale: Locale(phone ? 'ru' : 'en'),
            wrap: (requests) => BlocProvider<HomeAttentionCubit>.value(
              value: home,
              child: ValueListenableBuilder(
                valueListenable: showRequests,
                builder: (_, visible, _) => Scaffold(
                  body: visible ? requests : const SizedBox.expand(),
                  bottomNavigationBar: NavigationBar(
                    selectedIndex: visible ? 0 : 1,
                    onDestinationSelected: (index) =>
                        showRequests.value = index == 0,
                    destinations: const [
                      NavigationDestination(
                        icon: MyWorkNavbarItem(),
                        label: 'Requests tab',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.people_outline),
                        label: 'People tab',
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await withRemoteWire(
            {},
            [],
            (helperRemote) async {
              final helper = ForwardRepository(
                helperRemote,
                beacons,
                otherRealtime.port,
              );
              try {
                await check((
                  closure: ClosureRepository(remote),
                  coordination: coordination,
                  helper: helper,
                ));
              } finally {
                await helper.dispose();
              }
            },
            sessionSubject: firstDeskHelper.id,
            responseFor: server.respond,
          );
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await desk.close();
          await home.close();
          await attention.dispose();
          await otherRealtime.port.dispose();
          await forwards.dispose();
          await beacons.dispose();
        }
      },
      responseFor: server.respond,
      errorFor: server.errorFor,
    ),
  );
}

Finder _inCard(Finder child) => descendantOf(wireOfferCard, child);
Finder _phase(String label) => _inCard(
  find.textContaining(
    RegExp(
      '^$label'
      r'($| ·)',
    ),
  ),
);

// The coalescer uses real time inside runAsync. Leave room for multiple
// refresh windows, but bound failures independently of the test runner.
Future<void> _waitForCard(
  WidgetTester tester,
  bool Function() ready, {
  required String reason,
}) async {
  final deadline = Stopwatch()..start();
  while (deadline.elapsed < const Duration(seconds: 12)) {
    await tester.pump(const Duration(milliseconds: 25));
    if (ready()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(ready(), isTrue, reason: reason);
}

Future<void> _switchTab(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(NavigationDestination, label));
  await tester.pumpAndSettle();
}

void main() {
  setUpRequestsTitleTests();

  testWidgets(
    'Finish now moves the author’s card from In progress to Finished on return',
    (tester) async {
      final server = _RequestsServer()..status = BeaconStatus.reviewOpen;
      await _withRequests(tester, server, (session) async {
        expect(_phase('Final check'), findsOneWidget);
        expect(find.text('In progress'), findsOneWidget);
        expect(find.text('Finished'), findsNothing);
        await _switchTab(tester, 'People tab');
        expect(wireOfferCard, findsNothing);

        // A brief database busy burst affects only the list reads, not the write.
        server.busyDeskReads = 3;
        await session.closure.closeNow(beaconId: offerDeskId, expectedEpoch: 1);
        expect(server.status, BeaconStatus.closed);
        await _switchTab(tester, 'Requests tab');
        await _waitForCard(
          tester,
          () => _phase('Closed').evaluate().isNotEmpty,
          reason:
              'Finish now succeeded; the same session must show Closed without a reload',
        );
        expect(find.text('Finished'), findsOneWidget);
        expect(find.text('In progress'), findsNothing);
        expect(_phase('Final check'), findsNothing);
        expect(wireOfferCard, findsOneWidget);
        final closedAt = DateTime.parse(server.updatedAt).toLocal();
        expect(
          _inCard(find.textContaining(DateFormat.Hm('en').format(closedAt))),
          findsOneWidget,
        );
      });
    },
  );

  testWidgets(
    'an admitted helper sees Final check replace Needs more help on the live card',
    (tester) async {
      final server = _RequestsServer()
        ..viewerIsAuthor = false
        ..viewerOfferedHelp = true
        ..status = BeaconStatus.needsMoreHelp
        ..offers = const [
          DeskWireOffer(
            offerDeskAuthor,
            firstDeskQuote,
            admitted: true,
            resolved: true,
            receiptCount: 0,
          ),
        ];
      await _withRequests(tester, server, (_) async {
        final old = _phase('Нужна ещё помощь');
        final current = _phase('Подводим итоги');
        expect(old, findsOneWidget);
        expect(current, findsNothing);
        server
          ..busyDeskReads = 3
          ..changeStatus(BeaconStatus.reviewOpen);
        await _waitForCard(
          tester,
          () => current.evaluate().isNotEmpty,
          reason:
              'the author started Final check; the helper must not need to reload',
        );
        expect(old, findsNothing);
        expect(wireOfferCard, findsOneWidget);
        expect(
          tester.renderObject<RenderParagraph>(current).didExceedMaxLines,
          isFalse,
        );
        expect(tester.takeException(), isNull);
      }, phone: true);
    },
  );

  testWidgets(
    'a first offer shown in the rail also moves the card to Needs you on return',
    (tester) async {
      final server = _RequestsServer();
      await _withRequests(tester, server, (session) async {
        expect(_phase('Looking for helpers'), findsOneWidget);
        expect(_inCard(find.text('No offers yet')), findsOneWidget);
        expect(wireNeedsYou, findsNothing);
        expect(
          find.text(L10n.of(tester.element(wireOfferCard))!.myWorkCaughtUp),
          findsOneWidget,
        );
        final badge = descendantOf(
          find.byKey(MyWorkNavbarItem.countKey),
          find.text('1'),
        );
        expect(badge, findsNothing);
        await _switchTab(tester, 'People tab');
        server.busyDeskReads = 3;
        expect(
          await session.helper.offerHelp(
            beaconId: offerDeskId,
            message: firstDeskQuote,
          ),
          isTrue,
        );
        await _waitForCard(
          tester,
          () => badge.evaluate().isNotEmpty,
          reason: 'the rail receives the count of one new obligation',
        );
        await _switchTab(tester, 'Requests tab');
        await _waitForCard(
          tester,
          () => wireNeedsYou.evaluate().isNotEmpty,
          reason:
              'the card list must catch up with the live rail badge without a reload',
        );
        final needsYouHeader = find.ancestor(
          of: wireNeedsYou,
          matching: find.byType(TenturaSectionHeader),
        );
        expect(descendantOf(needsYouHeader, find.text('1')), findsOneWidget);
        expect(_inCard(find.text('No offers yet')), findsNothing);
        expect(_inCard(find.textContaining(firstDeskQuote)), findsOneWidget);
        expect(
          _inCard(find.textContaining(firstDeskHelper.displayName)),
          findsOneWidget,
        );
        expect(wireReviewOffer, findsOneWidget);
        expect(
          tester.widget<FilledButton>(wireReviewOffer).onPressed,
          isNotNull,
        );
        expect(
          find.text(L10n.of(tester.element(wireOfferCard))!.myWorkCaughtUp),
          findsNothing,
        );
      });
    },
  );

  testWidgets(
    'a withdrawn standby offer replaced by a normal offer can be answered without reloading',
    (tester) async {
      final server = _RequestsServer()
        ..helper = firstDeskHelper
        ..backup = true;
      await _withRequests(tester, server, (session) async {
        final strings = L10n.of(tester.element(wireOfferCard))!;
        final review = _inCard(
          find.widgetWithText(FilledButton, strings.myWorkReviewOffer),
        );
        final respond = _inCard(
          find.widgetWithText(FilledButton, strings.myWorkObligationRespond),
        );
        final closeCard = _inCard(
          find.widgetWithText(FilledButton, strings.myWorkObligationCloseCard),
        );
        final oldOffer = _inCard(find.textContaining(firstDeskQuote));
        final newOffer = _inCard(find.textContaining('Принесу краску'));
        expect(oldOffer, findsOneWidget);
        expect(review, findsOneWidget);
        expect(
          await session.coordination.keepHelpOfferStandby(
            beaconId: offerDeskId,
            offerUserId: firstDeskHelper.id,
          ),
          isTrue,
        );
        await _waitForCard(
          tester,
          () => oldOffer.evaluate().isEmpty && review.evaluate().isEmpty,
          reason: 'a kept standby offer is no longer an unanswered decision',
        );
        expect(wireOfferCard, findsOneWidget);
        server.busyDeskReads = 3;
        expect(
          await session.helper.withdraw(
            beaconId: offerDeskId,
            withdrawReason: 'Changed plans',
          ),
          isTrue,
        );
        expect(
          await session.helper.offerHelp(
            beaconId: offerDeskId,
            message: 'Принесу краску',
          ),
          isTrue,
        );
        await _waitForCard(
          tester,
          () => newOffer.evaluate().isNotEmpty,
          reason:
              'the new normal offer must replace the standby decision on the existing card',
        );
        expect(oldOffer, findsNothing);
        expect(closeCard, findsNothing);
        // The current card design uses Review offer for the single-offer
        // spotlight. Both entry labels must lead to the same decision sheet.
        final answer = respond.evaluate().isNotEmpty ? respond : review;
        expect(answer, findsOneWidget);
        final label = descendantOf(answer, find.byType(RichText));
        expect(
          tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
          isFalse,
        );
        await tester.ensureVisible(answer);
        await tester.pumpAndSettle();
        await tester.tap(answer);
        await _waitForCard(
          tester,
          () => find
              .text(strings.helpOfferAcceptSharedChatHint)
              .evaluate()
              .isNotEmpty,
          reason:
              'the answer action must open an actionable normal offer, not dismiss the card',
        );
        final sheet = find.byType(TenturaSheetBody);
        expect(
          descendantOf(sheet, find.text('Принесу краску')),
          findsOneWidget,
        );
        expect(
          descendantOf(sheet, find.text(strings.helpOfferAdmissionAccept)),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }, phone: true);
    },
  );
}
