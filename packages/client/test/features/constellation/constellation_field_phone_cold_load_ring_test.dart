// Phone cold load must not outline the Field shortcut scope. With the
// first-run offer above Home, the map Focus covers just under half the
// screen, so the app focus ring draws a screen-wide circle over the
// banners and the hint (#1636).
@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura/app/router/home_tab_branches.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_tag_lens_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

import '../../support/constellation_store_fixture.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'fixtures/constellation_field_test_harness.dart';
import 'fixtures/constellation_reference_fixture.dart'
    show FieldBodyTestGraphPersonContextCubit;
import 'fixtures/field_caption_screen.dart';
import 'fixtures/imported_tag_field.dart';

/// Height of Home's assistant offer on a phone, the first-run banner that
/// leaves the Field body just under half the screen.
const _offerHeight = 198.0;

Map<String, Map<String, dynamic>> _unplacedImportedWire() {
  final wire = importedTagWire(TaggedPeople.imported);
  final field =
      wire['ConstellationFieldFetch']!['constellationField']
          as Map<String, dynamic>;
  final projection = field['anchorProjection'] as Map<String, dynamic>;
  projection['anchors'] = <Object?>[];
  return wire;
}

FocusNode? _mapFocus() {
  for (final node in FocusManager.instance.rootScope.descendants) {
    if (node.debugLabel == 'ConstellationMap') return node;
  }
  return null;
}

Future<void> _pumpPhoneField(
  WidgetTester tester,
  Locale locale,
  Future<void> Function() check,
) async {
  await usePhoneSurface(tester);
  await tester.runAsync(
    () => withRemoteWire(_unplacedImportedWire(), [], (remote) async {
      final realtime = buildTestRealtimeSync();
      final tags = PeopleTagsCase(
        PeopleTagsRepository(remote),
        realtime.case_,
        env: const Env(),
        logger: Logger('PhoneColdLoadRing'),
      );
      GetIt.I.registerSingleton<PeopleTagsCase>(tags);
      registerEmptyPeopleTags();
      final cubit = ConstellationCubit(
        case_: ConstellationStoreFixture(
          ConstellationRepository(remote),
          accountId: captionViewer.id,
        ).store,
        viewer: captionViewer,
        loadOnCreate: false,
        ownTagIdsOf: tags.tagsOfPerson,
        peopleInTag: tags.peopleInTag,
      );
      final lens = ConstellationTagLensCubit(ownTagIdsOf: tags.tagsOfPerson);
      final selection = constellationSelectionForFieldBodyTests();
      final reselect = HomeTabReselectCubit();
      try {
        await tags.load().timeout(const Duration(seconds: 10));
        await cubit.load().timeout(const Duration(seconds: 10));
        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<ConstellationCubit>.value(value: cubit),
              BlocProvider<ConstellationTagLensCubit>.value(value: lens),
              BlocProvider<ConstellationSelectionCubit>.value(value: selection),
              BlocProvider<HomeTabReselectCubit>.value(value: reselect),
              BlocProvider<GraphPersonContextCubit>(
                create: (_) => FieldBodyTestGraphPersonContextCubit(),
              ),
              BlocProvider<ScreenCubit>(
                create: (_) => ScreenCubit(FakeUiEffectPort()),
              ),
            ],
            child: MaterialApp(
              locale: locale,
              theme: TenturaTheme.light(),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              builder: (context, child) => TenturaResponsiveScope(
                child: TenturaFocusRing(child: child!),
              ),
              home: Column(
                children: [
                  const SizedBox(height: _offerHeight),
                  Expanded(
                    child: fieldHomeChrome(
                      selectedTab: HomeTabSpec.forTab(
                        HomeTab.constellation,
                      ).index,
                      onTabSelected: (_) {},
                      child: const ConstellationScreen(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTraditional;
        _mapFocus()?.requestFocus();
        await tester.pump();
        await tester.pump();
        await check();
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        for (var i = 0; i < 4; i++) {
          await tester.pump();
        }
        await lens.close();
        await selection.close();
        await reselect.close();
        await cubit.close();
        await GetIt.I.unregister<PeopleTagsCase>();
        await tags.dispose();
        await realtime.port.dispose();
        await tester.pump();
      }
    }),
  );
}

void main() {
  for (final locale in const [Locale('en'), Locale('ru')]) {
    testWidgets(
      'phone Field cold load does not draw a screen-wide focus ring (${locale.languageCode})',
      (tester) async {
        await _pumpPhoneField(tester, locale, () async {
          final map = _mapFocus();
          expect(map, isNotNull);
          expect(map!.hasFocus, isTrue);
          final box = map.context!.findRenderObject()! as RenderBox;
          final mapSize = box.size;
          // The offer leaves the map scope just under half the screen, the
          // case the half-app skip misses.
          expect(
            mapSize.width * mapSize.height,
            lessThan(kPhoneSurface.width * kPhoneSurface.height * 0.5),
          );
          expect(
            find.byKey(TenturaFocusRing.ringKey),
            findsNothing,
            reason: 'the focused Field scope must not get the app focus ring',
          );
          final l10n = L10n.of(
            tester.element(find.byType(ConstellationScreen)),
          )!;
          expect(find.text(l10n.constellationNavLabel), findsWidgets);
          if (locale.languageCode == 'ru') {
            expect(l10n.constellationNavLabel, 'Поле');
          }
        });
      },
    );
  }
}
