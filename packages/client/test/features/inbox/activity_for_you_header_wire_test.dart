// #1068 real path: server-shaped AttentionFeed and ActivityOffersV2 rows →
// Ferry → AttentionRepository → pinned-zone predicate (no For you header
// when offers and pins are empty).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/repository/attention_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/features/inbox/ui/bloc/activity_offers_state.dart';
import 'package:tentura/features/inbox/ui/widget/activity_for_you_header_count.dart';

import 'package:tentura/features/inbox/ui/widget/request_attention_card.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_pane.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/activity_quiet_forwards_client.dart';
import '../../support/activity_quiet_forwards_contract.dart';
import '../../support/remote_wire_harness.dart';
import 'activity_stream_test_support.dart';
import 'inbox_case_test.dart' show FakeInboxRepository;

Map<String, dynamic> _wireStreamReceipt(int i) => {
  '__typename': 'v2_AttentionReceipt',
  'id': 'Nactivity0000$i',
  'category': 'requestProgress',
  'kind': 'relayReceived',
  'priority': 'low',
  'title': 'Long title for layout $i',
  'body': 'Body',
  'actionUrl': '/#/beacon/view/Bstream0000$i',
  'createdAt': DateTime.now().toUtc().toIso8601String(),
  'seenAt': null,
  'collapsedCount': 1,
  'beaconId': 'Bstream0000$i',
  'coordinationItemId': null,
  'actorUserId': 'Uviewer000001',
  'sourceEventKey': 'relay:Bstream0000$i',
  'destinationKind': 'beacon',
  'targetEntityId': null,
  'presentationKey': 'relay_received',
  'presentationPayloadJson': '{}',
  'inAppPreferenceClass': null,
  'requiresAction': false,
  'attentionThreadKey': null,
  'settlementKind': null,
  'settledAt': null,
  'clearedAt': null,
  'clearReason': null,
  'surface': 'activity',
  'itemKind': 'receipt',
  'forwardOutcome': null,
  'forwardCount': null,
  'digestCount': null,
  'eventTotal': null,
  'eventUnseenCount': null,
  'provenanceJson': null,
  'beaconAuthorId': 'Uauthor00000$i',
  'beaconAuthorName': 'Author $i',
  'beaconAuthorImageId': null,
  'beaconImageId': null,
  'beaconEndAt': null,
  'allowsForward': true,
  'beaconTitle': 'Request $i',
  'beaconKind': 0,
  'postRootExcerpt': null,
  'postRootImageId': null,
  'eventsPreview': <Object?>[],
};

Map<String, dynamic> _activityFeed(List<Map<String, dynamic>> items) => {
  '__typename': 'query_root',
  'attentionFeed': {
    '__typename': 'v2_AttentionFeed',
    'summary': {
      '__typename': 'v2_AttentionSummary',
      'unreadTotal': items.length,
      'needsYouTotal': 0,
    },
    'page': {
      '__typename': 'v2_AttentionPage',
      'nextCursor': null,
      'items': items,
    },
  },
};

const _emptyOffers = {
  '__typename': 'query_root',
  'activityOffers': {
    '__typename': 'v2_ActivityOfferPage',
    'totalCount': 0,
    'nextCursor': null,
    'items': <Object?>[],
  },
};

Map<String, dynamic> _wireInviteReceipt(int i, DateTime now) => {
  ..._wireStreamReceipt(i),
  'id': 'Ninvite00000$i',
  'category': 'social',
  'kind': 'inviteAccepted',
  'priority': 'normal',
  'title': 'New member accepted your invite',
  'actionUrl': '/#/',
  'createdAt': now.subtract(Duration(hours: i + 1)).toUtc().toIso8601String(),
  'beaconId': null,
  'actorUserId': 'Uinvitee0000$i',
  'targetEntityId': 'Uinvitee0000$i',
  'sourceEventKey': 'invite:Uinvitee0000$i',
  'destinationKind': 'profile',
  'presentationKey': 'invite_accepted',
  'presentationPayloadJson': '{"inviteOrigin":"new_account"}',
  'beaconAuthorId': null,
  'beaconAuthorName': null,
  'beaconTitle': null,
  'beaconKind': null,
};

void main() {
  testWidgets('wire offers and pending joiners render a For you count of two', (
    tester,
  ) async {
    final offer = activityTestOffer('Boffer0000001');
    final at = offer.latestForwardAt.toIso8601String();
    final now = DateTime.now();
    final sent = <WireSent>[];
    await tester.runAsync(
      () => withRemoteWire(
        {
          'ActivityOffersV2': {
            '__typename': 'query_root',
            'activityOffers': {
              '__typename': 'v2_ActivityOfferPage',
              'totalCount': 1,
              'nextCursor': null,
              'items': [
                {
                  '__typename': 'v2_ActivityOfferSortRow',
                  'beaconId': offer.beaconId,
                  'listPositionAt': at,
                  'effectiveActivityAt': at,
                  'latestForwardAt': at,
                  'unseen': false,
                  'declinedInvite': false,
                  'eventTotal': 0,
                  'eventUnseenCount': 0,
                  'eventsPreview': <Object?>[],
                },
              ],
            },
          },
          'AttentionFeed': _activityFeed([
            for (var i = 0; i < 3; i++) _wireInviteReceipt(i, now),
          ]),
          'AttentionSurfaceSummary': {
            '__typename': 'query_root',
            'attentionSurfaceSummary': {
              '__typename': 'v2_AttentionSurfaceSummary',
              'unreadTotal': 3,
              'needsYouTotal': 0,
              'myDeskDot': false,
              'myDeskCount': 0,
              'forYouDot': true,
              'forYouSweepEligible': false,
              'forYouReceiptSweepEligible': false,
            },
          },
          'AttentionMarkers': {
            'attentionMarkers': {'unreadBeaconIds': <String>[]},
          },
          'AttentionLiveObligations': {'liveObligationBeacons': <String>[]},
        },
        sent,
        (remote) async {
          final inbox = FakeInboxRepository()
            ..inboxItemsByBeacon = {offer.beaconId: offer};
          final boot = await bootActivityStream(
            inboxRepo: inbox,
            attentionRepo: AttentionRepository(remote),
            accountId: 'Uviewer000001',
            setup: PendingActivityPromptSetup(),
          );
          try {
            await pumpActivityStream(
              tester,
              boot: boot,
              logicalSize: const Size(800, 900),
            );
            expect(
              sent.map((request) => request.operationName),
              contains('ActivityOffersV2'),
            );
            expect(
              sent
                  .where((request) => request.operationName == 'AttentionFeed')
                  .map((request) => request.variables['surface']),
              contains('activity'),
            );
            expect(
              boot.offers.state.pageLoadError,
              isNull,
              reason: 'wire operations: $sent',
            );
            expect(boot.stream.state.refreshError, isNull);
            expect(find.byType(RequestAttentionCard), findsOneWidget);
            final batch = find.byType(UpdatesCollapsedInvitePromptRow);
            expect(batch, findsOneWidget);
            expect(
              tester.widget<UpdatesCollapsedInvitePromptRow>(batch).count,
              3,
            );
            expect(tester.takeException(), isNull);
            final header = find.bySemanticsIdentifier(
              TestIds.activityForYouHeader,
            );
            expect(header, findsOneWidget);
            final badge = find.descendant(
              of: header,
              matching: find.byType(TenturaCountBadge),
            );
            expect(
              find.descendant(of: badge, matching: find.text('2')),
              findsOneWidget,
            );
          } finally {
            await boot.dispose();
          }
        },
      ),
    );
  });

  for (final quiet in [true, false]) {
    testWidgets(
      'a Request forwarded ${quiet ? 'quietly is read as Quiet and '
                'not counted' : 'as usual is counted once'} in «For you»',
      (
        tester,
      ) async {
        final offer = activityTestOffer('Boffer0000001');
        final at = offer.latestForwardAt.toIso8601String();
        final sent = <WireSent>[];
        await tester.runAsync(
          () => withRemoteWire(
            {
              'ActivityOffersV2': quiet
                  ? _emptyOffers
                  : {
                      '__typename': 'query_root',
                      'activityOffers': {
                        '__typename': 'v2_ActivityOfferPage',
                        'totalCount': 1,
                        'nextCursor': null,
                        'items': [
                          {
                            '__typename': 'v2_ActivityOfferSortRow',
                            'beaconId': offer.beaconId,
                            'listPositionAt': at,
                            'effectiveActivityAt': at,
                            'latestForwardAt': at,
                            'unseen': true,
                            'declinedInvite': false,
                            'eventTotal': 0,
                            'eventUnseenCount': 0,
                            'eventsPreview': <Object?>[],
                          },
                        ],
                      },
                    },
              QuietPageWire.document: wireQuietPage([
                if (quiet) wireQuietItem(offer.beaconId),
              ]),
              'AttentionFeed': _activityFeed(const []),
              'AttentionSurfaceSummary': {
                '__typename': 'query_root',
                'attentionSurfaceSummary': {
                  '__typename': 'v2_AttentionSurfaceSummary',
                  'unreadTotal': quiet ? 0 : 1,
                  'needsYouTotal': 0,
                  'myDeskDot': false,
                  'myDeskCount': 0,
                  'forYouDot': !quiet,
                  'forYouSweepEligible': false,
                  'forYouReceiptSweepEligible': false,
                },
              },
              'AttentionMarkers': {
                'attentionMarkers': {'unreadBeaconIds': <String>[]},
              },
              'AttentionLiveObligations': {'liveObligationBeacons': <String>[]},
            },
            sent,
            (remote) async {
              final boot = await bootActivityStream(
                // The inbox itself knows the Request either way.
                inboxRepo: FakeInboxRepository()
                  ..inboxItemsByBeacon = {offer.beaconId: offer},
                attentionRepo: AttentionRepository(remote),
                accountId: 'Uviewer000001',
              );
              try {
                final page = await ActivityQuietClient(boot.attention).page();
                expect(
                  [for (final item in page.items) item.beaconId],
                  [if (quiet) offer.beaconId],
                );
                await pumpActivityStream(
                  tester,
                  boot: boot,
                  logicalSize: const Size(800, 900),
                );

                expect(boot.offers.state.pageLoadError, isNull);
                expect(boot.offers.state.totalCount, quiet ? 0 : 1);
                final header = find.bySemanticsIdentifier(
                  TestIds.activityForYouHeader,
                );
                final count = find.descendant(
                  of: header,
                  matching: find.descendant(
                    of: find.byType(TenturaCountBadge),
                    matching: find.byType(Text),
                  ),
                );
                if (quiet) {
                  expect(count, findsNothing, reason: 'nothing is counted');
                } else {
                  expect(tester.widget<Text>(count).data, '1');
                }
                expect(
                  find.byType(RequestAttentionCard),
                  quiet ? findsNothing : findsOneWidget,
                );
                expect(tester.takeException(), isNull);
              } finally {
                await boot.dispose();
              }
            },
          ),
        );
      },
    );
  }

  test(
    'wire feed with four stream receipts and no offers is not a pinned zone',
    () async {
      final wireItems = [for (var i = 0; i < 4; i++) _wireStreamReceipt(i)];
      final sent = <WireSent>[];
      await withRemoteWire(
        {
          'AttentionFeed': _activityFeed(wireItems),
          'ActivityOffersV2': _emptyOffers,
        },
        sent,
        (remote) async {
          final repo = AttentionRepository(remote);
          final feed = await repo.fetch(
            view: AttentionView.all,
            surface: AttentionSurface.activity,
          );
          final offers = await repo.activityOffers(limit: 20);
          expect(feed.page.items, hasLength(4));
          expect(offers.items, isEmpty);
          expect(offers.totalCount, 0);
          expect(
            activityForYouPinnedZoneHasRows(
              offersState: const ActivityOffersState(
                hasMore: false,
                totalCount: 0,
              ),
              visiblePinnedCount: 0,
              pinnedPromptRows: false,
              collapsedInvitePrompt: false,
            ),
            isFalse,
          );
        },
      );
      expect(
        sent.map((s) => s.operationName).toSet(),
        {'AttentionFeed', 'ActivityOffersV2'},
      );
    },
  );
}
