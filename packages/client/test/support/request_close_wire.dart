import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_coordination_phase.dart';
import 'package:tentura/domain/entity/beacon_display_status_dto.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/exception/server_error_copy.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_view/data/repository/coordination_repository.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/presenter/beacon_hud_author_action.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_author_act_block.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_app_bar_overflow.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_status_bottom_sheet.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_cards.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../features/beacon_view/beacon_view_case_test_support.dart';
import '../features/my_work/my_work_offer_wire_support.dart';
import '../ui/effect/fake_ui_effect_port.dart';
import 'fake_app_navigator.dart';
import 'remote_wire_harness.dart';
import 'test_realtime_sync.dart';
import 'typography_expectations.dart';

class _Viewer extends Fake implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(profile: offerDeskAuthor);
  @override
  Stream<ProfileState> get stream => const Stream.empty();
}

class _Work extends Fake implements MyWorkCubit {
  @override
  bool canHide(Beacon beacon) => false;

  @override
  MyWorkState get state => const MyWorkState();
  @override
  Stream<MyWorkState> get stream => const Stream.empty();
  @override
  Future<void> fetch({bool showLoading = true}) async {}
}

const wide = Size(1280, 800);
const ru = Locale('ru');
const en = Locale('en');
Finder get confirmClose => find.byKey(TestIds.key(TestIds.beaconCloseConfirm));
Finder get overflow => find.byKey(TestIds.key(TestIds.beaconOverflowMenu));

Future<void> activate(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}

/// Shared HTTP recorder for the Request actions and the My Work card. Load
/// the same Request through the real repository on both surfaces.
class CloseWire {
  CloseWire(this.tester, {required this.card, this.locale = ru});
  final WidgetTester tester;
  final bool card;
  final Locale locale;
  late final l10n = lookupL10n(locale);
  late final BeaconViewCubit detail;
  final sent = <WireSent>[];
  final paths = <String>[];
  final server = DeskOfferWireServer();
  final closeError = wireCodeError(int.parse(kStaleBeaconStatusCode));
  bool rejectNext = false;
  Completer<void>? hold;

  List<Map<String, dynamic>> variables(String operation) => [
    for (final request in sent)
      if (request.operationName == operation) request.variables,
  ];

  void expectCloses(List<bool> choices) {
    expect(variables('BeaconClose'), [
      for (final choice in choices)
        {'beaconId': offerDeskId, 'successConfirmed': choice},
    ]);
    for (final (index, request) in sent.indexed) {
      if (request.operationName == 'BeaconClose') {
        expect(paths[index], '/api/v2/graphql');
      }
    }
  }

  Future<Map<String, dynamic>> _response(WireSent request) async {
    switch (request.operationName) {
      case 'BeaconClose':
        await hold?.future.timeout(const Duration(seconds: 5));
        server.status = server.offers.isEmpty
            ? BeaconStatus.closed
            : BeaconStatus.reviewOpen;
        return {'beaconClose': true};
      case 'BeaconCloseNow':
        server.status = BeaconStatus.closed;
        return {'beaconCloseNow': true};
      case 'BeaconCancel':
        server.status = BeaconStatus.cancelled;
        return {
          'beaconCancel': {
            'id': offerDeskId,
            'status': server.status.smallintValue,
          },
        };
      case 'ClosureState':
        return {
          'closureState': {
            '__typename': 'ClosureState',
            'epoch': 7,
            'role': 'author',
            'status': server.status.smallintValue,
            for (final field in [
              'members',
              'outcomes',
              'split',
              'mySupport',
              'myMarks',
            ])
              field: <Object>[],
            'inCalcText': '',
            'closesAt': '2027-06-01T00:00:00Z',
            'canCloseNow': true,
            'canReopen': true,
            'extensionsUsed': 0,
          },
        };
      default:
        return server.respond(request);
    }
  }

  Future<void> mount({
    Size size = wide,
    double scale = 1,
    bool author = true,
    bool review = false,
    bool finishing = false,
    bool resolved = true,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.runAsync(loadBundledBodyFont);
    GetIt.I.pushNewScope();
    addTearDown(GetIt.I.popScope);
    registerFakeAppNavigator();
    GetIt.I.registerSingleton<Logger>(Logger('request-close'));
    server.viewerIsAuthor = author;
    server.viewerOfferedHelp = !author;
    if (review || finishing) {
      server.status = finishing
          ? BeaconStatus.reviewOpen
          : card
          ? BeaconStatus.open
          : BeaconStatus.enoughHelp;
      server.offers = [
        for (final person in [
          firstDeskHelper,
          secondDeskHelper,
          const Profile(id: 'Uhelper00003', displayName: 'Jon'),
        ])
          DeskWireOffer(
            person,
            'I can help',
            admitted: true,
            resolved: resolved,
          ),
      ];
    }
    final display = BeaconDisplayStatusDto(
      beaconId: offerDeskId,
      status: server.status,
      phase: finishing
          ? BeaconCoordinationPhase.wrappingUp
          : review
          ? BeaconCoordinationPhase.enoughHelpInMotion
          : BeaconCoordinationPhase.openFloor,
      suggestedAction: BeaconPhasePrimaryAction.none,
      slot2Kind: BeaconPhaseSlot2Kind.none,
      tier: BeaconDisplayTier.coordination,
      canCancel: author && !review && !finishing,
      everAcknowledgedCommitterCount: server.offers.length,
    );
    final realtime = buildTestRealtimeSync();
    addTearDown(realtime.port.dispose);
    final effects = FakeUiEffectPort();
    final screen = ScreenCubit.local(effects);
    addTearDown(screen.close);
    late final Widget body;
    await withRemoteWire(
      {},
      sent,
      (remote) async {
        final closure = ClosureRepository(remote);
        GetIt.I.registerSingleton<ClosureRepository>(closure);
        final repo = BeaconRepository(remote, realtime.port);
        if (card) {
          final beacon = await repo.fetchBeaconById(offerDeskId);
          body = MultiBlocProvider(
            providers: [
              BlocProvider<ProfileCubit>.value(value: _Viewer()),
              BlocProvider<MyWorkCubit>.value(value: _Work()),
            ],
            child: SingleChildScrollView(
              child: MyWorkCardRouter(
                vm: MyWorkCardViewModel(
                  beacon: beacon,
                  beaconId: beacon.id,
                  role: author
                      ? MyWorkCardRole.authored
                      : MyWorkCardRole.helpOffered,
                  kind: author
                      ? MyWorkCardKind.authoredActive
                      : MyWorkCardKind.helpOfferedActive,
                  displayStatus: display,
                  showCloseNowCta: finishing,
                ),
              ),
            ),
          );
        } else {
          detail = BeaconViewCubit(
            id: offerDeskId,
            myProfile: offerDeskAuthor,
            effects: effects,
            beaconViewCase: buildTestBeaconViewCase(
              beaconRepo: repo,
              coordinationRepo: CoordinationRepository(remote),
              closureRepo: closure,
              displayRepo: FakeBeaconDisplayRepository(rows: [display]),
              realtimeSyncCase: realtime.case_,
            ),
          );
          addTearDown(detail.close);
          body = BlocBuilder<BeaconViewCubit, BeaconViewState>(
            bloc: detail,
            builder: (context, state) {
              if (!state.beaconContextLoaded) return const SizedBox.shrink();
              final spec = deriveBeaconHudAuthorActSpec(
                l10n: l10n,
                state: state,
              );
              Future<void> status() => showBeaconViewUpdateStatusSheet(
                context,
                detail.state,
                detail,
              );
              return Column(
                children: [
                  beaconViewAppBarOverflow(
                    context: context,
                    state: state,
                    cubit: detail,
                    screenCubit: screen,
                    l10n: l10n,
                    onAuthorManageStatus: status,
                    onActivityLog: () {},
                    inRoomSurface: false,
                    onItemsTabRefresh: () {},
                  ),
                  if (state.isBeaconMine)
                    TextButton(onPressed: status, child: const Text('Status')),
                  if (spec != null)
                    BeaconHudAuthorActBlock(
                      spec: spec,
                      onPressed: () => beaconViewHandleAuthorHudAction(
                        context: context,
                        cubit: detail,
                        l10n: l10n,
                        action: spec.action,
                        onOpenPeopleTab: () {},
                        onActivatePeopleAttention: () {},
                        onFocusCoordinationItem: (_) {},
                        onOpenItemsTab: () {},
                        onOpenGeneralThread: () {},
                      ),
                    ),
                ],
              );
            },
          );
        }
      },
      deferClose: addTearDown,
      requestPaths: paths,
      responseFor: _response,
      errorFor: (request) {
        if (request.operationName != 'BeaconClose' || !rejectNext) return null;
        rejectNext = false;
        return closeError;
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: UiEffectHandler(effects: effects, child: body),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(TestIds.key(TestIds.beaconOverflowMenu)), findsOneWidget);
  }

  Future<void> open() async {
    await activate(tester, overflow);
    await activate(tester, find.text(l10n.requestCloseAction));
    expect(confirmClose, findsOneWidget);
    if (card) {
      expect(find.byType(TenturaConfirmDialog), findsOneWidget);
      expect(find.text(l10n.confirmBeaconClose), findsOneWidget);
      expect(find.text(l10n.buttonCancel), findsOneWidget);
      expect(
        find.descendant(
          of: confirmClose,
          matching: find.text(l10n.closeBeacon),
        ),
        findsOneWidget,
      );
    }
  }

  Future<void> statusRow(String row) async {
    await activate(tester, find.text('Status'));
    await activate(
      tester,
      find.byKey(TestIds.key(TestIds.beaconStatusRow(row))),
    );
  }
}
