import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/attention/entity/my_work_beacon_attention.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura/features/home/domain/entity/home_activation.dart';
import 'package:tentura/features/home/domain/port/home_orientation_preferences_port.dart';
import 'package:tentura/features/home/ui/bloc/home_activation_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_operational_cubit.dart';
import 'package:tentura/features/my_work/domain/derive_my_work_cards.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';

import 'my_work_test_support.dart';

const requestsTestViewerId = 'Uviewer000001';
const requestsTestViewerName = 'Desk owner';
const requestsPhone = Size(390, 844);
const requestsDesktop = Size(1440, 900);

/// Too narrow for the filter pane beside the cards: filters stay on top.
const requestsTablet = Size(800, 900);

class RequestsDeskStub extends Cubit<MyWorkState> implements MyWorkCubit {
  RequestsDeskStub(super.initialState);

  @override
  ConstellationFieldHideCase? get hides => null;

  @override
  bool canHide(Beacon beacon) => false;

  final filters = <MyWorkFilter>[];
  final sorts = <MyWorkSort>[];

  @override
  void setFilter(MyWorkFilter filter) {
    filters.add(filter);
    emit(state.copyWith(filter: filter));
  }

  @override
  void setSort(MyWorkSort sort) {
    sorts.add(sort);
    emit(state.copyWith(sort: sort));
  }

  void finishLoading(MyWorkState loaded) => emit(loaded);

  @override
  Future<void> fetch({bool showLoading = true}) async {}

  @override
  Future<void> openedBeacon(String beaconId) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _OrientationPreferences extends Fake
    implements HomeOrientationPreferencesPort {
  @override
  Future<bool> isActivated({required String userId}) async => true;

  @override
  Future<bool> isOrientationDismissed({required String userId}) async => true;

  @override
  Future<OrientationDebugOverride> getDebugOverride() async =>
      OrientationDebugOverride.auto;
}

class _Accounts implements AttentionAccountPort {
  @override
  Stream<String> get currentAccountChanges => const Stream.empty();
}

class _SignedInAuth extends Fake implements AuthCubit {
  @override
  AuthState get state => AuthState(
    currentAccountId: requestsTestViewerId,
    updatedAt: DateTime.utc(2026),
  );

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

class _Profile extends Fake implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(
      id: requestsTestViewerId,
      displayName: requestsTestViewerName,
    ),
  );
  @override
  Stream<ProfileState> get stream => const Stream.empty();
}

MyWorkCardViewModel _card(
  String id, [
  MyWorkCardKind kind = MyWorkCardKind.authoredActive,
]) {
  final helping = kind == MyWorkCardKind.helpOfferedActive;
  return MyWorkCardViewModel(
    beaconId: id,
    kind: kind,
    role: helping ? MyWorkCardRole.helpOffered : MyWorkCardRole.authored,
    beacon: Beacon.empty.copyWith(
      id: id,
      title: 'Garden project $id',
      author: helping
          ? const Profile(id: 'neighbor')
          : _Profile().state.profile,
      status: switch (kind) {
        MyWorkCardKind.authoredFinished => BeaconStatus.closed,
        MyWorkCardKind.authoredDraft => BeaconStatus.draft,
        _ => BeaconStatus.open,
      },
    ),
  );
}

MyWorkBeaconAttention _needsYou(String id) => MyWorkBeaconAttention(
  beaconId: id,
  unseenCount: 0,
  liveObligations: [
    for (final n in [1, 2])
      AttentionReceipt(
        id: '$id-receipt-$n',
        category: 'asksOfMe',
        kind: 'needsMe',
        priority: 'normal',
        title: 'Review needed',
        body: 'Please review',
        actionUrl: '/#/',
        createdAt: DateTime.utc(2026, 9, 10),
        collapsedCount: 1,
        presentationPayloadJson: '{}',
        surface: AttentionSurface.myWork,
        beaconId: id,
        requiresAction: true,
      ),
  ],
);

MyWorkState loadedRequests({
  int needsYou = 0,
  int inProgress = 0,
  int helping = 0,
  int finished = 0,
  int drafts = 0,
}) => MyWorkState(
  firstLoadDone: true,
  archivedDataFetched: true,
  attentionLoaded: true,
  nonArchivedCards: [
    for (var n = 0; n < needsYou; n++) _card('review-$n'),
    for (var n = 0; n < inProgress; n++) _card('open-$n'),
    for (var n = 0; n < helping; n++)
      _card('help-$n', MyWorkCardKind.helpOfferedActive),
    for (var n = 0; n < finished; n++)
      _card('finished-$n', MyWorkCardKind.authoredFinished),
    for (var n = 0; n < drafts; n++)
      _card('draft-$n', MyWorkCardKind.authoredDraft),
  ],
  attentionByBeacon: {
    for (var n = 0; n < needsYou; n++) 'review-$n': _needsYou('review-$n'),
  },
);

Future<void> mountRequests(
  WidgetTester tester,
  MyWorkCubit desk, {
  Size size = requestsPhone,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  LocalizationsDelegate<L10n>? localizationsOverride,
  double textScale = 1,
  Widget Function(Widget child)? wrap,
  ScreenCubit? screen,
  Widget Function(Widget requests)? shell,
  HomeOrientationPreferencesPort? orientationPreferences,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final activation = HomeActivationCubit(
    orientationPreferences ?? _OrientationPreferences(),
  );
  await activation.bindAccount(requestsTestViewerId);
  activation.reportMyWork(
    accountId: requestsTestViewerId,
    myWorkCardCount: desk.state.nonArchivedCards.length,
    draftCount: desk.state.draftCount,
    archivedCountHint: 0,
    myWorkLoaded: true,
  );
  if (orientationPreferences != null) {
    activation.reportInbox(
      accountId: requestsTestViewerId,
      inboxItemCount: 0,
      inboxLoaded: true,
      inboxFailed: false,
    );
  }
  final attention = buildStubAttentionCase();
  final homeAttention = HomeAttentionCubit(
    attention,
    _Accounts(),
    Logger('requests-title-area'),
  );
  addTearDown(attention.dispose);
  addTearDown(homeAttention.close);
  addTearDown(activation.close);
  final requests = TenturaResponsiveScope(
    child: MultiBlocProvider(
      providers: [
        BlocProvider<MyWorkCubit>.value(value: desk),
        BlocProvider<HomeActivationCubit>.value(value: activation),
        BlocProvider<HomeAttentionCubit>.value(value: homeAttention),
        BlocProvider(create: (_) => HomeTabReselectCubit()),
        if (screen == null)
          BlocProvider(create: (_) => ScreenCubit.local())
        else
          BlocProvider<ScreenCubit>.value(value: screen),
        BlocProvider(
          create: (_) =>
              InboxOperationalCubit()
                ..report(needsMeCount: 0, loadComplete: true),
        ),
      ],
      child: wrap?.call(const MyWorkScreen()) ?? const MyWorkScreen(),
    ),
  );
  await tester.pumpWidget(
    BlocProvider<ProfileCubit>.value(
      value: GetIt.I<ProfileCubit>(),
      child:
          shell?.call(requests) ??
          MaterialApp(
            theme: brightness == Brightness.light
                ? TenturaTheme.light()
                : TenturaTheme.dark(),
            localizationsDelegates: [
              ?localizationsOverride,
              ...L10n.localizationsDelegates,
            ],
            supportedLocales: L10n.supportedLocales,
            locale: locale,
            home: requests,
          ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 200));
  expect(tester.takeException(), isNull);
}

/// Render a single authored Request through the list and its real card router.
Future<Finder> mountAuthoredRequest(
  WidgetTester tester,
  Beacon beacon, {
  String currentLine = '',
  String blocker = '',
}) async {
  final vm =
      buildNonArchivedViewModels(
        authoredNonArchived: [beacon],
        helpOfferedNonArchived: const [],
      ).single.copyWith(
        roomCurrentLine: currentLine,
        roomOpenBlockerTitle: blocker,
      );
  await mountRequests(
    tester,
    stubRequestsDesk(loadedRequests().copyWith(nonArchivedCards: [vm])),
  );
  final card = find.ancestor(
    of: find.text(beacon.title),
    matching: find.byType(BeaconCardShell),
  );
  expect(card, findsOneWidget);
  return card;
}

/// The horizontal reference comes from the outer card, never its title or rows.
Rect requestCardInset(WidgetTester tester, Finder card) =>
    tester.element(card).tt.cardPadding.deflateRect(tester.getRect(card));

/// Start edge for title, Part of, and HUD metadata rows on a Request card.
double requestTitleKeyline(WidgetTester tester, Finder card) {
  final tt = tester.element(card).tt;
  return requestCardInset(tester, card).left +
      tt.compactMediaSlotSize +
      tt.avatarTextGap;
}

/// The painted lines of [title], without the space each one ends with.
List<Rect> paintedLines(WidgetTester tester, String title) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(
      of: find.text(title),
      matching: find.byType(RichText),
      matchRoot: true,
    ),
  );
  final origin = paragraph.localToGlobal(Offset.zero);
  final lines = <Rect>[];
  for (var i = 0; i < title.length; i++) {
    if (title[i] == ' ') continue;
    for (final box in paragraph.getBoxesForSelection(
      TextSelection(baseOffset: i, extentOffset: i + 1),
    )) {
      final rect = box.toRect().shift(origin);
      if (lines.isEmpty || rect.top > lines.last.center.dy) {
        lines.add(rect);
      } else {
        lines.last = lines.last.expandToInclude(rect);
      }
    }
  }
  return lines;
}

RequestsDeskStub stubRequestsDesk(MyWorkState state) {
  final desk = RequestsDeskStub(state);
  addTearDown(desk.close);
  return desk;
}

/// The title above the filters; a phone has it in [requestsBar] instead.
Finder get requestsPageTitle => find.byType(TenturaPageTitle);
Finder get requestsBar => find.byType(TenturaTopBar);
Finder requestsAdd(String tooltip) => descendantOf(
  requestsBar,
  find.byTooltip(tooltip),
);

Finder descendantOf(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

Finder get requestsChipRow => find.byKey(TenturaFilterChipRow.scrollKey);

Finder get requestsListScrollable => descendantOf(
  find.byType(CustomScrollView),
  find.byWidgetPredicate(
    (widget) =>
        widget is Scrollable &&
        axisDirectionToAxis(widget.axisDirection) == Axis.vertical,
  ),
);

/// Beside the cards on a wide window: title, filters and sorting.
Finder get requestsFilterPane => find.byKey(MyWorkScreen.filterPaneKey);

/// A filter: a chip above the cards, or a row of [requestsFilterPane].
Finder requestsChip(String label) => descendantOf(
  find.byWidgetPredicate(
    (widget) =>
        widget.key == TenturaFilterChipRow.scrollKey ||
        widget.key == MyWorkScreen.filterPaneKey,
    description: 'the Requests filters',
  ),
  find.text(label),
);

void setUpRequestsTitleTests() {
  setUp(() {
    if (!GetIt.I.isRegistered<Logger>()) {
      GetIt.I.registerSingleton<Logger>(Logger('requests-title-area'));
    }
    GetIt.I
      ..registerSingleton<AuthCubit>(_SignedInAuth())
      ..registerSingleton<ProfileCubit>(_Profile())
      ..registerSingleton<BeaconRepository>(FakeBeaconRepository())
      ..registerSingleton<ClosureRepository>(FakeMyWorkClosureRepository());
  });
  tearDown(() => GetIt.I.reset());
}
