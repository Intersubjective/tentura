import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/util/burst_coalescer.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_tab_body.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'beacon_view_case_test_support.dart';
import 'beacon_view_screen_harness.dart';
import 'request_offer_attention_panel_finders.dart';

const _requestId = 'BofferPanel01';
const _en = Locale('en');
const _ru = Locale('ru');
const _admissionNote = "Accepting adds them to this Request's discussion";
const _admissionNoteRu = 'После принятия человек попадёт в обсуждение запроса';
const _helper = Profile(id: 'volunteer', displayName: 'Mila Chen');
const _message = 'I can bring a ladder.';
final _l10n = lookupL10n(_en);

TimelineHelpOffer _offer({
  Profile user = _helper,
  int minutesLater = 0,
  String message = _message,
}) {
  final time = kBeaconViewHarnessNow.add(Duration(minutes: minutesLater));
  return TimelineHelpOffer(
    user: user,
    message: message,
    createdAt: time,
    updatedAt: time,
  );
}

List<TimelineHelpOffer> _threeOffers(TimelineHelpOffer oldest) => [
  _offer(
    user: const Profile(id: 'recent', displayName: 'Luka'),
    minutesLater: 20,
  ),
  oldest,
  _offer(
    user: const Profile(id: 'middle', displayName: 'Sofía'),
    minutesLater: 10,
  ),
];

BeaconViewState _authorWithOffers(List<TimelineHelpOffer> offers) =>
    beaconViewHarnessAuthorState(beaconId: _requestId).copyWith(
      helpOffers: offers,
      offersRead: offers.isEmpty
          ? BeaconContextSlice.loadedEmpty
          : BeaconContextSlice.loaded,
      membershipRead: BeaconContextSlice.loaded,
      forwardsLoad: ForwardsLoad.loaded,
    );

Future<BeaconViewHarness> _pumpOverview(
  WidgetTester tester,
  BeaconViewState state, {
  BeaconViewCubit? cubit,
  FakeUiEffectPort? effects,
  Size size = kBeaconViewHarnessCompact,
  Brightness brightness = Brightness.light,
  Locale locale = _en,
  TextScaler textScaler = TextScaler.noScaling,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final harness = await pumpBeaconViewHarness(
    tester,
    size: size,
    beaconState: state,
    beaconViewCubit: cubit,
    threadsState: beaconViewHarnessThreadsState(authorId: state.myProfile.id),
    host: beaconViewHarnessHost(beaconId: state.beacon.id),
    brightness: brightness,
    locale: locale,
    textScaler: textScaler,
    uiEffects: effects,
    appBuilder: effects == null
        ? null
        : (_, child) => UiEffectHandler(effects: effects, child: child!),
  );
  addTearDown(harness.threadsCubit.close);
  if (cubit == null) addTearDown(harness.beaconViewCubit.close);
  return harness;
}

class _DecisionRepository extends FakeBeaconViewCoordinationRepository {
  _DecisionRepository({
    this.failFirst = false,
    this.acceptGate,
    bool backup = false,
  }) : super(
         rows: [
           (
             beaconId: _requestId,
             userId: _helper.id,
             user: _helper,
             message: _message,
             helpType: null,
             roleLabel: null,
             status: 0,
             withdrawReason: null,
             createdAt: kBeaconViewHarnessNow,
             updatedAt: kBeaconViewHarnessNow,
             editedAt: null,
             responseType: null,
             responseUpdatedAt: null,
             responseAuthorUserId: null,
             roomAccess: null,
             admissionAction: null,
             lastDeclineReason: null,
             lastRemoveReason: null,
             stakeState: 0,
             offerKind: backup ? TimelineHelpOffer.offerKindBackup : 0,
             isDirectAuthorForward: false,
             authorSeenAt: null,
             backupDecisionPending: null,
           ),
         ],
       );

  final bool failFirst;
  final Completer<void>? acceptGate;

  @override
  Future<({BeaconStatus status, DateTime? updatedAt})> acceptHelpOffer({
    required String beaconId,
    required String offerUserId,
  }) async {
    final result = await super.acceptHelpOffer(
      beaconId: beaconId,
      offerUserId: offerUserId,
    );
    if (failFirst && acceptHelpOfferCalls.length == 1) {
      throw StateError('The server could not save the decision');
    }
    await acceptGate?.future;
    return result;
  }
}

class _LiveRequestCubit extends BeaconViewCubit {
  _LiveRequestCubit({
    required super.id,
    required super.myProfile,
    required super.beaconViewCase,
    required super.effects,
  });

  // Delivers an updated Request context without having to bring up realtime.
  void receiveContext(BeaconViewState context) => emit(context);
}

Future<_LiveRequestCubit> _pumpOverviewWithDecisions(
  WidgetTester tester,
  _DecisionRepository decisions, {
  BeaconViewState? initialState,
}) async {
  final state = initialState ?? _authorWithOffers([]);
  final beacons = TrackingBeaconRepository()
    ..fetchByIdHandler = (_) async => state.beacon;
  final room = FakeBeaconViewRoomRepository(
    participants: state.roomParticipants,
  );
  final effects = FakeUiEffectPort();
  final cubit = _LiveRequestCubit(
    id: state.beacon.id,
    myProfile: state.myProfile,
    beaconViewCase: buildTestBeaconViewCase(
      beaconRepo: beacons,
      coordinationRepo: decisions,
      roomRepo: room,
    ),
    effects: effects,
  );
  addTearDown(beacons.dispose);
  addTearDown(room.dispose);
  addTearDown(cubit.close);
  await _pumpOverview(
    tester,
    state,
    cubit: cubit,
    effects: effects,
    size: const Size(390, 950),
  );
  await tester.pumpAndSettle();
  expect(cubit.state.beacon.id, state.beacon.id);
  expect(cubit.state.myProfile.id, state.myProfile.id);
  expect(cubit.state.offersLoad, BeaconContextPhase.loaded);
  expect(cubit.state.helpOffers.single.user.id, _helper.id);
  return cubit;
}

Finder _accept({bool? enabled}) =>
    overviewButton(_l10n.helpOfferAdmissionAccept, enabled: enabled);

Finder _decline({bool? enabled}) =>
    overviewButton(_l10n.helpOfferAdmissionDecline, enabled: enabled);

Future<void> _tapAccept(WidgetTester tester) async {
  final accept = _accept(enabled: true);
  expect(
    accept,
    findsOneWidget,
    reason: 'Accept should be available on Overview',
  );
  await tester.ensureVisible(accept);
  await tester.tap(accept);
  await tester.pump();
}

void _expectDecisionInFlight() {
  expect(_accept(enabled: false), findsOneWidget);
  expect(_decline(enabled: false), findsOneWidget);
}

void main() {
  setUpAll(loadBundledBodyFont);
  tearDown(unregisterBeaconViewHarnessGetIt);

  testWidgets('one pending offer can be reviewed and answered on Overview', (
    tester,
  ) async {
    await _pumpOverview(tester, _authorWithOffers([_offer()]));
    await tester.pumpAndSettle();

    expect(overviewText(_helper.displayName), findsOneWidget);
    expect(overviewText(_message), findsOneWidget);
    expect(overviewOfferEyebrow(1), findsOneWidget);
    expect(overviewText(_admissionNote), findsOneWidget);
    expect(_accept(enabled: true), findsOneWidget);
    expect(_decline(enabled: true), findsOneWidget);
    expect(overviewMoreOffers, findsNothing);
    expect(
      find.text(_l10n.beaconPhaseCtaReviewOffers, findRichText: true),
      findsNothing,
    );
    expect(
      find.text(_l10n.beaconHudYouAuthorReview(1), findRichText: true),
      findsNothing,
    );

    // Reuse the offer tile on Overview, not a second offer-card widget.
    expect(overviewOffer, findsOneWidget);
    expect(
      tester.widget<HelpOfferTile>(overviewOffer).presentation,
      HelpOfferTilePresentation.attentionPanel,
      reason:
          'Use HelpOfferTilePresentation.attentionPanel, not the People tile presentation',
    );
    expect(
      find.descendant(
        of: overviewOffer,
        matching: find.text(_message, findRichText: true),
      ),
      findsOneWidget,
    );
  });

  for (final (label, order) in [
    ('first', [1, 0, 2]),
    ('middle', [0, 1, 2]),
    ('last', [2, 0, 1]),
  ]) {
    testWidgets(
      'the oldest offer is shown and Review all opens People when it arrives $label',
      (tester) async {
        // The oldest offer was edited most recently: sort by time offered,
        // not list position or last update.
        final fixture = _threeOffers(
          _offer().copyWith(
            updatedAt: kBeaconViewHarnessNow.add(const Duration(minutes: 25)),
          ),
        );
        final offers = [for (final index in order) fixture[index]];
        final byAge = [...offers]
          ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
        final oldest = byAge.first;
        await _pumpOverview(tester, _authorWithOffers(offers));
        await tester.pumpAndSettle();

        expect(overviewText(oldest.user.displayName), findsOneWidget);
        for (final newer in byAge.skip(1)) {
          expect(overviewText(newer.user.displayName), findsNothing);
        }
        expect(overviewOffer, findsOneWidget);
        final displayed = tester.widget<HelpOfferTile>(overviewOffer).helpOffer;
        expect(displayed.createdAt, oldest.createdAt);
        expect(displayed.user.id, oldest.user.id);
        expect(overviewOfferEyebrow(3), findsOneWidget);
        final reviewAll = overviewText('2 more · Review all');
        expect(reviewAll, findsOneWidget);
        await tester.ensureVisible(reviewAll);
        await tester.tap(reviewAll);
        await tester.pumpAndSettle();
        expect(find.byType(BeaconPeopleTabBody), findsOneWidget);
        expect(find.byType(BeaconNowSurface), findsNothing);
      },
    );
  }

  testWidgets(
    'an Accept in flight disables both decisions and ignores another tap',
    (
      tester,
    ) async {
      final gate = Completer<void>();
      final decisions = _DecisionRepository(acceptGate: gate);
      await _pumpOverviewWithDecisions(tester, decisions);
      try {
        await _tapAccept(tester);
        expect(decisions.acceptHelpOfferCalls.map((call) => call.offerUserId), [
          _helper.id,
        ]);
        _expectDecisionInFlight();
        await tester.tap(_accept(enabled: false), warnIfMissed: false);
        await tester.tap(_decline(enabled: false), warnIfMissed: false);
        await tester.pump();
        expect(decisions.acceptHelpOfferCalls, hasLength(1));
        expect(decisions.declineHelpOfferCalls, isEmpty);
      } finally {
        gate.complete();
        await tester.pumpAndSettle();
        await tester.pump(BurstCoalescer.window);
      }
    },
  );

  testWidgets(
    'a failed Accept offers Retry for the same person and locks both decisions again',
    (
      tester,
    ) async {
      final gate = Completer<void>();
      final decisions = _DecisionRepository(failFirst: true, acceptGate: gate);
      await _pumpOverviewWithDecisions(tester, decisions);
      try {
        await _tapAccept(tester);
        await tester.pumpAndSettle();
        expect(decisions.acceptHelpOfferCalls, hasLength(1));
        final errorBar = find.byType(SnackBar);
        expect(
          errorBar,
          findsOneWidget,
          reason: 'The first Accept failure must show an error snackbar',
        );
        final retry = find.descendant(
          of: errorBar,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is SnackBarAction &&
                const {
                  'retry',
                  'try again',
                }.contains(widget.label.toLowerCase()),
          ),
        );
        expect(retry, findsOneWidget);
        await tester.tap(retry);
        await tester.pump();
        expect(decisions.acceptHelpOfferCalls, [
          for (var i = 0; i < 2; i++)
            (beaconId: _requestId, offerUserId: _helper.id),
        ]);
        _expectDecisionInFlight();
      } finally {
        gate.complete();
        await tester.pumpAndSettle();
        await tester.pump(BurstCoalescer.window);
      }
    },
  );

  testWidgets(
    'the offer in view is marked unavailable when it is withdrawn live',
    (
      tester,
    ) async {
      final offer = _offer();
      final state = _authorWithOffers([offer]);
      final screen = await _pumpOverview(tester, state);
      await tester.pumpAndSettle();
      harnessSetBeaconViewState(
        screen.beaconViewCubit,
        state.copyWith(helpOffers: [offer.copyWith(isWithdrawn: true)]),
      );
      await tester.pumpAndSettle();

      expect(overviewText('This offer was withdrawn'), findsOneWidget);
      expect(overviewText(_helper.displayName), findsOneWidget);
      expect(_accept(enabled: true), findsNothing);
      expect(_decline(enabled: true), findsNothing);
    },
  );

  for (final (label, status) in [
    ('closes', BeaconStatus.closed),
    ('enters final check', BeaconStatus.reviewOpen),
  ]) {
    testWidgets(
      'the displayed offer cannot be decided when the Request $label',
      (
        tester,
      ) async {
        final state = _authorWithOffers([_offer()]);
        final screen = await _pumpOverview(tester, state);
        await tester.pumpAndSettle();
        harnessSetBeaconViewState(
          screen.beaconViewCubit,
          state.copyWith(beacon: state.beacon.copyWith(status: status)),
        );
        await tester.pumpAndSettle();

        expect(
          overviewText('This Request no longer takes offers'),
          findsOneWidget,
        );
        expect(_accept(enabled: false), findsOneWidget);
        expect(_decline(enabled: false), findsOneWidget);
      },
    );
  }

  testWidgets(
    'an unresolved offers read shows progress without actions or a count',
    (
      tester,
    ) async {
      final state = _authorWithOffers([]).copyWith(
        offersRead: BeaconContextSlice.unresolved,
      );
      await _pumpOverview(tester, state);
      // Do not settle an indeterminate indicator.
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(BeaconNowSurface), findsOneWidget);
      expect(
        inOverview(
          find.byWidgetPredicate(
            (widget) => widget is ProgressIndicator,
          ),
        ),
        findsOneWidget,
      );
      expect(overviewText(_helper.displayName), findsNothing);
      expect(overviewOfferCount, findsNothing);
      expect(overviewMoreOffers, findsNothing);
      expect(_accept(), findsNothing);
      expect(_decline(), findsNothing);
    },
  );

  testWidgets(
    'Enough help keeps a backup offer on the standby or decline path',
    (
      tester,
    ) async {
      final state = _authorWithOffers([]);
      final decisions = _DecisionRepository(backup: true);
      final cubit = await _pumpOverviewWithDecisions(
        tester,
        decisions,
        initialState: state.copyWith(
          beacon: state.beacon.copyWith(status: BeaconStatus.enoughHelp),
        ),
      );
      cubit.receiveContext(
        cubit.state.copyWith(pendingBackupOfferers: {_helper.id}),
      );
      await tester.pumpAndSettle();

      expect(overviewText(_helper.displayName), findsOneWidget);
      expect(_accept(enabled: true), findsNothing);
      expect(
        overviewButton(_l10n.helpOfferKeepStandby, enabled: true),
        findsOneWidget,
      );
      expect(_decline(enabled: true), findsOneWidget);
      final disabledAccept = _accept(enabled: false);
      if (disabledAccept.evaluate().isNotEmpty) {
        await tester.ensureVisible(disabledAccept);
        await tester.tap(disabledAccept, warnIfMissed: false);
        await tester.pump();
      }
      expect(decisions.acceptHelpOfferCalls, isEmpty);
    },
  );

  testWidgets(
    'an admitted helper without stewardship cannot decide a pending offer on opening the Request',
    (tester) async {
      final authorState = _authorWithOffers([_offer()]);
      final labels = [
        _l10n.helpOfferAdmissionAccept,
        _l10n.helpOfferAdmissionDecline,
      ];
      final authorTargets = <String, Offset>{};
      await _pumpOverview(tester, authorState, size: const Size(390, 950));
      await tester.pumpAndSettle();
      // Establish where the decision controls would be for the same Request
      // in a session that can act. The helper session below mounts afresh.
      for (final label in labels) {
        final button = overviewButton(label, enabled: true);
        if (button.evaluate().length == 1) {
          await tester.ensureVisible(button);
          authorTargets[label] = tester.getCenter(button);
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());

      const member = Profile(id: 'member', displayName: 'Owen');
      final decisions = _DecisionRepository();
      final cubit = await _pumpOverviewWithDecisions(
        tester,
        decisions,
        initialState: authorState.copyWith(
          beacon: authorState.beacon.copyWith(
            accessLevel: BeaconAccessLevel.member,
          ),
          myProfile: member,
          roomParticipants: [
            ...authorState.roomParticipants,
            authorState.roomParticipants.single.copyWith(
              id: 'member-participant',
              userId: member.id,
              role: BeaconParticipantRoleBits.helper,
            ),
          ],
        ),
      );
      expect(find.byType(BeaconNowSurface), findsOneWidget);
      expect(cubit.state.isAuthorOrSteward, isFalse);
      final pending = cubit.state.helpOffers.single;
      expect(pending.isWithdrawn, isFalse);
      expect(pending.roomAccess, isNot(RoomAccessBits.admitted));
      expect(_accept(enabled: true), findsNothing);
      expect(_decline(enabled: true), findsNothing);

      expect(
        authorTargets.keys,
        unorderedEquals(labels),
        reason:
            'Both inline decisions must be reachable for the author before testing those targets as a helper',
      );
      for (final label in labels) {
        final disabled = overviewButton(label, enabled: false);
        if (disabled.evaluate().isNotEmpty) {
          await tester.ensureVisible(disabled);
          await tester.tap(disabled, warnIfMissed: false);
        } else {
          await tester.tapAt(authorTargets[label]!);
        }
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(decisions.acceptHelpOfferCalls, isEmpty);
      expect(decisions.declineHelpOfferCalls, isEmpty);
    },
  );

  testWidgets(
    'a member who loses stewardship can no longer decide someone else’s offer',
    (
      tester,
    ) async {
      const member = Profile(id: 'member', displayName: 'Owen');
      final state = _authorWithOffers([]);
      final participant = state.roomParticipants.single.copyWith(
        id: 'member-participant',
        userId: member.id,
        role: BeaconParticipantRoleBits.steward,
      );
      final decisions = _DecisionRepository();
      final cubit = await _pumpOverviewWithDecisions(
        tester,
        decisions,
        initialState: state.copyWith(
          beacon: state.beacon.copyWith(accessLevel: BeaconAccessLevel.member),
          myProfile: member,
          roomParticipants: [...state.roomParticipants, participant],
        ),
      );
      final accept = _accept(enabled: true);
      final decline = _decline(enabled: true);
      expect(accept, findsOneWidget);
      expect(decline, findsOneWidget);
      await tester.ensureVisible(accept);
      final acceptPosition = tester.getCenter(accept);
      final declinePosition = tester.getCenter(decline);

      cubit.receiveContext(
        cubit.state.copyWith(
          roomParticipants: [
            ...state.roomParticipants,
            participant.copyWith(role: BeaconParticipantRoleBits.helper),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BeaconNowSurface), findsOneWidget);
      expect(accept, findsNothing);
      expect(decline, findsNothing);
      await tester.tapAt(acceptPosition);
      await tester.tapAt(declinePosition);
      await tester.pumpAndSettle();
      expect(decisions.acceptHelpOfferCalls, isEmpty);
      expect(decisions.declineHelpOfferCalls, isEmpty);
    },
  );

  for (final brightness in Brightness.values) {
    for (final (size, locale, scale) in [
      (kPhoneSurface, _ru, 1.3),
      (kBeaconViewHarnessCompact, _en, 1.0),
      (const Size(1440, 900), _en, 1.0),
    ]) {
      for (final count in [1, 3]) {
        testWidgets(
          '$count offers fit ${size.width.toInt()}×${size.height.toInt()} '
          '${locale.languageCode} at $scale in ${brightness.name} theme',
          (
            tester,
          ) async {
            final offer = locale == _ru
                ? _offer(
                    user: const Profile(
                      id: 'volunteer',
                      displayName: 'Мила Чен',
                    ),
                    message: 'Могу принести лестницу.',
                  )
                : _offer();
            await _pumpOverview(
              tester,
              _authorWithOffers(count == 1 ? [offer] : _threeOffers(offer)),
              size: size,
              brightness: brightness,
              locale: locale,
              textScaler: TextScaler.linear(scale),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(overviewText(offer.user.displayName), findsOneWidget);
            final note = overviewText(
              locale == _ru ? _admissionNoteRu : _admissionNote,
            );
            expect(note, findsOneWidget);
            await tester.ensureVisible(note);
            await tester.pump();
            expect(tester.takeException(), isNull);
            final paragraph = tester.renderObject<RenderParagraph>(note);
            expect(paragraph.didExceedMaxLines, isFalse);
            final l10n = lookupL10n(locale);
            expect(
              overviewButton(l10n.helpOfferAdmissionAccept),
              findsOneWidget,
            );
            expect(
              overviewButton(l10n.helpOfferAdmissionDecline),
              findsOneWidget,
            );
            if (count == 3) {
              final more = overviewText(
                locale == _ru ? 'Ещё 2 · Все отклики' : '2 more · Review all',
              );
              expect(more, findsOneWidget);
              expect(
                tester.renderObject<RenderParagraph>(more).didExceedMaxLines,
                isFalse,
              );
            }

            final color = tester.element(overviewOffer).tt.attentionContainer;
            final attentionSurface = find.ancestor(
              of: note,
              matching: inOverview(
                find.byWidgetPredicate(
                  (widget) => widget is Material && widget.color == color,
                ),
              ),
            );
            expect(attentionSurface, findsOneWidget);
          },
        );
      }
    }
  }
}
