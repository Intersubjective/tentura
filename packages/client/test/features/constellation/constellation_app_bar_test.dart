import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/constellation_tag_filter.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_app_bar.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_row.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_visibility_bar.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/semantics_free_tooltip.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/field_toolbar_checks.dart';
import '../../support/constellation_field_wire_fixture.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_create/fake_beacon_ports.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/constellation_field_test_harness.dart';
import 'package:tentura/features/constellation/domain/constellation_filters.dart';
import '../../support/unread_marker_expectations.dart';

void _ignore(Object? _) {}
void _noop() {}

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

ConstellationComposerCubit _buildComposerCubit() => ConstellationComposerCubit(
  positions: const {},
  eligible: const {},
  createCubitFactory: (kind) => BeaconCreateCubit(kind: kind),
  forwardCubitFactory: (beaconId) =>
      ForwardCubit(beaconId: beaconId, embedded: true),
);

Future<void> _pumpAppBar(
  WidgetTester tester, {
  required ConstellationCubit cubit,
  required Size size,
  bool legendExpanded = false,
  Locale locale = const Locale('en'),
  TextScaler textScaler = TextScaler.noScaling,
  ConstellationComposerCubit? composer,
  ConstellationSelectionCubit? selection,
  Widget? account,
  ThemeData? theme,
  Widget body = const SizedBox.expand(),
  VoidCallback? onToggleLegend,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  Widget row = ConstellationAppBarRow(
    legendExpanded: legendExpanded,
    onToggleLegend: onToggleLegend ?? () {},
  );
  if (selection != null) {
    row = BlocProvider.value(value: selection, child: row);
  }
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: theme ?? TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(size: size, textScaler: textScaler),
        child: TenturaResponsiveScope(
          child: BlocProvider.value(
            value: cubit,
            child: Builder(
              builder: (context) => Scaffold(
                appBar: TenturaTopBar.of(
                  context,
                  title: const SizedBox.shrink(),
                  row: composer == null
                      ? row
                      : BlocProvider.value(value: composer, child: row),
                  account: account,
                ),
                body: body,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _tool(String key) => find.byKey(Key('constellation.app_bar.$key'));

Color? _iconColor(WidgetTester tester, Finder icon) =>
    tester.widget<Icon>(icon).color ?? IconTheme.of(tester.element(icon)).color;

Map<String, dynamic> _fieldWithOneRequest() {
  final now = DateTime.utc(2026, 9, 9);
  final response = constellationFieldWire(
    now: now,
    viewerId: _ego.id,
    contacts: const {'a': 'Ann'},
    phantoms: const [],
  );
  final field = response['constellationField'] as Map<String, dynamic>;
  field['requests'] = [
    {
      '__typename': 'v2_ConstellationRequest',
      'id': 'req-a',
      'authorId': 'a',
      'title': 'Need tools',
      'status': 0,
      'needs': <String>[],
      'lastActivityAt': now.toIso8601String(),
      'hasCoordinates': false,
      'isMine': false,
      'viewerHasActiveHelpOffer': false,
      'viewerIsRoomParticipant': true,
      'viewerHasForwardEdge': false,
      'helpOfferCount': 0,
      'coverSource': 0,
      'has_unread': false,
    },
  ];
  return response;
}

/// The pointer tooltips on the Overview/Graph toggle's segments (#678: kept off
/// the segments themselves so they add no second name).
List<String> _segmentTooltips(WidgetTester tester) => tester
    .widgetList<SemanticsFreeTooltip>(
      find.descendant(
        of: find.byKey(const Key('constellation.app_bar.view_mode')),
        matching: find.byType(SemanticsFreeTooltip),
      ),
    )
    .map((tip) => tip.message)
    .toList();

void registerFieldControlContrast() {
  for (final theme in unreadMarkerThemes) {
    for (final compact in [true, false]) {
      testWidgets(
        'Unread marker: Field ${compact ? 'More' : 'Filters'} shows an accent dot only with active filters in ${theme.brightness.name}',
        (tester) async {
          final cubit = await _loadCubit();
          addTearDown(cubit.close);
          await _pumpAppBar(
            tester,
            cubit: cubit,
            theme: theme,
            size: compact ? const Size(375, 667) : const Size(1280, 800),
            locale: const Locale('ru'),
          );
          final button = _tool(compact ? 'more' : 'filters');
          final badge = find.descendant(
            of: button,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is TenturaUnreadDot ||
                  widget is Badge && widget.label == null,
            ),
          );
          expect(
            find.descendant(of: badge, matching: find.byType(DecoratedBox)),
            findsNothing,
          );
          cubit.setFilterLocation(LocationFilter.hasLocation);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expectUnreadMarker(
            tester,
            badge,
            surfaces: [theme.colorScheme.surface],
          );
        },
      );
    }
  }

  for (final theme in unreadMarkerThemes) {
    testWidgets(
      'Unread marker: the Field tag button shows its selected tag count in the app badge colors in ${theme.brightness.name}',
      (tester) async {
        final cubit = await _loadCubit();
        addTearDown(cubit.close);
        await _pumpAppBar(
          tester,
          cubit: cubit,
          theme: theme,
          size: kPhoneSurface,
          locale: const Locale('ru'),
          body: const ConstellationTagRow(
            ownTags: [],
            autoTags: [ConstellationAutoTagKind.mutualContact],
            filter: ConstellationTagFilter(
              selectedAuto: {ConstellationAutoTagKind.mutualContact},
            ),
            onToggleOwn: _ignore,
            onToggleAuto: _ignore,
            onModeChanged: _ignore,
            onAddTag: _noop,
            onShowAll: _noop,
          ),
        );
        final button = find.byKey(ConstellationTagRow.allTagsButtonKey);
        final count = find.descendant(of: button, matching: find.byType(Badge));
        expect(tester.takeException(), isNull);
        expectUnreadMarker(
          tester,
          count,
          label: '1',
          surfaces: [theme.colorScheme.surface],
        );
      },
    );
  }
}

void main() {
  group('Field creation', () {
    for (final (locale, size, scaler, labels) in [
      for (final size in [kPhoneSurface, const Size(1440, 900)])
        (
          const Locale('en'),
          size,
          TextScaler.noScaling,
          ['New request', 'New chat', 'Add person'],
        ),
      (
        const Locale('ru'),
        const Size(1440, 900),
        TextScaler.noScaling,
        ['Новый запрос', 'Новый чат', 'Добавить человека'],
      ),
      (
        const Locale('ru'),
        kPhoneSurface,
        const TextScaler.linear(1.3),
        ['Новый запрос', 'Новый чат', 'Добавить человека'],
      ),
      (
        const Locale('en'),
        const Size(1280, 800),
        TextScaler.noScaling,
        ['New request', 'New chat', 'Add person'],
      ),
    ]) {
      for (final mode in ConstellationViewMode.values) {
        testWidgets(
          'the ${mode.name} toolbar fits and opens the ordered $locale menu at $size',
          (tester) async {
            final cubit = await _loadCubit();
            final composer = _buildComposerCubit();
            addTearDown(cubit.close);
            addTearDown(composer.close);
            cubit.setViewMode(mode);
            await _pumpAppBar(
              tester,
              cubit: cubit,
              size: size,
              locale: locale,
              textScaler: scaler,
              composer: composer,
              account: const IconButton(
                onPressed: _noop,
                icon: Icon(Icons.account_circle),
              ),
            );
            if (mode == ConstellationViewMode.overview) {
              expect(cubit.graphController.viewportSize, isNull);
            }
            expectFieldCreationTargets(tester, find.byType(TenturaTopBar));
            await tester.tap(_tool('create_here'));
            await tester.pumpAndSettle();
            expect(fieldCreationMenuLabels(tester), labels);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    for (final (label, method) in [
      ('New request', 'createBeacon'),
      ('New chat', 'createPost'),
    ]) {
      testWidgets(
        'cold Overview starts $label once without a graph viewport or preselection',
        (tester) async {
          final nav = registerFakeAppNavigator();
          final cubit = await _loadCubit();
          final composer = _buildComposerCubit();
          addTearDown(cubit.close);
          addTearDown(composer.close);
          cubit.setViewMode(ConstellationViewMode.overview);
          await _pumpAppBar(
            tester,
            cubit: cubit,
            size: const Size(1280, 800),
            composer: composer,
          );
          expect(cubit.graphController.viewportSize, isNull);
          final plus = _tool('create_here').hitTestable();
          expect(plus, findsOneWidget);
          await tester.tap(plus);
          await tester.pumpAndSettle();
          expect(nav.intents, isEmpty);
          final item = find.text(label).hitTestable();
          expect(item, findsOneWidget);
          await tester.tap(item);
          await tester.pumpAndSettle();
          expect(nav.intents, [NavIntent(method)]);
          expect(cubit.state.viewMode, ConstellationViewMode.overview);
          expect(cubit.state.isComposing, isFalse);
          expect(composer.createCubit, isNull);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Field chrome', () {
    for (final (mode, theme) in [
      ('light', TenturaTheme.light()),
      ('dark', TenturaTheme.dark()),
    ]) {
      for (final (window, size) in [
        ('phone', const Size(440, 844)),
        ('desktop', const Size(1440, 900)),
      ]) {
        testWidgets('$window $mode tools are neutral except Create', (
          tester,
        ) async {
          final cubit = await _loadCubit();
          addTearDown(cubit.close);
          final composer = _buildComposerCubit();
          addTearDown(composer.close);
          final selection = constellationSelectionForFieldBodyTests();
          addTearDown(selection.close);
          var legendToggles = 0;
          await _pumpAppBar(
            tester,
            cubit: cubit,
            size: size,
            theme: theme,
            composer: composer,
            selection: selection,
            onToggleLegend: () => legendToggles++,
            account: IconButton(
              onPressed: () {},
              icon: const Icon(Icons.account_circle),
            ),
          );
          final context = tester.element(_tool('search'));
          final neutral = context.tt.icon;
          final primary = theme.colorScheme.primary;
          final compact = window == 'phone';
          final expected = <String, Color>{
            'search': neutral,
            if (compact) ...{
              'more': neutral,
              if (_tool('create_here').evaluate().isNotEmpty)
                'create_here': primary,
            } else ...{
              'legend': neutral,
              'select': neutral,
              'filters': neutral,
              'create_here': primary,
            },
          };
          final actual = <String, Color?>{};
          void measure(Iterable<String> keys) {
            for (final key in keys) {
              final icon = find.descendant(
                of: _tool(key),
                matching: find.byType(Icon),
              );
              expect(icon, findsOneWidget, reason: key);
              actual[key] = _iconColor(tester, icon);
            }
          }

          measure(expected.keys);
          expect(tester.takeException(), isNull);
          if (compact) {
            final segments = find.descendant(
              of: _tool('view_mode'),
              matching: find.byType(TextButton),
            );
            expect(segments, findsNWidgets(2));
            for (var index = 0; index < 2; index++) {
              expect(
                tester.getSize(segments.at(index)).shortestSide,
                greaterThanOrEqualTo(48),
              );
            }
            await tester.tap(_tool('more'));
            await tester.pumpAndSettle();
            final menuColors = <String, Color>{
              'more.legend': neutral,
              'more.select': neutral,
              'more.filters': neutral,
              if (_tool('create_here').evaluate().isEmpty)
                'more.createHere': primary,
            };
            measure(menuColors.keys);
            expected.addAll(menuColors);
            await tester.tap(_tool('more.legend'));
            await tester.pumpAndSettle();
            expect(legendToggles, 1);
            expect(tester.takeException(), isNull);
          }
          expect(actual, expected);
        });
      }

      testWidgets('$mode Overview and Graph use the theme when selected', (
        tester,
      ) async {
        final cubit = await _loadCubit();
        addTearDown(cubit.close);
        await _pumpAppBar(
          tester,
          cubit: cubit,
          size: const Size(1440, 900),
          theme: theme,
        );
        final toggle = _tool('view_mode');
        final tt = tester.element(toggle).tt;
        final resolved = <String, (Color?, Color?, Color?)>{};
        for (final (title, glyph) in [
          ('Graph', TenturaIcons.graph),
          ('Overview', Icons.grid_view_outlined),
        ]) {
          final label = find.descendant(of: toggle, matching: find.text(title));
          await tester.tap(label);
          await tester.pumpAndSettle();
          final segment = find.ancestor(
            of: label,
            matching: find.byType(TextButton),
          );
          final surface = find.descendant(
            of: segment,
            matching: find.byType(Material),
          );
          final icon = find.descendant(
            of: segment,
            matching: find.byIcon(glyph),
          );
          final paragraph = tester.renderObject<RenderParagraph>(label);
          resolved[title] = (
            tester.widget<Material>(surface).color,
            paragraph.text.style?.color,
            _iconColor(tester, icon),
          );
        }
        final localStyle = tester
            .widget<SegmentedButton<ConstellationViewMode>>(toggle)
            .style;
        expect(tester.takeException(), isNull);
        expect(resolved, {
          for (final title in ['Overview', 'Graph'])
            title: (tt.selection, tt.onSelection, tt.onSelection),
        });
        expect(
          (
            localStyle?.backgroundColor,
            localStyle?.foregroundColor,
            localStyle?.textStyle,
          ),
          (null, null, null),
        );
      });
    }
  });
  testWidgets('composer hides legend, filters, view mode and create controls', (
    tester,
  ) async {
    final cubit = await _loadCubit();
    addTearDown(cubit.close);
    await _pumpAppBar(tester, cubit: cubit, size: const Size(400, 800));
    cubit.enterComposing(
      draftCentre: Offset.zero,
      candidateIds: const {},
      selectedIds: const {},
      onToggle: (_) {},
    );
    await tester.pumpAndSettle();
    for (final key in [
      'legend',
      'filters',
      'view_mode',
      'create_here',
      'more',
    ]) {
      expect(find.byKey(Key('constellation.app_bar.$key')), findsNothing);
    }
    expect(
      find.byKey(const Key('constellation.app_bar.cancel_composer')),
      findsOneWidget,
    );
    cubit.exitComposing();
    await tester.pumpAndSettle();
    // On a phone the filters sit in the overflow menu (#659).
    expect(find.byKey(const Key('constellation.app_bar.more')), findsOneWidget);
  });
  for (final (language, post, request) in [
    ('en', 'New chat', 'Request'),
    ('ru', 'Новый чат', 'Запрос'),
  ]) {
    testWidgets(
      'the map composer distinguishes a new chat from a Request ($language)',
      (
        tester,
      ) async {
        final cubit = await _loadCubit();
        addTearDown(cubit.close);
        for (final (kind, title, other) in [
          (BeaconKind.request, request, post),
          (BeaconKind.post, post, request),
        ]) {
          final composer = ConstellationComposerCubit(
            positions: const {},
            eligible: const {},
            createCubitFactory: (kind) => BeaconCreateCubit(
              kind: kind,
              beaconCreateCase: buildBeaconCreateCase(
                beacons: FakeBeaconWritePort(),
              ),
              effects: FakeUiEffectPort(),
            ),
            forwardCubitFactory: (beaconId) => ForwardCubit(
              beaconId: beaconId,
              embedded: true,
              effects: FakeUiEffectPort(),
              debugSkipInitialLoad: true,
            ),
          );
          addTearDown(composer.close);
          composer.start(kind, Offset.zero);
          cubit.enterComposing(
            draftCentre: Offset.zero,
            candidateIds: const {},
            selectedIds: const {},
            onToggle: (_) {},
          );
          await _pumpAppBar(
            tester,
            cubit: cubit,
            size: kPhoneSurface,
            locale: Locale(language),
            composer: composer,
          );
          Finder header(String label) => find.descendant(
            of: find.byType(TenturaTopBar),
            matching: find.text(label),
          );
          expect(_tool('cancel_composer'), findsOneWidget);
          expect(header(title).hitTestable(), findsOneWidget);
          expect(header(other), findsNothing);
          cubit.exitComposing();
          await tester.pumpAndSettle();
        }
      },
    );
  }

  group('ConstellationAppBarRow', () {
    testWidgets(
      'without a composer provided, the create button is absent',
      (tester) async {
        final cubit = await _loadCubit();
        await _pumpAppBar(tester, cubit: cubit, size: const Size(900, 800));

        expect(
          find.byKey(const Key('constellation.app_bar.create_here')),
          findsNothing,
        );
        await cubit.close();
      },
    );

    testWidgets(
      'with a composer provided, the create button opens the kind menu',
      (tester) async {
        final cubit = await _loadCubit();
        final composer = _buildComposerCubit();
        await _pumpAppBar(
          tester,
          cubit: cubit,
          size: const Size(900, 800),
          composer: composer,
        );

        final createButton = find.byKey(
          const Key('constellation.app_bar.create_here'),
        );
        expect(createButton, findsOneWidget);

        await tester.tap(createButton);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('constellation.canvas.create_menu.post')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('constellation.canvas.create_menu.request')),
          findsOneWidget,
        );

        await cubit.close();
        await composer.close();
      },
    );

    testWidgets('filters button opens sheet with filter bar', (tester) async {
      final cubit = await _loadCubit();
      await _pumpAppBar(tester, cubit: cubit, size: const Size(900, 800));

      await tester.tap(find.byKey(const Key('constellation.app_bar.filters')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('constellation.filter_bar')), findsOneWidget);
      await cubit.close();
    });

    testWidgets('narrow width drops Overview/Graph labels but keeps icons', (
      tester,
    ) async {
      final cubit = await _loadCubit();
      await _pumpAppBar(tester, cubit: cubit, size: const Size(280, 800));

      expect(
        find.descendant(of: _tool('view_mode'), matching: find.text('Graph')),
        findsNothing,
      );
      expect(find.text('Overview'), findsNothing);
      expect(find.byIcon(TenturaIcons.graph), findsOneWidget);
      expect(find.byIcon(Icons.grid_view_outlined), findsOneWidget);
      expect(_segmentTooltips(tester), ['Overview', 'Graph']);
      await cubit.close();
    });

    testWidgets('wide width keeps Overview/Graph labels', (tester) async {
      final cubit = await _loadCubit();
      await _pumpAppBar(tester, cubit: cubit, size: const Size(900, 800));

      expect(
        find.descendant(of: _tool('view_mode'), matching: find.text('Graph')),
        findsOneWidget,
      );
      expect(find.text('Overview'), findsOneWidget);
      await cubit.close();
    });

    testWidgets('text scale 1.3 at wide width keeps Overview/Graph labels', (
      tester,
    ) async {
      final cubit = await _loadCubit();
      await _pumpAppBar(
        tester,
        cubit: cubit,
        size: const Size(900, 800),
        textScaler: const TextScaler.linear(1.3),
      );
      expect(tester.takeException(), isNull);
      expect(
        find.descendant(of: _tool('view_mode'), matching: find.text('Graph')),
        findsOneWidget,
      );
      expect(find.text('Overview'), findsOneWidget);
      await cubit.close();
    });

    testWidgets(
      '375px width at text scale 1.0 and 1.3 has no layout exception',
      (
        tester,
      ) async {
        for (final locale in [const Locale('en'), const Locale('ru')]) {
          for (final scale in [1.0, 1.3]) {
            final cubit = await _loadCubit();
            await _pumpAppBar(
              tester,
              cubit: cubit,
              size: const Size(375, 800),
              textScaler: TextScaler.linear(scale),
              locale: locale,
            );
            expect(tester.takeException(), isNull);
            final tips = _segmentTooltips(tester);
            expect(tips, hasLength(2));
            for (final tip in tips) {
              expect(tip, isNotEmpty);
            }
            await cubit.close();
          }
        }
      },
    );

    testWidgets('text scale 2.0 has no overflow and segment tooltips remain', (
      tester,
    ) async {
      final cubit = await _loadCubit();
      await tester.binding.setSurfaceSize(const Size(375, 800));
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(375, 800),
              textScaler: TextScaler.linear(2),
            ),
            child: TenturaResponsiveScope(
              child: BlocProvider.value(
                value: cubit,
                child: Builder(
                  builder: (context) => Scaffold(
                    appBar: TenturaTopBar.of(
                      context,
                      title: const SizedBox.shrink(),
                      row: ConstellationAppBarRow(
                        legendExpanded: false,
                        onToggleLegend: () {},
                      ),
                    ),
                    body: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final toggle = tester.widget<SegmentedButton<ConstellationViewMode>>(
        find.byKey(const Key('constellation.app_bar.view_mode')),
      );
      expect(toggle.segments.length, 2);
      expect(_segmentTooltips(tester), ['Overview', 'Graph']);
      await cubit.close();
    });
  });
  // #659: on a 390 px phone the bar used to squeeze the title to "F…" and
  // the Overview/Graph toggle to two 18x32 slivers.
  group('on a phone', () {
    const phone = Size(390, 844);
    final more = find.byKey(const Key('constellation.app_bar.more'));

    Future<(ConstellationCubit, ConstellationSelectionCubit)> pumpPhone(
      WidgetTester tester, {
      Size size = phone,
      Locale locale = const Locale('en'),
      TextScaler textScaler = TextScaler.noScaling,
    }) async {
      final cubit = await _loadCubit();
      addTearDown(cubit.close);
      final composer = _buildComposerCubit();
      addTearDown(composer.close);
      final selection = constellationSelectionForFieldBodyTests();
      addTearDown(selection.close);
      await _pumpAppBar(
        tester,
        cubit: cubit,
        size: size,
        locale: locale,
        textScaler: textScaler,
        composer: composer,
        selection: selection,
        // The profile avatar shares the bar on the real screen.
        account: IconButton(
          onPressed: () {},
          icon: const Icon(Icons.account_circle),
        ),
      );
      return (cubit, selection);
    }

    for (final (locale, title) in [
      (const Locale('en'), 'Field'),
      (const Locale('ru'), 'Поле'),
    ]) {
      testWidgets(
        'the graph uses the mode control instead of a heading ($locale)',
        (
          tester,
        ) async {
          await pumpPhone(tester, locale: locale);
          expect(tester.takeException(), isNull);
          expect(_tool('view_mode').hitTestable(), findsOneWidget);
          expect(find.text(title), findsNothing);
        },
      );
    }

    for (final size in [kNarrowPhoneSurface, kPhoneSurface]) {
      testWidgets('Overview keeps both Russian mode controls usable at $size', (
        tester,
      ) async {
        final cubit = await _loadCubit();
        addTearDown(cubit.close);
        cubit.setViewMode(ConstellationViewMode.overview);
        await _pumpAppBar(
          tester,
          cubit: cubit,
          size: size,
          locale: const Locale('ru'),
          textScaler: const TextScaler.linear(1.3),
          account: IconButton(
            onPressed: () {},
            icon: const Icon(Icons.account_circle),
          ),
        );
        expect(tester.takeException(), isNull);
        final switchSize = tester.getSize(_tool('view_mode'));
        expect(
          switchSize.width,
          greaterThanOrEqualTo(2 * kMinInteractiveDimension),
        );
        expect(find.text('Поле'), findsNothing);
      });
    }

    testWidgets('at text scale 2.0 the two modes remain reachable', (
      tester,
    ) async {
      await pumpPhone(tester, textScaler: const TextScaler.linear(2));
      expect(tester.takeException(), isNull);
      final segments = find.descendant(
        of: _tool('view_mode'),
        matching: find.byType(TextButton),
      );
      expect(segments.hitTestable(), findsNWidgets(2));
      for (var i = 0; i < 2; i++) {
        expect(
          tester.getSize(segments.at(i)).shortestSide,
          greaterThanOrEqualTo(48),
        );
      }
      expect(find.text('Field'), findsNothing);
    });

    testWidgets('both mode segments are full 48 dp targets', (
      tester,
    ) async {
      await pumpPhone(tester, size: const Size(440, 844));
      final segments = find.descendant(
        of: find.byKey(const Key('constellation.app_bar.view_mode')),
        matching: find.byType(TextButton),
      );
      expect(segments, findsNWidgets(2));
      for (var i = 0; i < 2; i++) {
        final size = tester.getSize(segments.at(i));
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }
      expect(find.byIcon(TenturaIcons.graph), findsOneWidget);
      expect(find.byIcon(Icons.grid_view_outlined), findsOneWidget);
    });

    testWidgets(
      'Field creation leaves both views reachable on the tight phone bar',
      (
        tester,
      ) async {
        final (cubit, _) = await pumpPhone(tester);
        for (final (target, mode) in [
          ('overview', ConstellationViewMode.overview),
          ('map', ConstellationViewMode.map),
        ]) {
          final switchTo = _tool('view_mode.$target').hitTestable();
          expect(switchTo, findsOneWidget);
          expect(
            tester.getSize(_tool('view_mode')).shortestSide,
            greaterThanOrEqualTo(kMinInteractiveDimension),
          );
          await tester.tap(switchTo);
          await tester.pumpAndSettle();
          expect(cubit.state.viewMode, mode);
          expectFieldCreationTargets(tester, find.byType(TenturaTopBar));
        }
      },
    );

    testWidgets(
      'Field creation stays inline while legend, select and filters move into More',
      (
        tester,
      ) async {
        await pumpPhone(tester);
        expectFieldCreationTargets(tester, find.byType(TenturaTopBar));
        for (final key in ['legend', 'select', 'filters']) {
          expect(find.byKey(Key('constellation.app_bar.$key')), findsNothing);
        }
        expect(find.byKey(const Key('constellation.app_bar.search')), findsOne);

        await tester.tap(more);
        await tester.pumpAndSettle();
        for (final key in ['legend', 'select', 'filters']) {
          expect(
            find.byKey(Key('constellation.app_bar.more.$key')),
            findsOneWidget,
          );
        }
      },
    );

    testWidgets('Field creation and More actions remain usable', (
      tester,
    ) async {
      final (_, selection) = await pumpPhone(tester);

      await tester.tap(more);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('constellation.app_bar.more.select')),
      );
      await tester.pumpAndSettle();
      expect(selection.state.arranging, isTrue);

      // Arranging replaces the phone overflow bar (#938); leave it to reach more.
      await tester.tap(find.byKey(const Key('constellation.arranging.done')));
      await tester.pumpAndSettle();
      expect(selection.state.arranging, isFalse);

      final create = _tool('create_here').hitTestable();
      expect(create, findsOneWidget);
      await tester.tap(create);
      await tester.pumpAndSettle();
      expect(find.text('New request').hitTestable(), findsOneWidget);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      await tester.tap(more);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('constellation.app_bar.more.filters')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('constellation.filter_bar')), findsOneWidget);
    });

    testWidgets('a wide window keeps inline buttons alongside More', (
      tester,
    ) async {
      final cubit = await _loadCubit();
      addTearDown(cubit.close);
      await _pumpAppBar(tester, cubit: cubit, size: const Size(900, 800));
      expect(more.hitTestable(), findsOneWidget);
      expect(find.byKey(const Key('constellation.app_bar.filters')), findsOne);
      expect(find.byKey(const Key('constellation.app_bar.legend')), findsOne);
    });
  });

  // #678: a labelled segment was read as "Map Map".
  testWidgets('a labelled segment names itself once', (tester) async {
    final semantics = tester.ensureSemantics();
    final cubit = await _loadCubit();
    addTearDown(cubit.close);
    await _pumpAppBar(tester, cubit: cubit, size: const Size(900, 800));
    expect(
      find.descendant(of: _tool('view_mode'), matching: find.text('Graph')),
      findsOneWidget,
    );

    final data = tester
        .getSemantics(
          find.ancestor(
            of: find.descendant(
              of: _tool('view_mode'),
              matching: find.text('Graph'),
            ),
            matching: find.byType(TextButton),
          ),
        )
        .getSemanticsData();
    final spoken = '${data.label}\n${data.tooltip}';
    expect(RegExp('Graph').allMatches(spoken), hasLength(1));
    semantics.dispose();
  });

  // #678 (QA on 7.50.7): the view toggle was still read "Map Map" and, when
  // selected, "List List": the tooltip added a second name beside the label.
  group('the view toggle names each segment once', () {
    List<SemanticsData> namedNodes(WidgetTester tester, String name) {
      final found = <SemanticsData>[];
      bool visit(SemanticsNode node) {
        // A node merged into its button is read as part of the button.
        if (node.isMergedIntoParent) return true;
        final data = node.getSemanticsData();
        if (!data.flagsCollection.isButton) {
          node.visitChildren(visit);
          return true;
        }
        if (data.label.contains(name) ||
            data.tooltip.contains(name) ||
            data.value.contains(name) ||
            data.hint.contains(name)) {
          found.add(data);
        }
        node.visitChildren(visit);
        return true;
      }

      visit(
        tester
            .binding
            .renderViews
            .single
            .owner!
            .semanticsOwner!
            .rootSemanticsNode!,
      );
      return found;
    }

    for (final (locale, names) in [
      (const Locale('en'), ['Overview', 'Graph']),
      (const Locale('ru'), ['Обзор', 'Граф']),
    ]) {
      for (final mode in ConstellationViewMode.values) {
        for (final (layout, size, scale) in [
          ('labelled', const Size(900, 800), 1.0),
          ('icon-only', const Size(280, 800), 4.0),
        ]) {
          testWidgets('$locale $layout segments in ${mode.name} view', (
            tester,
          ) async {
            final semantics = tester.ensureSemantics();
            try {
              final cubit = await _loadCubit();
              addTearDown(cubit.close);
              cubit.setViewMode(mode);
              await _pumpAppBar(
                tester,
                cubit: cubit,
                size: size,
                locale: locale,
                textScaler: TextScaler.linear(scale),
                // Overview has one fewer action. Reserve the same segment
                // width so both modes exercise the icon-only fallback.
                account:
                    layout == 'icon-only' &&
                        mode == ConstellationViewMode.overview
                    ? const SizedBox(width: kMinInteractiveDimension)
                    : null,
              );

              for (final name in names) {
                final nodes = namedNodes(tester, name);
                expect(nodes, hasLength(1), reason: '$name is one button node');
                final node = nodes.single;
                expect(node.label, name, reason: '$name is its label');
                expect(
                  node.tooltip,
                  isEmpty,
                  reason: '$name has no second name',
                );
                expect('${node.value}${node.hint}', isNot(contains(name)));
                expect(
                  find.descendant(
                    of: _tool('view_mode'),
                    matching: find.text(name),
                  ),
                  layout == 'icon-only' ? findsNothing : findsOneWidget,
                );
              }
            } finally {
              semantics.dispose();
            }
          });
        }
      }
    }

    // #678 (QA on 7.54.0): hovering a toolbar button put its tooltip into
    // the tree beside it, and the web read the button as "Map Map", "List
    // List" or "Show legend Show legend" while (and after) it showed.
    for (final (mode, name) in [
      (ConstellationViewMode.map, 'Graph'),
      (ConstellationViewMode.map, 'Overview'),
      (ConstellationViewMode.overview, 'Overview'),
      (ConstellationViewMode.map, 'Show legend'),
      (ConstellationViewMode.map, 'Filters'),
    ]) {
      testWidgets('while hovered, $name in ${mode.name} view', (tester) async {
        final semantics = tester.ensureSemantics();
        final cubit = await _loadCubit();
        addTearDown(cubit.close);
        cubit.setViewMode(mode);
        await _pumpAppBar(tester, cubit: cubit, size: const Size(900, 800));
        final shownBefore = find.text(name).evaluate().length;

        final button = switch (name) {
          'Graph' => find.byIcon(TenturaIcons.graph),
          'Overview' => find.byIcon(Icons.grid_view_outlined),
          'Show legend' => find.byKey(
            const Key('constellation.app_bar.legend'),
          ),
          _ => find.byKey(const Key('constellation.app_bar.filters')),
        };
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(button));
        await tester.pumpAndSettle();

        // The tooltip shows for the pointer…
        expect(find.text(name), findsNWidgets(shownBefore + 1));
        // …and the name is still read once, from the button alone.
        final nodes = namedNodes(tester, name);
        expect(nodes, hasLength(1), reason: '$name is one node');
        expect(nodes.single.label, name);
        expect(nodes.single.tooltip, isEmpty);
        expect(nodes.single.flagsCollection.isButton, isTrue);

        await mouse.moveTo(const Offset(1, 799));
        await tester.pumpAndSettle();
        semantics.dispose();
      });
    }
  });

  // #659: on a phone the degree chips ran off the edge with no hint.
  group('the chip row', () {
    Future<void> pumpChips(WidgetTester tester, Size size) async {
      final cubit = await _loadCubit();
      addTearDown(cubit.close);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MediaQuery(
            data: MediaQueryData(size: size),
            child: TenturaResponsiveScope(
              child: BlocProvider.value(
                value: cubit,
                child: const Scaffold(
                  body: Align(
                    alignment: Alignment.topCenter,
                    child: ConstellationVisibilityBar(),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    group('Field chrome', () {
      for (final (locale, scale, size) in [
        (const Locale('en'), 1.0, const Size(1440, 900)),
        (const Locale('ru'), 1.0, kPhoneSurface),
        (const Locale('ru'), 1.3, kPhoneSurface),
      ]) {
        testWidgets(
          '$locale at text scale $scale: visibility chips fit and counts read as metadata',
          (tester) async {
            final sent = <WireSent>[];
            await withRemoteWire(
              {'ConstellationFieldFetch': _fieldWithOneRequest()},
              sent,
              (remote) async {
                final store = ConstellationStoreFixture(
                  ConstellationRepository(remote),
                  accountId: _ego.id,
                );
                final cubit = ConstellationCubit(
                  case_: store.store,
                  viewer: _ego,
                );
                addTearDown(cubit.close);
                await cubit.stream.firstWhere(
                  (state) => state.status is StateIsSuccess,
                );
                await _pumpAppBar(
                  tester,
                  cubit: cubit,
                  size: size,
                  locale: locale,
                  textScaler: TextScaler.linear(scale),
                  account: IconButton(
                    onPressed: () {},
                    icon: const Icon(Icons.account_circle),
                  ),
                  body: const Column(
                    children: [
                      ConstellationVisibilityBar(),
                      ConstellationTagRow(
                        ownTags: [
                          PersonTag(
                            id: 'workshop',
                            name: 'Соседская мастерская',
                            glyph: 'С',
                            color: 2,
                            ord: 0,
                          ),
                        ],
                        autoTags: [ConstellationAutoTagKind.mutualContact],
                        filter: ConstellationTagFilter(),
                        onToggleOwn: _ignore,
                        onToggleAuto: _ignore,
                        onModeChanged: _ignore,
                        onAddTag: _noop,
                      ),
                    ],
                  ),
                );
              },
            );
            expect(
              sent.map((request) => request.operationName),
              contains('ConstellationFieldFetch'),
            );
            expect(find.byType(ConstellationAppBarRow), findsOneWidget);
            expect(find.text('Соседская мастерская'), findsOneWidget);
            expect(tester.takeException(), isNull);

            final chip = find.byKey(const Key('constellation.show.requests'));
            final count = find.byKey(
              const Key('constellation.show.requests.count'),
            );
            final context = tester.element(chip);
            final tt = context.tt;
            expect(tester.widget<FilterChip>(chip).selected, isTrue);
            final paragraph = tester.renderObject<RenderParagraph>(count);
            expect(paragraph.text.toPlainText(), '1');
            final ink = find.descendant(of: chip, matching: find.byType(Ink));
            final decoration =
                tester.widget<Ink>(ink).decoration! as ShapeDecoration;
            final visual = find.descendant(
              of: chip,
              matching: find.byType(Material),
            );
            // Measure the visible pill, not the padded interactive region.
            expect(tester.getSize(chip).height, greaterThanOrEqualTo(48));
            expect(tester.getSize(visual).height, 32);
            expect(
              (decoration.shape as RoundedRectangleBorder).borderRadius.resolve(
                Directionality.of(context),
              ),
              BorderRadius.circular(8),
            );
            expect(decoration.color, tt.selection);
            expect(
              (
                paragraph.text.style?.fontSize,
                paragraph.text.style?.height,
                paragraph.text.style?.color,
              ),
              (12, 16 / 12, tt.textMuted),
            );
            expect(
              paragraph.text.style?.fontFeatures,
              contains(const FontFeature.tabularFigures()),
            );
          },
        );
      }
    });

    final fadeStart = find.byKey(const Key('constellation.show.fade_start'));
    final fadeEnd = find.byKey(const Key('constellation.show.fade_end'));
    final lastChip = find.byKey(const Key('constellation.show.degree.further'));

    testWidgets('375×667 shows end fade when degree chips overflow', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      await pumpChips(tester, kPhoneSurface);
      final degreeFirst = find.byKey(
        const Key('constellation.show.degree.first'),
      );
      expect(
        tester.getRect(degreeFirst).right,
        greaterThan(kPhoneSurface.width),
      );
      expect(fadeEnd, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('fades where chips are hidden and scrolls to the last one', (
      tester,
    ) async {
      await pumpChips(tester, const Size(390, 844));
      expect(fadeEnd, findsOneWidget);
      expect(fadeStart, findsNothing);
      expect(tester.getRect(lastChip).right, greaterThan(390));

      await tester.drag(
        find.byKey(const Key('constellation.show')),
        const Offset(-1000, 0),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(lastChip).right, lessThanOrEqualTo(390));
      expect(fadeEnd, findsNothing);
      expect(fadeStart, findsOneWidget);
    });

    testWidgets('has no fade when every chip fits', (tester) async {
      await pumpChips(tester, const Size(1400, 900));
      expect(tester.getRect(lastChip).right, lessThanOrEqualTo(1400));
      expect(fadeEnd, findsNothing);
      expect(fadeStart, findsNothing);
    });
  });
}
