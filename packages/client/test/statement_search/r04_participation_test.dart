import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/request_attention_predicate.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/beacon_room_state.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/util/burst_coalescer.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon/ui/widget/coordination_ui.dart';
import 'package:tentura/features/beacon_lobby/domain/entity/beacon_lobby.dart';
import 'package:tentura/features/beacon_plan/data/repository/beacon_plan_repository.dart';
import 'package:tentura/features/beacon_plan/domain/use_case/beacon_plan_case.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_threads_repository.dart';
import 'package:tentura/features/beacon_threads/domain/coordination_item_room_sync.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/beacon_view/data/repository/coordination_repository.dart';
import 'package:tentura/features/beacon_view/domain/beacon_status_menu_presenter.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/activity_list.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_tab_body.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/closure/domain/entity/closure_member.dart';
import 'package:tentura/features/closure/domain/entity/closure_role.dart';
import 'package:tentura/features/closure/domain/use_case/closure_case.dart';
import 'package:tentura/features/closure/ui/bloc/closure_author_cubit.dart';
import 'package:tentura/features/closure/ui/screen/closure_review_page.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/inbox/ui/widget/inbox_card_actions.dart';
import 'package:tentura/features/inbox/ui/widget/request_attention_card.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tag_suggestion_case.dart';
import 'package:tentura/features/people_tags/ui/widget/tag_suggestion_card.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/presenter/beacon_people_labels.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/coordination_log_row_chrome.dart';
import 'package:tentura/ui/widget/tentura_info_hint_button.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../features/beacon_threads/room_cubit_fakes.dart';
import '../features/beacon_threads/support/room_body_harness.dart';
import '../features/beacon_threads/support/room_hint_wire_harness.dart';
import '../features/beacon_view/beacon_view_case_test_support.dart';
import '../features/beacon_view/beacon_view_screen_harness.dart';
import '../features/beacon_view/request_offer_attention_panel_wire_test.dart'
    show RequestOfferWire, pumpUntilRequestWireReady;
import '../features/forward/support/forward_send_form_driver.dart';
import '../features/forward/support/forward_transparency_harness.dart';
import '../support/people_tags_widget_harness.dart';
import '../support/phone_surface.dart';
import '../support/remote_wire_harness.dart';
import '../support/test_realtime_sync.dart';
import '../support/transparency_hint_expectations.dart';
import '../ui/effect/fake_ui_effect_port.dart';

const _id = 'Bmove0000001';
const _mila = Profile(id: 'Uofferer00001', displayName: 'Mila Chen');
const _van = 'I can bring a van';
const _saved = 'I can pick up the boxes';
const _role = 'Pickup lead';
const _next = 'Confirm pickup window';
const _created = '2026-08-14T12:00:00Z';
const _edited = '2026-08-14T12:23:00Z';
const _accepted = '2026-08-14T13:00:00Z';
const _left = '2026-08-14T14:12:00Z';
const _changed = '2026-08-14T15:15:00Z';
const _list = '["transport"]';
const _offerHint =
    'This offer belongs to this Request. It won’t appear on your profile.';

enum _Stage { fresh, pending, admitted, withdrawn, history }

enum _View { author, helper, observer }

/// Start with the same V2 payloads as the Request decision tests. Vary only
/// viewer access, the saved offer, and the independent participant snapshot.
class _Wire extends RequestOfferWire {
  _Wire(
    this.stage, {
    this.as = _View.author,
    this.legacy = _list,
    this.participantOnly = false,
    this.note = _saved,
  }) : super(hasOffer: stage != _Stage.fresh);
  final _Stage stage;
  final mutations = <String>[];
  void expectNoPublication() {
    expect(mutations, isNot(contains('ClosureSaveAcknowledgements')));
    expect(mutations.where((name) => name.contains('Statement')), isEmpty);
  }

  void observe(WireSent request, String document) {
    if (RegExp(r'\bmutation\b').hasMatch(document)) {
      mutations.add(request.operationName);
    }
  }

  final _View as;
  final String? legacy;
  final bool participantOnly;
  final String note;
  bool get admitted => stage == _Stage.admitted || stage == _Stage.history;
  bool get withdrawn => stage == _Stage.withdrawn;
  @override
  Profile get viewer => switch (as) {
    _View.helper => _mila,
    _View.observer => const Profile(id: 'Uwatcher00001', displayName: 'Robin'),
    _View.author => super.viewer,
  };

  Map<String, dynamic> get participant => {
    '__typename': 'v2_BeaconParticipantRow',
    'id': 'participant-1',
    'beaconId': _id,
    'userId': _mila.id,
    'userTitle': _mila.displayName,
    'userHasPicture': false,
    'userImageId': '',
    'userBlurHash': '',
    'userPicHeight': 0,
    'userPicWidth': 0,
    'role': admitted
        ? BeaconParticipantRoleBits.helper
        : BeaconParticipantRoleBits.candidate,
    'status': admitted
        ? BeaconParticipantStatusBits.committed
        : withdrawn
        ? BeaconParticipantStatusBits.withdrawn
        : BeaconParticipantStatusBits.candidate,
    'roomAccess': admitted ? RoomAccessBits.admitted : RoomAccessBits.none,
    'opened': false,
    'createdAt': _created,
    'updatedAt': _edited,
    'offerNote': note,
    'nextMoveText': _next,
    'roleLabel': _role,
    'helpType': participantOnly ? legacy : null,
  };

  @override
  Future<Map<String, dynamic>> respond(WireSent request) async {
    switch (request.operationName) {
      case 'BeaconInvolvementData':
        return {
          'beaconInvolvement': {
            '__typename': 'v2_BeaconInvolvement',
            'helpOfferedIds': [if (hasOffer && !withdrawn) _mila.id],
            'withdrawnIds': [if (withdrawn) _mila.id],
          },
        };
      case 'BeaconOfferHelp':
        return {'beaconOfferHelp': true};
      case 'BeaconWithdraw':
        return {'beaconWithdraw': true};
      case 'BeaconRoomStateGet':
        return {
          'BeaconRoomStateGet': {
            '__typename': 'v2_BeaconRoomStateRow',
            'beaconId': _id,
            'currentLine': '',
            'currentLineRevision': 0,
            'updatedAt': _accepted,
          },
        };
      case 'BeaconParticipantList':
        return {
          'BeaconParticipantList': [if (hasOffer) participant],
        };
      case 'BeaconAdmittedHelpersRoster':
      case 'BeaconFetchById':
        final data = await super.respond(request);
        final row = data['beacon_by_pk'] as Map<String, dynamic>;
        if (admitted) {
          row['admitted_helpers'] = [
            {
              '__typename': 'beacon_help_offer',
              'user': {
                '__typename': 'user',
                'id': _mila.id,
                'display_name': _mila.displayName,
                'description': '',
              },
            },
          ];
        }
        if (request.operationName == 'BeaconFetchById') {
          row['needs'] = 'software,transport';
          row['status_changed_at'] = _changed;
          if (as != _View.author) {
            final member = as == _View.helper && admitted;
            row['access_level'] =
                (member ? BeaconAccessLevel.member : BeaconAccessLevel.observer)
                    .value;
            row['access_reasons'] =
                (member
                        ? BeaconAccessReason.admitted
                        : as == _View.helper && hasOffer
                        ? BeaconAccessReason.applied
                        : BeaconAccessReason.forwarded)
                    .bit;
          }
        }
        return data;
      case 'MyHelpOffer':
      case 'HelpOffersWithCoordination':
        final data = await super.respond((
          operationName: 'HelpOffersWithCoordination',
          variables: request.variables,
        ));
        final rows = data['helpOffersWithCoordination'] as List;
        if (hasOffer) {
          final offer = rows.first as Map<String, dynamic>;
          offer.addAll({
            'message': note,
            'roleLabel': _role,
            'helpType': participantOnly ? null : legacy,
            'editedAt': _edited,
            'updatedAt': withdrawn ? _left : _edited,
            if (withdrawn) ...{'status': 1, 'withdrawReason': 'timing'},
            if (admitted) ...{
              'roomAccess': RoomAccessBits.admitted,
              'admissionAction': 1,
              'responseType': CoordinationResponseType.useful.index,
              'responseAuthorUserId': author.id,
              'responseUpdatedAt': _accepted,
            },
          });
          if (stage == _Stage.history) {
            rows.add({
              ...offer,
              'userId': 'Uformer000001',
              'user': {
                ...offer['user'] as Map<String, dynamic>,
                'id': 'Uformer000001',
                'displayName': 'Sam',
              },
              'status': 1,
              'withdrawReason': 'timing',
              'updatedAt': _left,
              'responseType': null,
              'responseUpdatedAt': null,
              'roomAccess': 0,
              'admissionAction': null,
            });
          }
        }
        if (request.operationName == 'MyHelpOffer') {
          return {'myHelpOffer': as == _View.helper ? rows.firstOrNull : null};
        }
        return data;
      default:
        return super.respond(request);
    }
  }
}

class _Membership extends FakeBeaconViewRoomRepository {
  _Membership(this.wire);
  final BeaconThreadsRepository wire;
  @override
  Future<List<BeaconParticipant>> fetchParticipants(String beaconId) =>
      wire.fetchParticipants(beaconId);
}

Widget _app(Locale locale, Widget home) => MaterialApp(
  locale: locale,
  supportedLocales: L10n.supportedLocales,
  localizationsDelegates: L10n.localizationsDelegates,
  theme: TenturaTheme.light(),
  home: Scaffold(body: SingleChildScrollView(child: home)),
);

Future<void> _request(
  WidgetTester tester,
  Locale locale,
  _Wire wire,
  Future<void> Function(BeaconViewCubit, L10n) check, {
  bool people = true,
}) async {
  await usePhoneSurface(tester);
  await withRemoteWire(
    const {},
    wire.sent,
    responseFor: wire.respond,
    onOperation: wire.observe,
    (remote) async {
      final realtime = buildTestRealtimeSync();
      final beacons = BeaconRepository(remote, realtime.port);
      final threads = BeaconThreadsRepository(remote, realtime.port);
      final room = _Membership(threads);
      final forward = ForwardRepository(remote, beacons, realtime.port);
      GetIt.I.registerSingleton<ForwardRepository>(forward);
      final effects = FakeUiEffectPort();
      final cubit = BeaconViewCubit(
        id: _id,
        myProfile: wire.viewer,
        effects: effects,
        beaconViewCase: buildTestBeaconViewCase(
          beaconRepo: beacons,
          coordinationRepo: CoordinationRepository(remote),
          forward: forward,
          roomRepo: room,
          realtimeSyncCase: realtime.case_,
        ),
      );
      Future<void> dispose() async {
        await cubit.close();
        await forward.dispose();
        await beacons.dispose();
        await threads.dispose();
        await room.dispose();
        await realtime.port.dispose();
      }

      BeaconViewHarness? mounted;
      try {
        await pumpUntilRequestWireReady(
          tester,
          () => cubit.state.beaconContextLoaded,
          reason: 'Request and offers loaded',
        );
        expect(cubit.state.beacon.id, _id);
        mounted = await pumpBeaconViewHarness(
          tester,
          size: kPhoneSurface,
          locale: locale,
          beaconState: cubit.state,
          beaconViewCubit: cubit,
          threadsState: beaconViewHarnessThreadsState(authorId: wire.viewer.id),
          host: beaconViewHarnessHost(beaconId: _id),
          viewTab: people ? kBeaconViewTabPeople : null,
          uiEffects: effects,
        );
        await tester.pumpAndSettle();
        await check(cubit, lookupL10n(locale));
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(BurstCoalescer.window);
        await mounted?.host.close();
        await mounted?.threadsCubit.close();
        addTearDown(dispose);
        await GetIt.I.unregister<ForwardRepository>();
        await unregisterBeaconViewHarnessGetIt();
      }
    },
  );
}

Finder _key(String id) => find.byKey(TestIds.key(id));
Finder get _field => _key(TestIds.helpOfferMessage);
Finder get _submit => _key(TestIds.helpOfferSubmit);
Finder _within(Finder scope, Finder target) =>
    find.descendant(of: scope, matching: target);
Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

// Snapshot the sheet before submitting so a failing display assertion never
// masks a broken transport fixture (or vice versa).
List<String> _categories(Finder scope, L10n l) => [
  for (final word in {
    'transport',
    'software',
    'legacy-unknown',
    if (l.localeName == 'ru') 'Транспорт' else 'Transport',
    if (l.localeName == 'ru') 'Программное обеспечение' else 'Software',
  })
    if (_within(
      scope,
      find.textContaining(word, findRichText: true),
    ).evaluate().isNotEmpty)
      word,
  for (final type in ['ForwardCapabilityChips', 'TenturaCapabilityGlyph'])
    if (_within(
      scope,
      find.byWidgetPredicate((w) => w.runtimeType.toString() == type),
    ).evaluate().isNotEmpty)
      type,
];

Finder get _sheet => find.byType(TenturaSheetBody).last;
Finder _hint(Locale locale) => locale.languageCode == 'en'
    ? find.text(_offerHint, findRichText: true)
    : find.textContaining(
        RegExp(
          r'(?=.*(?:предлож|помощ))(?=.*запрос)(?=.*не\s)(?=.*профил)',
          caseSensitive: false,
          dotAll: true,
        ),
        findRichText: true,
      );
List<String> _offerProblems(L10n l, Locale locale, {bool withdraw = false}) => [
  ..._categories(_sheet, l),
  for (final finder in [
    _key('help_offer.browse_categories'),
    _key('help_offer.search'),
    find.byType(TenturaInfoHintButton),
    find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == 'CapabilityTagIconChip',
    ),
    find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == 'CapabilityChipSet',
    ),
    find.text(
      locale.languageCode == 'en' ? 'Browse all categories' : 'Все категории',
    ),
    if (!withdraw) ...[
      find.byType(FilterChip),
      find.byType(InputChip),
      find.byType(ChoiceChip),
    ],
  ])
    if (_within(_sheet, finder).evaluate().isNotEmpty) finder.description,
  if (_within(_sheet, find.byType(TextField)).evaluate().length != 1)
    'extra field',
  if (_within(_sheet, _hint(locale)).evaluate().isEmpty != withdraw)
    withdraw
        ? 'offer-only hint during withdrawal'
        : 'missing Request-only hint',
];

enum _Entry { activity, detail, edit }

Future<String> _offer(
  WidgetTester tester,
  Locale locale,
  _Entry entry,
  List<String> problems,
) async {
  late String message;
  final editing = entry == _Entry.edit;
  final wire = _Wire(
    editing ? _Stage.admitted : _Stage.fresh,
    as: _View.helper,
  );
  await _request(tester, locale, wire, people: editing, (cubit, l) async {
    if (entry == _Entry.activity) {
      final beacon = cubit.state.beacon;
      await tester.pumpWidget(
        _app(
          locale,
          Builder(
            builder: (context) => RequestAttentionCard(
              beacon: beacon,
              variant: RequestAttentionCardVariant.pinned,
              facts: const RequestAttentionFacts(requestId: _id),
              onOpenBeacon: () {},
              onOpenTimeline: () {},
              onOfferHelp: () => inboxOfferHelp(context, beacon),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(RequestAttentionCard.offerHelpKey));
    } else {
      await _tap(
        tester,
        find.text(editing ? l.helpOffersTabActionEdit : l.labelOfferHelp).first,
      );
    }
    expect(_field, findsOneWidget);
    expect(_sheet, findsOneWidget);
    expect(_within(_sheet, find.text(l.buttonCancel)), findsOneWidget);
    expect(
      _within(_submit, find.text(l.helpOfferSubmitAction)),
      findsOneWidget,
    );
    if (editing) {
      expect(tester.widget<TextField>(_field).controller!.text, _saved);
    }
    if (entry == _Entry.activity) {
      expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
      expect(tester.widget<FilledButton>(_submit).enabled, isFalse);
    }
    problems.addAll(_offerProblems(l, locale));
    await tester.enterText(_field, 'I can drive a truck and write code');
    await tester.pumpAndSettle();
    problems.addAll(_offerProblems(l, locale));
    await tester.enterText(_field, _van);
    await tester.pumpAndSettle();
    problems.addAll(_offerProblems(l, locale));
    await _tap(tester, _submit);
    final vars = wire.requestsFor('BeaconOfferHelp').single.variables;
    expect(vars, containsPair('beaconId', _id));
    expect(vars, containsPair('message', _van));
    expect(tester.takeException(), isNull);
    if (editing) {
      await _tap(tester, find.text(l.helpOffersTabActionWithdraw));
      expect(_within(_submit, find.text(l.buttonOk)), findsOneWidget);
      expect(tester.widget<FilledButton>(_submit).enabled, isFalse);
      final reasons = [
        l.withdrawCantDoIt,
        l.withdrawTimingChanged,
        l.withdrawWrongFit,
        l.withdrawSomeoneElseTookOver,
        l.withdrawOther,
      ];
      for (final reason in reasons) {
        expect(_within(_sheet, find.text(reason)), findsOneWidget);
      }
      problems.addAll(_offerProblems(l, locale, withdraw: true));
      await _tap(tester, find.text(l.withdrawTimingChanged));
      expect(tester.widget<FilledButton>(_submit).enabled, isTrue);
      await tester.enterText(_field, 'Double booked');
      await tester.pumpAndSettle();
      problems.addAll(_offerProblems(l, locale, withdraw: true));
      await _tap(tester, _submit);
      final sent = wire.requestsFor('BeaconWithdraw').single.variables;
      expect(sent, containsPair('withdrawReason', 'timing'));
      expect(sent, containsPair('message', 'Double booked'));
    }
    message = vars['message'] as String;
    if (vars['helpTypes'] != null) {
      problems.add('BeaconOfferHelp included helpTypes');
    }
    wire.expectNoPublication();
  });
  return message;
}

Future<void> _people(
  WidgetTester tester,
  Locale locale,
  _Wire wire,
  List<String> categories,
) => _request(tester, locale, wire, (cubit, l) async {
  final body = find.byType(BeaconPeopleTabBody);
  // An observer normally lands on the Request summary rather than in
  // the tab shell. Render the real People body with that viewer’s state.
  if (cubit.state.beacon.accessLevel == BeaconAccessLevel.observer) {
    await tester.pumpWidget(
      _app(
        locale,
        BlocProvider<ProfileCubit>.value(
          value: RoomBodyHarnessProfileCubit(wire.viewer),
          child: BeaconPeopleTabBody(
            state: cubit.state,
            beaconViewCubit: cubit,
            l10n: l,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
  if (wire.withdrawn &&
      find.text(l.beaconShowWithdrawn(1)).evaluate().isNotEmpty) {
    await _tap(tester, find.text(l.beaconShowWithdrawn(1)));
  }
  final observer = wire.as == _View.observer;
  final scope = observer ? body : _within(body, find.byType(HelpOfferTile));
  expect(body, findsOneWidget);
  expect(scope, findsWidgets);
  expect(
    _within(
      scope,
      find.textContaining(
        wire.as == _View.helper ? l.labelYou : _mila.displayName,
        findRichText: true,
      ),
    ),
    findsWidgets,
  );
  expect(
    _within(scope, find.textContaining(_saved, findRichText: true)),
    observer ? findsNothing : findsWidgets,
  );
  if (observer) {
    expect(
      _within(
        scope,
        find.textContaining(l.requestHelpersSection, findRichText: true),
      ),
      findsWidgets,
    );
  } else {
    expect(_within(scope, find.textContaining(_role)), findsWidgets);
    expect(
      _within(
        scope,
        find.text(
          wire.admitted
              ? l.beaconPeopleStatusHelping
              : wire.withdrawn
              ? l.labelWithdrawn
              : wire.as == _View.author
              ? l.beaconPeopleStatusCandidate
              : l.beaconPeopleStatusOfferedHelp,
        ),
      ),
      findsWidgets,
    );
    if (wire.stage == _Stage.pending && wire.as == _View.author) {
      for (final id in [
        TestIds.helpOfferAccept(_mila.id),
        TestIds.helpOfferDecline(_mila.id),
      ]) {
        expect(_within(scope, _key(id)), findsOneWidget);
      }
    }
  }
  expect(tester.takeException(), isNull);
  categories.addAll(
    _categories(
      scope,
      l,
    ).map((w) => '${wire.legacy} participantOnly=${wire.participantOnly}: $w'),
  );
});

Future<void> _timeline(WidgetTester tester, Locale locale) =>
    _request(tester, locale, _Wire(_Stage.history), (cubit, l) async {
      final state = cubit.state;
      await tester.pumpWidget(
        _app(
          locale,
          BeaconActivityList(
            timeline: state.timeline,
            beacon: state.beacon,
            isAuthorView: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder line(String label, String stamp) {
        final row = find.ancestor(
          of: find.text(label),
          matching: find.byType(Row),
        );
        expect(find.text(label), findsOneWidget);
        expect(
          _within(
            row,
            find.text(
              coordinationLogTimestampLabel(
                DateTime.parse(stamp),
                localeName: l.localeName,
              ),
            ),
          ),
          findsOneWidget,
        );
        return row;
      }

      line(l.timelineHelpOffered(_mila.displayName), _created);
      line(l.timelineWithdrew('Sam'), _left);
      line(
        l.timelineAuthorCoordinationResponseLine(
          'Alex',
          _mila.displayName,
          coordinationResponseLabel(l, CoordinationResponseType.useful)!,
        ),
        _accepted,
      );
      line(
        l.timelineRequestStatusChanged(
          'Alex',
          requestStatusActivityLabel(l, BeaconStatus.open),
        ),
        _changed,
      );
      expect(tester.takeException(), isNull);
      // The exact wording is part of the timeline contract. Deriving it
      // from the same translation as the widget would hide copy changes.
      final updated = line(
        locale.languageCode == 'en'
            ? 'Mila Chen updated help offer'
            : 'Mila Chen обновил(а) предложение помощи',
        _edited,
      );
      expect(_categories(updated, l), isEmpty);
    });

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);
  testWidgets(
    'Forwarding retains its disclosure but recording an outcome does not ask for attribution',
    (tester) async {
      await pumpForwardTransparencyPage(tester);
      await selectTransparencyRecipient(tester);
      await openForwardSendForm(tester);
      expect(find.text(forwardVisibilityCopy), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await pumpPersonForwardTransparencyPage(tester);
      expect(find.text(forwardVisibilityCopy), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await _review(tester, const Locale('en'), stale: false);
    },
  );
  for (final locale in [const Locale('en'), const Locale('ru')]) {
    group('Participation on a 375×667 phone ($locale)', () {
      for (final entry in _Entry.values) {
        testWidgets(
          entry == _Entry.edit
              ? 'Edit keeps the message only; withdrawal still requires a reason'
              : '${entry.name} offers keep only the Request message',
          (tester) async {
            final violations = <String>[];
            await _offer(tester, locale, entry, violations);
            expect(violations.toSet(), isEmpty);
          },
        );
      }
      testWidgets(
        'Timeline keeps dated events without category suffixes',
        (tester) => _timeline(tester, locale),
      );
      for (final stage in [_Stage.pending, _Stage.admitted, _Stage.withdrawn]) {
        for (final as in _View.values) {
          if (as == _View.observer && stage != _Stage.admitted) continue;
          // A withdrawn helper no longer has a live self-offer in the
          // observer view. The author can still expand the archived card.
          if (as == _View.helper && stage == _Stage.withdrawn) continue;
          testWidgets(
            '${as.name} sees ${stage.name} participation without offer or participant categories',
            (tester) async {
              final categories = <String>[];
              for (final only in [true, false]) {
                for (final legacy in ['legacy-unknown', 'transport', _list]) {
                  await _people(
                    tester,
                    locale,
                    _Wire(stage, as: as, legacy: legacy, participantOnly: only),
                    categories,
                  );
                }
              }
              expect(categories, isEmpty);
            },
          );
        }
      }
      for (final empty in [true, false]) {
        testWidgets(
          empty
              ? 'Discussion shows a commitment without an offer note or category fallback'
              : 'Discussion shows the offer note and keeps Questions separate',
          (tester) async {
            if (!empty) {
              await _discussion(tester, locale, questions: true);
            }
            expect(await _discussion(tester, locale, empty: empty), isEmpty);
          },
        );
      }
      testWidgets(
        'A helper message survives acceptance and finish without categories or publication',
        (tester) async {
          final problems = <String>[];
          final note = await _offer(tester, locale, _Entry.detail, problems);
          final pending = _Wire(_Stage.pending, note: note, legacy: null);
          await _request(tester, locale, pending, (cubit, l) async {
            expect(
              _within(find.byType(HelpOfferTile), find.text(note)),
              findsWidgets,
            );
            await _tap(tester, _key(TestIds.helpOfferAccept(_mila.id)));
            expect(pending.requestsFor('AcceptHelpOffer').single.variables, {
              'beaconId': _id,
              'offerUserId': _mila.id,
            });
            expect(
              cubit.state.helpOffers.single.roomAccess,
              RoomAccessBits.admitted,
            );
            pending.expectNoPublication();
          });
          problems.addAll(await _discussion(tester, locale, note: note));
          await _review(
            tester,
            locale,
            stale: false,
            note: note,
            earlier: problems,
          );
        },
      );
      for (final stale in [false, true]) {
        testWidgets(
          stale
              ? 'Stale finish leaves the Request open without publishing anything'
              : 'Finishing saves private review actions without publishing a statement',
          (tester) => _review(tester, locale, stale: stale),
        );
      }
    });
  }
}

class _Room extends FakeBeaconThreadsRepository {
  _Room(this.repo, String viewer) : super(userId: viewer);
  final BeaconThreadsRepository repo;
  @override
  Future<BeaconRoomState> fetchBeaconRoomState(String beaconId) =>
      repo.fetchBeaconRoomState(beaconId);
  @override
  Future<List<RoomMessage>> fetchMessages({
    required String beaconId,
    String? beforeIso,
    String? threadItemId,
  }) => repo.fetchMessages(
    beaconId: beaconId,
    beforeIso: beforeIso,
    threadItemId: threadItemId,
  );
  @override
  Future<List<BeaconParticipant>> fetchParticipants(String beaconId) =>
      repo.fetchParticipants(beaconId);
}

Future<List<String>> _discussion(
  WidgetTester tester,
  Locale locale, {
  bool questions = false,
  bool empty = false,
  String note = _saved,
}) async {
  await usePhoneSurface(tester);
  final wire = _Wire(
    _Stage.admitted,
    participantOnly: true,
    note: empty ? '' : note,
  );
  final categories = <String>[];
  final l = lookupL10n(locale);
  const questionId = 'Iquestions001';
  final text = questions ? 'Is Sunday possible?' : 'See you on Sunday';
  registerRoomCubitProfileCubit(wire.author.id);
  await withRemoteWire(
    const {},
    wire.sent,
    onOperation: wire.observe,
    responseFor: (r) async {
      if (r.operationName == 'RoomMessageList') {
        return {
          'RoomMessageList': [
            {
              ...roomHintWireMessageRow(
                id: 'Mmsg000000001',
                authorId: _mila.id,
                authorTitle: _mila.displayName,
                createdAt: _accepted,
                body: text,
              ),
              'beaconId': _id,
              if (questions) 'threadItemId': questionId,
            },
          ],
        };
      }
      return wire.respond(r);
    },
    (remote) async {
      final realtime = buildTestRealtimeSync();
      final repo = BeaconThreadsRepository(remote, realtime.port);
      final plan = BeaconPlanRepository(remote, realtime.port);
      final effects = FakeUiEffectPort();
      final screen = ScreenCubit.local(effects);
      final cubit = RoomCubit(
        beaconId: _id,
        threadItemId: questions ? questionId : null,
        lobbyAccess: questions
            ? const BeaconLobbyAccess(canRead: true, canPost: true)
            : null,
        capabilities: questions
            ? const RoomCapabilities.questions()
            : const RoomCapabilities.request(),
        planCase: BeaconPlanCase(
          plan,
          env: const Env(),
          logger: Logger('plan'),
        ),
        beaconRoomCase: roomCubitMakeCase(
          _Room(repo, wire.author.id),
          realtimeSyncCase: realtime.case_,
        ),
        coordinationItemRoomSync: CoordinationItemRoomSync(),
        presenceRepository: roomCubitFakePresenceRepository(),
        effects: effects,
      );
      try {
        await tester.pumpAndSettle();
        if (!cubit.state.firstLoadDone) await cubit.load();
        expect(cubit.state.messages, hasLength(1), reason: '${wire.sent}');
        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<ProfileCubit>.value(
                value: RoomBodyHarnessProfileCubit(wire.author),
              ),
              BlocProvider<PresenceCubit>.value(
                value: RoomBodyHarnessPresenceCubit(),
              ),
              BlocProvider<ScreenCubit>.value(value: screen),
            ],
            child: _app(
              locale,
              TenturaResponsiveScope(
                child: RoomMessageTile(
                  message: cubit.state.messages.single,
                  myProfile: wire.author,
                  participants: cubit.state.participants,
                  onToggleReaction: (_, _) async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining(text, findRichText: true), findsWidgets);
        if (questions) {
          expect(
            wire.requestsFor('RoomMessageList').first.variables.values,
            contains(questionId),
          );
          expect(
            wire.sent
                .map((r) => r.operationName)
                .where(
                  (op) =>
                      op == 'BeaconParticipantList' ||
                      op == 'HelpOffersWithCoordination' ||
                      op == 'MyHelpOffer' ||
                      op.startsWith('BeaconPlan'),
                ),
            isEmpty,
          );
        } else {
          expect(wire.requestsFor('BeaconParticipantList'), isNotEmpty);
          await _tap(tester, _key(TestIds.roomAuthorCommitmentGlyphs));
          final status =
              '${beaconPeopleRoleLabel(l, BeaconParticipantRoleBits.helper)} · ${beaconPeopleStatusLabel(l, BeaconParticipantStatusBits.committed, null)}';
          for (final word in [
            _mila.displayName,
            status,
            l.helpOfferRoleLabelField,
            _role,
            _next,
            if (!empty) note,
          ]) {
            expect(
              _within(_sheet, find.textContaining(word, findRichText: true)),
              findsWidgets,
              reason: word,
            );
          }
          if (empty) {
            expect(
              _within(_sheet, find.textContaining(_saved, findRichText: true)),
              findsNothing,
            );
          }
          categories.addAll(_categories(_sheet, l));
        }
        wire.expectNoPublication();
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        addTearDown(() async {
          await cubit.close();
          await screen.close();
          await plan.dispose();
          await repo.dispose();
          await realtime.port.dispose();
        });
      }
    },
  );
  return categories;
}

const _epoch = 17;
const _story = 'All the boxes arrived safely';
Future<void> _review(
  WidgetTester tester,
  Locale locale, {
  required bool stale,
  String note = _saved,
  List<String> earlier = const [],
}) async {
  await usePhoneSurface(tester);
  final wire = _Wire(_Stage.admitted, note: note);
  final l = lookupL10n(locale);
  final mutations = wire.mutations;
  final outcomes = {_mila.id: 'done', 'Uporter000001': 'done'};
  final marks = <String>{};
  Map<String, dynamic>? split;
  String? story;
  if (!GetIt.I.isRegistered<Logger>()) {
    GetIt.I.registerSingleton<Logger>(Logger('review'));
    addTearDown(() => GetIt.I.unregister<Logger>());
  }
  await withRemoteWire(
    const {},
    wire.sent,
    onOperation: wire.observe,
    errors: {
      if (stale)
        'BeaconCloseNow': {
          'message': 'epoch changed',
          'extensions': {'code': '1803'},
        },
    },
    responseFor: (r) async {
      final v = r.variables;
      switch (r.operationName) {
        case 'PersonTagSuggestionState':
          return {
            'personTagSuggestionState': {
              '__typename': 'v2_PersonTagSuggestionState',
              'canSuggest': true,
              'disabled': false,
            },
          };
        case 'ClosureState':
          return {
            'closureState': {
              '__typename': 'ClosureState',
              'epoch': _epoch,
              'status': 0,
              'role': 'author',
              'members': [
                for (final id in outcomes.keys)
                  {
                    '__typename': 'ClosureMember',
                    'id': id,
                    'displayName': id == _mila.id ? _mila.displayName : 'Sam',
                    // ClosureState exposes the saved offer's help_type as a
                    // list, not the JSON string on HelpOffersWithCoordination.
                    if (id == _mila.id) ...{
                      'helpTypes': ['transport'],
                      'offerText': note,
                    },
                    'notInRequest': false,
                  },
              ],
              'outcomes': [
                for (final e in outcomes.entries)
                  {
                    '__typename': 'ClosureOutcomeEntry',
                    'helperId': e.key,
                    'outcome': e.value,
                  },
              ],
              'myMarks': marks.toList(),
              'story': story,
              'closesAt': '2030-01-10T12:00:00Z',
              'canCloseNow': true,
              'canReopen': true,
              'extensionsUsed': 0,
            },
          };
        case 'ClosureSaveOutcome':
          outcomes[v['helperId'] as String] = v['outcome'] as String;
          return {'closureSaveOutcome': true};
        case 'ClosureSetMark':
          marks.add(v['targetId'] as String);
          return {'closureSetMark': true};
        case 'ClosureSaveAuthorSplit':
          split = {
            for (final row in v['split'] as List)
              row['helperId'] as String: row['pct'] as int,
          };
          return {'closureSaveAuthorSplit': true};
        case 'ClosureSaveStory':
          story = v['body'] as String;
          return {'closureSaveStory': true};
        case 'ClosureSaveAcknowledgements':
          return {'closureSaveAcknowledgements': true};
        case 'BeaconCloseNow':
          return {'beaconCloseNow': true};
        default:
          return wire.respond(r);
      }
    },
    (remote) async {
      final cubit = ClosureAuthorCubit(
        ClosureCase(ClosureRepository(remote)),
        beaconId: _id,
      );
      addTearDown(cubit.close);
      final nav = GlobalKey<NavigatorState>();
      const title = 'Moving day';
      // Earlier Request/forward pumps install the empty personal-tag store.
      // Scope the eligible wire store to this review instead of replacing it.
      GetIt.I.pushNewScope();
      addTearDown(GetIt.I.popScope);
      GetIt.I.registerSingleton<PeopleTagSuggestionCase>(
        PeopleTagSuggestionCase(PeopleTagsRepository(remote)),
      );

      await tester.pumpPeopleTagsWidget(
        MaterialApp(
          navigatorKey: nav,
          locale: locale,
          supportedLocales: L10n.supportedLocales,
          localizationsDelegates: L10n.localizationsDelegates,
          theme: TenturaTheme.light(),
          home: const Scaffold(body: Text(title)),
        ),
      );
      unawaited(
        nav.currentState!.push<void>(
          MaterialPageRoute(
            builder: (_) => ClosureReviewPage(
              beaconId: _id,
              role: ClosureRole.author,
              viewerId: wire.author.id,
              author: ClosureMember(
                id: wire.author.id,
                displayName: wire.author.displayName,
              ),
              authorCubit: cubit,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final scroll = find.byType(Scrollable).first;
      Future<void> reveal(Finder target) async {
        await tester.scrollUntilVisible(target, 160, scrollable: scroll);
        await tester.pumpAndSettle();
      }

      final old = <String>{
        for (final text in [
          ...retiredClosureCopy,
          if (l.localeName == 'ru') 'Кто это видит' else 'Who can see this',
        ])
          if (find.text(text, findRichText: true).evaluate().isNotEmpty) text,
      };
      final hint = locale.languageCode == 'en'
          ? find.text(
              'Recording the outcome won’t publish a statement.',
              findRichText: true,
            )
          : find.textContaining(
              RegExp(
                r'(?=.*(?:итог|результат|исход))(?=.*не\s)(?=.*(?:публик|появит))(?=.*(?:запис|заяв|высказыван|утвержден|профил))',
                caseSensitive: false,
                dotAll: true,
              ),
              findRichText: true,
            );
      var hasHint = hint.evaluate().isNotEmpty;
      final member = find.byKey(ValueKey('closure.author.member.${_mila.id}'));
      expect(
        wire.requestsFor('ClosureState').first.variables,
        containsPair('beaconId', _id),
      );
      expect(_within(member, find.text(_mila.displayName)), findsOneWidget);
      final legacyCategories = _categories(member, l);
      for (final choice in [
        l.closureAuthorOutcomeDone,
        l.closureAuthorOutcomeNotDone,
        l.closureAuthorOutcomeCantJudge,
      ]) {
        expect(_within(member, find.text(choice)), findsOneWidget);
      }
      if (!stale) {
        await _tap(
          tester,
          _within(member, find.text(l.closureAuthorOutcomeNotDone)),
        );
        await _tap(
          tester,
          _within(member, find.text(l.closureAuthorOutcomeDone)),
        );
        await _tap(tester, _within(member, find.byIcon(Icons.bookmark_border)));
        final change = find.text(l.closureAuthorSplitChange);
        await reveal(change);
        await _tap(tester, change);
        await _tap(tester, find.text(l.closureAuthorSplitSave));
        await reveal(find.text(l.closureAuthorPreviewTitle));
        final field = find.byType(TextField);
        await reveal(field);
        await tester.enterText(field, _story);
        await tester.pumpAndSettle();
        await _tap(tester, find.text(l.closureAuthorStorySave));
        await reveal(find.byType(TagSuggestionCard));
        expect(
          _within(find.byType(TagSuggestionCard), find.byType(Text)),
          findsWidgets,
        );
        expect(
          wire
              .requestsFor('ClosureSaveOutcome')
              .map((r) => r.variables['outcome']),
          ['notDone', 'done'],
        );
        expect(
          wire.requestsFor('ClosureSetMark').single.variables,
          containsPair('on', true),
        );
        expect(marks, contains(_mila.id));
        expect(split, equals({_mila.id: 50, 'Uporter000001': 50}));
        expect(story, _story);
      }
      final finish = find.text(l.closureAuthorCloseNow);
      await reveal(finish);
      hasHint |= hint.evaluate().isNotEmpty;
      await _tap(tester, finish);
      if (stale) {
        expect(
          find.text(l.closureAuthorStale, findRichText: true),
          findsOneWidget,
        );
        expect(finish, findsOneWidget);
        expect(find.text(title), findsNothing);
        expect(cubit.state.ended, isFalse);
      } else {
        expect(find.text(title), findsOneWidget);
        expect(finish, findsNothing);
      }
      expect(tester.takeException(), isNull);
      final close = wire.requestsFor('BeaconCloseNow').single.variables;
      expect(close, containsPair('expectedEpoch', _epoch));
      expect(close.toString(), isNot(contains('transport')));
      for (final r in wire.sent.where(
        (r) => mutations.contains(r.operationName),
      )) {
        expect(r.variables, containsPair('beaconId', _id));
      }
      expect(
        {
          'writes': mutations,
          'attribution': old.toList(),
          'outcome hint': hasHint,
          'member categories': legacyCategories,
          'earlier categories': earlier,
        },
        {
          'writes': [
            if (!stale) ...[
              'ClosureSaveOutcome',
              'ClosureSaveOutcome',
              'ClosureSetMark',
              'ClosureSaveAuthorSplit',
              'ClosureSaveStory',
            ],
            'BeaconCloseNow',
          ],
          'attribution': <String>[],
          'outcome hint': true,
          'member categories': <String>[],
          'earlier categories': <String>[],
        },
      );
    },
  );
}
