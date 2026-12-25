import 'package:auto_route/auto_route.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura/app/router/home_tab_branches.dart';
import 'package:tentura/app/router/root_router.gr.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_tag_lens_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/constellation/ui/util/constellation_presentation_frame.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_node_ring_layer.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_viewport_overlay.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../support/constellation_field_wire_fixture.dart';
import '../../../support/constellation_store_fixture.dart';
import '../../../support/constellation_touch_hover.dart';
import '../../../support/people_tags_widget_harness.dart';
import '../../../support/phone_surface.dart';
import '../../../support/remote_wire_harness.dart';
import '../../../support/test_realtime_sync.dart';
import '../../../ui/effect/fake_ui_effect_port.dart';
import '../../people_tags/people_tags_json_fixture.dart';
import 'constellation_field_test_harness.dart';
import 'constellation_reference_fixture.dart'
    show FieldBodyTestGraphPersonContextCubit;
import 'field_caption_screen.dart';
import 'field_caption_zoom.dart';

const importedTagName = 'Imported';

/// Saved-arrangement spacings that place the 375×667 whole-field fit in each
/// zoom band. Every test asserts the band it needs.
const phoneOverviewSpacing = 1.0; // 0.30 <= fit < 0.45
const phoneBareSpacing = 1.7; // fit < 0.30, captions dropped too
const phoneDistrictSpacing = 0.75; // fit >= 0.45
const _tagId = 'T-imported';

/// Who carries the tag: people with accounts, or CSV-imported people who have
/// none (the Field gets those as placeholders, not as peers).
enum TaggedPeople { connected, imported }

/// Five saved contacts, all in the viewer's own tag «Imported», as the three
/// responses the Field reads. [spacing] spreads the saved arrangement, so
/// that the whole-field fit lands at a smaller scale.
Map<String, Map<String, dynamic>> importedTagWire(
  TaggedPeople people, {
  double spacing = 1,
}) {
  final response = captionContacts(5, placed: true, spacing: spacing);
  final field = response['constellationField'] as Map<String, dynamic>;
  final contacts = field['peers'] as List<Map<String, dynamic>>;
  var members = [for (final contact in contacts) contact['id'] as String];
  if (people == TaggedPeople.imported) {
    String importedId(Object? peerId) => 'PH$peerId';
    members = members.map(importedId).toList();
    field['phantoms'] = [
      for (final contact in contacts)
        constellationPhantomWire(
          importedId(contact['id']),
          contact['displayName'] as String,
          now: DateTime.utc(2026, 12),
          tags: [_tagId],
        ),
    ];
    field['peers'] = <Object?>[];
    field['edges'] = <Object?>[];
    field['directContactIds'] = <String>[];
    final projection = field['anchorProjection'] as Map<String, dynamic>;
    projection['anchors'] = <Object?>[
      for (final anchor
          in (projection['anchors'] as List<Object?>)
              .cast<Map<String, Object?>>())
        if (anchor['targetId'] == captionViewer.id)
          anchor
        else
          {
            ...anchor,
            'targetKind': 'PHANTOM',
            'targetId': importedId(anchor['targetId']),
          },
    ];
  }
  return {
    'ConstellationFieldFetch': response,
    'PersonTags': {
      '__typename': 'query_root',
      'personTags': [
        personTagWireFixture(id: _tagId, name: importedTagName, ord: 0),
      ],
    },
    'PersonTagMemberships': {
      '__typename': 'query_root',
      'personTagMemberships': [
        {
          '__typename': 'PersonTagMembership',
          'tagId': _tagId,
          'personIds': members,
          'inherited': <Map<String, dynamic>>[],
        },
      ],
    },
  };
}

/// Home's tabs in their rail or bottom bar; only the Field tab holds the real
/// screen, without its DI route wrapper.
class _HomeShell extends StatelessWidget {
  const _HomeShell();

  @override
  Widget build(BuildContext context) => AutoTabsRouter(
    routes: [for (final spec in HomeTabSpec.all) spec.rootRoute()],
    duration: Duration.zero,
    transitionBuilder: (_, child, _) => child,
    builder: (context, child) {
      final tabs = AutoTabsRouter.of(context);
      return fieldHomeChrome(
        selectedTab: tabs.activeIndex,
        onTabSelected: tabs.setActiveIndex,
        child: child,
      );
    },
  );
}

class _FieldTab extends StatelessWidget {
  const _FieldTab();

  @override
  Widget build(BuildContext context) => const ConstellationScreen();
}

RootStackRouter _homeRouter() => RootStackRouter.build(
  routes: [
    AutoRoute(
      page: PageInfo(HomeRoute.name, builder: (_) => const _HomeShell()),
      path: '/home',
      initial: true,
      children: [
        for (final spec in HomeTabSpec.all)
          AutoRoute(
            page: PageInfo(
              spec.rootRoute().routeName,
              builder: (_) => spec.tab == HomeTab.constellation
                  ? const _FieldTab()
                  : Text('${spec.tab.name}-root'),
            ),
            path: spec.path.split('/').last,
            initial: spec.tab == HomeTab.work,
          ),
      ],
    ),
  ],
);

/// What the user sees of the tag pill at one moment, with the state that may
/// decide whether it is shown.
final class PillMoment {
  const PillMoment({
    required this.name,
    required this.camera,
    required this.fit,
    required this.detail,
    required this.mouseConnected,
    required this.hoveredNode,
    required this.selectedNode,
    required this.mountedPills,
    required this.pills,
    required this.misplaced,
  });

  final String name;
  final FieldCamera camera;
  final FieldCamera fit;
  final ConstellationDetailLevel detail;
  final bool mouseConnected;
  final Object? hoveredNode;
  final Object? selectedNode;
  final int mountedPills;

  /// Global rects of the pills a pointer can reach.
  final List<Rect> pills;

  /// Where a shown pill is empty, leaves the map or covers something.
  final List<String> misplaced;

  @override
  String toString() =>
      '$name: scale=${camera.scale} fitted=${fit.scale} '
      'detail=${detail.name} mouseIsConnected=$mouseConnected '
      'hovered=$hoveredNode selected=$selectedNode '
      'mounted=$mountedPills pills=$pills misplaced=$misplaced';
}

/// Home with the Field tab open for the first time and nothing touched yet.
final class ImportedTagField {
  ImportedTagField._(this.tester, this.cubit, this._router);

  final WidgetTester tester;
  final ConstellationCubit cubit;
  final RootStackRouter _router;
  // Snapshot the controller on fit-all, not at the first observation. Stop
  // listening before zoom/tab changes so they cannot move our reference.
  late FieldCamera _fit;

  TabsRouter get _tabs => _router.innerRouterOf<TabsRouter>(HomeRoute.name)!;

  /// The tag pill as far as the user can see or reach it.
  Finder get pill => find.descendant(
    of: find.byType(ConstellationScreen),
    matching: find.widgetWithText(TextButton, importedTagName),
  );

  /// Captions of people other than the viewer.
  Set<String> get otherCaptions =>
      fieldKeys(tester, 'constellation.label.')
        ..remove('constellation.label.fp:${captionViewer.id}');

  Future<void> _choose(HomeTab tab) async {
    _tabs.setActiveIndex(HomeTabSpec.forTab(tab).index);
    await tester.pumpAndSettle();
  }

  /// Chooses the Field tab and reports every frame until it settles.
  Future<void> _openFrameByFrame(
    void Function(ImportedTagField field, int frame) onFrame,
  ) async {
    _tabs.setActiveIndex(HomeTabSpec.forTab(HomeTab.constellation).index);
    var frame = 0;
    do {
      await tester.pump(const Duration(milliseconds: 16));
      onFrame(this, frame++);
    } while (tester.binding.hasScheduledFrame && frame < 600);
    expect(tester.binding.hasScheduledFrame, isFalse);
  }

  /// Leaves the Field for People and comes back to the same mounted screen
  /// and the same camera.
  Future<void> leaveAndReturn() async {
    final before = fieldCamera(cubit);
    final screen = tester.state(find.byType(ConstellationScreen));
    await _choose(HomeTab.network);
    expect(find.byType(ConstellationScreen), findsNothing);
    expect(find.text('${HomeTab.network.name}-root'), findsOneWidget);
    await _choose(HomeTab.constellation);
    expect(tester.state(find.byType(ConstellationScreen)), same(screen));
    expectSameCamera(cubit, before);
  }

  PillMoment look(String name) {
    final shown = pill.hitTestable();
    final pills = [
      for (var i = 0; i < shown.evaluate().length; i++)
        tester.getRect(shown.at(i)),
    ];
    final map = tester.getRect(fieldOverlay);
    final frame = tester
        .widget<ConstellationViewportOverlay>(fieldOverlay)
        .frameHolder
        .frame!;
    final overlay = find.byKey(const ValueKey('constellation.nodeRings'));
    final rings =
        tester.widget<CustomPaint>(overlay).painter!
            as ConstellationNodeRingPainter;
    final self = frame.bodies['fp:${captionViewer.id}']!;
    final moment = PillMoment(
      name: name,
      camera: fieldCamera(cubit),
      fit: _fit,
      detail: frame.detail,
      mouseConnected: RendererBinding.instance.mouseTracker.mouseIsConnected,
      hoveredNode: rings.hoveredGraphId,
      selectedNode: rings.selectedGraphId,
      mountedPills: pill.evaluate().length,
      pills: pills,
      misplaced: [
        for (final rect in pills) ...[
          if (rect.isEmpty) 'empty pill $rect',
          if (rect.left < map.left - 0.01 ||
              rect.top < map.top - 0.01 ||
              rect.right > map.right + 0.01 ||
              rect.bottom > map.bottom + 0.01)
            '$rect leaves the map $map',
          for (final MapEntry(key: kind, value: rects) in {
            'body': frame.bodies,
            'caption': frame.labels,
            'chip': frame.chips,
          }.entries)
            for (final MapEntry(:key, :value) in rects.entries)
              if (rect.overlaps(value.shift(map.topLeft)))
                '$rect covers the $kind of $key',
        ],
      ],
    );
    expect(overlay, isNot(paintsNodeRing(self)), reason: '$moment');
    return moment;
  }
}

/// Opens the Field from another Home tab at [surface], in Russian, with
/// [wire] passing through the real repositories, cases and cubits. With
/// [mouse], one is connected before anything is mounted and rests in the
/// window's corner, off the map.
Future<void> withImportedTagField(
  WidgetTester tester,
  Size surface,
  Map<String, Map<String, dynamic>> wire,
  Future<void> Function(ImportedTagField field) check, {
  bool mouse = false,
  void Function(ImportedTagField field, int frame)? onOpeningFrame,
}) async {
  if (!kIsWeb) {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = surface;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
  }
  final sent = <WireSent>[];
  await tester.runAsync(
    () => withRemoteWire(
      wire,
      sent,
      (remote) async {
        final realtime = buildTestRealtimeSync();
        final tags = PeopleTagsCase(
          PeopleTagsRepository(remote),
          realtime.case_,
          env: const Env(),
          logger: Logger('ImportedTagField'),
        );
        GetIt.I.registerSingleton<PeopleTagsCase>(tags);
        registerEmptyPeopleTags();
        final store = ConstellationStoreFixture(
          ConstellationRepository(remote),
          accountId: captionViewer.id,
        ).store;
        final cubit = ConstellationCubit(
          case_: store,
          viewer: captionViewer,
          loadOnCreate: false,
          ownTagIdsOf: tags.tagsOfPerson,
          peopleInTag: tags.peopleInTag,
        );
        final lens = ConstellationTagLensCubit(ownTagIdsOf: tags.tagsOfPerson);
        final selection = constellationSelectionForFieldBodyTests();
        final reselect = HomeTabReselectCubit();
        final router = _homeRouter();
        TestGesture? pointer;
        try {
          await tags.load().timeout(const Duration(seconds: 10));
          await cubit.load().timeout(const Duration(seconds: 10));
          expect(cubit.state.status, isA<StateIsSuccess>());
          expect(
            sent.map((request) => request.operationName),
            containsAll(wire.keys),
          );

          if (mouse) {
            pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
            await pointer.addPointer(location: const Offset(2, 2));
          }
          await tester.pumpWidget(
            MultiBlocProvider(
              providers: [
                BlocProvider<ConstellationCubit>.value(value: cubit),
                BlocProvider<ConstellationTagLensCubit>.value(value: lens),
                BlocProvider<ConstellationSelectionCubit>.value(
                  value: selection,
                ),
                BlocProvider<HomeTabReselectCubit>.value(value: reselect),
                BlocProvider<GraphPersonContextCubit>(
                  create: (_) => FieldBodyTestGraphPersonContextCubit(),
                ),
                BlocProvider<ScreenCubit>(
                  create: (_) => ScreenCubit(FakeUiEffectPort()),
                ),
              ],
              child: MaterialApp.router(
                locale: const Locale('ru'),
                theme: TenturaTheme.light(),
                localizationsDelegates: L10n.localizationsDelegates,
                supportedLocales: L10n.supportedLocales,
                routerConfig: router.config(),
                builder: (_, child) => TenturaResponsiveScope(child: child!),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(ConstellationScreen), findsNothing);
          final field = ImportedTagField._(tester, cubit, router);
          void recordFit() => field._fit = fieldCamera(cubit);
          cubit.fieldFitChanges.addListener(recordFit);
          if (onOpeningFrame == null) {
            await field._choose(HomeTab.constellation);
          } else {
            await field._openFrameByFrame(onOpeningFrame);
          }
          cubit.fieldFitChanges.removeListener(recordFit);
          final context = tester.element(find.byType(ConstellationScreen));
          expect(MediaQuery.sizeOf(context), surface);
          expect(Localizations.localeOf(context).languageCode, 'ru');
          await check(field);
          expect(tester.takeException(), isNull);
        } finally {
          await pointer?.removePointer();
          await tester.pumpWidget(const SizedBox.shrink());
          for (var i = 0; i < 4; i++) {
            await tester.pump();
          }
          router.dispose();
          await lens.close();
          await selection.close();
          await reselect.close();
          await cubit.close();
          await GetIt.I.unregister<PeopleTagsCase>();
          await tags.dispose();
          await realtime.port.dispose();
          await tester.pump();
        }
      },
      useSeedAuth: kIsWeb,
    ),
  );
}

/// Cold load, then a zoom round trip with [input], then away to
/// another Home tab and back.
Future<List<PillMoment>> lookOnLoadAfterZoomAndAfterTabReturn(
  ImportedTagField field,
  FieldZoom input,
) async {
  final moments = [field.look('cold load')];
  await zoomRoundTrip(
    field.tester,
    field.cubit,
    input: input,
    inFirst: input == FieldZoom.pinch,
  );
  moments.add(field.look('after the zoom round trip'));
  await field.leaveAndReturn();
  moments.add(field.look('after the tab return'));
  return moments;
}

/// Compare every snapshot to the automatic fit, including the first one.
/// Check camera, pointer and hover before making any visibility assertion,
/// so the failure reports all three moments even when no pill was mounted.
void expectAtFit(
  List<PillMoment> moments, {
  List<bool> mouse = const [false, false, false],
  Matcher? fitScale,
}) {
  final report = moments.join('\n');
  expect(moments, hasLength(mouse.length), reason: report);
  for (final (i, m) in moments.indexed) {
    expect(m.camera.scale, closeTo(m.fit.scale, 1e-6), reason: report);
    expect(m.camera.viewport, m.fit.viewport, reason: report);
    expect(
      (m.camera.translation - m.fit.translation).distance,
      lessThan(0.01),
      reason: report,
    );
    if (fitScale != null) expect(m.fit.scale, fitScale, reason: report);
    // The phone can fit at any detail; in every case the frame should
    // reflect the automatic fit, not the intervening zoom.
    expect(m.detail, switch (m.fit.scale) {
      < 0.45 => ConstellationDetailLevel.overview,
      < 0.85 => ConstellationDetailLevel.district,
      _ => ConstellationDetailLevel.close,
    }, reason: report);
    expect(m.mouseConnected, mouse[i], reason: report);
    expect(m.hoveredNode, isNull, reason: report);
    expect(m.selectedNode, isNull, reason: report);
  }
}

/// At the automatic fit, exactly one reachable pill, in the same place.
void expectFittedPill(
  List<PillMoment> moments, {
  List<bool> mouse = const [false, false, false],
  Matcher? fitScale,
}) {
  expectAtFit(moments, mouse: mouse, fitScale: fitScale);
  final report = moments.join('\n');
  expect(
    {for (final m in moments) m.name: (m.mountedPills, m.pills.length)},
    {for (final m in moments) m.name: (1, 1)},
    reason: '(mounted, reachable) «$importedTagName» pills\n$report',
  );
  expect(
    [for (final m in moments) ...m.misplaced],
    isEmpty,
    reason: report,
  );
  final first = moments.first.pills.single;
  for (final m in moments) {
    final now = m.pills.single;
    expect(
      [
        (now.topLeft - first.topLeft).distance,
        (now.bottomRight - first.bottomRight).distance,
      ],
      everyElement(lessThanOrEqualTo(1)),
      reason: 'The pill moved from $first to $now\n$report',
    );
  }
}

/// At the automatic fit, no tag pill is mounted or reachable.
void expectNoPill(List<PillMoment> moments, {Matcher? fitScale}) {
  expectAtFit(
    moments,
    mouse: [for (final _ in moments) false],
    fitScale: fitScale,
  );
  expectPillsHidden(moments);
}

void expectPillsHidden(List<PillMoment> moments) {
  expect(
    {for (final m in moments) m.name: (m.mountedPills, m.pills.length)},
    {for (final m in moments) m.name: (0, 0)},
    reason:
        '(mounted, reachable) «$importedTagName» pills\n'
        '${moments.join('\n')}',
  );
}

/// Exercise the same touch journey in the VM and a phone-sized browser. The
/// pill is there only when the fit reaches the scale where labels are read.
Future<void> checkPhonePill(
  WidgetTester tester,
  TaggedPeople people, {
  required bool readingScale,
}) async {
  await withImportedTagField(
    tester,
    kPhoneSurface,
    importedTagWire(
      people,
      spacing: readingScale ? phoneDistrictSpacing : phoneOverviewSpacing,
    ),
    (field) async {
      final moments = await lookOnLoadAfterZoomAndAfterTabReturn(
        field,
        FieldZoom.pinch,
      );
      if (readingScale) {
        expectFittedPill(moments, fitScale: greaterThanOrEqualTo(0.45));
      } else {
        expectNoPill(moments, fitScale: inClosedOpenRange(0.30, 0.45));
      }
    },
  );
}
