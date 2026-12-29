import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/data/repository/attention_repository.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/help_offer_admission_action.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/util/burst_coalescer.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_threads_repository.dart';
import 'package:tentura/features/beacon_threads/domain/coordination_item_room_sync.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/thread_host_cubit.dart';
import 'package:tentura/features/beacon_view/data/repository/coordination_repository.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/message/help_offer_messages.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_accordion_sections.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_tab_body.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_room_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/accordion_expansion.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../support/attention_case_factory.dart';
import '../../support/filled_button_emphasis.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/typography_expectations.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_threads/room_cubit_fakes.dart';
import '../beacon_threads/support/room_body_harness.dart';
import 'beacon_detail_header_finders.dart';
import 'beacon_view_case_test_support.dart';
import 'beacon_view_screen_harness.dart';
import 'request_offer_attention_panel_finders.dart';

const _requestId = 'Bmove0000001';
const _author = Profile(id: 'Uviewer000001', displayName: 'Alex');
const _steward = Profile(id: 'Uviewer000001', displayName: 'Owen');
const _otherAuthor = Profile(id: 'Uowner000001', displayName: 'Alex');
const _offerer = Profile(id: 'Uofferer00001', displayName: 'Mila Chen');
const _offerMessage = 'I can bring a ladder.';
const _createdAt = '2026-08-14T12:00:00Z';
const _acceptedAt = '2026-08-14T13:00:00Z';
const _offersRead = 'HelpOffersWithCoordination';
const _requestRead = 'BeaconFetchById';
const _attentionRead = 'MyWorkAttention';
const _acceptOperation = 'AcceptHelpOffer';
const _keepStandbyOperation = 'BeaconHelpOfferKeepStandby';
const _declineOperation = 'DeclineHelpOffer';
const _declineReason = 'The venue has already supplied a ladder.';
final _l10n = lookupL10n(const Locale('en'));

// The read stays pending on the server until a regular V2 decision succeeds;
// an optimistic edit alone cannot produce the post-decision timestamp.
class RequestOfferWire {
  RequestOfferWire({
    this.status = BeaconStatus.open,
    this.backup = false,
    this.hasOffer = true,
    this.baton = false,
    this.asSteward = false,
    this.failFirstDecline = false,
    this.declineGate,
  });

  final BeaconStatus status;
  final bool backup;
  final bool hasOffer;
  final bool baton;
  final bool asSteward;
  final bool failFirstDecline;
  final Completer<void>? declineGate;
  final sent = <WireSent>[];
  bool failOffersRead = false;
  bool failAttentionRead = false;
  bool _keptOnStandby = false;
  bool _admitted = false;
  String? _declinedReason;

  Profile get viewer => asSteward ? _steward : _author;
  Profile get author => asSteward ? _otherAuthor : _author;
  bool get _declined => _declinedReason != null;
  bool get _pending => !_admitted && !_declined;
  String get _updatedAt => _pending ? _createdAt : _acceptedAt;

  Iterable<WireSent> requestsFor(String operation) =>
      sent.where((request) => request.operationName == operation);

  Map<String, dynamic>? errorFor(WireSent request) {
    if ((failOffersRead && request.operationName == _offersRead) ||
        (failAttentionRead && request.operationName == _attentionRead)) {
      return wireCodeError(1704);
    }
    if (failFirstDecline &&
        request.operationName == _declineOperation &&
        requestsFor(_declineOperation).length == 1) {
      return wireCodeError(1704);
    }
    return null;
  }

  Map<String, dynamic> get _authorProfile => {
    '__typename': 'user',
    'id': author.id,
    'display_name': author.displayName,
    'description': '',
  };

  List<Map<String, dynamic>> get _helperRows => [
    if (_admitted)
      {
        '__typename': 'beacon_help_offer',
        'user': {
          '__typename': 'user',
          'id': _offerer.id,
          'display_name': _offerer.displayName,
          'description': '',
        },
      },
  ];

  Map<String, dynamic> get _batonRow => {
    '__typename': 'v2_RoomMessageRow',
    'viaAgent': false,
    'id': 'ladder-ask-message',
    'beaconId': _requestId,
    'authorId': author.id,
    'authorTitle': author.displayName,
    'body': 'Can you collect the ladder?',
    'createdAt': _createdAt,
    'semanticMarker': BeaconRoomSemanticMarker.baton,
    'authorHasPicture': false,
    'authorPicHeight': 0,
    'authorPicWidth': 0,
    'authorBlurHash': '',
    'authorImageId': '',
    'batonDataJson': jsonEncode({
      'id': 'ladder-ask',
      'status': 'collecting',
      'viewerRole': 'candidate',
      'myResponse': 'waiting',
      'partnerInvites': <Object>[],
    }),
    'attachmentsJson': '[]',
    'mentions': <String>[],
    'mentionSpansJson': '[]',
    'replyToHasAttachments': false,
  };

  Map<String, dynamic> _count(int count) => {
    '__typename': 'beacon_help_offer_aggregate',
    'aggregate': {
      '__typename': 'beacon_help_offer_aggregate_fields',
      'count': count,
    },
  };

  Future<Map<String, dynamic>> respond(WireSent request) async {
    switch (request.operationName) {
      case _requestRead:
        return {
          '__typename': 'query_root',
          'blocked_request_author': <Object>[],
          'beacon_by_pk': {
            '__typename': 'beacon',
            'id': _requestId,
            'title': 'Move the library shelves',
            'description': '',
            'needs': '',
            'tags': '',
            'created_at': _createdAt,
            'updated_at': _updatedAt,
            'status': status.smallintValue,
            'kind': 0,
            'forward_policy': 1,
            'cover_source': 0,
            'viewer_can_forward': true,
            'is_discoverable': true,
            'can_read_content': true,
            'can_read_involvement': true,
            'can_read_admitted_helpers': true,
            'access_level':
                (asSteward
                        ? BeaconAccessLevel.member
                        : BeaconAccessLevel.author)
                    .value,
            'access_reasons':
                (asSteward
                        ? BeaconAccessReason.steward
                        : BeaconAccessReason.author)
                    .bit,
            'author': _authorProfile,
            'beacon_images': <Object>[],
            'post_draft_attachments': <Object>[],
            'active_help_offers': <Object>[],
            'participant_help_offers': <Object>[],
            'admitted_helpers': _helperRows,
            'help_offers_aggregate': _count(!hasOffer || baton ? 0 : 1),
            'unanswered_help_offers': _count(
              !hasOffer || !_pending || backup || baton ? 0 : 1,
            ),
            'admitted_helpers_aggregate': _count(_admitted ? 1 : 0),
          },
        };
      case 'BeaconAdmittedHelpersRoster':
        return {
          '__typename': 'query_root',
          'beacon_by_pk': {
            '__typename': 'beacon',
            'id': _requestId,
            'admitted_helpers': _helperRows,
          },
        };
      case 'MyHelpOffer':
        return {'__typename': 'query_root', 'myHelpOffer': null};
      case 'RoomMessageList' when baton:
        return {
          '__typename': 'query_root',
          'RoomMessageList': [_batonRow],
        };
      case _offersRead:
        return {
          '__typename': 'query_root',
          'helpOffersWithCoordination': [
            if (hasOffer && !baton)
              {
                '__typename': 'v2_HelpOfferWithCoordinationRow',
                'beaconId': _requestId,
                'userId': _offerer.id,
                'message': _offerMessage,
                'status': _declined ? 1 : 0,
                'createdAt': _createdAt,
                'updatedAt': _updatedAt,
                'roomAccess': _admitted ? RoomAccessBits.admitted : 0,
                'responseType': _pending
                    ? null
                    : (_admitted
                              ? CoordinationResponseType.useful
                              : CoordinationResponseType.notSuitable)
                          .index,
                'responseAuthorUserId': _pending ? null : viewer.id,
                'responseUpdatedAt': _pending ? null : _acceptedAt,
                'admissionAction': _pending
                    ? null
                    : (_admitted
                              ? HelpOfferAdmissionAction.accept
                              : HelpOfferAdmissionAction.decline)
                          .smallintValue,
                'lastDeclineReason': _declinedReason,
                'offerKind': backup ? TimelineHelpOffer.offerKindBackup : 0,
                if (asSteward && backup && status == BeaconStatus.enoughHelp)
                  'backupDecisionPending': _pending && !_keptOnStandby,
                'stakeState': 0,
                'isDirectAuthorForward': false,
                'user': {
                  '__typename': 'v2_user',
                  'id': _offerer.id,
                  'displayName': _offerer.displayName,
                  'description': '',
                  'trusts_viewer': false,
                  'is_mutual_friend': false,
                },
              },
          ],
        };
      case _attentionRead:
        return {
          '__typename': 'query_root',
          'myWorkAttention': [
            {
              '__typename': 'v2_MyWorkBeaconAttention',
              'beaconId': _requestId,
              'unseenCount': 0,
              'liveObligations': [
                if (!asSteward && backup && _pending && !_keptOnStandby)
                  {
                    '__typename': 'v2_AttentionReceipt',
                    'id': 'backup-offer-receipt',
                    'category': 'coordination',
                    'kind': 'helpOfferSubmitted',
                    'priority': 'normal',
                    'title': _offerer.displayName,
                    'body': _offerMessage,
                    'actionUrl': '/#/',
                    'createdAt': _createdAt,
                    'collapsedCount': 1,
                    'beaconId': _requestId,
                    'targetEntityId': _offerer.id,
                    'presentationKey': 'help_offer_submitted',
                    'presentationPayloadJson': '{}',
                    'requiresAction': true,
                    'surface': 'myWork',
                    'itemKind': 'receipt',
                  },
              ],
            },
          ],
        };
      case _keepStandbyOperation:
        final matches =
            request.variables['beaconId'] == _requestId &&
            request.variables['offerUserId'] == _offerer.id &&
            backup &&
            _pending;
        // Settle the receipt; the roster projects its decision state.
        if (matches) _keptOnStandby = true;
        return {
          '__typename': 'mutation_root',
          'beaconHelpOfferKeepStandby': matches,
        };
      case _acceptOperation:
        _admitted = true;
        return {
          '__typename': 'mutation_root',
          'acceptHelpOffer': {
            '__typename': 'v2_BeaconStatusResult',
            'beaconId': _requestId,
            'status': status.smallintValue,
            'statusChangedAt': _acceptedAt,
          },
        };
      case _declineOperation:
        await declineGate?.future;
        _declinedReason = request.variables['reason'] as String;
        return {
          '__typename': 'mutation_root',
          'declineHelpOffer': {
            '__typename': 'v2_BeaconStatusResult',
            'beaconId': _requestId,
            'status': status.smallintValue,
            'statusChangedAt': _acceptedAt,
          },
        };
      case 'MarkBeaconPeopleSeen':
        return {
          '__typename': 'mutation_root',
          'MarkBeaconPeopleSeen': {
            '__typename': 'v2_BeaconPeopleSeenResult',
            'beaconId': _requestId,
            'seenAt': _acceptedAt,
          },
        };
      default:
        throw StateError('Unexpected operation: ${request.operationName}');
    }
  }
}

Future<void> pumpUntilRequestWireReady(
  WidgetTester tester,
  bool Function() ready, {
  required String reason,
}) async {
  for (var i = 0; i < 80 && !ready(); i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(ready(), isTrue, reason: reason);
  await tester.pump();
}

/// Keep the fixture's unrelated room services inert; messages come through
/// the same Ferry query and mapping as a real Discussion open.
class _WireMessageRoomRepository extends FakeBeaconThreadsRepository {
  _WireMessageRoomRepository({required super.userId, required this.wire});
  final BeaconThreadsRepository wire;

  @override
  Future<List<RoomMessage>> fetchMessages({
    required String beaconId,
    String? beforeIso,
    String? threadItemId,
  }) => wire.fetchMessages(
    beaconId: beaconId,
    beforeIso: beforeIso,
    threadItemId: threadItemId,
  );
}

class _RequestWireFacts extends FakeBeaconViewFactCardRepository {
  _RequestWireFacts(this.repository);

  final BeaconFactCardRepository repository;

  @override
  Future<List<BeaconFactCard>> list({required String beaconId}) =>
      repository.list(beaconId: beaconId);
}

Future<void> withRequestOfferWire(
  WidgetTester tester,
  RequestOfferWire wire,
  Future<void> Function(BeaconViewCubit cubit, FakeUiEffectPort effects)
  check, {
  bool readFactsFromWire = false,
  RoomMessage? discussionMessage,
  void Function(TestRealtimeSyncPort)? discussionOnOpen,
  Locale locale = const Locale('en'),
  Size size = kBeaconViewHarnessCompact,
  Brightness brightness = Brightness.light,
  TextScaler textScaler = TextScaler.noScaling,
}) => withRemoteWire(
  const {},
  wire.sent,
  (remote) async {
    final realtime = buildTestRealtimeSync();
    final beacons = BeaconRepository(remote, realtime.port);
    final room = FakeBeaconViewRoomRepository(
      participants: [
        if (wire.asSteward)
          BeaconParticipant(
            id: 'steward-participant',
            beaconId: _requestId,
            userId: wire.viewer.id,
            userTitle: wire.viewer.displayName,
            role: BeaconParticipantRoleBits.steward,
            status: 0,
            roomAccess: RoomAccessBits.admitted,
            createdAt: DateTime.parse(_createdAt),
            updatedAt: DateTime.parse(_createdAt),
          ),
      ],
    );
    discussionOnOpen?.call(realtime.port);
    final discussionRepo = wire.baton || discussionOnOpen != null
        ? BeaconThreadsRepository(remote, realtime.port)
        : null;
    final attention = buildAttentionCase(
      repository: AttentionRepository(remote),
      realtimeSyncCase: realtime.case_,
    );
    final effects = FakeUiEffectPort();
    final cubit = BeaconViewCubit(
      id: _requestId,
      myProfile: wire.viewer,
      beaconViewCase: buildTestBeaconViewCase(
        beaconRepo: beacons,
        factCardsRepo: readFactsFromWire
            ? _RequestWireFacts(BeaconFactCardRepository(remote))
            : null,
        coordinationRepo: CoordinationRepository(remote),
        roomRepo: room,
        realtimeSyncCase: realtime.case_,
        attentionCase: attention,
      ),
      effects: effects,
    );
    // Close the wire-backed cubit outside the widget test’s fake clock.
    addTearDown(() async {
      await cubit.close();
      await attention.dispose();
      await beacons.dispose();
      await room.dispose();
      await discussionRepo?.dispose();
      await realtime.port.dispose();
    });
    BeaconViewHarness? mounted;
    try {
      await pumpUntilRequestWireReady(
        tester,
        () => cubit.state.beaconContextLoaded,
        reason: 'The Request and unrelated context reads must succeed',
      );
      expect(cubit.state.beacon.id, _requestId);
      expect(cubit.state.beacon.status, wire.status);
      expect(wire.requestsFor(_offersRead), isNotEmpty);
      final host = discussionMessage == null && discussionRepo == null
          ? beaconViewHarnessHost(beaconId: _requestId)
          : ThreadHostCubit(
              beaconId: _requestId,
              roomCubitFactory:
                  ({
                    required beaconId,
                    threadItemId,
                    initialUnreadAnchorAt,
                    capabilities = const RoomCapabilities.request(),
                  }) => RoomCubit(
                    beaconId: beaconId,
                    threadItemId: threadItemId,
                    initialUnreadAnchorAt: initialUnreadAnchorAt,
                    capabilities: capabilities,
                    beaconRoomCase: roomCubitMakeCase(
                      discussionOnOpen != null
                          ? discussionRepo!
                          : discussionRepo != null
                          ? _WireMessageRoomRepository(
                              userId: wire.viewer.id,
                              wire: discussionRepo,
                            )
                          : (FakeBeaconThreadsRepository(userId: wire.viewer.id)
                              ..messages = [discussionMessage!]),
                      realtimeSyncCase: realtime.case_,
                    ),
                    coordinationItemRoomSync: CoordinationItemRoomSync(),
                    presenceRepository: roomCubitFakePresenceRepository(),
                  ),
            );
      mounted = await pumpBeaconViewHarness(
        tester,
        size: size,
        locale: locale,
        brightness: brightness,
        textScaler: textScaler,
        beaconState: cubit.state,
        beaconViewCubit: cubit,
        threadsState: beaconViewHarnessThreadsState(authorId: wire.viewer.id),
        host: host,
        roomRepo: discussionOnOpen == null ? null : discussionRepo,
        viewTab: discussionOnOpen == null ? null : kBeaconViewTabThreads,
        useViewInsets: discussionOnOpen != null,
        uiEffects: effects,
        appBuilder: (_, child) => BlocProvider<PresenceCubit>.value(
          value: RoomBodyHarnessPresenceCubit(),
          child: UiEffectHandler(effects: effects, child: child!),
        ),
      );
      await tester.pumpAndSettle();
      if (discussionOnOpen != null) {
        await pumpUntilRequestWireReady(tester, () {
          final state = host.roomCubit?.state;
          expect(
            state?.loadError,
            isNull,
            reason: 'Loading the photo Discussion',
          );
          return state?.firstLoadDone ?? false;
        }, reason: 'First snapshot of the photo Discussion');
      }
      await check(cubit, effects);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      // A real decision schedules a coalesced refresh separate from the
      // foreground read. Drain it before the widget-test timer invariant.
      await tester.pump(BurstCoalescer.window);
      if (mounted != null) {
        await mounted.host.close();
        await mounted.threadsCubit.close();
      }
    }
  },
  useSeedAuth: discussionOnOpen != null,
  errorFor: wire.errorFor,
  responseFor: wire.respond,
);

Finder get _accept =>
    overviewButton(_l10n.helpOfferAdmissionAccept, enabled: true);

Finder get _decline =>
    overviewButton(_l10n.helpOfferAdmissionDecline, enabled: true);

Finder _displayedOfferer(Profile offerer) => find.descendant(
  of: overviewOffer,
  matching: find.text(offerer.displayName, findRichText: true),
);

Finder _keepStandby(L10n l10n, {bool? enabled = true}) =>
    overviewButton(l10n.helpOfferKeepStandby, enabled: enabled);

Future<void> _keepDisplayedBackup(
  WidgetTester tester,
  RequestOfferWire wire,
  BeaconViewCubit cubit,
  Profile offerer, {
  required L10n l10n,
}) async {
  final keep = _keepStandby(l10n);
  expect(_displayedOfferer(offerer), findsOneWidget);
  expect(keep, findsOneWidget);
  final sentBefore = wire.sent.length;
  await tester.ensureVisible(keep);
  await tester.tap(keep);
  await pumpUntilRequestWireReady(
    tester,
    () =>
        wire.sent
            .skip(sentBefore)
            .any((call) => call.operationName == _offersRead) &&
        cubit.state.offerDecisionInFlight == null,
    reason: 'Keeping a backup should finish with a fresh offers read',
  );
  await tester.pumpAndSettle();
  final calls = wire.sent.skip(sentBefore).toList();
  expect(
    calls
        .where((call) => call.operationName == _keepStandbyOperation)
        .map(
          (call) => call.variables,
        ),
    [
      {'beaconId': _requestId, 'offerUserId': offerer.id},
    ],
  );
  final mutationIndex = calls.indexWhere(
    (call) => call.operationName == _keepStandbyOperation,
  );
  expect(
    calls.skip(mutationIndex + 1).map((call) => call.operationName),
    contains(_offersRead),
  );
  expect(cubit.state.offersLoad, BeaconContextPhase.loaded);
}

Finder get _requestRetry => find.descendant(
  of: find.byType(BeaconViewScreen),
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is Text && const {'Retry', 'Try again'}.contains(widget.data),
  ),
);

Future<void> _submitDecline(WidgetTester tester, RequestOfferWire wire) async {
  expect(overviewText(_offerer.displayName), findsOneWidget);
  expect(
    _decline,
    findsOneWidget,
    reason: 'Decline must be available on Overview',
  );
  await tester.ensureVisible(_decline);
  await tester.tap(_decline);
  await tester.pumpAndSettle();
  expect(wire.requestsFor(_declineOperation), isEmpty);
  expect(find.text(_l10n.helpOfferDeclineDialogTitle), findsOneWidget);
  await tester.enterText(
    find.byKey(TestIds.key(TestIds.admissionReasonInput)),
    _declineReason,
  );
  await tester.pump();
  await tester.tap(find.byKey(TestIds.key(TestIds.admissionReasonSubmit)));
}

const _declineVariables = {
  'beaconId': _requestId,
  'offerUserId': 'Uofferer00001',
  'reason': _declineReason,
};

Future<void> _waitForDeclinedRead(
  WidgetTester tester,
  BeaconViewCubit cubit,
) => pumpUntilRequestWireReady(
  tester,
  () => cubit.state.helpOffers.any(
    (offer) =>
        offer.user.id == _offerer.id &&
        offer.isWithdrawn &&
        offer.lastDeclineReason == _declineReason &&
        offer.updatedAt == DateTime.parse(_acceptedAt),
  ),
  reason:
      'A new server read should show the offer declined with the submitted reason',
);

// A tonal button has the same widget type as a filled primary action.
void _expectPrimaryAction(WidgetTester tester, Finder surface, String label) {
  final buttons = inside(surface, find.bySubtype<FilledButton>());
  final primary = tester.elementList(buttons).where((element) {
    final button = element.widget;
    if (button is! FilledButton || !button.enabled) return false;
    const tonal = FilledButton.tonal(onPressed: null, child: SizedBox());
    return filledButtonEmphasis(button, element) !=
        filledButtonEmphasis(tonal, element);
  });
  expect(primary, hasLength(1));
  expect(
    inside(find.byWidget(primary.single.widget), find.text(label)),
    findsOneWidget,
  );
}

void _expectTonalAction(WidgetTester tester, Finder surface, String label) {
  final button = find.descendant(
    of: surface,
    matching: find.widgetWithText(FilledButton, label),
  );
  expect(button, findsOneWidget);
  const tonal = FilledButton.tonal(onPressed: null, child: SizedBox());
  expect(
    filledButtonEmphasis(
      tester.widget<FilledButton>(button),
      tester.element(button),
    ),
    filledButtonEmphasis(tonal, tester.element(button)),
  );
}

void main() {
  group('Request structural sweep', () {
    setUpAll(loadBundledBodyFont);
    for (final (size, locale, scale, split) in [
      (kBeaconViewHarnessCompact, const Locale('en'), 1.0, false),
      (const Size(1440, 900), const Locale('en'), 1.0, true),
      (kPhoneSurface, const Locale('ru'), 1.3, false),
    ]) {
      for (final brightness in Brightness.values) {
        for (final pending in [true, false]) {
          testWidgets(
            '${size.width.toInt()}px ${locale.languageCode} '
            '${brightness.name}: ${pending ? 'pending offer and People' : 'open without offers'}',
            (tester) async {
              tester.view
                ..devicePixelRatio = 1
                ..physicalSize = size;
              addTearDown(tester.view.reset);
              final l10n = lookupL10n(locale);
              await withRequestOfferWire(
                tester,
                RequestOfferWire(hasOffer: pending),
                (cubit, _) async {
                  expect(cubit.state.helpOffers, hasLength(pending ? 1 : 0));
                  expect(tester.takeException(), isNull);
                  // Beside the split only the offer cue is left for the header.
                  expect(
                    requestDetailHeader,
                    split && !pending ? findsNothing : findsOneWidget,
                  );
                  expect(requestStatusPill.hitTestable(), findsOneWidget);
                  expectRequestTabs(split: split);
                  final overview = find.byType(BeaconNowSurface);
                  final label = pending
                      ? l10n.helpOfferAdmissionAccept
                      : l10n.labelForward;
                  final action = overviewButton(label, enabled: true);
                  if (action.evaluate().isEmpty) {
                    await tester.scrollUntilVisible(
                      action,
                      120,
                      scrollable: inside(
                        overview,
                        find.byType(Scrollable),
                      ).first,
                    );
                    await tester.pumpAndSettle();
                  }
                  if (pending) {
                    _expectPrimaryAction(tester, overview, label);
                  } else {
                    _expectTonalAction(tester, overview, label);
                  }
                  expect(tester.takeException(), isNull);
                  if (!pending) return;

                  await tester.tap(
                    find.byKey(TestIds.key(TestIds.beaconTabPeople)),
                  );
                  await tester.pumpAndSettle();
                  final people = find.byType(BeaconPeopleTabBody);
                  expect(people, findsOneWidget);
                  // The header lives in Overview only.
                  expect(requestDetailHeader, findsNothing);
                  expectRequestTabs(split: split);
                  expect(
                    inside(people, find.byType(HelpOfferTile)),
                    findsOneWidget,
                  );
                  _expectPrimaryAction(
                    tester,
                    people,
                    l10n.helpOfferAdmissionAccept,
                  );
                  expect(tester.takeException(), isNull);
                },
                size: size,
                locale: locale,
                brightness: brightness,
                textScaler: TextScaler.linear(scale),
              );
            },
          );
        }
      }
    }
  });

  tearDown(unregisterBeaconViewHarnessGetIt);

  testWidgets(
    'Unavailable backup attention leaves Discussion usable and the offerer visible on Overview',
    (tester) async {
      final wire = RequestOfferWire(backup: true)..failAttentionRead = true;
      const message = 'The supplies are ready for pickup.';
      await withRequestOfferWire(
        tester,
        wire,
        (cubit, _) async {
          expect(cubit.state.isBeaconMine, isTrue);
          expect(wire.requestsFor(_attentionRead), isNotEmpty);
          expect(cubit.state.load, isA<BeaconViewReady>());
          expect(tester.takeException(), isNull);
          expect(cubit.state.pendingBackupOfferers, anyOf(isNull, isEmpty));

          await tester.tap(find.byKey(TestIds.key(TestIds.beaconTabRoom)));
          await tester.pumpAndSettle(
            const Duration(milliseconds: 50),
            EnginePhase.sendSemanticsUpdate,
            const Duration(seconds: 5),
          );
          final discussion = find.byType(BeaconRoomSurface);
          expect(discussion, findsOneWidget);
          final messageList = find.descendant(
            of: discussion,
            matching: find.byType(ListView),
          );
          expect(messageList, findsOneWidget);
          expect(
            find.descendant(
              of: messageList,
              matching: find.textContaining(message, findRichText: true),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: discussion,
              matching: find.byKey(TestIds.key(TestIds.roomMessageInput)),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: discussion,
              matching: find.byType(CircularProgressIndicator),
            ),
            findsNothing,
          );
          expect(tester.takeException(), isNull);

          await tester.tap(find.byKey(TestIds.key(TestIds.beaconTabNow)));
          await tester.pumpAndSettle();
          expect(overviewText(_offerer.displayName), findsOneWidget);
          expect(
            cubit.state.helpOffers.map((offer) => offer.user.id),
            contains(_offerer.id),
          );
        },
        discussionMessage: RoomMessage(
          id: 'existing-discussion-message',
          beaconId: _requestId,
          authorId: _author.id,
          author: _author,
          body: message,
          createdAt: DateTime.parse(_createdAt),
        ),
      );
    },
  );

  testWidgets(
    'Retry restores backup attention without treating the loaded offer roster as failed',
    (tester) async {
      final wire = RequestOfferWire(backup: true)..failAttentionRead = true;
      await withRequestOfferWire(tester, wire, (cubit, _) async {
        expect(_requestRetry, findsOneWidget);
        expect(
          cubit.state.offersLoad,
          BeaconContextPhase.loaded,
          reason:
              'Retry is for backup attention, not for the successful roster read',
        );
        final attentionReads = wire.requestsFor(_attentionRead).length;
        wire.failAttentionRead = false;
        await tester.ensureVisible(_requestRetry);
        await tester.tap(_requestRetry);
        await pumpUntilRequestWireReady(
          tester,
          () =>
              cubit.state.pendingBackupOfferers?.contains(_offerer.id) ?? false,
          reason: 'Retry should reload the pending backup marking',
        );
        await tester.pumpAndSettle();
        expect(
          wire.requestsFor(_attentionRead).length,
          greaterThan(attentionReads),
        );
        expect(_requestRetry, findsNothing);
      });
    },
  );

  testWidgets(
    'a failed first offers read shows Retry and recovers after a new Request read',
    (
      tester,
    ) async {
      final wire = RequestOfferWire()..failOffersRead = true;
      await withRequestOfferWire(tester, wire, (cubit, _) async {
        expect(cubit.state.offersLoad, BeaconContextPhase.failed);
        expect(overviewText(_offerer.displayName), findsNothing);
        expect(overviewOfferCount, findsNothing);
        expect(overviewMoreOffers, findsNothing);
        expect(overviewButton(_l10n.helpOfferAdmissionAccept), findsNothing);
        expect(overviewButton(_l10n.helpOfferAdmissionDecline), findsNothing);
        final retry = inOverview(
          find.byWidgetPredicate(
            (widget) =>
                widget is Text &&
                const {'Retry', 'Try again'}.contains(widget.data),
          ),
        );
        expect(retry, findsOneWidget);

        final requestReads = wire.requestsFor(_requestRead).length;
        final offerReads = wire.requestsFor(_offersRead).length;
        wire.failOffersRead = false;
        await tester.ensureVisible(retry);
        await tester.tap(retry);
        await pumpUntilRequestWireReady(
          tester,
          () => cubit.state.offersLoad == BeaconContextPhase.loaded,
          reason: 'Retry should reload offers',
        );
        await tester.pumpAndSettle();
        expect(
          wire.requestsFor(_requestRead).length,
          greaterThan(requestReads),
        );
        expect(wire.requestsFor(_offersRead).length, greaterThan(offerReads));
        expect(retry, findsNothing);
        expect(overviewText(_offerer.displayName), findsOneWidget);
        expect(overviewOfferEyebrow(1), findsOneWidget);
        expect(_accept, findsOneWidget);
      });
    },
  );

  testWidgets('a failed refresh keeps the last loaded offer and its count', (
    tester,
  ) async {
    final wire = RequestOfferWire();
    await withRequestOfferWire(tester, wire, (cubit, _) async {
      expect(cubit.state.offersLoad, BeaconContextPhase.loaded);
      expect(cubit.state.helpOffers.single.user.id, _offerer.id);
      final reads = wire.requestsFor(_offersRead).length;
      wire.failOffersRead = true;
      final refresh = cubit.refreshAfterClosureReview();
      await pumpUntilRequestWireReady(
        tester,
        () => cubit.state.offersLoad == BeaconContextPhase.lastGood,
        reason: 'The refresh should reach the failed offers read',
      );
      await refresh;
      expect(wire.requestsFor(_offersRead).length, greaterThan(reads));
      expect(overviewText(_offerer.displayName), findsOneWidget);
      expect(overviewText(_offerMessage), findsOneWidget);
      expect(overviewOfferEyebrow(1), findsOneWidget);
      expect(overviewOfferEyebrow(0), findsNothing);
    });
  });

  for (final (label, status, asSteward) in [
    ('Open as the author', BeaconStatus.open, false),
    ('Needs more help as the author', BeaconStatus.needsMoreHelp, false),
    ('Open as a non-author steward', BeaconStatus.open, true),
  ]) {
    testWidgets(
      '$label: Accept on a pending backup admits the helper through the regular operation',
      (
        tester,
      ) async {
        final wire = RequestOfferWire(
          status: status,
          backup: true,
          asSteward: asSteward,
        );
        await withRequestOfferWire(tester, wire, (cubit, effects) async {
          expect(cubit.state.isBeaconMine, !asSteward);
          expect(cubit.state.isSteward, asSteward);
          expect(cubit.state.offersLoad, BeaconContextPhase.loaded);
          final pending = cubit.state.helpOffers.single;
          expect(pending.user.id, _offerer.id);
          expect(pending.isBackup, isTrue);
          expect(pending.roomAccess, isNot(RoomAccessBits.admitted));
          expect(pending.isWithdrawn, isFalse);
          expect(pending.coordinationResponse, isNull);
          if (!asSteward) {
            expect(cubit.state.pendingBackupOfferers, contains(_offerer.id));
            expect(_requestRetry, findsNothing);
          }
          expect(wire.requestsFor(_acceptOperation), isEmpty);
          expect(
            _accept,
            findsOneWidget,
            reason: 'Eligible backups can be accepted on Overview',
          );
          expect(_decline, findsOneWidget);
          await tester.ensureVisible(_accept);
          await tester.tap(_accept);
          await pumpUntilRequestWireReady(
            tester,
            () => cubit.state.helpOffers.any(
              (offer) =>
                  offer.user.id == _offerer.id &&
                  offer.updatedAt == DateTime.parse(_acceptedAt),
            ),
            reason:
                'The follow-up read should return the accepted offer from the server',
          );
          await tester.pumpAndSettle();
          expect(
            wire.requestsFor(_acceptOperation).map((call) => call.variables),
            [
              {'beaconId': _requestId, 'offerUserId': _offerer.id},
            ],
          );
          final mutationIndex = wire.sent.indexWhere(
            (call) => call.operationName == _acceptOperation,
          );
          expect(
            wire.sent.skip(mutationIndex + 1).map((call) => call.operationName),
            contains(_offersRead),
          );
          final messages = effects.emitted
              .whereType<ShowMessage>()
              .map((effect) => effect.message)
              .whereType<HelpOfferAcceptedMessage>();
          expect(messages, [
            isA<HelpOfferAcceptedMessage>().having(
              (message) => message.name,
              'admitted helper',
              _offerer.displayName,
            ),
          ]);
          expect(
            find.descendant(
              of: find.byType(SnackBar),
              matching: find.text(
                '${_offerer.displayName} admitted to the discussion',
                findRichText: true,
              ),
            ),
            findsOneWidget,
          );
          await tester.tap(find.byKey(TestIds.key(TestIds.beaconTabPeople)));
          await tester.pumpAndSettle();
          final people = find.byType(BeaconPeopleTabBody);
          expect(people, findsOneWidget);
          final activeHelpers = find.descendant(
            of: people,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is AccordionExpansionTile &&
                  widget.id == BeaconPeopleAccordionSection.activeHelpers,
            ),
          );
          final helperTile = find.descendant(
            of: activeHelpers,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is HelpOfferTile &&
                  widget.helpOffer.user.id == _offerer.id &&
                  widget.helpOffer.roomAccess == RoomAccessBits.admitted,
            ),
          );
          expect(helperTile, findsOneWidget);
          expect(
            find.descendant(
              of: helperTile,
              matching: find.text(_offerer.displayName, findRichText: true),
            ),
            findsOneWidget,
          );
        });
      },
    );
  }

  group('Enough help and standby', () {
    testWidgets(
      'a steward can keep an unanswered backup without withdrawing it',
      (tester) async {
        const locale = Locale('ru');
        final l10n = lookupL10n(locale);
        final wire = RequestOfferWire(
          status: BeaconStatus.enoughHelp,
          backup: true,
          asSteward: true,
        );
        await usePhoneSurface(tester);
        await withRequestOfferWire(
          tester,
          wire,
          (cubit, _) async {
            expect(cubit.state.isSteward, isTrue);
            expect(cubit.state.isBeaconMine, isFalse);
            expect(_keepStandby(l10n), findsOneWidget);
            expect(
              overviewButton(l10n.helpOfferAdmissionDecline, enabled: true),
              findsOneWidget,
            );
            expect(
              overviewButton(l10n.helpOfferAdmissionAccept, enabled: true),
              findsNothing,
            );
            expect(tester.takeException(), isNull);
            await _keepDisplayedBackup(
              tester,
              wire,
              cubit,
              _offerer,
              l10n: l10n,
            );

            final kept = cubit.state.helpOffers.singleWhere(
              (offer) => offer.user.id == _offerer.id,
            );
            expect(kept.isBackup, isTrue);
            expect(kept.isWithdrawn, isFalse);
            expect(kept.coordinationResponse, isNull);
            expect(kept.roomAccess, isNot(RoomAccessBits.admitted));
            expect(tester.takeException(), isNull);
          },
          locale: locale,
          size: kPhoneSurface,
        );
      },
    );

    testWidgets(
      'an author stops seeing the decision once the receipt is settled',
      (
        tester,
      ) async {
        final wire = RequestOfferWire(
          status: BeaconStatus.enoughHelp,
          backup: true,
        );
        await withRequestOfferWire(tester, wire, (cubit, _) async {
          expect(cubit.state.isBeaconMine, isTrue);
          expect(cubit.state.pendingBackupOfferers, contains(_offerer.id));
          expect(_keepStandby(_l10n), findsOneWidget);
          final attentionReadsBefore = wire.requestsFor(_attentionRead).length;
          await _keepDisplayedBackup(
            tester,
            wire,
            cubit,
            _offerer,
            l10n: _l10n,
          );
          expect(
            wire.requestsFor(_attentionRead).length,
            greaterThan(attentionReadsBefore),
          );
          final kept = cubit.state.helpOffers.singleWhere(
            (offer) => offer.user.id == _offerer.id,
          );
          expect(cubit.state.primaryHelpOfferDecision(kept), isNull);
          expect(cubit.state.pendingBackupOfferers, isEmpty);
          expect(_keepStandby(_l10n, enabled: null), findsNothing);
        });
      },
    );
  });

  testWidgets('Decline on Overview sends the displayed offer and its reason', (
    tester,
  ) async {
    final wire = RequestOfferWire();
    await withRequestOfferWire(tester, wire, (cubit, _) async {
      expect(cubit.state.helpOffers.single.user.id, _offerer.id);
      await _submitDecline(tester, wire);
      await _waitForDeclinedRead(tester, cubit);
      expect(
        wire.requestsFor(_declineOperation).map((call) => call.variables),
        [
          _declineVariables,
        ],
      );
      expect(wire.requestsFor(_acceptOperation), isEmpty);
    });
  });

  testWidgets(
    'a failed Decline offers Retry for the same offer and reason and locks both decisions',
    (tester) async {
      final gate = Completer<void>();
      final wire = RequestOfferWire(failFirstDecline: true, declineGate: gate);
      await withRequestOfferWire(tester, wire, (cubit, _) async {
        try {
          await _submitDecline(tester, wire);
          final snackBar = find.byType(SnackBar);
          final retry = find.descendant(
            of: snackBar,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is SnackBarAction &&
                  const {
                    'retry',
                    'try again',
                  }.contains(widget.label.toLowerCase()),
            ),
          );
          await pumpUntilRequestWireReady(
            tester,
            () => retry.evaluate().isNotEmpty,
            reason: 'The first server refusal must show a snackbar with Retry',
          );
          await tester.pumpAndSettle();
          expect(snackBar, findsOneWidget);
          expect(retry, findsOneWidget);
          expect(
            wire.requestsFor(_declineOperation).map((call) => call.variables),
            [
              _declineVariables,
            ],
          );
          await tester.tap(retry);
          await pumpUntilRequestWireReady(
            tester,
            () => wire.requestsFor(_declineOperation).length >= 2,
            reason:
                'Retry must resend the decision without asking for the reason again',
          );
          expect(
            wire.requestsFor(_declineOperation).map((call) => call.variables),
            [
              _declineVariables,
              _declineVariables,
            ],
          );
          expect(
            overviewButton(_l10n.helpOfferAdmissionAccept, enabled: false),
            findsOneWidget,
          );
          expect(
            overviewButton(_l10n.helpOfferAdmissionDecline, enabled: false),
            findsOneWidget,
          );
          expect(_accept, findsNothing);
          expect(_decline, findsNothing);
        } finally {
          gate.complete();
        }
        await _waitForDeclinedRead(tester, cubit);
        expect(wire.requestsFor(_acceptOperation), isEmpty);
      });
    },
  );
}
