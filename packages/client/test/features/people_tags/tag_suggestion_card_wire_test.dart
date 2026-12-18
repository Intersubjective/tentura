import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tag_suggestion_event.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tag_suggestion_case.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/people_tags/ui/widget/mutual_trust_tag_suggestion.dart';
import 'package:tentura/features/people_tags/ui/widget/tag_suggestion_card.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/fake_people_tags_repository.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/typography_expectations.dart';

const _eligible = {
  '__typename': 'query_root',
  'personTagSuggestionState': {
    '__typename': 'v2_PersonTagSuggestionState',
    'canSuggest': true,
    'disabled': false,
    'silencedUntil': null,
  },
};

void main() {
  testWidgets(
    'the tag suggestion card shows and records dismissal using only its repository',
    (tester) async {
      final sent = <WireSent>[];
      await withRemoteWire(
        const {
          'PersonTagSuggestionState': _eligible,
          'PersonTagSuggestionRecord': {
            '__typename': 'mutation_root',
            'personTagSuggestionRecord': {
              '__typename': 'v2_PersonTagSuggestionState',
              'canSuggest': false,
              'disabled': false,
              'silencedUntil': '2026-11-22T12:00:00Z',
            },
          },
        },
        sent,
        (remote) async {
          final repository = PeopleTagsRepository(remote);
          late final PeopleTagSuggestionCase suggestions;
          expect(
            () => suggestions =
                Function.apply(PeopleTagSuggestionCase.new, [
                      repository,
                    ])
                    as PeopleTagSuggestionCase,
            returnsNormally,
            reason: 'PeopleTagSuggestionCase must accept just its repository',
          );
          final rig = await PeopleTagsTestRig.create(
            FakePeopleTagsRepository(),
          );
          addTearDown(rig.dispose);
          GetIt.I
            ..registerSingleton<PeopleTagsCase>(rig.peopleTags)
            ..registerSingleton<PeopleTagSuggestionCase>(suggestions);
          addTearDown(GetIt.I.reset);

          await tester.pumpWidget(
            MaterialApp(
              theme: TenturaTheme.light(),
              locale: const Locale('en'),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: Scaffold(
                body: TagSuggestionCard(
                  event: PeopleTagSuggestionEvent.closure('Bclosure00001'),
                  personIds: const ['Uann00000001'],
                  names: 'Ann',
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final title = find.text('Tag Ann?');
          expect(title, findsOneWidget);
          expect(sent.map((call) => call.operationName), [
            'PersonTagSuggestionState',
          ]);

          await tester.tap(
            find.byKey(const ValueKey('tag-suggestion-not-now')),
          );
          await tester.pumpAndSettle();

          expect(title, findsNothing);
          expect(sent.map((call) => call.operationName), [
            'PersonTagSuggestionState',
            'PersonTagSuggestionRecord',
          ]);
          expect(sent.last.variables['outcome'], 'skipped');
          expect(sent.last.variables['clientOpId'], isNotEmpty);
        },
      );
    },
  );

  testWidgets('an eligible suggestion explains why Add needs a selection', (
    tester,
  ) async {
    final rig = await PeopleTagsTestRig.create(
      FakePeopleTagsRepository(
        tagList: const [
          PersonTag(id: 'Ta', name: 'Neighbours', glyph: 'N', color: 0, ord: 0),
        ],
      ),
    );
    addTearDown(rig.dispose);
    final sent = <WireSent>[];
    await withRemoteWire(
      const {'PersonTagSuggestionState': _eligible},
      sent,
      (remote) async {
        GetIt.I
          ..registerSingleton<PeopleTagsCase>(rig.peopleTags)
          ..registerSingleton<PeopleTagSuggestionCase>(
            PeopleTagSuggestionCase(PeopleTagsRepository(remote)),
          );
        addTearDown(GetIt.I.reset);

        Widget profile({required bool isMutual}) => MaterialApp(
          theme: TenturaTheme.light(),
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: MutualTrustTagSuggestion(
              personId: 'Uann00000001',
              personName: 'Ann',
              isMutual: isMutual,
            ),
          ),
        );

        await tester.pumpWidget(profile(isMutual: false));
        final add = find.widgetWithText(FilledButton, 'Add');
        expect(add, findsNothing);
        await tester.pumpWidget(profile(isMutual: true));
        await tester.pumpAndSettle();
        expect(sent.map((request) => request.operationName), [
          'PersonTagSuggestionState',
        ]);
        expect(add, findsOneWidget);
        expect(tester.widget<FilledButton>(add).onPressed, isNull);
        final visibleHintsBeforeSelection = find
            .descendant(
              of: find.byType(MutualTrustTagSuggestion),
              matching: find.text('Select tags to add'),
            )
            .hitTestable()
            .evaluate()
            .length;

        final choice = find.text('Neighbours');
        expect(choice, findsOneWidget);
        await tester.tap(choice);
        await tester.pumpAndSettle();
        expect(tester.widget<FilledButton>(add).onPressed, isNotNull);
        expect(visibleHintsBeforeSelection, 1);
      },
    );
  });

  for (final (size, locale) in const [
    (Size(320, 568), Locale('ru')),
    (kPhoneSurface, Locale('ru')),
    (Size(1280, 800), Locale('en')),
  ]) {
    testWidgets('profile tag suggestion actions fit at $size $locale', (
      tester,
    ) async {
      await tester.runAsync(loadBundledBodyFont);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      addTearDown(tester.view.reset);
      if (size == kPhoneSurface) {
        await usePhoneSurface(tester);
      } else {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
      }

      final sent = <WireSent>[];
      await withRemoteWire(
        const {'PersonTagSuggestionState': _eligible},
        sent,
        (remote) async {
          final rig = await PeopleTagsTestRig.create(
            FakePeopleTagsRepository(),
          );
          addTearDown(rig.dispose);
          GetIt.I
            ..registerSingleton<PeopleTagsCase>(rig.peopleTags)
            ..registerSingleton<PeopleTagSuggestionCase>(
              PeopleTagSuggestionCase(PeopleTagsRepository(remote)),
            );
          addTearDown(GetIt.I.reset);

          Widget profile({required bool isMutual}) => MaterialApp(
            theme: TenturaTheme.light(),
            locale: locale,
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            builder: (_, child) => TenturaResponsiveScope(child: child!),
            home: Scaffold(
              body: Builder(
                builder: (context) => Padding(
                  // Match the horizontal gutter around the profile sliver.
                  padding: EdgeInsets.symmetric(
                    horizontal: context.tt.screenHPadding,
                  ),
                  child: MutualTrustTagSuggestion(
                    personId: 'Uann00000001',
                    personName: 'Ann',
                    isMutual: isMutual,
                  ),
                ),
              ),
            ),
          );

          await tester.pumpWidget(profile(isMutual: false));
          await tester.pumpWidget(profile(isMutual: true));
          await tester.pumpAndSettle();
          expect(sent.map((call) => call.operationName), [
            'PersonTagSuggestionState',
          ]);
          final card = find.byKey(const ValueKey('tag-suggestion-card'));
          expect(card, findsOneWidget);
          final cardContext = tester.element(card);
          expect(MediaQuery.sizeOf(cardContext), size);
          expect(Localizations.localeOf(cardContext), locale);
          final l10n = L10n.of(cardContext)!;
          expect(
            find.text(l10n.peopleTagsSuggestionTitle('Ann')),
            findsOneWidget,
          );
          expect(
            tester.takeException(),
            isNull,
            reason: 'Opening the localized suggestion must not overflow',
          );
          final cardRect = tester.getRect(card);
          final actions = [
            find.widgetWithText(TextButton, l10n.peopleTagsSuggestionNotNow),
            find.widgetWithText(FilledButton, l10n.peopleTagsSuggestionAdd),
            find.byKey(const ValueKey('tag-suggestion-menu')),
          ];
          for (final action in actions) {
            expect(action, findsOneWidget);
            final rect = tester.getRect(action);
            expect(rect.intersect(cardRect), rect);
          }
        },
      );
    });
  }
}
