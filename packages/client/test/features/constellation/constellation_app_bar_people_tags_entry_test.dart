import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_app_bar.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/fake_app_navigator.dart';
import '../../support/popup_menu_geometry.dart';
import '../../support/constellation_store_fixture.dart';
import 'fixtures/constellation_field_test_harness.dart';

const _ego = Profile(id: 'ego', displayName: 'Ego');

final class _StubRepository implements ConstellationRepositoryPort {
  _StubRepository(this.field);

  final ConstellationField field;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async => field;
}

Future<ConstellationCubit> _loadCubit() async {
  final cubit = ConstellationCubit(
    case_: ConstellationStoreFixture(
      _StubRepository(
        ConstellationField(
          loadedAt: DateTime.utc(2026, 9, 9),
          context: '',
          peers: const [ConstellationPerson(id: 'a', displayName: 'Ann')],
          edges: const [
            ConstellationTrustEdgeEntity(src: 'ego', dst: 'a', tier: 1),
          ],
          requests: const [
            ConstellationRequest(
              id: 'req-a',
              authorId: 'a',
              title: 'Need tools',
              status: 0,
              needs: ['tools'],
            ),
          ],
        ),
      ),
      accountId: 'ego',
    ).store,
    viewer: _ego,
  );
  await cubit.stream.firstWhere((state) => state.status is StateIsSuccess);
  return cubit;
}

class _RecordingRouter extends Fake implements StackRouter {
  final pushed = <PageRouteInfo>[];

  @override
  PagelessRoutesObserver get pagelessRoutesObserver => PagelessRoutesObserver();

  @override
  bool canPop({
    bool ignoreChildRoutes = false,
    bool ignoreParentRoutes = false,
    bool ignorePagelessRoutes = false,
  }) => false;

  @override
  Future<T?> push<T extends Object?>(
    PageRouteInfo route, {
    OnNavigationFailure? onFailure,
  }) async {
    pushed.add(route);
    return null;
  }
}

Future<void> _pumpAppBar(
  WidgetTester tester, {
  required ConstellationCubit cubit,
  required StackRouter router,
  required bool gate,
  Size size = const Size(1440, 900),
  Locale locale = const Locale('en'),
  ConstellationSelectionCubit? selection,
  ConstellationComposerCubit? composer,
  VoidCallback? onToggleLegend,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  Widget row = ConstellationAppBarRow(
    peopleTagsEnabled: gate,
    legendExpanded: false,
    onToggleLegend: onToggleLegend ?? () {},
  );
  if (selection != null) {
    row = BlocProvider.value(value: selection, child: row);
  }
  if (composer != null) {
    row = BlocProvider.value(value: composer, child: row);
  }
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: RouterScope(
        controller: router,
        stateHash: 0,
        inheritableObserversBuilder: () => const [],
        child: StackRouterScope(
          controller: router,
          stateHash: 0,
          child: MediaQuery(
            data: MediaQueryData(size: size),
            child: TenturaResponsiveScope(
              child: BlocProvider.value(
                value: cubit,
                child: Builder(
                  builder: (context) => Scaffold(
                    appBar: TenturaTopBar.of(
                      context,
                      title: const SizedBox.shrink(),
                      row: row,
                      account: IconButton(
                        onPressed: () {},
                        icon: const Icon(Icons.account_circle),
                      ),
                    ),
                    body: const SizedBox.expand(),
                  ),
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

void main() {
  group('Field chrome', () {
    final more = find.byKey(const Key('constellation.app_bar.more'));
    final peopleTags = find.byKey(
      const Key('constellation.app_bar.people_tags'),
    );
    const phone = Size(390, 844);
    Finder legacyItem(String action) =>
        find.byKey(Key('constellation.app_bar.more.$action'));

    Future<void> openOverflow(WidgetTester tester) async {
      final l10n = lookupL10n(const Locale('en'));
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(
        legacyItem('filters').evaluate().isNotEmpty ||
            find.text(l10n.constellationFiltersOpen).evaluate().isNotEmpty ||
            overflowMenuUsesSheet(tester),
        isTrue,
        reason: 'Field overflow menu should open',
      );
    }

    // The wide bar keeps one overflow menu (Field R3 02b): People tags is an
    // item of More, not a second one-item menu or an inline button.
    testWidgets('the desktop bar opens People tags from its one More menu', (
      tester,
    ) async {
      final cubit = await _loadCubit();
      addTearDown(cubit.close);
      final router = _RecordingRouter();
      final navigator = registerFakeAppNavigator();
      final item = legacyItem('peopleTags');

      await _pumpAppBar(tester, cubit: cubit, router: router, gate: false);
      if (more.evaluate().isNotEmpty) {
        await tester.tap(more);
        await tester.pumpAndSettle();
        expect(item, findsNothing);
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();
      }
      await _pumpAppBar(tester, cubit: cubit, router: router, gate: true);
      expect(peopleTags, findsNothing);
      expect(find.byKey(const Key('constellation.app_bar.menu')), findsNothing);
      expect(more, findsOneWidget);
      expect(tester.getSize(more).height, greaterThanOrEqualTo(48));
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: item, matching: find.text('People tags')),
        findsOneWidget,
      );
      await tester.tap(item);
      await tester.pumpAndSettle();
      expect(navigator.intents, [const NavIntent('openPeopleTags')]);
      expect(router.pushed, isEmpty);
    });

    for (final (locale, title, selectLabel) in [
      (const Locale('en'), 'People tags', 'Select several'),
      (const Locale('ru'), 'Теги людей', 'Выбрать несколько'),
    ]) {
      testWidgets(
        '$locale: the phone map overflow keeps all four tools and opens People tags once',
        (
          tester,
        ) async {
          final cubit = await _loadCubit();
          addTearDown(cubit.close);
          final selection = constellationSelectionForFieldBodyTests();
          addTearDown(selection.close);
          final composer = ConstellationComposerCubit(
            positions: const {},
            eligible: const {},
            createCubitFactory: (kind) => BeaconCreateCubit(kind: kind),
            forwardCubitFactory: (beaconId) =>
                ForwardCubit(beaconId: beaconId, embedded: true),
          );
          addTearDown(composer.close);
          final router = _RecordingRouter();
          final navigator = registerFakeAppNavigator();
          var legendToggles = 0;
          await _pumpAppBar(
            tester,
            cubit: cubit,
            router: router,
            gate: true,
            size: phone,
            locale: locale,
            selection: selection,
            composer: composer,
            onToggleLegend: () => legendToggles++,
          );
          Future<void> tapLegacyItem(String action) async {
            await openOverflow(tester);
            await tester.tap(legacyItem(action));
            await tester.pumpAndSettle();
          }

          await openOverflow(tester);
          final tags = find.text(title);
          final select = find.text(selectLabel);
          final items = {
            for (final action in ['legend', 'select', 'createHere', 'filters'])
              action: legacyItem(action),
            title: tags,
            selectLabel: select,
          };
          final initiallyVisible = items.map(
            (label, item) => MapEntry(label, item.evaluate().length),
          );
          await tester.tap(legacyItem('legend'));
          await tester.pumpAndSettle();
          expect(legendToggles, 1);
          await tapLegacyItem('select');
          expect(selection.state.arranging, isTrue);
          await tester.tap(
            find.byKey(const Key('constellation.arranging.done')),
          );
          await tester.pumpAndSettle();
          expect(selection.state.arranging, isFalse);

          await tapLegacyItem('createHere');
          final request = find.byKey(
            const Key('constellation.canvas.create_menu.request'),
          );
          expect(request, findsOneWidget);
          await tester.tapAt(Offset.zero);
          await tester.pumpAndSettle();
          expect(request, findsNothing);

          await tapLegacyItem('filters');
          final filters = find.byKey(const Key('constellation.filter_bar'));
          expect(filters, findsOneWidget);
          Navigator.of(tester.element(filters)).pop();
          await tester.pumpAndSettle();
          expect(filters, findsNothing);

          await openOverflow(tester);
          // Check the initial snapshot after exercising the legacy controls so
          // their outcomes are covered even before the new entries exist.
          expect(initiallyVisible, {for (final label in items.keys) label: 1});
          expect(navigator.intents, isEmpty);
          await tester.tap(tags);
          await tester.pumpAndSettle();
          expect(navigator.intents, [const NavIntent('openPeopleTags')]);
          expect(router.pushed, isEmpty);
        },
      );
    }

    for (final (locale, label) in [
      (const Locale('en'), 'Select several'),
      (const Locale('ru'), 'Выбрать несколько'),
    ]) {
      testWidgets(
        // Field R3 (99ugy 02b): the phone's Select several opens Arrange with
        // multi-select on, so the selection tools have their compact chrome.
        '$locale: the phone map overflow starts multi-select inside Arrange',
        (tester) async {
          final cubit = await _loadCubit();
          addTearDown(cubit.close);
          final selection = constellationSelectionForFieldBodyTests();
          addTearDown(selection.close);
          await _pumpAppBar(
            tester,
            cubit: cubit,
            router: _RecordingRouter(),
            gate: true,
            size: phone,
            locale: locale,
            selection: selection,
          );
          expect(selection.state.selecting, isFalse);
          await openOverflow(tester);
          expect(
            find.byKey(const Key('constellation.app_bar.more.select')),
            findsOneWidget,
          );
          final item = find.text(label);
          expect(item, findsOneWidget);
          await tester.tap(item);
          await tester.pumpAndSettle();
          expect(selection.state.selecting, isTrue);
          expect(selection.state.arranging, isTrue);
        },
      );
    }

    testWidgets(
      'phone map overflow still starts multi-select with People tags gated off',
      (tester) async {
        final cubit = await _loadCubit();
        addTearDown(cubit.close);
        final selection = constellationSelectionForFieldBodyTests();
        addTearDown(selection.close);
        await _pumpAppBar(
          tester,
          cubit: cubit,
          router: _RecordingRouter(),
          gate: false,
          size: phone,
          selection: selection,
        );
        await openOverflow(tester);
        expect(find.text('People tags'), findsNothing);
        final select = find.text('Select several');
        expect(select, findsOneWidget);
        expect(selection.state.selecting, isFalse);
        await tester.tap(select);
        await tester.pumpAndSettle();
        expect(selection.state.selecting, isTrue);
        expect(selection.state.arranging, isTrue);
      },
    );

    testWidgets(
      'phone list overflow follows the People tags gate and omits map actions',
      (tester) async {
        final cubit = await _loadCubit();
        addTearDown(cubit.close);
        final selection = constellationSelectionForFieldBodyTests();
        addTearDown(selection.close);
        final router = _RecordingRouter();
        final navigator = registerFakeAppNavigator();
        cubit.setViewMode(ConstellationViewMode.text);
        Future<void> openListOverflow({required bool gate}) async {
          await _pumpAppBar(
            tester,
            cubit: cubit,
            router: router,
            gate: gate,
            size: phone,
            selection: selection,
          );
          final navigator = Navigator.of(tester.element(more));
          while (navigator.canPop()) {
            navigator.pop();
            await tester.pumpAndSettle();
          }
          await openOverflow(tester);
        }

        final tags = find.text('People tags');
        await openListOverflow(gate: false);
        expect(tags, findsNothing);
        await tester.tapAt(const Offset(10, 800));
        await tester.pumpAndSettle();

        await openListOverflow(gate: true);
        expect(find.text('Select several'), findsNothing);
        for (final action in ['legend', 'select']) {
          expect(legacyItem(action), findsNothing);
        }
        expect(tags, findsOneWidget);
        await tester.ensureVisible(tags);
        await tester.pumpAndSettle();
        await tester.tap(tags);
        await tester.pumpAndSettle();
        expect(navigator.intents, [const NavIntent('openPeopleTags')]);
        expect(router.pushed, isEmpty);
      },
    );
  });

  testWidgets(
    'the Field menu has no People tags entry while the feature is off',
    (
      tester,
    ) async {
      final cubit = await _loadCubit();
      addTearDown(cubit.close);

      await _pumpAppBar(
        tester,
        cubit: cubit,
        router: _RecordingRouter(),
        gate: false,
      );

      expect(
        find.byKey(const Key('constellation.app_bar.people_tags')),
        findsNothing,
      );
    },
  );
}
