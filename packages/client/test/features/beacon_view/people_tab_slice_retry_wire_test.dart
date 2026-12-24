@Tags(['timing'])
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/help_offer_admission_action.dart';
import 'package:tentura/domain/entity/help_offer_status.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/util/burst_coalescer.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_tab_body.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/graphql_round_trip_server.dart';
import '../../support/remote_wire_harness.dart' show wireCodeError;
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_threads/support/room_body_harness.dart'
    show RoomBodyHarnessProfileCubit;
import 'request_open_round_trips_support.dart' show buildWiredBeaconViewCase;

const _requestId = 'Bpeople';
const _author = Profile(id: 'Uauthor', displayName: 'Request Author');
const _helper = Profile(id: 'Ureturning', displayName: 'Rae Volunteer');
const _existingHelper = Profile(id: 'Uexisting', displayName: 'Maya Helper');
const _recipient = 'Sam Recipient';
const _forwardNote = 'Could you lend a hand?';
const _offerNote = 'I can lift the shelves';
const _sentAt = '2026-10-20T12:00:00Z';
const _acceptedAt = '2026-10-20T13:00:00Z';
const _membershipRead = 'BeaconParticipantList';
final _authoritativeHelperRowId = _participantRowId(_helper);
String _participantRowId(Profile person) => 'participant-${person.id}';
const _accept = 'AcceptHelpOffer';
const _locale = Locale('en');
final _l10n = lookupL10n(_locale);

// Only the HTTP service is faked. The same repositories and cubit that
// serve Request detail handle both reads, the decision and the failed reads.
class _PeopleWire {
  _PeopleWire({this.reoffer = false, this.holdReofferReply = false})
    : withdrawn = reoffer;

  final bool reoffer;
  final bool holdReofferReply;
  // Create the gates lazily inside tester.runAsync, not its fake-time caller.
  late final reofferReplyReady = Completer<void>();
  late final _reofferReplyGate = Completer<void>();
  late final reofferReplyDelivered = Completer<void>();

  void answerReoffer() {
    if (!_reofferReplyGate.isCompleted) _reofferReplyGate.complete();
  }

  bool withdrawn;
  bool accepted = false;
  bool participantVisible = false;
  final membershipGate = Completer<void>();
  bool waitingOnMembership = false;

  void answerMembership() {
    if (!membershipGate.isCompleted) membershipGate.complete();
  }

  final faults = <String>{};
  final sent = <({String operation, Map<String, dynamic> variables})>[];

  static Map<String, dynamic> _user(Profile profile) => {
    '__typename': 'user',
    'id': profile.id,
    'display_name': profile.displayName,
    'description': '',
    'scores': <Object>[],
  };

  static Map<String, dynamic> _admitted(Profile profile) => {
    '__typename': 'beacon_help_offer',
    'user': _user(profile),
  };

  static Map<String, dynamic> _participant(Profile profile) => {
    '__typename': 'v2_BeaconParticipantRow',
    'id': _participantRowId(profile),
    'beaconId': _requestId,
    'userId': profile.id,
    'userTitle': profile.displayName,
    'role': BeaconParticipantRoleBits.helper,
    'status': BeaconParticipantStatusBits.committed,
    'roomAccess': RoomAccessBits.admitted,
    'opened': false,
    'userHasPicture': false,
    'userImageId': '',
    'userBlurHash': '',
    'userPicHeight': 0,
    'userPicWidth': 0,
    'createdAt': _sentAt,
    'updatedAt': _acceptedAt,
  };

  late final server = GraphqlRoundTripServer(
    viewerId: _author.id,
    overrides: (type, field, operation) => switch ((type, field)) {
      ('beacon', 'id') || ('v2_BeaconStatusResult', 'beaconId') => _requestId,
      ('beacon', 'title') => 'Move the shelves',
      ('beacon', 'status') ||
      ('v2_BeaconStatusResult', 'status') => BeaconStatus.open.smallintValue,
      ('beacon', 'access_level') => BeaconAccessLevel.author.value,
      ('beacon', 'access_reasons') => BeaconAccessReason.author.bit,
      ('beacon', 'can_read_content') ||
      ('beacon', 'can_read_involvement') ||
      ('beacon', 'can_read_admitted_helpers') ||
      ('beacon', 'is_discoverable') => true,
      ('beacon', 'author') => _user(_author),
      ('beacon', 'admitted_helpers') => [
        if (reoffer) _admitted(_existingHelper),
        if (participantVisible) _admitted(_helper),
      ],
      ('query_root', 'BeaconParticipantList') => [
        if (reoffer) _participant(_existingHelper),
        if (participantVisible) _participant(_helper),
      ],
      ('v2_BeaconRoomStateRow', 'beaconId') => _requestId,
      ('query_root', 'BeaconParentReference') => null,
      ('query_root', 'helpOffersWithCoordination') =>
        GraphqlRoundTripServer.oneRow,
      ('v2_HelpOfferWithCoordinationRow', 'beaconId') => _requestId,
      ('v2_HelpOfferWithCoordinationRow', 'userId') ||
      ('v2_user', 'id') => _helper.id,
      ('v2_user', 'displayName') => _helper.displayName,
      ('v2_user', 'image' || 'user_availability' || 'user_presence') => null,
      ('v2_HelpOfferWithCoordinationRow', 'status') =>
        (withdrawn ? HelpOfferStatus.inactive : HelpOfferStatus.active)
            .smallintValue,
      ('v2_HelpOfferWithCoordinationRow', 'withdrawReason') =>
        withdrawn ? 'I am away this week' : null,
      ('v2_HelpOfferWithCoordinationRow', 'message') => _offerNote,
      ('v2_HelpOfferWithCoordinationRow', 'responseType') =>
        accepted ? CoordinationResponseType.useful.index : null,
      ('v2_HelpOfferWithCoordinationRow', 'responseAuthorUserId') =>
        accepted ? _author.id : null,
      ('v2_HelpOfferWithCoordinationRow', 'responseUpdatedAt') =>
        accepted ? _acceptedAt : null,
      ('v2_HelpOfferWithCoordinationRow', 'admissionAction') =>
        accepted ? HelpOfferAdmissionAction.accept.smallintValue : null,
      ('v2_HelpOfferWithCoordinationRow', 'roomAccess') =>
        accepted ? RoomAccessBits.admitted : RoomAccessBits.none,
      ('v2_BeaconStatusResult', 'statusChangedAt') => _acceptedAt,
      ('query_root', 'beacon_forward_edge')
          when operation == _Section.forwards.read =>
        GraphqlRoundTripServer.oneRow,
      ('beacon_forward_edge', 'id') => 'Fsent',
      ('beacon_forward_edge', 'beacon_id') => _requestId,
      ('beacon_forward_edge', 'sender') => _user(_author),
      ('beacon_forward_edge', 'recipient') => _user(
        const Profile(id: 'Urecipient', displayName: _recipient),
      ),
      ('beacon_forward_edge', 'note') => _forwardNote,
      _ => GraphqlRoundTripServer.auto,
    },
  );

  http.Client client() {
    final inner = server.client;
    return MockClient((req) async {
      Future<http.Response> respond() =>
          inner.post(req.url, headers: req.headers, body: req.bodyBytes);
      if (req.url.path.endsWith('/session/access-token')) return respond();
      final body = jsonDecode(req.body);
      final operations = body is List ? body : [body];
      final failureAtSend = <bool>[];
      var holdMembership = false;
      var isReofferRead = false;
      for (final item in operations.cast<Map<String, dynamic>>()) {
        final operation = item['operationName'] as String;
        final variables =
            (item['variables'] as Map?)?.cast<String, dynamic>() ??
            const <String, dynamic>{};
        sent.add((operation: operation, variables: variables));
        if (operation == _accept &&
            variables['beaconId'] == _requestId &&
            variables['offerUserId'] == _helper.id) {
          accepted = true;
          faults.add(_membershipRead);
        }
        final failed = faults.contains(operation);
        failureAtSend.add(failed);
        holdMembership |= operation == _membershipRead && failed;
        isReofferRead |= operation == _Section.offers.read && !withdrawn;
      }
      final reply = await respond();
      final holdThisReply =
          holdReofferReply && isReofferRead && !reofferReplyReady.isCompleted;
      if (holdThisReply) {
        // The inner server has answered its round, but the client has not
        // received the offer yet. A quiet server queue cannot distinguish this
        // from an offer refresh that has already reached the screen.
        reofferReplyReady.complete();
        final release = Timer(
          const Duration(milliseconds: 1500),
          answerReoffer,
        );
        try {
          await _reofferReplyGate.future;
        } finally {
          release.cancel();
        }
      }
      if (holdMembership) {
        waitingOnMembership = !membershipGate.isCompleted;
        await membershipGate.future;
        waitingOnMembership = false;
      }
      if (holdThisReply) reofferReplyDelivered.complete();
      if (!failureAtSend.contains(true)) return reply;
      final result = jsonDecode(reply.body);
      final responses = result is List ? result : [result];
      final answers = [
        for (var i = 0; i < responses.length; i++)
          if (failureAtSend[i])
            {
              'data': null,
              'errors': [wireCodeError(1704)],
            }
          else
            responses[i],
      ];
      return http.Response(
        jsonEncode(result is List ? answers : answers.single),
        200,
        headers: reply.headers,
      );
    });
  }

  int reads(String operation) =>
      sent.where((request) => request.operation == operation).length;

  Future<void> settle(WidgetTester tester) async {
    await server.drain(
      wait: () async {
        const tick = Duration(milliseconds: 10);
        await Future<void>.delayed(tick);
        await tester.pump(tick);
      },
    );
    expect(tester.takeException(), isNull);
  }
}

Future<void> _withPeopleTab(
  WidgetTester tester,
  _PeopleWire wire,
  Future<void> Function(BeaconViewCubit, TestRealtimeSyncPort) exercise,
) async {
  await tester.runAsync(
    () => http.runWithClient(() async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final realtime = buildTestRealtimeSync();
      final remote = RemoteApiService(
        const Env(),
        const WebSocketClientRealtimeSocketFactory(),
      );
      await remote.setSessionAuth();
      final wired = buildWiredBeaconViewCase(remote, realtime);
      final cubit = BeaconViewCubit(
        id: _requestId,
        myProfile: _author,
        beaconViewCase: wired.viewCase,
        effects: FakeUiEffectPort(),
      );
      try {
        await wire.settle(tester);
        expect(
          cubit.state.beaconContextLoaded,
          isTrue,
          reason: wire.server.describe(),
        );
        if (cubit.state.forwardsLoad == ForwardsLoad.idle) {
          // The detail screen starts this read when it opens People. Start it
          // here only if Overview hasn't already fetched the forward status.
          final load = cubit.loadForwards();
          await wire.settle(tester);
          await load;
        }
        await tester.pumpWidget(
          MaterialApp(
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: _locale,
            home: MultiBlocProvider(
              providers: [
                BlocProvider<BeaconViewCubit>.value(value: cubit),
                BlocProvider<ProfileCubit>.value(
                  value: RoomBodyHarnessProfileCubit(_author),
                ),
                BlocProvider<ScreenCubit>(create: (_) => ScreenCubit.local()),
              ],
              child: Scaffold(
                body: SingleChildScrollView(
                  child: BlocBuilder<BeaconViewCubit, BeaconViewState>(
                    builder: (_, state) => BeaconPeopleTabBody(
                      state: state,
                      beaconViewCubit: cubit,
                      l10n: _l10n,
                      peopleTagsEnabled: false,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await exercise(cubit, realtime.port);
      } finally {
        wire.answerMembership();
        wire.answerReoffer();
        await tester.pumpWidget(const SizedBox.shrink());
        await wire.settle(tester);
        await cubit.close();
        await wired.beacons.dispose();
        await wired.forwards.dispose();
        await realtime.port.dispose();
        await remote.close();
      }
    }, wire.client),
  );
}

enum _Section {
  offers('Offers to review', 'HelpOffersWithCoordination'),
  forwards('Forwards', 'ForwardEdgesFetch');

  const _Section(this.label, this.read);
  final String label;
  final String read;
  String get rowName => this == offers ? _helper.displayName : _recipient;
}

Finder _header(String label) => find.byWidgetPredicate(
  (w) => w is TenturaSectionHeader && w.label == label,
  description: 'the "$label" section header',
);

Finder _badges(Finder header) => find.descendant(
  of: header,
  matching: find.byType(TenturaCountBadge),
);

// A section's visible interval, not a particular accordion or list class.
({double top, double bottom}) _sectionBody(WidgetTester tester, Finder header) {
  expect(header, findsOneWidget);
  final start = tester.getBottomLeft(header).dy;
  final nextHeadings =
      [
            ...find.byType(TenturaSectionHeader).evaluate(),
            ...find.text('You · Author').evaluate(),
          ]
          .map(
            (e) =>
                tester.getTopLeft(find.byElementPredicate(_sameElement(e))).dy,
          )
          .where((top) => top >= start);
  final end = nextHeadings.fold<double>(
    double.infinity,
    (a, b) => a < b ? a : b,
  );
  return (top: start, bottom: end);
}

bool _isIn(
  Finder item,
  ({double top, double bottom}) area,
  WidgetTester tester,
) {
  final dy = tester.getCenter(item).dy;
  return dy >= area.top && dy < area.bottom;
}

Finder _expectFailure(WidgetTester tester, _Section section) {
  final header = _header(section.label);
  final body = _sectionBody(tester, header);
  expect(find.text(section.rowName), findsNothing);
  expect(find.text(_l10n.beaconForwardsEmpty), findsNothing);
  expect(
    find.textContaining(RegExp('no (help )?offers', caseSensitive: false)),
    findsNothing,
  );
  expect(
    _badges(header),
    findsNothing,
    reason: 'Unread is not a count of zero',
  );
  final notices = find
      .byType(TenturaNotice)
      .evaluate()
      .where(
        (e) => _isIn(find.byElementPredicate(_sameElement(e)), body, tester),
      );
  expect(
    notices,
    hasLength(1),
    reason: 'The failure belongs to ${section.label}',
  );
  final notice = find.byElementPredicate(_sameElement(notices.single));
  final retry = _inlineRetry(notice);
  expect(retry, findsOneWidget);
  expect(tester.widget<TenturaNotice>(notice).onAction, isNotNull);
  return retry;
}

Finder _inlineRetry(Finder notice) => find.descendant(
  of: notice,
  matching: find.textContaining(
    RegExp(r'^(Retry|Try again)$', caseSensitive: false),
  ),
);

void _expectRead(WidgetTester tester, _Section section) {
  final header = _header(section.label);
  expect(header, findsOneWidget);
  expect(
    find.descendant(of: _badges(header), matching: find.text('1')),
    findsOneWidget,
  );
  final row = find.text(section.rowName);
  expect(row, findsOneWidget);
  expect(_isIn(row, _sectionBody(tester, header), tester), isTrue);
  final note = find.text(
    section == _Section.offers ? _offerNote : _forwardNote,
  );
  expect(note, findsOneWidget);
  expect(_isIn(note, _sectionBody(tester, header), tester), isTrue);
}

void main() {
  group('People read recovery and accepted re-offer synchronization', () {
    for (final failing in [
      [_Section.offers],
      [_Section.forwards],
      [_Section.offers, _Section.forwards],
    ]) {
      testWidgets(
        '${failing.map((s) => s.label).join(' and ')} recover via their own inline Retry',
        (
          tester,
        ) async {
          final wire = _PeopleWire()..faults.addAll(failing.map((s) => s.read));
          await _withPeopleTab(tester, wire, (cubit, _) async {
            expect(wire.reads(_Section.offers.read), greaterThan(0));
            expect(wire.reads(_Section.forwards.read), greaterThan(0));
            expect(
              cubit.state.offersRead.phase,
              failing.contains(_Section.offers)
                  ? BeaconContextPhase.failed
                  : BeaconContextPhase.loaded,
            );
            expect(
              cubit.state.forwardsLoad,
              failing.contains(_Section.forwards)
                  ? ForwardsLoad.failed
                  : ForwardsLoad.loaded,
            );
            await wire.settle(tester);

            final remaining = {...failing};
            void checkSections() {
              expect(
                find.byType(TenturaNotice),
                findsNWidgets(remaining.length),
              );
              for (final section in remaining) {
                _expectFailure(tester, section);
              }
              for (final section in _Section.values.where(
                (s) => !remaining.contains(s),
              )) {
                _expectRead(tester, section);
              }
              expect(
                find.textContaining(RegExp(r'^(Retry|Try again)$')),
                findsNWidgets(remaining.length),
              );
            }

            checkSections();
            for (final section in failing) {
              final retry = _expectFailure(tester, section);
              final before = wire.reads(section.read);
              wire.faults.remove(section.read);
              await tester.ensureVisible(retry);
              await tester.tap(retry);
              await wire.settle(tester);
              expect(wire.reads(section.read), greaterThan(before));
              remaining.remove(section);
              checkSections();
            }
          });
        },
      );
    }

    for (final delayed in [false, true]) {
      final replyTiming = delayed ? ' (delayed re-offer reply)' : '';
      testWidgets(
        'a re-offer remains accepted while the Helpers read is pending '
        'and after it fails$replyTiming',
        (tester) async {
          final wire = _PeopleWire(reoffer: true, holdReofferReply: delayed);
          await _withPeopleTab(tester, wire, (cubit, realtime) async {
            final name = find.text(_helper.displayName);
            final refreshed = await _acceptReturningOffer(
              tester,
              wire,
              cubit,
              realtime,
            );
            _expectAcceptedWhileSynchronizing(tester, name);

            await _finishFailedMembershipRefresh(tester, wire, cubit);
            _expectAcceptedWhileSynchronizing(tester, name);
            _expectReviewableReoffer(refreshed);
          });
        },
      );

      testWidgets('retrying the failed Helpers read shows the returning helper '
          'once after the server confirms membership$replyTiming', (
        tester,
      ) async {
        final wire = _PeopleWire(reoffer: true, holdReofferReply: delayed);
        await _withPeopleTab(tester, wire, (cubit, realtime) async {
          final refreshed = await _acceptReturningOffer(
            tester,
            wire,
            cubit,
            realtime,
          );
          await _finishFailedMembershipRefresh(tester, wire, cubit);

          // Offers and forwards have loaded. The inline Retry must recover the
          // membership read, not retry an unrelated People slice.
          final retry = _inlineRetry(find.byType(TenturaNotice));
          expect(retry, findsOneWidget, reason: 'The tab can retry membership');
          final before = wire.reads(_membershipRead);
          wire.participantVisible = true;
          wire.faults.remove(_membershipRead);
          await tester.ensureVisible(retry);
          await tester.tap(retry);
          await wire.settle(tester);
          expect(wire.reads(_membershipRead), greaterThan(before));
          expect(cubit.state.membershipRead.error, isNull);
          expect(
            cubit.state.roomParticipants.map((row) => row.id),
            contains(_authoritativeHelperRowId),
          );
          expect(retry, findsNothing);
          final name = find.text(_helper.displayName);
          expect(name, findsOneWidget);
          expect(
            _isIn(name, _sectionBody(tester, _header('Helpers')), tester),
            isTrue,
          );
          expect(find.text(_existingHelper.displayName), findsOneWidget);
          _expectReviewableReoffer(refreshed);
        });
      });
    }
  });
}

typedef _ReofferReadiness = ({bool isWithdrawn, bool canAccept});

Future<_ReofferReadiness> _acceptReturningOffer(
  WidgetTester tester,
  _PeopleWire wire,
  BeaconViewCubit cubit,
  TestRealtimeSyncPort realtime,
) async {
  final accept = find.text(_l10n.helpOfferAdmissionAccept);
  expect(cubit.state.helpOffers.single.isWithdrawn, isTrue);
  expect(accept, findsNothing);

  await _waitForReturningOffer(tester, wire, cubit, realtime, accept);
  final readiness = (
    isWithdrawn: cubit.state.helpOffers.single.isWithdrawn,
    canAccept: accept.evaluate().length == 1,
  );
  if (wire.holdReofferReply) {
    // Prove the fixture delivered a usable reply before judging readiness.
    // Continue pumping in case the readiness step returned before the
    // outgoing request even reached the transport.
    final deadline = Stopwatch()..start();
    while (!wire.reofferReplyReady.isCompleted &&
        deadline.elapsed < const Duration(seconds: 5)) {
      await wire.settle(tester);
    }
    expect(wire.reofferReplyReady.isCompleted, isTrue);
    wire.answerReoffer();
    await wire.reofferReplyDelivered.future.timeout(const Duration(seconds: 5));
    deadline.reset();
    do {
      await wire.settle(tester);
    } while (accept.evaluate().isEmpty &&
        deadline.elapsed < const Duration(seconds: 2));
  }
  await _acceptVisibleOffer(tester, wire, cubit);
  return readiness;
}

void _expectReviewableReoffer(_ReofferReadiness readiness) {
  expect(
    readiness,
    (isWithdrawn: false, canAccept: true),
    reason:
        'A completed realtime re-offer refresh leaves the offer active '
        'and displays one Accept action.',
  );
}

Future<void> _waitForReturningOffer(
  WidgetTester tester,
  _PeopleWire wire,
  BeaconViewCubit cubit,
  TestRealtimeSyncPort realtime,
  Finder accept,
) async {
  wire.withdrawn = false;
  realtime.emitChange(
    const RealtimeEntityChange(
      kind: RealtimeEntityKind.helpOffer,
      aggregateId: _requestId,
      operation: RealtimeOperation.update,
      source: RealtimeChangeSource.serverInvalidation,
    ),
  );
  await Future<void>.delayed(BurstCoalescer.window);
  // An idle server queue does not mean the client has applied the reply.
  // Keep pumping until the refreshed offer is actually ready to accept.
  final deadline = Stopwatch()..start();
  do {
    await wire.settle(tester);
    if (cubit.state.helpOffers.singleOrNull?.isWithdrawn == false &&
        accept.evaluate().length == 1) {
      return;
    }
  } while (deadline.elapsed < const Duration(seconds: 5));
  throw TimeoutException(
    'The realtime re-offer did not become reviewable.\n${wire.server.describe()}',
  );
}

Future<void> _acceptVisibleOffer(
  WidgetTester tester,
  _PeopleWire wire,
  BeaconViewCubit cubit,
) async {
  expect(cubit.state.helpOffers.single.isWithdrawn, isFalse);
  expect(find.text(_helper.displayName), findsOneWidget);
  final accept = find.text(_l10n.helpOfferAdmissionAccept);
  expect(accept, findsOneWidget);
  await tester.ensureVisible(accept);
  await tester.tap(accept);
  await wire.settle(tester);
  expect(wire.accepted, isTrue);
  expect(wire.reads(_accept), 1);
  expect(wire.waitingOnMembership, isTrue);
}

Future<void> _finishFailedMembershipRefresh(
  WidgetTester tester,
  _PeopleWire wire,
  BeaconViewCubit cubit,
) async {
  wire.answerMembership(); // The first participant refresh returns busy.
  // The held HTTP reply sits beyond the round-trip server's own queue. Give
  // the response time to reach the cubit even when that queue is already idle.
  final deadline = Stopwatch()..start();
  do {
    await wire.settle(tester);
  } while (cubit.state.membershipRead.error == null &&
      deadline.elapsed < const Duration(seconds: 2));
  expect(
    cubit.state.membershipRead.error,
    isNotNull,
    reason:
        '${wire.server.describe()}\nRequest error: ${cubit.state.loadError}',
  );
  // An optimistically admitted helper is allowed, but the server row is
  // not in the reply yet.
  expect(
    cubit.state.roomParticipants.map((row) => row.id),
    isNot(contains(_authoritativeHelperRowId)),
  );
  expect(
    cubit.state.helpOffers.single.coordinationResponse,
    CoordinationResponseType.useful,
  );
}

void _expectAcceptedWhileSynchronizing(WidgetTester tester, Finder name) {
  // There are no other ended offers, so none of these headings should appear.
  expect(
    find.textContaining(
      RegExp(
        r'^((declined|not fitting|withdrawn)( offers)?|show \d+ closed offers?)(\s*\(\d+\))?$',
        caseSensitive: false,
      ),
    ),
    findsNothing,
  );
  expect(name, findsOneWidget);
  final helpers = _header('Helpers');
  if (helpers.evaluate().isNotEmpty &&
      _isIn(name, _sectionBody(tester, helpers), tester)) {
    return;
  }
  // A separate synchronization status is allowed, but it must describe this
  // person, not merely be a generic request-wide spinner.
  final pendingLabel = RegExp(
    r'\b(sync\w*|confirming|updating)\b',
    caseSensitive: false,
  );
  final pendingSection = find.byWidgetPredicate(
    (w) => w is TenturaSectionHeader && pendingLabel.hasMatch(w.label),
  );
  if (pendingSection.evaluate().isNotEmpty &&
      _isIn(name, _sectionBody(tester, pendingSection), tester)) {
    return;
  }
  final personRow = find.ancestor(
    of: name,
    matching: find.byWidgetPredicate(
      (w) =>
          w is TenturaListRow ||
          w is HelpOfferTile ||
          w is TenturaNotice ||
          w is TenturaTechCardStatic,
    ),
  );
  expect(
    find.descendant(of: personRow, matching: find.textContaining(pendingLabel)),
    findsWidgets,
  );
}

bool Function(Element) _sameElement(Element target) =>
    (element) => identical(element, target);
