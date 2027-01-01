import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/data/repository/attention_repository.dart';
import 'package:tentura/domain/attention/feed_session_registry.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/commitment_stake_state.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_view/data/repository/coordination_repository.dart';
import 'package:tentura/features/beacon_view/domain/use_case/beacon_view_case.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/constellation/data/repository/constellation_field_hide_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura/features/my_work/data/repository/archive_repository.dart';
import 'package:tentura/features/my_work/data/repository/my_work_repository.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';

import '../../support/attention_case_factory.dart';
import '../../support/burst_coalescer_test_timing.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_view/beacon_view_case_test_support.dart';
import '../block/support/controllable_block_case.dart';
import 'my_work_test_support.dart';
import 'requests_title_test_support.dart';

const offerDeskId = 'Bgarden00001';
const offerDeskTitle = 'Paint the garden fence';
const offerDeskAuthor = Profile(
  id: requestsTestViewerId,
  displayName: requestsTestViewerName,
);
const firstDeskHelper = Profile(id: 'Uhelper00001', displayName: 'Anna');
const secondDeskHelper = Profile(id: 'Uhelper00002', displayName: 'Mila');
const firstDeskQuote = 'I can bring the paint';
const secondDeskQuote = 'I can bring brushes';
const _when = '2026-11-11T12:00:00Z';

class _Accounts implements AttentionAccountPort {
  @override
  Stream<String> get currentAccountChanges => const Stream.empty();
}

/// A stored offer and the receipts the server still returns for it. They
/// are independent: an older receipt can survive an offer state change.
class DeskWireOffer {
  const DeskWireOffer(
    this.person,
    this.quote, {
    this.backup = false,
    this.withdrawn = false,
    this.resolved = false,
    this.admitted = false,
    this.receiptCount = 1,
    this.responseAt,
  });

  final Profile person;
  final String quote;
  final bool backup;
  final bool withdrawn;
  final bool resolved;
  final bool admitted;
  final int receiptCount;
  final String? responseAt;

  int get stake =>
      (admitted || (resolved && !backup)
              ? CommitmentStakeState.acknowledged
              : CommitmentStakeState.offered)
          .index;
}

/// An answered and a withdrawn offer still have receipts. Mila is the
/// newest eligible offerer and has two receipts.
/// Neither the legacy ordinary-offer aggregate nor the receipt count is the
/// number of decisions.
DeskOfferWireServer mixedDeskOffers(int pendingCount) => DeskOfferWireServer()
  ..offers = [
    const DeskWireOffer(
      Profile(id: 'Uanswered001', displayName: 'Answered helper'),
      'Already answered',
      resolved: true,
    ),
    const DeskWireOffer(
      secondDeskHelper,
      secondDeskQuote,
      backup: true,
      receiptCount: 2,
    ),
    if (pendingCount >= 2) const DeskWireOffer(firstDeskHelper, firstDeskQuote),
    if (pendingCount >= 3)
      const DeskWireOffer(
        Profile(id: 'Uhelper00003', displayName: 'Dora'),
        'I can bring a ladder',
        backup: true,
      ),
    const DeskWireOffer(
      Profile(id: 'Uwithdrawn01', displayName: 'Withdrawn helper'),
      'Already withdrawn',
      withdrawn: true,
    ),
  ];

/// The two desk reads deliberately capture separate snapshots. Gates can
/// hold either response while the other session changes server truth again.
class DeskOfferWireServer {
  BeaconStatus status = BeaconStatus.open;
  Profile? helper;
  String quote = firstDeskQuote;
  bool backup = false;
  bool withdrawn = false;
  bool resolved = false;
  bool admitted = false;
  bool viewerIsAuthor = true;
  bool failInit = false;
  bool viewerOfferedHelp = false;
  String updatedAt = _when;
  String? archivedAt;
  bool? liveReceiptOverride;
  List<DeskWireOffer> offers = const [];
  final holds = <String, Completer<void>>{};
  final capturedGates = <Completer<void>>{};
  final releasedGates = <Completer<void>>[];
  late final void Function(RealtimeEntityKind) invalidate;

  List<DeskWireOffer> get _offered => [
    if (helper case final person?)
      DeskWireOffer(
        person,
        quote,
        backup: backup,
        withdrawn: withdrawn,
        resolved: resolved,
        admitted: admitted,
        receiptCount:
            (liveReceiptOverride ??
                (!withdrawn && !resolved && !admitted && viewerIsAuthor))
            ? 1
            : 0,
      ),
    ...offers,
  ];

  bool get _hasLiveReceipt => _offered.any((offer) => offer.receiptCount > 0);

  Beacon get sheetBeacon => Beacon.empty.copyWith(
    id: offerDeskId,
    title: offerDeskTitle,
    status: status,
    author: viewerIsAuthor ? offerDeskAuthor : secondDeskHelper,
  );

  Map<String, dynamic>? errorFor(WireSent request) =>
      request.operationName == 'MyWorkInit' && failInit
      ? wireCodeError(1001)
      : null;

  Future<Map<String, dynamic>> respond(WireSent request) async {
    final snapshot = _response(request);
    final gate = holds.remove(request.operationName);
    if (gate != null) {
      capturedGates.add(gate);
      await gate.future.timeout(const Duration(seconds: 6));
      releasedGates.add(gate);
    }
    return snapshot;
  }

  Map<String, dynamic> _response(WireSent request) {
    final offered = _offered;
    switch (request.operationName) {
      case 'AttentionLiveObligations':
        return {
          'liveObligationBeacons': [if (_hasLiveReceipt) offerDeskId],
        };
      case 'AttentionMarkers':
        return {
          'attentionMarkers': {'unreadBeaconIds': <String>[]},
        };
      case 'BeaconFetchById':
        return {
          '__typename': 'query_root',
          'beacon_by_pk': request.variables['id'] == offerDeskId
              ? _beacon()
              : null,
          'blocked_request_author': <Object>[],
        };
      case 'BeaconAdmittedHelpersRoster':
        return {'__typename': 'query_root', 'beacon_by_pk': _beacon()};
      case 'BeaconArchive':
        archivedAt = '2026-11-12T12:00:00Z';
        return {
          'insert_beacon_archived_one': {'beacon_id': offerDeskId},
        };
      case 'BeaconUnarchive':
        archivedAt = null;
        return {
          'delete_beacon_archived': {'affected_rows': 1},
        };
      case 'MyWorkArchived':
        return {
          'archivedRows': [
            if (archivedAt != null)
              {'beacon': _beacon(), 'archived_at': archivedAt},
          ],
          'helpOfferedArchived': [
            if (archivedAt != null && viewerOfferedHelp) _viewerOfferRow(),
          ],
        };
      case 'MyWorkInit':
        return {
          '__typename': 'query_root',
          'authoredNonArchived': [
            if (viewerIsAuthor && archivedAt == null) _beacon(),
          ],
          'obligationBeacons': [
            if (!viewerIsAuthor && _hasLiveReceipt)
              {..._beacon(), 'beacon_archiveds': <Object>[]},
          ],
          'helpOfferedNonArchived': [
            if (viewerOfferedHelp && _viewerOfferIsCurrent) _viewerOfferRow(),
          ],
          'archivedIdHints': [
            if (archivedAt != null)
              {'beacon_id': offerDeskId, 'archived_at': archivedAt},
          ],
        };
      case 'MyWorkAttention':
        return {
          '__typename': 'query_root',
          'myWorkAttention': [
            {
              '__typename': 'v2_MyWorkBeaconAttention',
              'beaconId': offerDeskId,
              'unseenCount': offered.fold<int>(
                0,
                (count, offer) => count + offer.receiptCount,
              ),
              'liveObligations': [
                for (final (order, offer) in offered.indexed)
                  for (var n = 0; n < offer.receiptCount; n++)
                    _receipt(offer, order, n),
              ],
            },
          ],
        };
      case 'MyWorkLastActivityEvent':
        return {'myWorkLastActivityEvent': <Object>[]};
      case 'HelpOffersWithCoordination':
        return {
          'helpOffersWithCoordination': [
            for (final offer in offered) _offer(offer, v2: true),
          ],
        };
      case 'MyHelpOffer':
        final mine = offered
            .where((offer) => offer.person.id == requestsTestViewerId)
            .firstOrNull;
        return {'myHelpOffer': mine == null ? null : _offer(mine, v2: true)};
      case 'BeaconHelpOfferKeepStandby':
        if (request.variables['beaconId'] != offerDeskId ||
            request.variables['offerUserId'] != helper?.id) {
          return {'beaconHelpOfferKeepStandby': false};
        }
        resolved = true;
        invalidate(RealtimeEntityKind.helpOffer);
        return {'beaconHelpOfferKeepStandby': true};
      case 'MarkBeaconPeopleSeen':
        return {
          'MarkBeaconPeopleSeen': {'beaconId': offerDeskId, 'seenAt': _when},
        };
      default:
        return {};
    }
  }

  Map<String, dynamic> _receipt(DeskWireOffer offer, int order, int copy) {
    final person = offer.person;
    return {
      '__typename': 'v2_AttentionReceipt',
      'id': 'receipt-${person.id}${copy == 0 ? '' : '-$copy'}',
      'category': 'coordination',
      'kind': 'helpOfferSubmitted',
      'priority': 'normal',
      'title': person.shownName,
      'body': offer.quote,
      'actionUrl': '/#/',
      'createdAt': DateTime.parse(
        _when,
      ).subtract(Duration(minutes: 10 * order + copy)).toIso8601String(),
      'collapsedCount': 1,
      'beaconId': offerDeskId,
      'actorUserId': person.id,
      'targetEntityId': person.id,
      'presentationKey': 'help_offer_submitted',
      'presentationPayloadJson': jsonEncode({
        'eventType': 'helpOfferSubmitted',
        'isBackupOffer': offer.backup,
      }),
      'requiresAction': true,
      'surface': 'myWork',
      'itemKind': 'receipt',
      'eventsPreview': <Object>[],
    };
  }

  // The live desk read can surface an offer before the independent personal
  // archive read stops returning its stored row. Keep that overlap on the
  // wire so the test can check that the user never sees two memberships.
  bool get _viewerOfferIsCurrent {
    final archive = archivedAt;
    if (archive == null) return true;
    final response = _offered
        .singleWhere((offer) => offer.person.id == requestsTestViewerId)
        .responseAt;
    return response != null &&
        DateTime.parse(response).isAfter(DateTime.parse(archive));
  }

  Map<String, dynamic> _viewerOfferRow() => {
    ..._offer(
      _offered.singleWhere((offer) => offer.person.id == requestsTestViewerId),
      v2: false,
    ),
    'beacon': {..._beacon(), 'forward_edges': <Object>[]},
  };

  Map<String, dynamic> _beacon() {
    final active = _offered.where((offer) => !offer.withdrawn).toList();
    final admitted = active.where((offer) => offer.admitted).toList();
    return {
      '__typename': 'beacon',
      'id': offerDeskId,
      'title': offerDeskTitle,
      'description': '',
      'needs': '',
      'tags': '',
      'status': status.smallintValue,
      'kind': 0,
      'forward_policy': 0,
      'cover_source': 0,
      'is_discoverable': true,
      'can_read_content': true,
      'can_read_involvement': true,
      'can_read_admitted_helpers': true,
      'access_level':
          (viewerIsAuthor
                  ? BeaconAccessLevel.author
                  : viewerOfferedHelp
                  ? BeaconAccessLevel.observer
                  : BeaconAccessLevel.member)
              .value,
      'access_reasons':
          (viewerIsAuthor
                  ? BeaconAccessReason.author
                  : viewerOfferedHelp
                  ? BeaconAccessReason.applied
                  : BeaconAccessReason.admitted)
              .bit,
      'viewer_can_forward': viewerOfferedHelp && status.allowsForward,
      'created_at': _when,
      'updated_at': updatedAt,
      'status_changed_at': updatedAt,
      'beacon_images': <Object>[],
      'post_draft_attachments': <Object>[],
      'help_offers': [
        for (final offer in active.reversed) _offer(offer, v2: false),
      ],
      'active_help_offers': [
        for (final offer in active)
          {'__typename': 'beacon_help_offer', 'user_id': offer.person.id},
      ],
      'participant_help_offers': <Object>[],
      'admitted_helpers': [
        for (final offer in admitted)
          {'__typename': 'beacon_admitted_helper', 'user': _user(offer.person)},
      ],
      'decision_admitted_helpers': [
        for (final offer in admitted)
          {'__typename': 'beacon_admitted_helper', 'user': _user(offer.person)},
      ],
      'help_offers_aggregate': _aggregate('beacon_help_offer', active.length),
      // The legacy aggregate excludes backups, including unanswered ones.
      'unanswered_help_offers': _aggregate(
        'beacon_help_offer',
        active.where((offer) => !offer.resolved && !offer.backup).length,
      ),
      'admitted_helpers_aggregate': _aggregate(
        'beacon_admitted_helper',
        admitted.length,
      ),
      'author': _user(sheetBeacon.author),
    };
  }

  Map<String, dynamic> _offer(DeskWireOffer offer, {required bool v2}) {
    final person = offer.person;
    return v2
        ? {
            '__typename': 'v2_HelpOfferWithCoordinationRow',
            'beaconId': offerDeskId,
            'userId': person.id,
            'user': {
              '__typename': 'v2_user',
              'id': person.id,
              'displayName': person.shownName,
              'is_mutual_friend': false,
              'trusts_viewer': false,
              'description': '',
            },
            'message': offer.quote,
            'roleLabel': '',
            'status': offer.withdrawn ? 1 : 0,
            'withdrawReason': offer.withdrawn ? 'No longer available' : null,
            'createdAt': _when,
            'updatedAt': _when,
            'roomAccess': offer.admitted ? RoomAccessBits.admitted : null,
            'responseType': offer.resolved && !offer.backup
                ? CoordinationResponseType.useful.smallintValue
                : null,
            'stakeState': offer.stake,
            'offerKind': offer.backup ? 1 : 0,
            'isDirectAuthorForward': false,
          }
        : {
            '__typename': 'beacon_help_offer',
            'user': _user(person),
            'user_id': person.id,
            'offer_kind': offer.backup ? 1 : 0,
            'status': 0,
            'stake_state': offer.stake,
            'message': offer.quote,
            'created_at': _when,
            'updated_at': _when,
            'coordination': offer.resolved && !offer.backup
                ? {
                    '__typename': 'beacon_help_offer_coordination',
                    'response_type':
                        CoordinationResponseType.useful.smallintValue,
                    'updated_at': offer.responseAt ?? _when,
                    'author_user_id': sheetBeacon.author.id,
                    'author': _user(sheetBeacon.author),
                  }
                : null,
          };
  }

  static Map<String, dynamic> _user(Profile profile) => {
    '__typename': 'user',
    'id': profile.id,
    'display_name': profile.shownName,
    'description': '',
    'scores': <Object>[],
  };
  static Map<String, dynamic> _aggregate(String table, int count) => {
    '__typename': '${table}_aggregate',
    'aggregate': {'__typename': '${table}_aggregate_fields', 'count': count},
  };
}

final wireOfferCard = find.ancestor(
  of: find.text(offerDeskTitle),
  matching: find.byType(BeaconCardShell),
);
final wireNeedsYou = find.text(L10nEn().myWorkSectionNeedsYou);
final wireReviewOffer = descendantOf(
  wireOfferCard,
  find.widgetWithText(FilledButton, 'Review offer'),
);

/// Polls the live desk until [ready]. The deadline only stops a hung test: it
/// is wall-clock time that includes the hint coalescer's window, and a loaded
/// test host can be many times slower than an idle one.
Future<void> waitForOfferDesk(
  WidgetTester tester,
  bool Function() ready, {
  required String reason,
}) async {
  final deadline = Stopwatch()..start();
  while (deadline.elapsed < burstCoalescerSettleTimeout * 10) {
    await tester.pump(const Duration(milliseconds: 25));
    if (ready()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(ready(), isTrue, reason: reason);
}

Future<void> withOfferDesk(
  WidgetTester tester,
  DeskOfferWireServer server,
  Future<void> Function(
    MyWorkCubit desk,
    List<WireSent> sent,
    FakeBeaconRepository beacons,
    FakeForwardRepository forwards,
  )
  check, {
  bool enableHiding = false,
  Locale locale = const Locale('en'),
  Size size = requestsPhone,
  LocalizationsDelegate<L10n>? localizationsOverride,
  Future<void> Function(WidgetTester, MyWorkCubit)? mountDesk,
  Future<void> Function(BeaconViewCubit detail, List<WireSent> sent)?
  checkDetail,
}) async {
  final sent = <WireSent>[];
  final realtime = buildTestRealtimeSync();
  final beacons = FakeBeaconRepository();
  final forwards = FakeForwardRepository();
  server.invalidate = (kind) => realtime.port.emitChange(
    RealtimeEntityChange(
      kind: kind,
      operation: RealtimeOperation.update,
      source: RealtimeChangeSource.serverInvalidation,
      aggregateId: offerDeskId,
    ),
  );
  addTearDown(realtime.port.dispose);
  addTearDown(beacons.dispose);
  addTearDown(forwards.dispose);
  await tester.runAsync(
    () => withRemoteWire(
      {},
      sent,
      (remote) async {
        final attention = buildAttentionCase(
          repository: AttentionRepository(remote),
          accounts: _Accounts(),
          realtimeSyncCase: realtime.case_,
          blockCase: noopBlockCase(),
          feedSessions: FeedSessionRegistry(),
          logger: Logger('offer-desk-wire'),
        );
        final sheetRepo = TrackingBeaconRepository()
          ..fetchByIdHandler = (_) async => server.sheetBeacon;
        GetIt.I
          ..registerSingleton<UiEffectPort>(FakeUiEffectPort())
          ..registerSingleton<BeaconViewCase>(
            buildTestBeaconViewCase(
              beaconRepo: sheetRepo,
              coordinationRepo: CoordinationRepository(remote),
            ),
          );
        final desk = MyWorkCubit(
          userId: requestsTestViewerId,
          myWorkCase: buildTestMyWorkCase(
            hides: enableHiding
                ? ConstellationFieldHideCase(
                    ConstellationFieldHideRepository(remote),
                    ConstellationStoreFixture(
                      ConstellationRepository(remote),
                      accountId: requestsTestViewerId,
                    ).store,
                  )
                : null,
            repo: MyWorkRepository(remote),
            archiveRepo: ArchiveRepository(remote),
            beaconRepo: beacons,
            forwardRepo: forwards,
            realtimeSyncCase: realtime.case_,
            attentionCase: attention,
          ),
        );
        try {
          final loaded = await desk.stream
              .firstWhere((s) => s.firstLoadDone || s.hasError)
              .timeout(const Duration(seconds: 6));
          expect(loaded.loadError, isNull);
          expect(sent.map((r) => r.operationName), contains('MyWorkInit'));
          if (mountDesk != null) {
            await mountDesk(tester, desk);
          } else {
            await mountRequests(
              tester,
              desk,
              locale: locale,
              size: size,
              localizationsOverride: localizationsOverride,
            );
          }
          await check(desk, sent, beacons, forwards);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await desk.close();
          if (checkDetail == null) await attention.dispose();
          await sheetRepo.dispose();
          await GetIt.I.unregister<BeaconViewCase>();
          await GetIt.I.unregister<UiEffectPort>();
        }
        if (checkDetail != null) {
          final requests = BeaconRepository(remote, realtime.port);
          final detail = BeaconViewCubit(
            id: offerDeskId,
            myProfile: offerDeskAuthor,
            beaconViewCase: buildTestBeaconViewCase(
              beaconRepo: requests,
              coordinationRepo: CoordinationRepository(remote),
              realtimeSyncCase: realtime.case_,
              attentionCase: attention,
            ),
            effects: FakeUiEffectPort(),
          );
          try {
            if (!detail.state.beaconContextLoaded) {
              await detail.stream
                  .firstWhere(
                    (state) => state.beaconContextLoaded || state.hasError,
                  )
                  .timeout(const Duration(seconds: 6));
            }
            expect(detail.state.beaconContextLoaded, isTrue);
            expect(detail.state.beacon.id, offerDeskId);
            await checkDetail(detail, sent);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await detail.close();
            await requests.dispose();
            await attention.dispose();
          }
        }
      },
      responseFor: server.respond,
      errorFor: server.errorFor,
    ),
  );
}
