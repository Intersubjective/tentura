@TestOn('vm')
library;

import 'dart:async';

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:logging/logging.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/constellation_visibility.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_camera_controls.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_layout_history_sheet.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_viewport_overlay.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_selection_layers.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/features/home/domain/entity/post_join_destination.dart';
import 'package:tentura/features/home/domain/port/home_orientation_preferences_port.dart';
import 'package:tentura/features/home/domain/port/post_join_beacon_handoff_port.dart';
import 'package:tentura/features/home/ui/bloc/home_activation_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/home/ui/screen/home_screen.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/home/ui/widget/home_rail_layout.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_operational_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../../../support/constellation_composer_screen_harness.dart';
import '../../../../support/constellation_field_wire_fixture.dart';
import '../../../../support/constellation_store_fixture.dart';
import '../../../../support/fake_app_navigator.dart';
import '../../../../support/field_toolbar_checks.dart';
import '../../../../support/people_tags_widget_harness.dart';
import '../../../../support/phone_surface.dart';
import '../../../../support/remote_wire_harness.dart';
import '../../../../support/root_title_expectations.dart';
import '../../../../support/typography_expectations.dart';
import '../../../my_work/my_work_test_support.dart';
import '../../../constellation/dashboard/dashboard_fixture.dart';

class _Accounts implements AttentionAccountPort {
  @override
  Stream<String> get currentAccountChanges => const Stream.empty();
}

class _SignedOutAuth extends Fake implements AuthCubit {
  @override
  AuthState get state => AuthState(updatedAt: DateTime.utc(2026));

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

class _OrientationPreferences extends Fake
    implements HomeOrientationPreferencesPort {}

class _NoInviteHandoff implements PostJoinBeaconHandoffPort {
  @override
  PostJoinDestination? readAndClear() => null;
}

const _amy = 'Uamy000000001';
const _bob = 'Ubob000000001';
final _bar = find.byKey(const Key('constellation.selection.bar'));
final _clear = find.byKey(const Key('constellation.selection.clear'));
final _nav = find.byType(HomeBottomNavigationBar);
final _screen = find.byType(ConstellationScreen);
final _body = find.byType(ConstellationBody);
final _fieldIndex = HomeTabSpec.forTab(HomeTab.constellation).index;

typedef _Session = ({
  ConstellationStoreFixture store,
  ConstellationCubit field,
});

Map<String, dynamic> _request(int index, String authorId) => {
  '__typename': 'v2_ConstellationRequest',
  'id': 'Rown${index.toString().padLeft(9, '0')}',
  'pinState': null,
  'authorId': authorId,
  'title': 'Заявка $index',
  'status': 0,
  'needs': <String>[],
  'primaryNeedSlug': null,
  'startAt': null,
  'endAt': null,
  'lastActivityAt': DateTime.now().toUtc().toIso8601String(),
  'addressLabel': null,
  'hasCoordinates': false,
  'isMine': true,
  'viewerHasActiveHelpOffer': false,
  'viewerIsRoomParticipant': false,
  'viewerHasForwardEdge': false,
  'forwardedById': null,
  'forwardedByName': null,
  'parentBeaconId': null,
  'helpOfferCount': 0,
  'coverSource': 0,
  'coverThumb': null,
  'has_unread': false,
};

Future<_Session> _load(
  WidgetTester tester,
  String viewerId, {
  bool withPhantom = false,
  bool noAccounts = false,
  bool overflow = false,
}) async {
  late _Session result;
  final sent = <WireSent>[];
  final response = constellationFieldWire(
    now: DateTime.now().toUtc(),
    viewerId: viewerId,
    phantoms: [
      if (withPhantom)
        constellationPhantomWire(
          'Pphantom00001',
          'Ира',
          now: DateTime.now().toUtc(),
        ),
    ],
    contacts: noAccounts
        ? {viewerId: 'Я'}
        : const {_amy: 'Анна', _bob: 'Борис'},
  );
  final root = response['constellationField'] as Map<String, dynamic>;
  if (noAccounts) {
    // The viewer is a peer, not their own direct contact.
    root['directContactIds'] = <String>[];
    root['edges'] = <Object?>[];
  }
  if (overflow) {
    root['requests'] = [for (var i = 0; i < 16; i++) _request(i, viewerId)];
  }
  await tester.runAsync(
    () => withRemoteWire(
      {'ConstellationFieldFetch': response},
      sent,
      (remote) async {
        final store = ConstellationStoreFixture(
          ConstellationRepository(remote),
          accountId: viewerId,
        );
        final field = store.createCubit(
          viewer: Profile(id: viewerId, displayName: 'Я'),
        );
        await store.ready();
        await field.load().timeout(const Duration(seconds: 15));
        result = (store: store, field: field);
      },
    ),
  );
  expect(sent.map((r) => r.operationName), contains('ConstellationFieldFetch'));
  expect(
    result.field.state.field!.peers.map((p) => p.id),
    noAccounts ? equals([viewerId]) : containsAll([_amy, _bob]),
  );
  return result;
}

// Real Home and Field; only unrelated pages and the pushed detail are stubs.
class _HomeRouter extends RootStackRouter {
  _HomeRouter(this.session, this.composer);
  final ConstellationComposerCubit? composer;
  final ValueNotifier<_Session> session;

  Widget _fieldPage() => ValueListenableBuilder(
    valueListenable: session,
    builder: (_, current, _) => MultiBlocProvider(
      key: ValueKey(current.field.viewerId),
      providers: [
        BlocProvider.value(value: current.field),
        BlocProvider(
          create: (_) => dashboardCubit(
            field: current.field.state.field,
            viewerId: current.field.viewerId,
          ),
        ),
        if (composer case final value?) BlocProvider.value(value: value),
        BlocProvider(create: (_) => ConstellationSelectionCubit()),
        BlocProvider<GraphPersonContextCubit>(
          create: (_) => ComposerHarnessContextCubit(),
        ),
        BlocProvider.value(value: GetIt.I<HomeTabReselectCubit>()),
        BlocProvider.value(value: GetIt.I<ScreenCubit>()),
      ],
      child: const ConstellationScreen(),
    ),
  );

  @override
  List<AutoRoute> get routes => [
    AutoRoute(
      path: '/',
      page: HomeRoute.page,
      children: [
        for (final spec in HomeTabSpec.all)
          AutoRoute(
            path: spec.tab.name,
            page: spec.shell.page,
            initial: spec.tab == HomeTab.work,
            children: [
              AutoRoute(
                path: '',
                initial: true,
                page: PageInfo(
                  spec.rootRoute().routeName,
                  builder: (_) => spec.tab == HomeTab.constellation
                      ? _fieldPage()
                      : const Scaffold(),
                ),
              ),
              if (spec.tab == HomeTab.constellation)
                AutoRoute(
                  path: 'detail',
                  page: PageInfo(
                    'Detail',
                    builder: (_) => const Scaffold(body: Text('Detail')),
                  ),
                ),
            ],
          ),
      ],
    ),
  ];
}

Future<ValueNotifier<_Session>> _pump(
  WidgetTester tester, {
  double inset = 0,
  Size size = kPhoneSurface,
  bool toolbar = false,
  bool noAccounts = false,
  bool overflow = false,
  TextScaler? textScaler,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final session = ValueNotifier(
    await _load(
      tester,
      'Uviewer000001',
      withPhantom: toolbar,
      noAccounts: noAccounts,
      overflow: overflow,
    ),
  );
  addTearDown(session.dispose);
  registerFakeAppNavigator();
  final attention = HomeAttentionCubit(
    buildStubAttentionCase(),
    _Accounts(),
    Logger('home-field-test'),
  );
  final postJoin = PostJoinNavigationCubit();
  final router = _HomeRouter(
    session,
    toolbar ? buildComposerHarnessComposer() : null,
  );
  final screen = ScreenCubit.local();
  final activation = HomeActivationCubit(_OrientationPreferences());
  final inbox = InboxOperationalCubit();
  final reselect = HomeTabReselectCubit();
  GetIt.I
    ..registerSingleton<AuthCubit>(_SignedOutAuth())
    ..registerSingleton<ScreenCubit>(screen, dispose: (cubit) => cubit.close())
    ..registerSingleton<HomeTabReselectCubit>(
      reselect,
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton<InboxOperationalCubit>(
      inbox,
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton<HomeActivationCubit>(
      activation,
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton<HomeAttentionCubit>(
      attention,
      dispose: (cubit) => cubit.close(),
    )
    ..registerSingleton<PostJoinNavigationCubit>(postJoin)
    ..registerSingleton<PostJoinBeaconHandoffPort>(_NoInviteHandoff());
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
    await GetIt.I.reset();
  });
  await tester.pumpWidget(
    MaterialApp.router(
      theme: TenturaTheme.light(),
      locale: size.width >= 600 ? const Locale('en') : const Locale('ru'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler:
              textScaler ??
              (size.width == 320 ? const TextScaler.linear(2) : null),
          padding: EdgeInsets.only(bottom: inset),
          viewPadding: EdgeInsets.only(bottom: inset),
        ),
        child: TenturaResponsiveScope(child: child!),
      ),
      routerConfig: router.config(
        deepLinkBuilder: (_) => DeepLink([
          HomeRoute(
            children: [
              constellationTabShell(children: [const ConstellationRoute()]),
            ],
          ),
        ]),
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (!overflow && !noAccounts) session.value.field.dismissFieldHoldHint();
  await tester.pumpAndSettle();
  expect(MediaQuery.sizeOf(tester.element(_body)), size);
  if (size.width < 600) _expectNav(tester, _fieldIndex);
  return session;
}

ConstellationSelectionCubit _selection(WidgetTester tester) =>
    tester.element(_body).read();

Future<void> _select(WidgetTester tester) async {
  _selection(tester).addAll([
    for (final id in [_amy, _bob]) ConstellationAnchorTarget.person(id),
  ]);
  await tester.pumpAndSettle();
  expect(_selection(tester).state.count, 2);
  expect(_bar, findsOneWidget);
}

void _expectNav(WidgetTester tester, int index) {
  expect(_nav, findsOneWidget);
  expect(
    tester.widget<HomeBottomNavigationBar>(_nav).selectedIndex,
    HomeTabSpec.destinationIndexFor(index),
  );
  for (final action in ['bar', 'clear', 'arrange']) {
    expect(
      find.byKey(Key('constellation.selection.$action'), skipOffstage: false),
      findsNothing,
    );
  }
}

void _expectSlot(WidgetTester tester) {
  expect(_nav, findsNothing);
  expect(_bar, findsOneWidget);
  final shell = tester.widget<HomeRailLayout>(find.byType(HomeRailLayout));
  expect(shell.bottomBar, isNotNull);
  expect(
    find.descendant(
      of: find.byWidget(shell.bottomBar!),
      matching: _bar,
      matchRoot: true,
    ),
    findsOneWidget,
  );
  expect(find.descendant(of: _screen, matching: _bar), findsNothing);
  expect(
    tester.getBottomLeft(_body).dy,
    lessThanOrEqualTo(tester.getTopLeft(_bar).dy),
  );
  final l10n = L10n.of(tester.element(_body))!;
  expect(
    tester
        .widget<Text>(find.byKey(const Key('constellation.selection.count')))
        .data,
    l10n.constellationSelectionCount(2),
  );
}

const _small = Size(320, 568);
const _wide = Size(1280, 800);

Future<ConstellationCubit> _toolbar(
  WidgetTester tester,
  Size size, {
  bool noAccounts = false,
}) async {
  final session = await _pump(
    tester,
    size: size,
    toolbar: true,
    noAccounts: noAccounts,
  );
  final context = tester.element(_body);
  expect(
    Localizations.localeOf(context).languageCode,
    size == _wide ? 'en' : 'ru',
  );
  expect(MediaQuery.textScalerOf(context).scale(10), size == _small ? 20 : 10);
  return session.value.field;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

// A wheel gesture can zoom the graph even when the toolbar command is
// missing. Find the user-facing action, including a possible More menu item.
Future<void> _tapZoom(WidgetTester tester, {required bool zoomIn}) async {
  final name = RegExp(
    zoomIn
        ? 'zoom in|приблизить|увеличить масштаб'
        : 'zoom out|отдалить|уменьшить масштаб',
    caseSensitive: false,
  );
  Finder command() {
    final tooltip = find.byTooltip(name);
    if (tooltip.evaluate().isNotEmpty) return tooltip;
    final text = find.textContaining(name);
    if (text.evaluate().isNotEmpty) return text;
    return find.bySemanticsLabel(name);
  }

  if (command().hitTestable().evaluate().isEmpty &&
      fieldButton('more').hitTestable().evaluate().isNotEmpty) {
    await _tap(tester, fieldButton('more'));
  }
  final target = command();
  expect(
    target,
    findsOneWidget,
    reason:
        'Missing ${zoomIn ? 'zoom in' : 'zoom out'} action inline or in More',
  );
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await _tap(tester, target);
}

Future<void> _exerciseMapCommands(
  WidgetTester tester,
  ConstellationCubit field,
) async {
  final visible = field.state.visibility;
  for (final (name, hidden) in [
    ('requests', visible.copyWith(requests: false)),
    ('posts', visible.copyWith(posts: false)),
    ('phantoms', visible.copyWith(phantoms: false)),
    for (final degree in ConstellationTrustDegree.values)
      ('degree.${degree.name}', visible.withDegree(degree, shown: false)),
  ]) {
    for (final expected in [hidden, visible]) {
      final chip = find.byKey(Key('constellation.show.$name'));
      if (chip.evaluate().isEmpty) await _tap(tester, fieldButton('more'));
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await _tap(tester, chip);
      expect(field.state.visibility, expected, reason: name);
    }
  }
  final controller = field.graphController;
  Future<void> wheel(double delta) async {
    final before = controller.cameraScale;
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(find.byType(InteractiveViewer)),
        scrollDelta: Offset(0, delta),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      controller.cameraScale,
      delta > 0 ? lessThan(before) : greaterThan(before),
    );
  }

  await wheel(-100);
  await wheel(150);
  await _tap(tester, find.byKey(TestIds.key(TestIds.constellationCenterOnMe)));
  expect(controller.cameraScale, closeTo(1, 0.001));
  await wheel(-100);
  await _tap(tester, find.byKey(TestIds.key(TestIds.constellationFitAll)));
  expect(controller.cameraScale, lessThanOrEqualTo(1));
  for (final id in [_amy, _bob]) {
    expect(
      find.byKey(TestIds.key(TestIds.graphNode(id))).hitTestable(),
      findsOneWidget,
    );
  }
}

final _banner = find.byKey(const Key('constellation.no_contacts'));
final _arrangingTools = find.byKey(
  const Key('constellation.arranging.toolbar'),
);
final _holdHint = find.byKey(const Key('constellation.field_hold_hint'));

Future<ConstellationCubit> _pumpNoAccounts(
  WidgetTester tester,
  Size size,
) async {
  final field = await _toolbar(tester, size, noAccounts: true);
  expect(tester.takeException(), isNull);
  expect(field.state.viewMode, ConstellationViewMode.map);
  expect(field.state.field!.phantoms, isNotEmpty);
  _expectNoAccountsTitle(tester);
  return field;
}

void _expectNoAccountsTitle(WidgetTester tester) {
  expect(_banner, findsOneWidget);
  final l10n = L10n.of(tester.element(_banner))!;
  _expectInView(tester, titleIn(_banner, l10n.constellationNoAccountsTitle));
}

// A scroll strip can lay out a full-size child but paint only a few pixels
// of it. Check the actual ancestor clips as well as the screen bounds.
Rect _expectInView(WidgetTester tester, Finder target) {
  expect(target, findsOneWidget);
  final rect = tester.getRect(target);
  expect(rect.isEmpty, isFalse, reason: '$target');
  var viewport = Offset.zero & MediaQuery.sizeOf(tester.element(target));
  var child = tester.renderObject<RenderObject>(target);
  for (var parent = child.parent; parent != null; parent = parent.parent) {
    final clip = parent.describeApproximatePaintClip(child);
    if (clip != null) {
      viewport = viewport.intersect(
        MatrixUtils.transformRect(parent.getTransformTo(null), clip),
      );
    }
    child = parent;
  }
  expect(
    viewport.intersect(rect),
    rect,
    reason: '$target clipped by $viewport',
  );
  return rect;
}

void _expectClearTarget(WidgetTester tester, Finder target) {
  final rect = tester.getRect(target);
  expect(
    rect.shortestSide,
    greaterThanOrEqualTo(kMinInteractiveDimension),
    reason: '$target: $rect',
  );
  expect(rect.overlaps(tester.getRect(_banner)), isFalse, reason: '$target');
  final hits = tester.hitTestOnBinding(rect.center).path.map((e) => e.target);
  expect(hits, contains(tester.renderObject(target)), reason: '$target: $rect');
  expect(hits, isNot(contains(tester.renderObject(_banner))));
}

void _expectFilters(WidgetTester tester) {
  final strip = find.byKey(const Key('constellation.show'));
  final row = _expectInView(tester, strip);
  expect(row.overlaps(tester.getRect(_banner)), isFalse);
  expect(row.height, greaterThanOrEqualTo(kMinInteractiveDimension));
  final chips = find.descendant(
    of: strip,
    matching: find.byWidgetPredicate((widget) {
      final key = widget.key;
      return key is ValueKey<String> &&
          key.value.startsWith('constellation.show.') &&
          !key.value.endsWith('.count');
    }),
  );
  expect(chips, findsWidgets);
  var visible = 0;
  for (final widget in tester.widgetList<Widget>(chips)) {
    final chip = find.byWidget(widget);
    final rect = tester.getRect(chip);
    // Horizontal scrolling is intentional. Never skip a vertically cut chip
    // or use hitTestable() to decide which chips to test.
    if (rect.center.dx < row.left || rect.center.dx >= row.right) continue;
    visible++;
    expect(rect.top, greaterThanOrEqualTo(row.top));
    expect(rect.bottom, lessThanOrEqualTo(row.bottom));
    _expectClearTarget(tester, chip);
  }
  expect(visible, greaterThan(0), reason: 'No filter is in view in $row');
}

void _expectArrangingTools(WidgetTester tester) {
  _expectNoAccountsTitle(tester);
  final toolbar = _expectInView(tester, _arrangingTools);
  expect(toolbar.height, greaterThanOrEqualTo(kMinInteractiveDimension));
  expect(toolbar.overlaps(tester.getRect(_banner)), isFalse);
  // Arranging can hide the hint. If both are shown they must not overlap.
  if (_holdHint.evaluate().isNotEmpty) {
    final hint = _expectInView(tester, _holdHint);
    expect(hint.overlaps(toolbar), isFalse);
    expect(hint.overlaps(tester.getRect(_banner)), isFalse);
  }
  for (final action in ['undo', 'redo', 'select', 'more']) {
    final control = find.byKey(Key('constellation.arranging.$action'));
    _expectInView(tester, control);
    _expectClearTarget(tester, control);
  }
}

void _expectBannerActions(WidgetTester tester) {
  final context = tester.element(_banner);
  final l10n = L10n.of(context)!;
  for (final button in [
    find.widgetWithText(
      FilledButton,
      l10n.constellationInvitePeopleWithoutAccounts,
    ),
    if (context.read<ConstellationCubit>().phantomsEnabled)
      find.widgetWithText(TextButton, l10n.personCreateEntry),
  ]) {
    final action = find.descendant(of: _banner, matching: button);
    final rect = _expectInView(tester, action);
    expect(rect.height, greaterThanOrEqualTo(kMinInteractiveDimension));
    expect(action.hitTestable(), findsOneWidget);
  }
}

Future<void> _tabThroughBarActions(WidgetTester tester) async {
  final buttons = find
      .descendant(
        of: _bar,
        matching: find.byWidgetPredicate(
          (w) => switch (w) {
            TextButton() => w.enabled,
            FilledButton() => w.enabled,
            OutlinedButton() => w.enabled,
            IconButton() => w.onPressed != null,
            _ => false,
          },
        ),
      )
      .evaluate()
      .toSet();
  expect(buttons, contains(tester.element(_clear)));
  final visited = <Element>{};
  FocusNode? start;
  for (var step = 0; step < 100; step++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final focus = FocusManager.instance.primaryFocus;
    Element? button;
    focus?.context?.visitAncestorElements((e) {
      if (buttons.contains(e)) button = e;
      return button == null;
    });
    if (button == null) continue;
    if (focus == start) {
      expect(visited, unorderedEquals(buttons));
      return;
    }
    if (identical(button, tester.element(_clear))) start ??= focus;
    if (start != null) {
      expect(visited.add(button!), isTrue, reason: 'duplicate stop: $button');
    }
  }
  fail('Tab did not cycle back to Clear; visited $visited of $buttons');
}

void main() {
  group('Field toolbar access', () {
    for (final expanded in [false, true]) {
      testWidgets(
        'expanded Request group clears the hold hint at ${expanded ? 'full' : 'peek'} sheet height',
        (tester) async {
          registerEmptyPeopleTags();
          final session = await _pump(
            tester,
            size: _small,
            toolbar: true,
            overflow: true,
          );
          await checkFieldCollapse(
            tester,
            session.value.field,
            _amy,
            expanded: expanded,
          );
        },
      );
    }
    testWidgets(
      'large Russian text keeps both modes and the graph actions full-size',
      (tester) async {
        await _toolbar(tester, _small);
        expectCompactFieldRow(tester);
      },
    );

    testWidgets(
      'Arranging replaces Search with Exit without moving Create or losing Search',
      (tester) async {
        await _toolbar(tester, _small);
        final search = fieldButton('search');
        final create = fieldButton('create_here');
        expect(search.hitTestable(), findsOneWidget);
        final first = tester.getRect(search);
        expect(create, findsOneWidget);
        final original = tester.getRect(create);
        await _tap(tester, fieldArrange);
        expect(search, findsNothing);
        expect(fieldExit.hitTestable(), findsOneWidget);
        expect(tester.getRect(create), original);
        expectCompactFieldRow(tester, arranging: true);
        await openFieldSearch(tester, fromMore: true);
        await escapeFieldPopup(tester, fieldButton('more'));
        await _tap(tester, fieldExit);
        expect(_selection(tester).state.arranging, isFalse);
        expect(tester.getRect(search), first);
        expect(tester.getRect(create), original);
      },
    );

    testWidgets('More opens filters and indicates active filters', (
      tester,
    ) async {
      final field = await _toolbar(tester, _small);
      final more = fieldButton('more');
      final menuBadge = find.descendant(of: more, matching: find.byType(Badge));
      expect(tester.widget<Badge>(menuBadge).isLabelVisible, isFalse);
      await _tap(tester, more);
      await _tap(tester, fieldButton('more.filters'));
      final filters = find.byKey(const Key('constellation.filter_bar'));
      expect(filters, findsOneWidget);
      final toggle = find.byKey(
        const Key('constellation.filter.include_unspecified'),
      );
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await _tap(tester, toggle);
      expect(field.hasActiveFilters, isTrue);
      Navigator.of(tester.element(filters)).pop();
      await tester.pumpAndSettle();
      expect(tester.widget<Badge>(menuBadge).isLabelVisible, isTrue);
    });
    testWidgets(
      'More starts multi-selection on the compact map',
      (tester) async {
        await _toolbar(tester, _small);
        await _tap(tester, fieldButton('more'));
        await _tap(tester, fieldButton('more.select'));
        expect(_selection(tester).state.selecting, isTrue);
      },
    );
    testWidgets(
      'More opens the layout history from the compact map',
      (tester) async {
        await _toolbar(tester, _small);
        final more = fieldButton('more');
        final l10n = L10n.of(tester.element(more))!;
        await _tap(tester, more);
        final history = find.text(l10n.constellationLayoutHistory);
        expect(history, findsOneWidget);
        await tester.ensureVisible(history);
        await tester.pumpAndSettle();
        await _tap(tester, history);
        expect(find.byType(ConstellationLayoutHistorySheet), findsOneWidget);
      },
    );

    for (final arranging in [false, true]) {
      testWidgets(
        'wide ${arranging ? 'arranging' : 'selection'} actions stay above the map with inline tools',
        (tester) async {
          await _toolbar(tester, _wide);
          if (arranging) {
            await _tap(tester, fieldArrange);
          } else {
            await _select(tester);
          }
          final actions = arranging
              ? find.byKey(const Key('constellation.arranging.toolbar'))
              : _bar;
          final overlay = find.byType(ConstellationViewportOverlay);
          expect(overlay, findsOneWidget);
          expect(find.descendant(of: overlay, matching: actions), findsNothing);
          expect(
            find.descendant(
              of: overlay,
              matching: find.byKey(
                const Key('constellation.arranging.toolbar'),
              ),
            ),
            findsNothing,
          );
          expect(actions, findsOneWidget);
          expect(
            tester.getBottomLeft(actions).dy,
            lessThanOrEqualTo(
              tester.getTopLeft(find.byType(InteractiveViewer)).dy,
            ),
          );
          for (final name in [
            'legend',
            'select',
            'create_here',
            'filters',
            if (!arranging) 'search',
          ]) {
            expect(fieldButton(name).hitTestable(), findsOneWidget);
          }
          if (arranging) {
            expect(fieldExit.hitTestable(), findsOneWidget);
            await openFieldSearch(tester, fromMore: true);
          }
        },
      );
    }
    for (final size in [_small, _wide]) {
      for (final arranging in [false, true]) {
        for (final zoomIn in [true, false]) {
          testWidgets(
            'tapping ${zoomIn ? 'Zoom in' : 'Zoom out'} ${arranging ? 'while arranging' : 'on the map'} changes the camera at $size',
            (tester) async {
              final field = await _toolbar(tester, size);
              if (arranging) await _tap(tester, fieldArrange);
              expect(_selection(tester).state.arranging, arranging);
              // Start at normal zoom, clear of the minimum and maximum scales.
              await _tap(
                tester,
                find.byKey(TestIds.key(TestIds.constellationCenterOnMe)),
              );
              final before = field.graphController.cameraScale;
              expect(before, closeTo(1, 0.001));
              await _tapZoom(tester, zoomIn: zoomIn);
              expect(
                field.graphController.cameraScale,
                zoomIn ? greaterThan(before) : lessThan(before),
              );
              expect(_selection(tester).state.arranging, arranging);
            },
          );
        }
      }
      testWidgets(
        'visibility, wheel zoom, center and fit remain usable when entering Arrange at $size',
        (tester) async {
          final field = await _toolbar(tester, size);
          await _exerciseMapCommands(tester, field);
          await _tap(tester, fieldArrange);
          expect(fieldExit, findsOneWidget);
          await _exerciseMapCommands(tester, field);
          expect(_selection(tester).state.arranging, isTrue);
          expect(fieldButton('create_here').hitTestable(), findsOneWidget);
        },
      );
      testWidgets(
        'search clears without Done and Escape resumes traversal at the launcher at $size',
        (tester) async {
          await _toolbar(tester, size);
          await openFieldSearch(tester);
          await typeFieldQuery(tester);
          final l10n = L10n.of(tester.element(fieldSearchInput))!;
          await _tap(tester, find.byTooltip(l10n.capabilitySearchClear));
          expect(
            tester.widget<EditableText>(fieldSearchInput).controller.text,
            isEmpty,
          );
          await escapeFieldPopup(tester, fieldButton('search'));
        },
      );
      testWidgets(
        'More keeps keyboard focus and opens search while arranging at $size',
        (tester) async {
          await _toolbar(tester, size);
          await _tap(tester, fieldArrange);
          final more = fieldButton('more');
          expect(more.hitTestable(), findsOneWidget);
          final l10n = L10n.of(tester.element(more))!;
          await _tap(tester, more);
          expect(find.text(l10n.constellationSearchPeople), findsOneWidget);
          await escapeFieldPopup(tester, more);
          await openFieldSearch(tester, fromMore: true);
          await typeFieldQuery(tester);
          await escapeFieldPopup(tester, more);
        },
      );
    }
  });

  testWidgets(
    'two selected people move group actions below the Field in place of navigation',
    (tester) async {
      await _pump(tester);
      final selection = _selection(tester)..setSelecting(true);
      await tester.pumpAndSettle();
      expect(
        _nav,
        findsOneWidget,
        reason: 'the empty select tool is not a group',
      );
      selection.setSelecting(false);
      await _select(tester);
      _expectSlot(tester);
    },
  );

  testWidgets(
    'only a normal group replaces navigation, not Choose, composing or Arrange',
    (tester) async {
      final session = await _pump(tester);
      await _select(tester);
      final selection = _selection(tester);
      final navWhileSelected = _nav.evaluate().length;
      final choice = selection.beginChoose(
        {ConstellationAnchorTarget.person(_amy)},
      );
      await tester.pumpAndSettle();
      expect(selection.state.choosing, isTrue);
      _expectNav(tester, _fieldIndex);
      selection.escape();
      expect(await choice, isNull);
      await tester.pumpAndSettle();
      expect(_bar, findsOneWidget);
      session.value.field.enterComposing(
        draftCentre: const Offset(120, 120),
        candidateIds: const {_amy, _bob},
        selectedIds: const {_amy},
        onToggle: (_) {},
      );
      await tester.pumpAndSettle();
      expect(session.value.field.state.isComposing, isTrue);
      _expectNav(tester, _fieldIndex);
      session.value.field.exitComposing();
      selection
        ..enterArranging()
        ..addAll([
          ConstellationAnchorTarget.person(_amy),
          ConstellationAnchorTarget.person(_bob),
        ]);
      await tester.pumpAndSettle();
      expect(_nav, findsOneWidget);
      expect(_bar, findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('constellation.arranging.toolbar')),
          matching: _clear,
        ),
        findsOneWidget,
      );
      expect(
        navWhileSelected,
        0,
        reason: 'navigation must be absent before leaving the selected group',
      );
    },
  );

  testWidgets(
    'Russian sector actions fit the Home bottom slot at 375×667',
    (tester) async {
      const viewport = Size(375, 667);
      await _pump(tester);
      final home = find.byType(HomeScreen);
      expect(home, findsOneWidget);
      expect(tester.element(home).routeData.name, HomeRoute.name);
      expect(find.descendant(of: home, matching: _body), findsOneWidget);
      final context = tester.element(_body);
      expect(context.routeData.name, ConstellationRoute.name);
      expect(MediaQuery.sizeOf(context), viewport);
      expect(Localizations.localeOf(context), const Locale('ru'));
      await _select(tester);
      _expectSlot(tester);

      final cancel = find.byKey(
        const Key('constellation.selection.sector_cancel'),
      );
      final apply = find.byKey(
        const Key('constellation.selection.sector_apply'),
      );
      final l10n = L10n.of(context)!;
      final cancelLabel = MaterialLocalizations.of(context).cancelButtonLabel;

      Set<RenderObject> ancestorsOf(Finder finder) {
        final ancestors = <RenderObject>{};
        RenderObject? current = tester.renderObject(finder);
        while (current != null) {
          ancestors.add(current);
          current = current.parent;
        }
        return ancestors;
      }

      Future<void> expectSectorActionsFit(Future<void> Function() pump) async {
        final reported = <FlutterErrorDetails>[];
        final previous = FlutterError.onError!;
        FlutterError.onError = (details) {
          final message = details.exceptionAsString();
          if (message.startsWith('A RenderFlex overflowed by') &&
              (message.contains('on the left') ||
                  message.contains('on the right'))) {
            reported.add(details);
          } else {
            previous(details);
          }
        };
        try {
          await pump();
        } finally {
          FlutterError.onError = previous;
        }

        final shell = tester.widget<HomeRailLayout>(
          find.byType(HomeRailLayout),
        );
        final slot = find.byWidget(shell.bottomBar!);
        final commonAncestors =
            cancel.evaluate().length == 1 && apply.evaluate().length == 1
            ? ancestorsOf(cancel).intersection(ancestorsOf(apply))
            : <RenderObject>{};
        final sectorOverflows = <String>[];
        for (final details in reported) {
          if (details.informationCollector!().any(
            (node) => commonAncestors.contains(node.value),
          )) {
            sectorOverflows.add(details.exceptionAsString());
          } else {
            previous(details);
          }
        }
        expect(sectorOverflows, isEmpty, reason: 'Sector actions must fit');

        for (final (button, label) in [
          (cancel, cancelLabel),
          (apply, l10n.constellationArrangeApply),
        ]) {
          expect(find.descendant(of: slot, matching: button), findsOneWidget);
          expect(button.hitTestable(), findsOneWidget, reason: label);
          expect(
            find.descendant(of: button, matching: find.text(label)),
            findsOneWidget,
          );
          final bounds = tester.getRect(button);
          expect(bounds.left, greaterThanOrEqualTo(0), reason: label);
          expect(bounds.top, greaterThanOrEqualTo(0), reason: label);
          expect(
            bounds.right,
            lessThanOrEqualTo(viewport.width),
            reason: label,
          );
          expect(
            bounds.bottom,
            lessThanOrEqualTo(viewport.height),
            reason: label,
          );
        }
      }

      await expectSectorActionsFit(
        () => _tap(
          tester,
          find.byKey(const Key('constellation.selection.arrange')),
        ),
      );
      tester.platformDispatcher.textScaleFactorTestValue = 1.1;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await expectSectorActionsFit(() async {
        await tester.pumpAndSettle();
        expect(MediaQuery.textScalerOf(context).scale(10), closeTo(11, 0.01));
      });
    },
  );

  testWidgets(
    'sector editing and cancellation keep the group in the Home slot',
    (tester) async {
      await _pump(tester);
      await _select(tester);
      _expectSlot(tester);
      await tester.tap(
        find.byKey(const Key('constellation.selection.arrange')),
      );
      await tester.pumpAndSettle();
      final cancel = find.byKey(
        const Key('constellation.selection.sector_cancel'),
      );
      expect(find.descendant(of: _bar, matching: cancel), findsOneWidget);
      expect(_selection(tester).state.sector, isNotNull);
      final navWhileEditing = _nav.evaluate().length;
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(_selection(tester).state.sector, isNull);
      expect(navWhileEditing, 0);
      _expectSlot(tester);
    },
  );

  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.escape]) {
    testWidgets(
      '${key.keyLabel} dismisses the group slot and returns focus to the Field',
      (tester) async {
        await _pump(tester);
        await _select(tester);
        final navWhileSelected = _nav.evaluate().length;
        final icon = find.descendant(
          of: _clear,
          matching: find.byIcon(Icons.deselect),
        );
        final focus = Focus.of(tester.element(icon))..requestFocus();
        await tester.pumpAndSettle();
        expect(focus.hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        _expectNav(tester, _fieldIndex);
        expect(_selection(tester).state.isEmpty, isTrue);
        final node = FocusManager.instance.primaryFocus;
        expect(node?.context?.mounted, isTrue);
        expect(
          node!.context!.findAncestorWidgetOfExactType<ConstellationScreen>(),
          isNotNull,
        );
        expect(
          navWhileSelected,
          0,
          reason: 'Clear must replace, not cover, navigation',
        );
      },
    );
  }

  testWidgets(
    'changing Home tabs replaces all Field actions with the new destination',
    (tester) async {
      await _pump(tester);
      await _select(tester);
      final navWhileSelected = _nav.evaluate().length;
      final network = HomeTabSpec.forTab(HomeTab.network).index;
      tester.element(_body).tabsRouter.setActiveIndex(network);
      await tester.pumpAndSettle();
      _expectNav(tester, network);
      expect(
        navWhileSelected,
        0,
        reason: 'navigation must be absent before leaving the selected group',
      );
    },
  );

  testWidgets(
    'a Field detail hides both bottom modes and popping restores navigation for an empty Field',
    (tester) async {
      await _pump(tester);
      await _select(tester);
      final selection = _selection(tester);
      final branch = tester.element(_body).router;
      final navWhileSelected = _nav.evaluate().length;
      unawaited(branch.push<void>(const PageRouteInfo<void>('Detail')));
      await tester.pumpAndSettle();
      expect(branch.stackData, hasLength(2));
      expect(find.text('Detail'), findsOneWidget);
      expect(_nav, findsNothing);
      expect(_bar, findsNothing);
      selection.clear();
      branch.pop();
      await tester.pumpAndSettle();
      _expectNav(tester, _fieldIndex);
      expect(
        navWhileSelected,
        0,
        reason: 'navigation must be absent before leaving the selected group',
      );
    },
  );

  testWidgets(
    'sign-out drops selected people before another account loads its Field',
    (tester) async {
      final session = await _pump(tester);
      final next = await _load(tester, 'Uviewer000002');
      await _select(tester);
      final arrange = tester
          .widget<FilledButton>(
            find.byKey(const Key('constellation.selection.arrange')),
          )
          .onPressed!;
      final navWhileSelected = _nav.evaluate().length;
      final previous = _selection(tester);
      final old = session.value;
      await tester.runAsync(() async {
        old.store.account.add('');
        await old.store.ready();
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(old.field.state.field, isNull);
      final emptyAtSignOut = previous.state.isEmpty;
      _expectNav(tester, _fieldIndex);
      session.value = next;
      await tester.pumpAndSettle();
      expect(
        tester.element(_body).read<ConstellationCubit>().viewerId,
        next.field.viewerId,
      );
      expect(_selection(tester).state.isEmpty, isTrue);
      _expectNav(tester, _fieldIndex);
      final newSelection = _selection(tester).state;
      final newField = next.field.state;
      expect(arrange, returnsNormally);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(_selection(tester).state, newSelection);
      expect(next.field.state, newField);
      expect(
        emptyAtSignOut,
        isTrue,
        reason: 'the selection must not outlive its viewer',
      );
      expect(
        navWhileSelected,
        0,
        reason: 'navigation must be absent before leaving the selected group',
      );
    },
  );

  testWidgets(
    'wide map group actions visit each bar control once per Tab cycle',
    (tester) async {
      await _pump(tester, size: _wide);
      await _select(tester);
      expect(find.descendant(of: _body, matching: _bar), findsOneWidget);
      await _tabThroughBarActions(tester);
    },
  );

  testWidgets(
    'a resize moves the same group between the compact slot and the wide map',
    (tester) async {
      await _pump(tester);
      await _select(tester);
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<NavigationRail>(find.byType(NavigationRail))
            .selectedIndex,
        _fieldIndex,
      );
      expect(_nav, findsNothing);
      expect(_bar, findsOneWidget);
      expect(find.descendant(of: _body, matching: _bar), findsOneWidget);
      expect(_selection(tester).state.count, 2);
      tester.view.physicalSize = kPhoneSurface;
      await tester.pumpAndSettle();
      expect(find.byType(NavigationRail), findsNothing);
      _expectSlot(tester);
    },
  );

  testWidgets(
    'a hidden Field cannot clear its group through a retained Home action',
    (tester) async {
      final session = await _pump(tester);
      await _select(tester);
      final selection = _selection(tester);
      final clear = tester.widget<IconButton>(_clear).onPressed!;
      tester
          .element(_body)
          .tabsRouter
          .setActiveIndex(HomeTabSpec.forTab(HomeTab.network).index);
      await tester.pumpAndSettle();
      final before = selection.state;
      final fieldBefore = session.value.field.state;
      expect(clear, returnsNormally);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(selection.state, before);
      expect(session.value.field.state, fieldBefore);
    },
  );

  testWidgets(
    'Clear retained from a dismissed group cannot clear a later selection',
    (tester) async {
      final session = await _pump(tester);
      await _select(tester);
      final clear = tester.widget<IconButton>(_clear).onPressed!;
      await tester.tap(_clear);
      await tester.pumpAndSettle();
      _expectNav(tester, _fieldIndex);
      final selection = _selection(tester)
        ..toggle(ConstellationAnchorTarget.person(_amy));
      await tester.pumpAndSettle();
      final before = selection.state;
      final field = session.value.field;
      final fieldBefore = field.state;
      expect(before.count, 1);
      expect(clear, returnsNormally);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(field.state, fieldBefore);
      expect(selection.state, before);
      expect(_bar, findsOneWidget);
    },
  );

  testWidgets(
    'only group actions are announced and hit at the compact bottom edge',
    (tester) async {
      await _pump(tester);
      // Requests and Posts also label Field filters. Only Home destinations
      // announce their tab position alongside the name.
      final count = tester
          .widget<HomeBottomNavigationBar>(_nav)
          .destinations
          .length;
      final material = MaterialLocalizations.of(tester.element(_nav));
      final positions = {
        for (var index = 1; index <= count; index++)
          material.tabLabel(tabIndex: index, tabCount: count),
      };
      final destinations = find.semantics.byPredicate(
        (node) =>
            node.getSemanticsData().flagsCollection.isButton &&
            positions.contains(node.label.split('\n').last),
      );
      expect(destinations, findsNWidgets(count));
      final l10n = L10n.of(tester.element(_body))!;
      await _select(tester);
      expect(
        find.byType(ConstellationSelectionBar, skipOffstage: false),
        findsOneWidget,
      );
      expect(
        tester
            .widget<ConstellationSelectionBar>(
              find.byType(ConstellationSelectionBar),
            )
            .arrangingEmbedded,
        isFalse,
      );
      for (final label in [
        l10n.constellationGather,
        l10n.constellationTidyUp,
        l10n.constellationArrangeSector,
        l10n.constellationSelectionClear,
      ]) {
        expect(find.semantics.byLabel(label), findsOneWidget);
      }
      final center = tester.getCenter(_bar);
      final path = tester.hitTestOnBinding(center).path.map((e) => e.target);
      expect(path, contains(tester.renderObject(_bar)));
      expect(
        find.byType(ConstellationSelectionBar).hitTestable(),
        findsOneWidget,
      );
      expect(_nav.hitTestable(), findsNothing);
      expect(_nav, findsNothing);
      expect(find.semantics.byLabel(l10n.homeNavLandmark), findsNothing);
      expect(destinations, findsNothing);
    },
  );

  testWidgets(
    'navigation and group actions each reserve the phone inset once below the graph',
    (tester) async {
      const inset = 34.0;
      await _pump(tester, inset: inset);
      final navRow = find
          .descendant(of: _nav, matching: find.byType(Row))
          .first;
      final bottom = kPhoneSurface.height - inset;
      expect(tester.getBottomLeft(navRow).dy, closeTo(bottom, 0.5));
      expect(
        tester.getBottomLeft(_body).dy,
        closeTo(tester.getTopLeft(navRow).dy, 0.5),
      );
      double cameraBottom() => tester
          .widget<ConstellationCameraControls>(
            find.byType(ConstellationCameraControls),
          )
          .viewportInsets
          .bottom;
      final restingChrome = cameraBottom();
      await _select(tester);
      expect(tester.getBottomLeft(_bar).dy, closeTo(bottom, 0.5));
      final expectedEdge = bottom - tester.getSize(_bar).height;
      expect(tester.getBottomLeft(_body).dy, closeTo(expectedEdge, 0.5));
      final graph = find.descendant(
        of: _body,
        matching: find.byType(GraphView<NodeDetails, EdgeDetails>),
      );
      expect(tester.getBottomLeft(graph).dy, closeTo(expectedEdge, 0.5));
      expect(
        cameraBottom(),
        closeTo(restingChrome, 0.5),
        reason: 'the slot is already outside the graph viewport',
      );
    },
  );

  testWidgets(
    'tapping two people loaded from GraphQL replaces navigation until Clear',
    (tester) async {
      await _pump(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      try {
        for (final id in [_amy, _bob]) {
          await tester.tap(find.byKey(TestIds.key(TestIds.graphNode(id))));
          await tester.pumpAndSettle();
        }
      } finally {
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      }
      expect(_selection(tester).state.count, 2);
      _expectSlot(tester);
      await tester.tap(_clear);
      await tester.pumpAndSettle();
      _expectNav(tester, _fieldIndex);
    },
  );

  for (final size in [kPhoneSurface, _wide]) {
    testWidgets(
      'Field creation stays in the Home toolbar in both views at $size',
      (tester) async {
        final session = await _pump(
          tester,
          size: size,
          toolbar: true,
          textScaler: size == kPhoneSurface
              ? const TextScaler.linear(1.3)
              : null,
        );
        final context = tester.element(_body);
        expect(
          Localizations.localeOf(context),
          Locale(size == kPhoneSurface ? 'ru' : 'en'),
        );
        expect(
          MediaQuery.textScalerOf(context).scale(10),
          closeTo(size == kPhoneSurface ? 13 : 10, 0.01),
        );
        final field = session.value.field;
        expectFieldCreationTargets(tester, rootToolbar(_screen));
        await _tap(tester, fieldButton('view_mode.overview'));
        expect(field.state.viewMode, ConstellationViewMode.overview);
        expectFieldCreationTargets(tester, rootToolbar(_screen));
        await _tap(tester, fieldButton('view_mode.map'));
        expect(field.state.viewMode, ConstellationViewMode.map);
        expectFieldCreationTargets(tester, rootToolbar(_screen));
      },
    );
  }

  group('no-accounts banner', () {
    setUpAll(loadBundledBodyFont);

    for (final size in [_small, kPhoneSurface, _wide]) {
      final surface = '${size == _wide ? 'EN' : 'RU'} $size';
      testWidgets('Arranging tools and filters stay usable at $surface', (
        tester,
      ) async {
        await _pumpNoAccounts(tester, size);
        await _tap(tester, fieldArrange);
        expect(tester.takeException(), isNull);
        expect(_selection(tester).state.arranging, isTrue);
        _expectArrangingTools(tester);
        _expectFilters(tester);
        if (size != _wide) _expectBannerActions(tester);
      });

      testWidgets(
        'The mode toggle fits above the no-accounts banner at $surface',
        (
          tester,
        ) async {
          final field = await _pumpNoAccounts(tester, size);
          final bar = rootToolbar(_screen);
          final toggle = find.descendant(
            of: bar,
            matching: fieldButton('view_mode'),
          );
          final rect = _expectInView(tester, toggle);
          expect(rect.overlaps(tester.getRect(_banner)), isFalse);
          _expectFilters(tester);
          if (size != _wide) {
            final create = fieldButton('create_here');
            expect(rect.overlaps(_expectInView(tester, create)), isFalse);
            expect(create.hitTestable(), findsOneWidget);
            _expectBannerActions(tester);
          }

          expect(
            tester.widget(toggle),
            isA<SegmentedButton<ConstellationViewMode>>(),
            reason:
                'The empty graph still offers both views, not an icon to go back',
          );
          final segments = tester
              .widget<SegmentedButton<ConstellationViewMode>>(toggle);
          expect(segments.segments.map((segment) => segment.value), [
            ConstellationViewMode.overview,
            ConstellationViewMode.map,
          ]);
          expect(segments.selected, {ConstellationViewMode.map});
          expect(titleIn(bar, size == _wide ? 'Field' : 'Поле'), findsNothing);
          final overview = find.byKey(
            TestIds.key(TestIds.constellationAppBarViewModeOverview),
          );
          expect(overview.hitTestable(), findsOneWidget);
          await _tap(tester, overview);
          expect(field.state.viewMode, ConstellationViewMode.overview);
          expect(tester.takeException(), isNull);
          expect(_banner, findsNothing);
        },
      );

      if (size == _wide) continue;
      testWidgets(
        'dismissing the hold hint keeps the banner and Arranging tools at $surface',
        (tester) async {
          final field = await _pumpNoAccounts(tester, size);
          expect(field.state.visibility.fieldHoldHintDismissed, isFalse);
          final hint = _expectInView(tester, _holdHint);
          expect(hint.overlaps(tester.getRect(_banner)), isFalse);
          if (_arrangingTools.evaluate().isNotEmpty) {
            expect(hint.overlaps(tester.getRect(_arrangingTools)), isFalse);
          }
          final l10n = L10n.of(tester.element(_holdHint))!;
          final dismiss = find.descendant(
            of: _holdHint,
            matching: find.widgetWithText(TextButton, l10n.buttonOk),
          );
          _expectInView(tester, dismiss);
          _expectClearTarget(tester, dismiss);
          await _tap(tester, dismiss);
          expect(tester.takeException(), isNull);
          expect(field.state.visibility.fieldHoldHintDismissed, isTrue);
          expect(_holdHint, findsNothing);
          _expectNoAccountsTitle(tester);
          _expectBannerActions(tester);
          await _tap(tester, fieldArrange);
          expect(tester.takeException(), isNull);
          _expectArrangingTools(tester);
        },
      );
    }
  });
}
