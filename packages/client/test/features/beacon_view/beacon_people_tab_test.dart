import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/consts.dart' show kPathForwardsGraph;
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/commitment_stake_state.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/help_offer_admission_action.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_threads/domain/room_read_watermark_store.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/threads_cubit.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_tab_body.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_hud_metadata_entries.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/features/beacon_view/ui/widget/unified_forward_row.dart';
import 'package:tentura/features/forward/domain/entity/forward_edge.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/beacon/beacon_surface.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/beacon_hud_metadata_table.dart';

import '../../support/participant_photo_finder.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../my_work/my_work_offer_wire_support.dart';
import '../my_work/requests_title_test_support.dart';
import 'beacon_view_case_test_support.dart';
import 'people_section_finders.dart';

class _MockProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: 'auth', displayName: 'Author'),
  );

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

class _PresenceCubit extends Mock implements PresenceCubit {
  _PresenceCubit(this._presence);

  final Map<String, UserPresenceStatus> _presence;

  @override
  Map<String, UserPresenceStatus> get state => _presence;

  @override
  Stream<Map<String, UserPresenceStatus>> get stream =>
      Stream<Map<String, UserPresenceStatus>>.value(_presence);
}

class _MockBeaconViewCubit extends Mock implements BeaconViewCubit {
  int loadForwardsCalls = 0;

  @override
  BeaconViewState get state => _state;

  @override
  Stream<BeaconViewState> get stream => Stream<BeaconViewState>.value(_state);

  @override
  Future<void> loadForwards() async {
    loadForwardsCalls++;
  }
}

final _t = DateTime.utc(2025);
late BeaconViewState _state;

BeaconViewState _peopleState({
  List<TimelineHelpOffer> helpOffers = const [],
  List<BeaconParticipant> roomParticipants = const [],
  List<ForwardEdge> viewerForwardEdges = const [],
  List<Profile> admittedHelperRoster = const [],
  BeaconAccessLevel? accessLevel,
  bool forwardsLoaded = false,
  bool forwardsLoading = false,
  Profile? myProfile,
}) {
  return BeaconViewState(
    beacon: Beacon(
      id: 'B1',
      title: 'T',
      author: const Profile(id: 'auth', displayName: 'Author'),
      createdAt: _t,
      updatedAt: _t,
      accessLevel: accessLevel,
    ),
    myProfile: myProfile ?? const Profile(id: 'auth', displayName: 'Author'),
    helpOffers: helpOffers,
    roomParticipants: roomParticipants,
    viewerForwardEdges: viewerForwardEdges,
    admittedHelperRoster: admittedHelperRoster,
    forwardsLoad: forwardsLoading
        ? ForwardsLoad.loading
        : forwardsLoaded
        ? ForwardsLoad.loaded
        : ForwardsLoad.idle,
  );
}

/// A live forward from the author to [userId], as People › Forwards loads it.
ForwardEdge _authorForwardTo(String userId, {bool cancelled = false}) =>
    ForwardEdge(
      id: 'fwd-$userId',
      beaconId: 'B1',
      createdAt: _t,
      sender: const Profile(id: 'auth', displayName: 'Author'),
      recipient: Profile(id: userId, displayName: 'Helper'),
      cancelledAt: cancelled ? _t.add(const Duration(minutes: 5)) : null,
    );

/// An admitted helper `h1` whose offer the server flags as a direct author
/// forward (#496).
BeaconViewState _admittedDirectState({
  List<ForwardEdge> viewerForwardEdges = const [],
  bool forwardsLoaded = true,
  Profile? myProfile,
}) => _peopleState(
  myProfile: myProfile,
  helpOffers: [
    TimelineHelpOffer(
      user: const Profile(id: 'h1', displayName: 'Helper'),
      message: 'I have a couch',
      createdAt: _t,
      updatedAt: _t,
      roomAccess: RoomAccessBits.admitted,
      isDirectAuthorForward: true,
    ),
  ],
  roomParticipants: [
    BeaconParticipant(
      id: 'p-h1',
      beaconId: 'B1',
      userId: 'h1',
      userTitle: 'Helper',
      role: BeaconParticipantRoleBits.helper,
      status: BeaconParticipantStatusBits.committed,
      roomAccess: RoomAccessBits.admitted,
      createdAt: _t,
      updatedAt: _t,
    ),
  ],
  viewerForwardEdges: viewerForwardEdges,
  forwardsLoaded: forwardsLoaded,
);

Widget _wrapPeople(Widget child) {
  return MaterialApp(
    theme: TenturaTheme.light(),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('en'),
    home: MultiBlocProvider(
      providers: [
        BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
        BlocProvider<ScreenCubit>(create: (_) => ScreenCubit.local()),
        BlocProvider<BeaconViewCubit>.value(value: _MockBeaconViewCubit()),
      ],
      child: Scaffold(body: child),
    ),
  );
}

Future<void> _pumpOfferDetails(
  WidgetTester tester,
  BeaconViewCubit detail,
  L10n l10n,
) async {
  // Use the spacious Request view so that YOU spells out its count.
  tester.view.physicalSize = requestsDesktop;
  final threads = ThreadsCubit(
    beaconId: detail.state.beacon.id,
    beaconThreadsCase: buildTestBeaconThreadsCaseForView(
      RoomReadWatermarkStore.testing(),
    ),
  );
  addTearDown(threads.close);
  await tester.pumpPeopleTagsWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      locale: const Locale('en'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: MultiBlocProvider(
          providers: [
            BlocProvider<BeaconViewCubit>.value(value: detail),
            BlocProvider<ThreadsCubit>.value(value: threads),
            BlocProvider<ProfileCubit>.value(value: GetIt.I<ProfileCubit>()),
            BlocProvider(create: (_) => ScreenCubit.local()),
          ],
          child: Scaffold(
            body: SingleChildScrollView(
              child: BlocBuilder<BeaconViewCubit, BeaconViewState>(
                builder: (context, state) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    BeaconHudMetadataTable(
                      buildEntries: (width) =>
                          buildBeaconViewHudMetadataEntries(
                            context,
                            rowWidth: width,
                            state: state,
                          ),
                    ),
                    BeaconSurfaceTabs(
                      isSplit: false,
                      selectedSurface: BeaconSurface.people,
                      onSurfaceSelected: (_) {},
                    ),
                    BeaconPeopleTabBody(
                      state: state,
                      beaconViewCubit: detail,
                      l10n: l10n,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

String _renderedText(WidgetTester tester, Finder match) => tester
    .widgetList<Text>(match)
    .map((text) => text.textSpan?.toPlainText() ?? text.data)
    .join(', ');

void _offerDecisionTests() {
  group('Offer decisions on the desk and Request', () {
    setUpRequestsTitleTests();

    testWidgets('the desk review action, People badge, and YOU line count '
        'the same offers from the server', (tester) async {
      final cases = [
        ('ordinary pending', DeskOfferWireServer(), 1),
        for (final status in [BeaconStatus.open, BeaconStatus.needsMoreHelp])
          (
            'pending backup in ${status.name}',
            DeskOfferWireServer()
              ..status = status
              ..backup = true,
            1,
          ),
        (
          'backup parked in Enough help',
          DeskOfferWireServer()
            ..status = BeaconStatus.enoughHelp
            ..backup = true,
          0,
        ),
        ('withdrawn', DeskOfferWireServer()..withdrawn = true, 0),
        ('answered', DeskOfferWireServer()..resolved = true, 0),
        ('already admitted', DeskOfferWireServer()..admitted = true, 0),
        (
          'viewer is not the author',
          DeskOfferWireServer()..viewerIsAuthor = false,
          0,
        ),
        (
          'backup already kept as standby',
          DeskOfferWireServer()
            ..status = BeaconStatus.needsMoreHelp
            ..backup = true
            ..resolved = true,
          0,
        ),
        for (final count in [2, 3])
          (
            '$count actionable offers among stale and duplicate receipts',
            mixedDeskOffers(count),
            count,
          ),
      ];
      final l10n = lookupL10n(const Locale('en'));
      final deskReview = RegExp(
        r'^(?:Respond|Review (?:help )?offers?(?: \(\d+\))?)$',
        caseSensitive: false,
      );
      final youReview = RegExp(r'^Review \d+ offers?$', caseSensitive: false);
      final actual = <String, ({String desk, String people, String you})>{};
      for (final (label, server, _) in cases) {
        if (server.offers.isEmpty) server.helper = firstDeskHelper;
        // Deliberately allow an older receipt while the offer has changed.
        // Keeping an offer as standby instead settles its receipt; the
        // backup row itself otherwise stays unchanged.
        if (label != 'backup already kept as standby') {
          server.liveReceiptOverride = true;
        }
        late String deskActions;
        await withOfferDesk(
          tester,
          server,
          (_, sent, _, _) async {
            expect(requestsChipRow, findsOneWidget);
            expect(
              sent.map((r) => r.operationName),
              contains('MyWorkAttention'),
            );
            if (server.viewerIsAuthor) expect(wireOfferCard, findsOneWidget);
            deskActions = _renderedText(
              tester,
              descendantOf(
                wireOfferCard,
                find.textContaining(deskReview),
              ),
            );
          },
          checkDetail: (detail, sent) async {
            expect(
              sent
                  .where((r) => r.operationName == 'BeaconFetchById')
                  .map((r) => r.variables['id']),
              contains(offerDeskId),
            );
            expect(
              sent
                  .where((r) => r.operationName == 'HelpOffersWithCoordination')
                  .map((r) => r.variables['beaconId']),
              contains(offerDeskId),
            );
            expect(detail.state.beacon.status, server.status);
            expect(
              detail.state.helpOffers.map((offer) => offer.user.id),
              unorderedEquals([
                if (server.helper case final helper?) helper.id,
                for (final offer in server.offers) offer.person.id,
              ]),
            );
            await _pumpOfferDetails(tester, detail, l10n);

            final peopleBody = find.byType(BeaconPeopleTabBody);
            expect(peopleBody, findsOneWidget);
            if (label == 'ordinary pending') {
              expect(
                descendantOf(
                  peopleBody,
                  peopleSectionHeader('Offers to review'),
                ),
                findsOneWidget,
              );
            }
            final peopleTab = find.byKey(TestIds.key(TestIds.beaconTabPeople));
            expect(peopleTab, findsOneWidget);
            final peopleBadge = descendantOf(
              peopleTab,
              find.byType(TenturaCountBadge),
            );
            actual[label] = (
              desk: deskActions,
              people: _renderedText(
                tester,
                descendantOf(peopleBadge, find.byType(Text)),
              ),
              you: _renderedText(
                tester,
                descendantOf(
                  find.byType(BeaconHudMetadataTable),
                  find.textContaining(youReview),
                ),
              ),
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
      expect(actual, {
        for (final (label, _, count) in cases)
          label: (
            desk: switch (count) {
              0 => '',
              1 => 'Review offer',
              _ => 'Review offers ($count)',
            },
            people: count == 0 ? '' : '$count',
            you: count == 0 ? '' : l10n.beaconHudYouAuthorReview(count),
          ),
      });
    });
  });
}

void main() {
  _offerDecisionTests();
  _sectionTests();
  setUpAll(loadBundledBodyFont);
  setUp(() {
    _state = _peopleState(
      helpOffers: [
        TimelineHelpOffer(
          user: const Profile(id: 'h1', displayName: 'Helper'),
          message: 'I can help',
          createdAt: _t,
          updatedAt: _t,
        ),
      ],
    );
  });

  for (final usesRoster in [true, false]) {
    testWidgets(
      'People lens renders the helper photo ${usesRoster ? 'from the admitted roster fallback' : 'from the admitted room list'}',
      (tester) async {
        const helperId = 'helper-with-photo';
        final helper = BeaconParticipant(
          id: 'p-helper',
          beaconId: 'B1',
          userId: helperId,
          userTitle: 'Ann',
          userHasPicture: true,
          userImageId: 'ann-photo',
          role: BeaconParticipantRoleBits.helper,
          status: 0,
          roomAccess: RoomAccessBits.admitted,
          createdAt: _t,
          updatedAt: _t,
        );
        _state = _peopleState(
          roomParticipants: [helper],
          admittedHelperRoster: usesRoster
              ? const [Profile(id: helperId)]
              : const [],
        );
        await tester.pumpPeopleTagsWidget(
          _wrapPeople(
            BeaconPeopleTabBody(
              state: _state,
              beaconViewCubit: _MockBeaconViewCubit(),
              l10n: lookupL10n(const Locale('en')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final tab = find.byType(BeaconPeopleTabBody);
        expect(
          find.descendant(of: tab, matching: find.text('Ann')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: tab, matching: participantPhoto(helperId)),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets('People tab counts the pending offers above Forwards', (
    tester,
  ) async {
    await tester.pumpPeopleTagsWidget(
      _wrapPeople(
        BeaconPeopleTabBody(
          state: _state,
          beaconViewCubit: _MockBeaconViewCubit(),
          l10n: lookupL10n(const Locale('en')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Forwards'), findsOneWidget);
    // #346: the author's own card is not counted as an active helper.
    expect(peopleSectionHeader('Helpers'), findsNothing);
    expect(find.text('You · Author'), findsOneWidget);
    _expectSectionCount(tester, 'Offers to review', 1, attention: true);
    expect(find.textContaining('Declined offers'), findsNothing);

    final heading = peopleSectionHeader('Offers to review');
    final tile = find.ancestor(of: heading, matching: find.byType(ListTile));
    final arrow = find.descendant(
      of: tile,
      matching: find.byIcon(Icons.expand_more),
    );
    expect(
      tester.getCenter(arrow).dy,
      closeTo(tester.getCenter(find.text('Offers to review')).dy, 1),
    );

    final offersTop = tester
        .getTopLeft(peopleSectionHeader('Offers to review'))
        .dy;
    final forwardsTop = tester.getTopLeft(peopleSectionHeader('Forwards')).dy;
    expect(offersTop, lessThan(forwardsTop));
  });

  testWidgets(
    'observer People tab shows the public helpers and author, not private offers',
    (
      tester,
    ) async {
      _state = _peopleState(
        accessLevel: BeaconAccessLevel.observer,
        myProfile: const Profile(id: 'obs', displayName: 'Observer'),
        admittedHelperRoster: const [
          Profile(id: 'h1', displayName: 'Helper One'),
          Profile(id: 'h2', displayName: 'Helper Two'),
        ],
        helpOffers: [
          TimelineHelpOffer(
            user: const Profile(id: 'w1', displayName: 'Willing'),
            message: 'I can help',
            createdAt: _t,
            updatedAt: _t,
          ),
        ],
      );

      await tester.pumpPeopleTagsWidget(
        _wrapPeople(
          BeaconPeopleTabBody(
            state: _state,
            beaconViewCubit: _MockBeaconViewCubit(),
            l10n: lookupL10n(const Locale('en')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // #346: two helpers; the author is listed separately and not counted.
      _expectSectionCount(tester, 'Helpers', 2);
      expect(find.text('Author'), findsOneWidget);
      expect(find.text('Helper One'), findsOneWidget);
      expect(find.text('Helper Two'), findsOneWidget);
      expect(find.text('Forwards'), findsNothing);
      expect(find.textContaining('Willing to help'), findsNothing);
      expect(find.text('Willing'), findsNothing);
    },
  );

  testWidgets(
    'Forwards starts open and uses the loaded trail without another read',
    (
      tester,
    ) async {
      final cubit = _MockBeaconViewCubit();
      _state = _peopleState(
        helpOffers: [
          TimelineHelpOffer(
            user: const Profile(id: 'h1', displayName: 'Helper'),
            message: 'I can help',
            createdAt: _t,
            updatedAt: _t,
          ),
        ],
        viewerForwardEdges: [
          ForwardEdge(
            id: 'e1',
            beaconId: 'B1',
            createdAt: _t,
            sender: const Profile(id: 'auth', displayName: 'Author'),
            recipient: const Profile(id: 'h1', displayName: 'Helper'),
            note: 'please help',
          ),
        ],
        forwardsLoaded: true,
      );

      await tester.pumpPeopleTagsWidget(
        _wrapPeople(
          SingleChildScrollView(
            child: BeaconPeopleTabBody(
              state: _state,
              beaconViewCubit: cubit,
              l10n: lookupL10n(const Locale('en')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // #396: the forward to someone who offered help is still the trail.
      _expectSectionCount(tester, 'Forwards', 1);
      expect(find.text('please help'), findsOneWidget);
      final graphButtons = find.byWidgetPredicate(
        (w) => w is IconButton && w.tooltip == 'Show in Field',
      );
      expect(graphButtons, findsOneWidget);

      expect(cubit.loadForwardsCalls, 0);
      // One card (Willing to help) and one trail row.
      expect(find.text('Helper'), findsNWidgets(2));
      expect(
        find.descendant(
          of: find.byType(UnifiedForwardRow),
          matching: find.text('Helper'),
        ),
        findsOneWidget,
      );
    },
  );

  for (final bucket in ['active', 'willing', 'not fitting', 'backup']) {
    for (final inbound in [false, true]) {
      testWidgets(
        '$bucket person has one card and keeps the ${inbound ? 'inbound' : 'outgoing'} forward in the trail',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(800, 1600));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          const helper = Profile(id: 'h1', displayName: 'Helper');
          const author = Profile(id: 'auth', displayName: 'Author');
          _state = _peopleState(
            helpOffers: [
              TimelineHelpOffer(
                user: helper,
                message: 'I can help',
                createdAt: _t,
                updatedAt: _t,
                offerKind: bucket == 'backup' ? 1 : 0,
                roomAccess: bucket == 'active' ? RoomAccessBits.admitted : null,
                coordinationResponse: bucket == 'not fitting'
                    ? CoordinationResponseType.notSuitable
                    : null,
              ),
              // Backup offers must not duplicate a higher-priority primary offer.
              TimelineHelpOffer(
                user: helper,
                message: 'Backup',
                createdAt: _t,
                updatedAt: _t,
                offerKind: 1,
              ),
            ],
            viewerForwardEdges: [
              ForwardEdge(
                id: 'e1',
                beaconId: 'B1',
                createdAt: _t,
                sender: inbound ? helper : author,
                recipient: inbound ? author : helper,
                note: 'please help',
              ),
            ],
            forwardsLoaded: true,
          );
          await tester.pumpPeopleTagsWidget(
            _wrapPeople(
              BeaconPeopleTabBody(
                state: _state,
                beaconViewCubit: _MockBeaconViewCubit(),
                l10n: lookupL10n(const Locale('en')),
              ),
            ),
          );
          await tester.pumpAndSettle();
          if (bucket == 'not fitting') {
            await tester.ensureVisible(find.text('Declined offers'));
            await tester.tap(find.text('Declined offers'));
            await tester.pumpAndSettle();
          }
          // People sections stay exclusive: one card. Forwards is the
          // trail (#396, #496): the forward stays, as one row.
          final row = find.byType(UnifiedForwardRow);
          expect(row, findsOneWidget);
          expect(
            find.descendant(of: row, matching: find.text('Helper')),
            findsOneWidget,
          );
          expect(find.text('Helper'), findsNWidgets(2));
          expect(
            find.descendant(
              of: find.byType(HelpOfferTile),
              matching: find.text('Helper'),
            ),
            findsOneWidget,
          );
          _expectSectionCount(tester, 'Forwards', 1);
          expect(find.text('please help'), findsOneWidget);
        },
      );
    }
  }

  testWidgets(
    'a forward-only recipient has one trail row and keeps it after moving to Active',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const helper = Profile(id: 'h1', displayName: 'Helper');
      final edges = [
        for (final id in ['e1', 'e2'])
          ForwardEdge(
            id: id,
            beaconId: 'B1',
            createdAt: _t,
            sender: const Profile(id: 'auth', displayName: 'Author'),
            recipient: helper,
            note: 'please help',
          ),
      ];
      Future<void> render(List<TimelineHelpOffer> offers) async {
        _state = _peopleState(
          helpOffers: offers,
          viewerForwardEdges: edges,
          forwardsLoaded: true,
        );
        await tester.pumpPeopleTagsWidget(
          _wrapPeople(
            BeaconPeopleTabBody(
              state: _state,
              beaconViewCubit: _MockBeaconViewCubit(),
              l10n: lookupL10n(const Locale('en')),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await render([]);
      expect(find.text('Helper'), findsOneWidget);
      _expectSectionCount(tester, 'Forwards', 1);
      await render([
        TimelineHelpOffer(
          user: helper,
          message: 'I can help',
          createdAt: _t,
          updatedAt: _t,
          roomAccess: RoomAccessBits.admitted,
        ),
      ]);
      // #346: one helper; the author is not counted.
      _expectSectionCount(tester, 'Helpers', 1);
      // #396: offering help moves the card, not the forward.
      _expectSectionCount(tester, 'Forwards', 1);
      expect(find.text('please help'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(UnifiedForwardRow),
          matching: find.text('Helper'),
        ),
        findsOneWidget,
      );
    },
  );

  // #396: the spread of a request is history, not current membership. A
  // recipient who later withdraws their offer keeps the viewer's forward
  // edge in People > Forwards, and that row says they withdrew.
  testWidgets(
    'forward to a helper who later withdrew stays in Forwards, marked withdrawn',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const helper = Profile(id: 'h1', displayName: 'Helper');
      final l10n = lookupL10n(const Locale('en'));
      _state = _peopleState(
        helpOffers: [
          TimelineHelpOffer(
            user: helper,
            message: 'I can help',
            createdAt: _t,
            updatedAt: _t,
            // Repro: the author accepted the offer, then the helper withdrew.
            roomAccess: RoomAccessBits.admitted,
            isWithdrawn: true,
          ),
        ],
        viewerForwardEdges: [
          ForwardEdge(
            id: 'e1',
            beaconId: 'B1',
            createdAt: _t,
            sender: const Profile(id: 'auth', displayName: 'Author'),
            recipient: helper,
            note: 'please help',
          ),
        ],
        forwardsLoaded: true,
      );
      await tester.pumpPeopleTagsWidget(
        _wrapPeople(
          BeaconPeopleTabBody(
            state: _state,
            beaconViewCubit: _MockBeaconViewCubit(),
            l10n: l10n,
          ),
        ),
      );
      await tester.pumpAndSettle();

      _expectSectionCount(tester, 'Forwards', 1);

      expect(find.text(l10n.beaconForwardsEmpty), findsNothing);
      final row = find.byType(UnifiedForwardRow);
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.text('Helper')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text('please help')),
        findsOneWidget,
      );
      // The withdrawn state is the row's reaction, not a delivery hint.
      expect(
        find.descendant(of: row, matching: find.text(l10n.forwardWithdrawn)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row,
          matching: find.text(l10n.forwardStatusNotYetSeen),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: row,
          matching: find.text(l10n.forwardReactionHelpOffered),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'withdrawn forward recipient stays in Forwards even with a read receipt',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const helper = Profile(id: 'h2', displayName: 'Helper Two');
      final l10n = lookupL10n(const Locale('en'));
      _state = _peopleState(
        helpOffers: [
          // A still-pending offer from someone else keeps the other folds
          // populated; it must not disturb the Forwards count.
          TimelineHelpOffer(
            user: const Profile(id: 'h1', displayName: 'Helper'),
            message: 'I can help',
            createdAt: _t,
            updatedAt: _t,
          ),
          TimelineHelpOffer(
            user: helper,
            message: 'On it',
            createdAt: _t,
            updatedAt: _t,
            isWithdrawn: true,
          ),
        ],
        viewerForwardEdges: [
          ForwardEdge(
            id: 'e2',
            beaconId: 'B1',
            createdAt: _t,
            sender: const Profile(id: 'auth', displayName: 'Author'),
            recipient: helper,
            recipientReadAt: _t,
          ),
        ],
        forwardsLoaded: true,
      );
      await tester.pumpPeopleTagsWidget(
        _wrapPeople(
          BeaconPeopleTabBody(
            state: _state,
            beaconViewCubit: _MockBeaconViewCubit(),
            l10n: l10n,
          ),
        ),
      );
      await tester.pumpAndSettle();

      _expectSectionCount(tester, 'Forwards', 1);

      final row = find.byType(UnifiedForwardRow);
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.text('Helper Two')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text(l10n.forwardWithdrawn)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text(l10n.forwardStatusSeen)),
        findsNothing,
      );
    },
  );

  testWidgets(
    'a withdrawn offer followed by a live offer is Willing, and the forward row is not marked withdrawn',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const helper = Profile(id: 'h1', displayName: 'Helper');
      final l10n = lookupL10n(const Locale('en'));
      _state = _peopleState(
        helpOffers: [
          TimelineHelpOffer(
            user: helper,
            message: 'Earlier offer',
            createdAt: _t,
            updatedAt: _t,
            isWithdrawn: true,
          ),
          TimelineHelpOffer(
            user: helper,
            message: 'I can help again',
            createdAt: _t.add(const Duration(days: 1)),
            updatedAt: _t.add(const Duration(days: 1)),
          ),
        ],
        viewerForwardEdges: [
          ForwardEdge(
            id: 'e1',
            beaconId: 'B1',
            createdAt: _t,
            sender: const Profile(id: 'auth', displayName: 'Author'),
            recipient: helper,
            note: 'please help',
          ),
        ],
        forwardsLoaded: true,
      );
      await tester.pumpPeopleTagsWidget(
        _wrapPeople(
          BeaconPeopleTabBody(
            state: _state,
            beaconViewCubit: _MockBeaconViewCubit(),
            l10n: l10n,
          ),
        ),
      );
      await tester.pumpAndSettle();

      _expectSectionCount(tester, 'Offers to review', 1, attention: true);
      _expectSectionCount(tester, 'Forwards', 1);

      expect(find.byType(UnifiedForwardRow), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(UnifiedForwardRow),
          matching: find.text(l10n.forwardWithdrawn),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'closing and reopening Forwards does not collapse Offers to review',
    (
      tester,
    ) async {
      const compact = Size(500, 812);
      await tester.binding.setSurfaceSize(compact);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final cubit = _MockBeaconViewCubit();
      await tester.pumpPeopleTagsWidget(
        MediaQuery(
          data: const MediaQueryData(size: compact),
          child: _wrapPeople(
            SingleChildScrollView(
              child: BeaconPeopleTabBody(
                state: _state,
                beaconViewCubit: cubit,
                l10n: lookupL10n(const Locale('en')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The pending offer stays visible whichever state Forwards is in.
      expect(find.text('Helper'), findsOneWidget);

      final forwards = peopleSectionHeader('Forwards');
      await tester.ensureVisible(forwards);
      await tester.tap(forwards);
      await tester.pumpAndSettle();
      expect(find.text('Helper'), findsOneWidget);
      expect(cubit.loadForwardsCalls, 0);
      await tester.tap(forwards);
      await tester.pumpAndSettle();
      expect(cubit.loadForwardsCalls, 1);
      expect(find.text('Helper'), findsOneWidget);
    },
  );

  testWidgets('author sees pending offers above active helpers', (
    tester,
  ) async {
    await tester.pumpPeopleTagsWidget(
      _wrapPeople(
        SingleChildScrollView(
          child: BeaconPeopleTabBody(
            state: _state.copyWith(
              admittedHelperRoster: const [
                Profile(id: 'active', displayName: 'Active person'),
              ],
            ),
            beaconViewCubit: _MockBeaconViewCubit(),
            l10n: lookupL10n(const Locale('en')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final willingTop = tester
        .getTopLeft(peopleSectionHeader('Offers to review'))
        .dy;
    final activeTop = tester.getTopLeft(peopleSectionHeader('Helpers')).dy;
    expect(willingTop, lessThan(activeTop));
    _expectSectionCount(tester, 'Helpers', 1);
    expect(find.text('Active person'), findsOneWidget);
    expect(find.text('Helper'), findsOneWidget);
  });

  testWidgets('Declined offers fold is collapsed by default', (tester) async {
    _state = _peopleState(
      helpOffers: [
        TimelineHelpOffer(
          user: const Profile(id: 'h2', displayName: 'Rejected'),
          message: '',
          createdAt: _t,
          updatedAt: _t,
          coordinationResponse: CoordinationResponseType.notSuitable,
        ),
      ],
    );
    await tester.pumpPeopleTagsWidget(
      _wrapPeople(
        BeaconPeopleTabBody(
          state: _state,
          beaconViewCubit: _MockBeaconViewCubit(),
          l10n: lookupL10n(const Locale('en')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    _expectSectionCount(tester, 'Declined offers', 1);
    expect(find.text('Rejected'), findsNothing);
    await tester.ensureVisible(find.text('Declined offers'));
    await tester.tap(find.text('Declined offers'));
    await tester.pumpAndSettle();
    expect(find.text('Rejected'), findsOneWidget);
  });

  testWidgets(
    'compact People keeps pending offers open when decline history opens',
    (
      tester,
    ) async {
      const compact = Size(500, 812);
      await tester.binding.setSurfaceSize(compact);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      _state = _peopleState(
        helpOffers: [
          TimelineHelpOffer(
            user: const Profile(id: 'h1', displayName: 'Helper'),
            message: 'I can help',
            createdAt: _t,
            updatedAt: _t,
          ),
          TimelineHelpOffer(
            user: const Profile(id: 'h2', displayName: 'Rejected'),
            message: '',
            createdAt: _t,
            updatedAt: _t,
            coordinationResponse: CoordinationResponseType.notSuitable,
          ),
        ],
      );

      await tester.pumpPeopleTagsWidget(
        MediaQuery(
          data: const MediaQueryData(size: compact),
          child: _wrapPeople(
            SingleChildScrollView(
              child: BeaconPeopleTabBody(
                state: _state,
                beaconViewCubit: _MockBeaconViewCubit(),
                l10n: lookupL10n(const Locale('en')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The pending section and the separate author are not history folds.
      expect(find.text('Helper'), findsOneWidget);
      expect(find.text('You · Author'), findsOneWidget);
      await tester.ensureVisible(find.text('Declined offers'));
      await tester.tap(find.text('Declined offers'));
      await tester.pumpAndSettle();

      expect(find.text('Rejected'), findsOneWidget);
      expect(find.text('Helper'), findsOneWidget);
    },
  );

  testWidgets('End participation visible when stake is acknowledged', (
    tester,
  ) async {
    _state = _peopleState(
      helpOffers: [
        TimelineHelpOffer(
          user: const Profile(id: 'h1', displayName: 'Helper'),
          message: 'I can help',
          createdAt: _t,
          updatedAt: _t,
          stakeState: CommitmentStakeState.acknowledged,
          roomAccess: RoomAccessBits.admitted,
        ),
      ],
      roomParticipants: [
        BeaconParticipant(
          id: 'p-h1',
          beaconId: 'B1',
          userId: 'h1',
          userTitle: 'Helper',
          role: BeaconParticipantRoleBits.helper,
          status: BeaconParticipantStatusBits.committed,
          roomAccess: RoomAccessBits.admitted,
          createdAt: _t,
          updatedAt: _t,
        ),
      ],
    );

    await tester.pumpPeopleTagsWidget(
      _wrapPeople(
        BeaconPeopleTabBody(
          state: _state,
          beaconViewCubit: _MockBeaconViewCubit(),
          l10n: lookupL10n(const Locale('en')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('End participation'), findsNothing);
    await openPersonCardMenu(
      tester,
      card: find.widgetWithText(HelpOfferTile, 'Helper'),
    );
    expect(find.text('End participation'), findsOneWidget);
    expect(find.text('Remove from discussion'), findsNothing);
    expect(find.text('Participation ended'), findsNothing);
  });

  testWidgets('End participation hidden after release stake state', (
    tester,
  ) async {
    _state = _peopleState(
      helpOffers: [
        TimelineHelpOffer(
          user: const Profile(id: 'h1', displayName: 'Helper'),
          message: 'I can help',
          createdAt: _t,
          updatedAt: _t,
          stakeState: CommitmentStakeState.released,
          roomAccess: RoomAccessBits.admitted,
        ),
      ],
      roomParticipants: [
        BeaconParticipant(
          id: 'p-h1',
          beaconId: 'B1',
          userId: 'h1',
          userTitle: 'Helper',
          role: BeaconParticipantRoleBits.helper,
          status: BeaconParticipantStatusBits.committed,
          roomAccess: RoomAccessBits.admitted,
          createdAt: _t,
          updatedAt: _t,
        ),
      ],
    );

    await tester.pumpPeopleTagsWidget(
      _wrapPeople(
        BeaconPeopleTabBody(
          state: _state,
          beaconViewCubit: _MockBeaconViewCubit(),
          l10n: lookupL10n(const Locale('en')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('End participation'), findsNothing);
    expect(find.text('Participation ended'), findsOneWidget);
  });

  testWidgets('shows direct-forward chip for author when flagged', (
    tester,
  ) async {
    _state = _peopleState(
      helpOffers: [
        TimelineHelpOffer(
          user: const Profile(id: 'h1', displayName: 'Helper'),
          message: 'I can help',
          createdAt: _t,
          updatedAt: _t,
          isDirectAuthorForward: true,
        ),
      ],
      // #496: the chip follows the trail People › Forwards shows.
      viewerForwardEdges: [_authorForwardTo('h1')],
      forwardsLoaded: true,
    );

    await tester.pumpPeopleTagsWidget(
      _wrapPeople(
        BeaconPeopleTabBody(
          state: _state,
          beaconViewCubit: _MockBeaconViewCubit(),
          l10n: lookupL10n(const Locale('en')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Forwarded by you'), findsOneWidget);
  });

  // #496: "Forwarded by you" is the author's edge; a steward's own trail
  // (People › Forwards) does not hold it, so the steward's card must not
  // claim it.
  testWidgets('steward does not see "Forwarded by you" for the author edge', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const steward = Profile(id: 's1', displayName: 'Steward');
    _state = _peopleState(
      myProfile: steward,
      helpOffers: [
        TimelineHelpOffer(
          user: const Profile(id: 'h1', displayName: 'Helper'),
          message: 'I can help',
          createdAt: _t,
          updatedAt: _t,
          isDirectAuthorForward: true,
        ),
      ],
      roomParticipants: [
        BeaconParticipant(
          id: 'p-s1',
          beaconId: 'B1',
          userId: 's1',
          userTitle: 'Steward',
          role: BeaconParticipantRoleBits.steward,
          status: BeaconParticipantStatusBits.committed,
          roomAccess: RoomAccessBits.admitted,
          createdAt: _t,
          updatedAt: _t,
        ),
      ],
    );

    await tester.pumpPeopleTagsWidget(
      _wrapPeople(
        BeaconPeopleTabBody(
          state: _state,
          beaconViewCubit: _MockBeaconViewCubit(),
          l10n: lookupL10n(const Locale('en')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(_state.isAuthorOrSteward, isTrue);
    expect(find.text('Forwarded by you'), findsNothing);
  });

  // #396: cancellation is not deletion. A forward the viewer cancelled stays
  // in their trail, saying so; a forward someone cancelled towards the
  // viewer is not how the request reached them.
  testWidgets('a cancelled forward stays in the trail, marked cancelled', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final l10n = lookupL10n(const Locale('en'));
    _state = _peopleState(
      viewerForwardEdges: [
        ForwardEdge(
          id: 'e1',
          beaconId: 'B1',
          createdAt: _t,
          sender: const Profile(id: 'auth', displayName: 'Author'),
          recipient: const Profile(id: 'r1', displayName: 'Recipient'),
          note: 'taken back',
          cancelledAt: _t.add(const Duration(minutes: 5)),
        ),
        ForwardEdge(
          id: 'e2',
          beaconId: 'B1',
          createdAt: _t,
          sender: const Profile(id: 'x1', displayName: 'Other Sender'),
          recipient: const Profile(id: 'auth', displayName: 'Author'),
          note: 'never mind',
          cancelledAt: _t.add(const Duration(minutes: 5)),
        ),
      ],
      forwardsLoaded: true,
    );

    await tester.pumpPeopleTagsWidget(
      _wrapPeople(
        BeaconPeopleTabBody(
          state: _state,
          beaconViewCubit: _MockBeaconViewCubit(),
          l10n: l10n,
        ),
      ),
    );
    await tester.pumpAndSettle();

    _expectSectionCount(tester, 'Forwards', 1);

    final row = find.byType(UnifiedForwardRow);
    expect(row, findsOneWidget);
    expect(
      find.descendant(of: row, matching: find.text('Recipient')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row,
        matching: find.text(l10n.forwardStatusCancelled),
      ),
      findsOneWidget,
    );
    expect(find.text('Other Sender'), findsNothing);
    expect(find.text('never mind'), findsNothing);
  });

  testWidgets('direct-forward offers sort above others in willing section', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1200));

    _state = _peopleState(
      helpOffers: [
        TimelineHelpOffer(
          user: const Profile(id: 'h1', displayName: 'Helper Later'),
          message: 'first',
          createdAt: _t,
          updatedAt: _t,
        ),
        TimelineHelpOffer(
          user: const Profile(id: 'h2', displayName: 'Helper Direct'),
          message: 'second',
          createdAt: _t,
          updatedAt: _t,
          isDirectAuthorForward: true,
        ),
      ],
      viewerForwardEdges: [_authorForwardTo('h2')],
      forwardsLoaded: true,
    );

    await tester.pumpPeopleTagsWidget(
      _wrapPeople(
        BeaconPeopleTabBody(
          state: _state,
          beaconViewCubit: _MockBeaconViewCubit(),
          l10n: lookupL10n(const Locale('en')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final directTop = tester.getTopLeft(find.text('Helper Direct')).dy;
    final laterTop = tester.getTopLeft(find.text('Helper Later')).dy;
    expect(directTop, lessThan(laterTop));

    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('own offer edit sheet starts with previous text (#147)', (
    tester,
  ) async {
    const helper = Profile(id: 'h1', displayName: 'Helper');
    const firstText = 'I can help Monday morning';
    _state = _peopleState(
      helpOffers: [
        TimelineHelpOffer(
          user: helper,
          message: firstText,
          createdAt: _t,
          updatedAt: _t,
        ),
      ],
    ).copyWith(myProfile: helper);
    final cubit = _MockBeaconViewCubit();

    await tester.pumpPeopleTagsWidget(
      _wrapPeople(
        BeaconPeopleTabBody(
          state: _state,
          beaconViewCubit: cubit,
          l10n: lookupL10n(const Locale('en')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(
      find.byKey(TestIds.key(TestIds.helpOfferMessage)),
    );
    expect(field.controller?.text, firstText);
  });

  testWidgets(
    'backup group shows header hint once and not on each tile',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final l10n = lookupL10n(const Locale('en'));
      const helper1 = Profile(id: 'h1', displayName: 'Helper One');
      const helper2 = Profile(id: 'h2', displayName: 'Helper Two');
      _state = _peopleState(
        helpOffers: [
          TimelineHelpOffer(
            user: helper1,
            message: 'Backup one',
            createdAt: _t,
            updatedAt: _t,
            offerKind: 1,
          ),
          TimelineHelpOffer(
            user: helper2,
            message: 'Backup two',
            createdAt: _t,
            updatedAt: _t,
            offerKind: 1,
          ),
        ],
        forwardsLoaded: true,
      );
      await tester.pumpPeopleTagsWidget(
        _wrapPeople(
          BeaconPeopleTabBody(
            state: _state,
            beaconViewCubit: _MockBeaconViewCubit(),
            l10n: l10n,
          ),
        ),
      );
      await tester.pumpAndSettle();

      _expectSectionCount(tester, 'Backup offers', 2);
      expect(find.text(l10n.helpOffersBackupGroupHint), findsOneWidget);
      expect(find.text(l10n.helpOfferBackupBadge), findsNWidgets(2));
      expect(find.text(l10n.helpOfferBackupHint), findsNothing);
      expect(find.text(l10n.helpOffersTabNoAuthorLabelYet), findsNothing);
    },
  );

  testWidgets("author's own row has no Edit / Withdraw and no edited marker", (
    tester,
  ) async {
    final l10n = lookupL10n(const Locale('en'));
    _state = _peopleState(
      admittedHelperRoster: const [
        Profile(id: 'h1', displayName: 'Helper One'),
      ],
      roomParticipants: [
        BeaconParticipant(
          id: 'p-auth',
          beaconId: 'B1',
          userId: 'auth',
          userTitle: 'Author',
          role: BeaconParticipantRoleBits.helper,
          status: BeaconParticipantStatusBits.committed,
          roomAccess: RoomAccessBits.admitted,
          createdAt: _t,
          updatedAt: _t.add(const Duration(days: 1)),
        ),
      ],
    );

    await tester.pumpPeopleTagsWidget(
      _wrapPeople(
        BeaconPeopleTabBody(
          state: _state,
          beaconViewCubit: _MockBeaconViewCubit(),
          l10n: l10n,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // #346: the author is listed, but only the one helper is counted.
    _expectSectionCount(tester, 'Helpers', 1);
    expect(find.text(l10n.helpOffersTabActionWithdraw), findsNothing);
    expect(find.text(l10n.helpOffersTabActionEdit), findsNothing);
    expect(find.textContaining(l10n.labelEdited), findsNothing);
  });

  testWidgets(
    'Helpers counts the two helpers and the author has a separate card',
    (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final l10n = lookupL10n(const Locale('en'));
      _state = _peopleState(
        admittedHelperRoster: const [
          Profile(id: 'h1', displayName: 'Helper One'),
          Profile(id: 'h2', displayName: 'Helper Two'),
        ],
      );

      await tester.pumpPeopleTagsWidget(
        _wrapPeople(
          BeaconPeopleTabBody(
            state: _state,
            beaconViewCubit: _MockBeaconViewCubit(),
            l10n: l10n,
          ),
        ),
      );
      await tester.pumpAndSettle();

      _expectSectionCount(tester, 'Helpers', 2);
      expect(find.byType(HelpOfferTile), findsNWidgets(2));
      expect(find.text('You · Author'), findsOneWidget);
      expect(find.text('Helper One'), findsOneWidget);
      expect(find.text('Helper Two'), findsOneWidget);
    },
  );

  group('#489 leaving stays possible while the Request is wrapping up', () {
    BeaconViewState acknowledgedHelperState(BeaconStatus status) {
      final base = _peopleState(
        helpOffers: [
          TimelineHelpOffer(
            user: const Profile(id: 'h1', displayName: 'Helper'),
            message: 'I can help',
            createdAt: _t,
            updatedAt: _t,
            stakeState: CommitmentStakeState.acknowledged,
            roomAccess: RoomAccessBits.admitted,
          ),
        ],
        roomParticipants: [
          BeaconParticipant(
            id: 'p-h1',
            beaconId: 'B1',
            userId: 'h1',
            userTitle: 'Helper',
            role: BeaconParticipantRoleBits.helper,
            status: BeaconParticipantStatusBits.committed,
            roomAccess: RoomAccessBits.admitted,
            createdAt: _t,
            updatedAt: _t,
          ),
        ],
      );
      return base.copyWith(beacon: base.beacon.copyWith(status: status));
    }

    BeaconViewState ownOfferState(BeaconStatus status) {
      const helper = Profile(id: 'h1', displayName: 'Helper');
      final base = _peopleState(
        helpOffers: [
          TimelineHelpOffer(
            user: helper,
            message: 'I can help Monday morning',
            createdAt: _t,
            updatedAt: _t,
          ),
        ],
        myProfile: helper,
      );
      return base.copyWith(beacon: base.beacon.copyWith(status: status));
    }

    Future<void> pumpPeople(WidgetTester tester) async {
      await tester.pumpPeopleTagsWidget(
        _wrapPeople(
          BeaconPeopleTabBody(
            state: _state,
            beaconViewCubit: _MockBeaconViewCubit(),
            l10n: lookupL10n(const Locale('en')),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('author still sees End participation in Wrapping up', (
      tester,
    ) async {
      final l10n = lookupL10n(const Locale('en'));
      _state = acknowledgedHelperState(BeaconStatus.reviewOpen);

      await pumpPeople(tester);
      // One tap away: a rare action does not stand on the card.
      expect(find.text(l10n.helpOfferReleaseCommitment), findsNothing);
      await openPersonCardMenu(
        tester,
        card: find.widgetWithText(HelpOfferTile, 'Helper'),
      );

      expect(find.text(l10n.helpOfferReleaseCommitment), findsOneWidget);
      expect(
        find.byKey(TestIds.key(TestIds.helpOfferRelease('h1'))),
        findsOneWidget,
      );
    });

    // The People tab shows End participation for an admitted backup helper;
    // the offer sheet leaves backup offers out (help_offer_tile_sheet_cubit
    // test). Each call site keeps its own rule.
    testWidgets('author sees End participation for an admitted backup helper', (
      tester,
    ) async {
      final base = acknowledgedHelperState(BeaconStatus.open);
      _state = base.copyWith(
        helpOffers: [
          for (final offer in base.helpOffers) offer.copyWith(offerKind: 1),
        ],
      );

      await pumpPeople(tester);
      await openPersonCardMenu(
        tester,
        card: find.widgetWithText(HelpOfferTile, 'Helper'),
      );

      expect(
        find.byKey(TestIds.key(TestIds.helpOfferRelease('h1'))),
        findsOneWidget,
      );
    });

    testWidgets('author sees no End participation once closed', (
      tester,
    ) async {
      final l10n = lookupL10n(const Locale('en'));
      _state = acknowledgedHelperState(BeaconStatus.closed);

      await pumpPeople(tester);
      await openPersonCardMenu(
        tester,
        card: find.widgetWithText(HelpOfferTile, 'Helper'),
      );

      expect(find.text(l10n.helpOfferReleaseCommitment), findsNothing);
    });

    testWidgets('helper still sees Withdraw on their own card in Wrapping up', (
      tester,
    ) async {
      final l10n = lookupL10n(const Locale('en'));
      _state = ownOfferState(BeaconStatus.reviewOpen);

      await pumpPeople(tester);

      expect(find.text(l10n.helpOffersTabActionWithdraw), findsOneWidget);
    });

    BeaconViewState mixedState(BeaconStatus status) {
      final base = acknowledgedHelperState(status);
      return base.copyWith(
        helpOffers: [
          ...base.helpOffers,
          TimelineHelpOffer(
            user: const Profile(id: 'h2', displayName: 'Newcomer'),
            message: 'I could also help',
            createdAt: _t,
            updatedAt: _t,
          ),
        ],
      );
    }

    testWidgets('open: a pending offer still gets Accept and Decline', (
      tester,
    ) async {
      // Control for the Wrapping-up case below.
      // Two cards with action rows do not fit the default 800x600 surface.
      await tester.binding.setSurfaceSize(const Size(800, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      _state = mixedState(BeaconStatus.open);

      await pumpPeople(tester);

      expect(
        find.byKey(TestIds.key(TestIds.helpOfferAccept('h2'))),
        findsOneWidget,
      );
      expect(
        find.byKey(TestIds.key(TestIds.helpOfferDecline('h2'))),
        findsOneWidget,
      );
    });

    testWidgets(
      'Wrapping up: End participation shows, but a pending offer gets no '
      'Accept or Decline',
      (tester) async {
        // Two cards with action rows do not fit the default 800x600 surface.
        await tester.binding.setSurfaceSize(const Size(800, 2000));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        _state = mixedState(BeaconStatus.reviewOpen);

        await pumpPeople(tester);

        expect(
          find.byKey(TestIds.key(TestIds.helpOfferAccept('h2'))),
          findsNothing,
        );
        expect(
          find.byKey(TestIds.key(TestIds.helpOfferDecline('h2'))),
          findsNothing,
        );
        await openPersonCardMenu(
          tester,
          card: find.widgetWithText(HelpOfferTile, 'Helper'),
        );
        expect(
          find.byKey(TestIds.key(TestIds.helpOfferRelease('h1'))),
          findsOneWidget,
        );
      },
    );

    testWidgets('helper sees no Withdraw on their own card once closed', (
      tester,
    ) async {
      final l10n = lookupL10n(const Locale('en'));
      _state = ownOfferState(BeaconStatus.closed);

      await pumpPeople(tester);

      expect(find.text(l10n.helpOffersTabActionWithdraw), findsNothing);
    });
  });

  // #496: the helper card's admission line comes from the same forward
  // trail as People › Forwards; with no forward there, no direct claim.
  group('admission line follows the Forwards trail (#496)', () {
    const directEn = 'You forwarded this request to them directly';
    const networkEn = 'Joined via the network';

    Future<void> pumpPeople(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpPeopleTagsWidget(
        _wrapPeople(
          BeaconPeopleTabBody(
            state: _state,
            beaconViewCubit: _MockBeaconViewCubit(),
            l10n: lookupL10n(const Locale('en')),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    // The admission line is a detail in the card's ⋮ menu.
    Future<void> openHelperMenu(WidgetTester tester) => openPersonCardMenu(
      tester,
      card: find.widgetWithText(HelpOfferTile, 'Helper'),
    );

    testWidgets('author: flagged direct but Forwards is empty: '
        'joined via the network', (tester) async {
      _state = _admittedDirectState();
      await pumpPeople(tester);

      // Forwards is loaded and shows no trail.
      _expectSectionCount(tester, 'Forwards', 0);
      await openHelperMenu(tester);
      expect(find.text(directEn), findsNothing);
      expect(find.text('Forwarded by you'), findsNothing);
      expect(find.text(networkEn), findsOneWidget);
    });

    testWidgets('author: Forwards not loaded yet: no direct claim', (
      tester,
    ) async {
      _state = _admittedDirectState(forwardsLoaded: false);
      await pumpPeople(tester);

      await openHelperMenu(tester);
      expect(find.text(directEn), findsNothing);
      expect(find.text(networkEn), findsOneWidget);
    });

    testWidgets('author: the forward was cancelled: no direct claim', (
      tester,
    ) async {
      _state = _admittedDirectState(
        viewerForwardEdges: [_authorForwardTo('h1', cancelled: true)],
      );
      await pumpPeople(tester);

      await openHelperMenu(tester);
      expect(find.text(directEn), findsNothing);
      expect(find.text(networkEn), findsOneWidget);
    });

    testWidgets('author: a live forward on the trail keeps the direct line', (
      tester,
    ) async {
      _state = _admittedDirectState(
        viewerForwardEdges: [_authorForwardTo('h1')],
      );
      await pumpPeople(tester);

      _expectSectionCount(tester, 'Forwards', 1);
      await openHelperMenu(tester);
      expect(find.text(directEn), findsOneWidget);
      expect(find.text(networkEn), findsNothing);
    });

    test('a flagged offer asks for the trail while it is unknown', () {
      expect(
        _admittedDirectState(forwardsLoaded: false).needsTrailForDirectForward,
        isTrue,
      );
      expect(_admittedDirectState().needsTrailForDirectForward, isFalse);
      // A steward's cards keep the server flag; no trail read is needed.
      expect(
        _admittedDirectState(
          forwardsLoaded: false,
          myProfile: const Profile(id: 's1', displayName: 'Steward'),
        ).needsTrailForDirectForward,
        isFalse,
      );
    });
  });

  testWidgets('a helper whose participation the author ended is listed '
      'under Participation ended, not Declined offers (#701)', (tester) async {
    _state = _peopleState(
      helpOffers: [
        TimelineHelpOffer(
          user: const Profile(id: 'h2', displayName: 'Helper Two'),
          message: 'I can help',
          createdAt: _t,
          updatedAt: _t,
          coordinationResponse: CoordinationResponseType.useful,
          roomAccess: RoomAccessBits.none,
          admissionAction: HelpOfferAdmissionAction.remove,
          lastRemoveReason: 'Plans changed',
          stakeState: CommitmentStakeState.released,
        ),
      ],
    );
    await tester.pumpPeopleTagsWidget(
      _wrapPeople(
        BeaconPeopleTabBody(
          state: _state,
          beaconViewCubit: _MockBeaconViewCubit(),
          l10n: lookupL10n(const Locale('en')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Declined offers'), findsNothing);
    _expectSectionCount(tester, 'Participation ended', 1);
    await tester.tap(find.text('Participation ended'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(HelpOfferTile),
        matching: find.text('Helper Two'),
      ),
      findsOneWidget,
    );
  });

  group('admitted helpers have no offer categories', () {
    final admitted = TimelineHelpOffer(
      user: const Profile(id: 'h1', displayName: 'Dave'),
      message: 'I have a truck',
      createdAt: _t,
      updatedAt: _t,
      coordinationResponse: CoordinationResponseType.useful,
      roomAccess: RoomAccessBits.admitted,
      admissionAction: HelpOfferAdmissionAction.accept,
    );

    Future<void> pump(WidgetTester tester) async {
      await tester.pumpPeopleTagsWidget(
        _wrapPeople(
          BeaconPeopleTabBody(
            state: _state,
            beaconViewCubit: _MockBeaconViewCubit(),
            l10n: lookupL10n(const Locale('en')),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('the author sees the message instead of category chips', (
      tester,
    ) async {
      _state = _peopleState(
        helpOffers: [admitted],
        admittedHelperRoster: const [Profile(id: 'h1', displayName: 'Dave')],
      );
      await pump(tester);

      expect(
        find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == 'ForwardCapabilityChips',
        ),
        findsNothing,
      );
      expect(find.text('I have a truck'), findsOneWidget);
    });

    testWidgets(
      'participant categories are not a fallback for an untyped offer',
      (
        tester,
      ) async {
        _state = _peopleState(
          helpOffers: [
            TimelineHelpOffer(
              user: const Profile(id: 'h1', displayName: 'Dave'),
              message: 'I have a truck',
              createdAt: _t,
              updatedAt: _t,
              roomAccess: RoomAccessBits.admitted,
            ),
          ],
          roomParticipants: [
            BeaconParticipant(
              id: 'p-h1',
              beaconId: 'B1',
              userId: 'h1',
              userTitle: 'Dave',
              role: BeaconParticipantRoleBits.helper,
              status: BeaconParticipantStatusBits.committed,
              roomAccess: RoomAccessBits.admitted,
              createdAt: _t,
              updatedAt: _t,
            ),
          ],
          admittedHelperRoster: const [Profile(id: 'h1', displayName: 'Dave')],
        );
        await pump(tester);

        expect(find.text('I have a truck'), findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'ForwardCapabilityChips',
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'an observer sees the helper without private text or categories',
      (
        tester,
      ) async {
        _state = _peopleState(
          accessLevel: BeaconAccessLevel.observer,
          myProfile: const Profile(id: 'obs', displayName: 'Observer'),
          helpOffers: [admitted],
          admittedHelperRoster: const [Profile(id: 'h1', displayName: 'Dave')],
        );
        await pump(tester);

        final name = find.text('Dave');
        expect(name, findsOneWidget);
        final row = find.ancestor(
          of: name,
          matching: find.byType(TenturaListRow),
        );
        expect(row, findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'ForwardCapabilityChips',
          ),
          findsNothing,
        );
        expect(
          find.descendant(of: row, matching: find.byType(RawChip)),
          findsNothing,
        );
        expect(find.text('I have a truck'), findsNothing);
      },
    );
  });

  // #533: a phone has no header pile, so the People tab rows carry the
  // team's presence.
  group('People tab rows show who is online (#533)', () {
    Future<void> pumpWithPresence(
      WidgetTester tester,
      Map<String, UserPresenceStatus> presence,
    ) async {
      await tester.binding.setSurfaceSize(const Size(375, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final base = _admittedDirectState();
      _state = base.copyWith(
        beacon: base.beacon.copyWith(
          admittedHelperUsers: const [Profile(id: 'h1', displayName: 'Helper')],
        ),
      );
      await tester.pumpPeopleTagsWidget(
        BlocProvider<PresenceCubit>.value(
          value: _PresenceCubit(presence),
          child: _wrapPeople(
            BeaconPeopleTabBody(
              state: _state,
              beaconViewCubit: _MockBeaconViewCubit(),
              l10n: lookupL10n(const Locale('en')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    List<bool> onlineFlags(WidgetTester tester) {
      final avatars = find.byWidgetPredicate(
        (w) => w is TenturaAvatar && w.profile.id == 'h1',
      );
      expect(avatars, findsWidgets);
      return [
        for (final a in tester.widgetList<TenturaAvatar>(avatars)) a.isOnline,
      ];
    }

    testWidgets('an online helper row has the dot and says online', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpWithPresence(tester, const {'h1': UserPresenceStatus.online});

      expect(onlineFlags(tester), contains(true));
      expect(find.bySemanticsLabel(RegExp('Helper, Online')), findsWidgets);
      semantics.dispose();
    });

    testWidgets('an offline helper row has no dot and no online label', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpWithPresence(tester, const {'h1': UserPresenceStatus.offline});

      expect(onlineFlags(tester), isNot(contains(true)));
      expect(find.bySemanticsLabel(RegExp('Online')), findsNothing);
      semantics.dispose();
    });

    testWidgets('someone outside the watched team gets no dot', (
      tester,
    ) async {
      // Presence data from another screen (a picker) must not leak a dot
      // onto a row of someone this screen does not watch.
      await tester.binding.setSurfaceSize(const Size(375, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      _state = _admittedDirectState();
      await tester.pumpPeopleTagsWidget(
        BlocProvider<PresenceCubit>.value(
          value: _PresenceCubit(const {'h1': UserPresenceStatus.online}),
          child: _wrapPeople(
            BeaconPeopleTabBody(
              state: _state,
              beaconViewCubit: _MockBeaconViewCubit(),
              l10n: lookupL10n(const Locale('en')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(onlineFlags(tester), isNot(contains(true)));
    });
  });
}

const _sectionAuthor = Profile(id: 'auth', displayName: 'Request Author');
const _pendingObserver = Profile(id: 'watcher', displayName: 'Observer');
const _observerOfferMessage = 'I can bring supplies';

BeaconViewState _populatedPeople({
  int offers = 1,
  int helpers = 1,
  int forwards = 1,
  bool observer = false,
}) {
  BeaconParticipant participant(Profile person, {bool author = false}) =>
      BeaconParticipant(
        id: 'p-${person.id}',
        beaconId: 'B1',
        userId: person.id,
        userTitle: person.displayName,
        role: author
            ? BeaconParticipantRoleBits.author
            : BeaconParticipantRoleBits.helper,
        status: BeaconParticipantStatusBits.committed,
        roomAccess: RoomAccessBits.admitted,
        createdAt: _t,
        updatedAt: _t,
      );
  final roster = [
    for (var i = 1; i <= helpers; i++)
      Profile(id: 'h$i', displayName: 'Helper $i'),
  ];
  final state = _peopleState(
    accessLevel: observer
        ? BeaconAccessLevel.observer
        : BeaconAccessLevel.author,
    myProfile: observer ? _pendingObserver : _sectionAuthor,
    forwardsLoaded: !observer,
    roomParticipants: observer
        ? const []
        : [
            participant(_sectionAuthor, author: true),
            ...roster.map(participant),
          ],
    admittedHelperRoster: roster,
    helpOffers: observer
        ? [
            TimelineHelpOffer(
              user: _pendingObserver,
              message: _observerOfferMessage,
              createdAt: _t,
              updatedAt: _t,
            ),
          ]
        : [
            for (var i = 1; i <= offers; i++)
              TimelineHelpOffer(
                user: Profile(id: 'o$i', displayName: 'Volunteer $i'),
                message: 'I can help',
                createdAt: _t.add(Duration(minutes: i)),
                updatedAt: _t.add(Duration(minutes: i)),
              ),
          ],
    viewerForwardEdges: [
      if (!observer)
        for (var i = 1; i <= forwards; i++)
          ForwardEdge(
            id: 'f$i',
            beaconId: 'B1',
            sender: _sectionAuthor,
            recipient: Profile(id: 'r$i', displayName: 'Recipient $i'),
            createdAt: _t,
          ),
    ],
  );
  return state.copyWith(
    beacon: state.beacon.copyWith(author: _sectionAuthor),
    offersRead: !observer && offers == 0
        ? BeaconContextSlice.loadedEmpty
        : BeaconContextSlice.loaded,
    membershipRead: observer
        ? BeaconContextSlice.unresolved
        : BeaconContextSlice.loaded,
    roomParticipantsLoaded: !observer,
  );
}

Finder _within(Finder parent, Finder match) =>
    find.descendant(of: parent, matching: match);

void _expectSectionCount(
  WidgetTester tester,
  String label,
  int count, {
  bool attention = false,
}) {
  final header = peopleSectionHeader(label);
  expect(header, findsOneWidget);
  final badge = _within(header, find.byType(TenturaCountBadge));
  expect(badge, findsOneWidget);
  expect(tester.widget<TenturaCountBadge>(badge).count, count);
  final text = _within(badge, find.text('$count'));
  expect(text, findsOneWidget);
  final tokens = tester.element(badge).tt;
  expect(
    tester.widget<Text>(text).style?.color,
    attention ? tokens.onAttentionCounter : tokens.onNeutralCounter,
  );
}

Future<void> _pumpPopulatedPeople(
  WidgetTester tester,
  BeaconViewState state, {
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
  double textScale = 1,
  FakeUiEffectPort? effects,
}) async {
  _state = state;
  final cubit = _MockBeaconViewCubit();
  await tester.pumpWidget(
    MaterialApp(
      theme: brightness == Brightness.dark
          ? TenturaTheme.dark()
          : TenturaTheme.light(),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: TenturaResponsiveScope(child: child!),
      ),
      home: MultiBlocProvider(
        providers: [
          BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
          BlocProvider<ScreenCubit>(create: (_) => ScreenCubit.local(effects)),
          BlocProvider<BeaconViewCubit>.value(value: cubit),
        ],
        child: Scaffold(
          body: SingleChildScrollView(
            child: BeaconPeopleTabBody(
              state: state,
              beaconViewCubit: cubit,
              l10n: lookupL10n(locale),
              peopleTagsEnabled: false,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void _sectionTests() {
  group('People tab ordering, expansion and layout', () {
    testWidgets('review offers, helpers, forwards and author appear in order', (
      tester,
    ) async {
      await _pumpPopulatedPeople(tester, _populatedPeople());
      _expectSectionCount(tester, 'Offers to review', 1, attention: true);
      _expectSectionCount(tester, 'Helpers', 1);
      _expectSectionCount(tester, 'Forwards', 1);

      final positions = [
        for (final section in ['Offers to review', 'Helpers', 'Forwards'])
          tester.getTopLeft(peopleSectionHeader(section)).dy,
        tester.getTopLeft(find.text('You · Author')).dy,
      ];
      for (var i = 1; i < positions.length; i++) {
        expect(positions[i], greaterThan(positions[i - 1]));
      }
    });

    for (final helpers in [0, 2]) {
      testWidgets('the author has a separate card with $helpers helpers', (
        tester,
      ) async {
        await _pumpPopulatedPeople(tester, _populatedPeople(helpers: helpers));
        expect(find.text('You · Author'), findsOneWidget);
        expect(
          find.textContaining(
            RegExp(r'active helpers|\(0\)', caseSensitive: false),
          ),
          findsNothing,
        );
        final helperRows = find.textContaining(RegExp(r'^Helper \d+$'));
        expect(helperRows, findsNWidgets(helpers));
        final header = peopleSectionHeader('Helpers');
        if (helpers == 0 && header.evaluate().isEmpty) return;

        _expectSectionCount(tester, 'Helpers', helpers);
        final forwards = peopleSectionHeader('Forwards');
        expect(forwards, findsOneWidget);
        final start = tester.getBottomLeft(header).dy;
        final end = tester.getTopLeft(forwards).dy;
        bool inHelpers(Finder row) {
          final y = tester.getCenter(row).dy;
          return y >= start && y < end;
        }

        for (var i = 0; i < helpers; i++) {
          expect(inHelpers(helperRows.at(i)), isTrue);
        }
        // A self row can be labelled "You" instead of the author's name.
        // Check the visible labels as well as avatars for this person.
        final authorLabels = find.textContaining(
          RegExp(r'^(?:Request Author|You|Author)(?:\s*·.*)?$'),
          findRichText: true,
        );
        for (final finder in [
          authorLabels,
          participantAvatar(_sectionAuthor.id),
        ]) {
          final count = finder.evaluate().length;
          for (var i = 0; i < count; i++) {
            expect(
              inHelpers(finder.at(i)),
              isFalse,
              reason:
                  'The author is shown separately, never in the Helpers body',
            );
          }
        }
        expect(
          tester.getCenter(find.text('You · Author')).dy,
          greaterThan(end),
        );
      });
    }

    testWidgets('the observer sees their offer and helpers and the author sees '
        'offers, helpers and forwards without expanding any section', (
      tester,
    ) async {
      await _pumpPopulatedPeople(
        tester,
        _populatedPeople(observer: true, helpers: 2),
      );
      // An observer receives the public roster and can see their own offer,
      // not the author's private People reads. Assert all supplied rows open.
      for (final row in [_observerOfferMessage, 'Helper 1', 'Helper 2']) {
        expect(
          find.text(row),
          findsOneWidget,
          reason: 'The observer sees $row without expanding a section',
        );
      }

      // A fresh tab mount, not the observer's expansion state.
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpPopulatedPeople(tester, _populatedPeople());
      for (final name in ['Volunteer 1', 'Helper 1', 'Recipient 1']) {
        expect(
          find.text(name),
          findsOneWidget,
          reason: '$name is visible without expanding a section',
        );
      }
    });

    for (final (label, rowPrefix) in [
      ('Offers to review', 'Volunteer'),
      ('Helpers', 'Helper'),
      ('Forwards', 'Recipient'),
    ]) {
      for (final count in [5, 6]) {
        testWidgets(
          '$label with $count rows ${count == 6 ? 'can show the remaining row' : 'needs no Show all control'}',
          (
            tester,
          ) async {
            await _pumpPopulatedPeople(
              tester,
              _populatedPeople(
                offers: label == 'Offers to review' ? count : 1,
                helpers: label == 'Helpers' ? count : 1,
                forwards: label == 'Forwards' ? count : 1,
              ),
            );
            final rows = find.textContaining(RegExp('^$rowPrefix [1-6]\$'));
            final showAll = find.text('Show all');
            if (count == 5) {
              _expectSectionCount(
                tester,
                label,
                5,
                attention: label == 'Offers to review',
              );
              expect(rows, findsNWidgets(5));
              expect(showAll, findsNothing);
              return;
            }
            expect(rows, findsNWidgets(5));
            expect(showAll, findsOneWidget);
            _expectSectionCount(
              tester,
              label,
              6,
              attention: label == 'Offers to review',
            );
            await tester.ensureVisible(showAll);
            await tester.tap(showAll);
            await tester.pumpAndSettle();
            expect(rows, findsNWidgets(6));
            for (var i = 1; i <= 6; i++) {
              expect(find.text('$rowPrefix $i'), findsOneWidget);
            }
          },
        );
      }
    }

    testWidgets(
      'Show in Field in the Forwards header opens this forward trail',
      (
        tester,
      ) async {
        final effects = FakeUiEffectPort();
        await _pumpPopulatedPeople(
          tester,
          _populatedPeople(),
          effects: effects,
        );
        final header = peopleSectionHeader('Forwards');
        final buttons = _within(header, find.byType(IconButton));
        expect(buttons, findsOneWidget);
        final action = _within(header, find.byTooltip('Show in Field'));
        expect(action, findsOneWidget);
        expect(tester.widget<IconButton>(buttons).tooltip, 'Show in Field');
        await tester.ensureVisible(action);
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(
          effects.emitted.whereType<NavigatePush>().map(
            (effect) => effect.path,
          ),
          ['$kPathForwardsGraph/B1'],
        );
      },
    );

    for (final (size, brightness, locale, scale) in [
      (const Size(390, 844), Brightness.light, const Locale('en'), 1.0),
      (const Size(390, 844), Brightness.dark, const Locale('en'), 1.0),
      (const Size(1440, 900), Brightness.light, const Locale('en'), 1.0),
      (const Size(1440, 900), Brightness.dark, const Locale('en'), 1.0),
      (kPhoneSurface, Brightness.light, const Locale('ru'), 1.3),
    ]) {
      testWidgets(
        'populated sections fit ${size.width.toInt()}×${size.height.toInt()} '
        '${brightness.name} in ${locale.languageCode} at $scale text scale',
        (
          tester,
        ) async {
          if (size == kPhoneSurface) {
            await usePhoneSurface(tester);
          } else {
            await tester.binding.setSurfaceSize(size);
            addTearDown(() => tester.binding.setSurfaceSize(null));
          }
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = size;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          final russian = locale.languageCode == 'ru';
          final overflowReports = <String>[];
          final overflow = RegExp(r'\boverflow(ed)?\b', caseSensitive: false);
          void recordOverflow(String message) {
            if (overflow.hasMatch(message)) overflowReports.add(message);
          }

          final previousError = FlutterError.onError;
          final previousPrint = debugPrint;
          FlutterError.onError = (details) {
            recordOverflow(details.exceptionAsString());
            previousError?.call(details);
          };
          debugPrint = (message, {wrapWidth}) {
            if (message != null) recordOverflow(message);
            previousPrint(message, wrapWidth: wrapWidth);
          };
          try {
            await _pumpPopulatedPeople(
              tester,
              _populatedPeople(helpers: russian ? 6 : 1),
              locale: locale,
              brightness: brightness,
              textScale: scale,
            );
          } finally {
            FlutterError.onError = previousError;
            debugPrint = previousPrint;
          }
          final exception = tester.takeException();
          expect(
            overflowReports,
            isEmpty,
            reason: 'No layout overflow reports',
          );
          expect(exception, isNull);
          final context = tester.element(find.byType(BeaconPeopleTabBody));
          expect(MediaQuery.sizeOf(context), size);
          expect(
            MediaQuery.textScalerOf(context).scale(10),
            closeTo(10 * scale, 0.001),
          );
          expect(Localizations.localeOf(context), locale);
          expect(Theme.of(context).brightness, brightness);
          final headings = russian
              ? ['Отклики', 'Помощники', 'Пересылки']
              : ['Offers to review', 'Helpers', 'Forwards'];
          for (final label in headings) {
            final text = find.textContaining(
              RegExp('^$label\$', caseSensitive: false),
            );
            expect(_within(peopleSectionHeader(label), text), findsOneWidget);
          }
          for (final row in ['Volunteer 1', 'Helper 1', 'Recipient 1']) {
            expect(find.text(row), findsOneWidget);
          }
          final l10n = lookupL10n(locale);
          expect(
            find.text('${l10n.labelYou} · ${l10n.beaconPeopleRoleAuthor}'),
            findsOneWidget,
          );
          expect(
            find.byTooltip(russian ? 'Показать в Поле' : 'Show in Field'),
            findsOneWidget,
          );
          if (russian) expect(find.text('Показать все'), findsOneWidget);
        },
      );
    }
  });
}
