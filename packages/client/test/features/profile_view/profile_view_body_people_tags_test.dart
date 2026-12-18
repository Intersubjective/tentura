import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/person_capability_cues.dart';
import 'package:tentura/domain/capability/tag_projection.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/likable.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/capability/data/repository/capability_repository.dart';
import 'package:tentura/features/capability/ui/widget/capability_tag_chip.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tag_suggestion_case.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/people_tags/ui/widget/mutual_trust_tag_suggestion.dart';
import 'package:tentura/features/people_tags/ui/widget/person_tags_block.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_view_case.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/features/profile_view/ui/dialog/edit_capabilities_dialog.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_view_body.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/entity/person_auto_tag_kind.dart';

import '../../support/fake_people_tags_repository.dart';
import '../../support/fake_person_shared_context_port.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/typography_expectations.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../block/support/controllable_block_case.dart';
import '../contacts/contacts_case_test.dart';

const _neighbours = PersonTag(
  id: 'Ta',
  name: 'Neighbours',
  glyph: 'N',
  color: 0,
  ord: 0,
);

const _viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
const _friend = Profile(
  id: 'U-peer',
  displayName: 'Peer',
  myVote: 1,
  subjectExplicitlyTrustsViewer: true,
);

double _relativeLuminance(Color color) {
  double channel(double value) {
    final c = value / 255;
    return c <= 0.03928
        ? c / 12.92
        : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  }

  final r = channel(color.r * 255);
  final g = channel(color.g * 255);
  final b = channel(color.b * 255);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

double contrastRatio(Color a, Color b) {
  final l1 = _relativeLuminance(a);
  final l2 = _relativeLuminance(b);
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  group('person tags on the other-person profile', () {
    late _Harness harness;
    late PeopleTagsTestRig rig;
    late ScreenCubit screenCubit;

    setUp(() async {
      harness = _Harness();
      screenCubit = ScreenCubit(FakeUiEffectPort());
      rig = await PeopleTagsTestRig.create(
        FakePeopleTagsRepository(
          tagList: [_neighbours],
          memberList: const [
            PersonTagMembers(tagId: 'Ta', personIds: ['U-peer']),
          ],
          autoByPerson: {
            'U-peer': [
              PersonAutoTagOf(
                kind: PersonAutoTagKind.mutualContact.smallintValue,
                n: 1,
                direction: 0,
              ),
            ],
          },
        ),
      );
      GetIt.I.registerSingleton<PeopleTagsCase>(rig.peopleTags);
    });

    tearDown(() async {
      await GetIt.I.reset();
      await rig.dispose();
      await screenCubit.close();
      await harness.dispose();
    });

    void setViewSize(WidgetTester tester, Size size) {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      addTearDown(tester.view.reset);
    }

    Future<void> useProfilePhone(WidgetTester tester) async {
      setViewSize(tester, kPhoneSurface);
      await usePhoneSurface(tester);
    }

    /// [peopleTagsEnabled] null leaves the body's own default (the gate).
    Future<void> pumpBody(
      WidgetTester tester, {
      Profile subject = _friend,
      Profile viewer = _viewer,
      bool? peopleTagsEnabled,
      Locale locale = const Locale('en'),
      Brightness brightness = Brightness.light,
      double textScale = 1,
      PersonCapabilityCues cues = const PersonCapabilityCues(
        viewerVisible: [
          CapabilityWithSource(slug: 'transport', hasManualLabel: true),
        ],
      ),
      bool fetch = false,
    }) async {
      harness.start(id: subject.id, autoFetch: false);
      if (fetch) {
        harness.profiles.profile = subject;
        await tester.runAsync(
          () => harness.cubit.fetch().timeout(const Duration(seconds: 5)),
        );
      } else {
        harness.cubit.emit(ProfileViewState(profile: subject, cues: cues));
      }

      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          theme: brightness == Brightness.light
              ? TenturaTheme.light()
              : TenturaTheme.dark(),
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
              BlocProvider<ProfileViewCubit>.value(value: harness.cubit),
              BlocProvider<ProfileCubit>(
                create: (_) => _FakeProfileCubit(viewer),
              ),
              BlocProvider<ScreenCubit>.value(value: screenCubit),
            ],
            child: Scaffold(
              body: CustomScrollView(
                slivers: [
                  if (peopleTagsEnabled == null)
                    const ProfileViewBody()
                  else
                    ProfileViewBody(peopleTagsEnabled: peopleTagsEnabled),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Finder inWidget(Finder parent, Finder child) =>
        find.descendant(of: parent, matching: child);

    Finder cardWith(String title) => find.ancestor(
      of: find.text(title),
      matching: find.byType(TenturaTechCard),
    );

    final tagsBlock = find.byType(PersonTagsBlock);
    final suggestion = find.byType(MutualTrustTagSuggestion);
    final addTagButton = inWidget(
      tagsBlock,
      find.bySubtype<ButtonStyleButton>(),
    );

    Future<void> withMutualTrustSuggestion(
      WidgetTester tester,
      Future<void> Function() verify, {
      Locale locale = const Locale('en'),
      Brightness brightness = Brightness.light,
      double textScale = 1,
    }) async {
      // A person who already has a private tag is not a suggestion candidate.
      rig.repository.memberList = const [];
      await rig.peopleTags.load();
      final sent = <WireSent>[];
      await withRemoteWire(
        const {
          'PersonTagSuggestionState': {
            '__typename': 'query_root',
            'personTagSuggestionState': {
              '__typename': 'v2_PersonTagSuggestionState',
              'canSuggest': true,
              'disabled': false,
              'silencedUntil': null,
            },
          },
        },
        sent,
        (remote) async {
          GetIt.I.registerSingleton<PeopleTagSuggestionCase>(
            PeopleTagSuggestionCase(PeopleTagsRepository(remote)),
          );
          await pumpBody(
            tester,
            subject: _friend.copyWith(subjectExplicitlyTrustsViewer: false),
            locale: locale,
            brightness: brightness,
            textScale: textScale,
            peopleTagsEnabled: true,
          );
          expect(sent, isEmpty);
          harness.cubit.emit(
            harness.cubit.state.copyWith(
              profile: _friend.copyWith(isMutualFriend: true),
            ),
          );
          await tester.pumpAndSettle();
          expect(sent.map((request) => request.operationName), [
            'PersonTagSuggestionState',
          ]);
          final add = inWidget(
            suggestion,
            find.widgetWithText(
              FilledButton,
              lookupL10n(locale).peopleTagsSuggestionAdd,
            ),
          );
          expect(add, findsOneWidget);
          await verify();
        },
      );
    }

    testWidgets(
      'automatic facts appear with the relationship while private tag controls stay in the tags block',
      (tester) async {
        await pumpBody(tester, peopleTagsEnabled: true);
        final l10n = lookupL10n(const Locale('en'));

        expect(find.text('Your private tags'), findsOneWidget);
        expect(find.text(l10n.peopleTagsYourTags), findsNothing);
        expect(find.text('Neighbours'), findsOneWidget);
        final mutualContact = find.text(l10n.constellationAutoTagMutualContact);
        expect(mutualContact, findsOneWidget);
        final tagsBlock = find.byType(PersonTagsBlock);
        expect(tagsBlock, findsOneWidget);
        expect(
          find.descendant(of: tagsBlock, matching: mutualContact),
          findsNothing,
          reason: 'automatic facts do not belong with editable private tags',
        );
        expect(
          find.descendant(of: tagsBlock, matching: find.byType(AutoTagChip)),
          findsNothing,
        );
        final relationshipCard = find.ancestor(
          of: find.byType(Switch),
          matching: find.byType(TenturaTechCard),
        );
        expect(relationshipCard, findsOneWidget);
        final automaticRow = find.descendant(
          of: relationshipCard,
          matching: find.byType(PersonAutoTagsRow),
        );
        expect(automaticRow, findsOneWidget);
        expect(
          find.descendant(of: automaticRow, matching: mutualContact),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.auto_awesome), findsNothing);
        expect(find.text(l10n.peopleTagsAutomatic), findsNothing);
        expect(inWidget(tagsBlock, find.text('+ Add tag')), findsOneWidget);
        expect(
          find.descendant(
            of: tagsBlock,
            matching: find.byIcon(Icons.close),
          ),
          findsOneWidget,
        );
      },
    );

    for (final locale in const [Locale('en'), Locale('ru')]) {
      testWidgets(
        'the add-tag sheet has no privacy footer (${locale.languageCode})',
        (
          tester,
        ) async {
          await useProfilePhone(tester);
          await pumpBody(tester, locale: locale, peopleTagsEnabled: true);
          final l10n = lookupL10n(locale);
          await tester.ensureVisible(addTagButton);
          await tester.tap(addTagButton);
          await tester.pumpAndSettle();

          final sheet = find.ancestor(
            of: find.text(l10n.peopleTagsAddToTag),
            matching: find.byType(BottomSheet),
          );
          expect(sheet, findsOneWidget);
          expect(
            inWidget(sheet, find.textContaining('Only you see')),
            findsNothing,
          );
          expect(
            inWidget(sheet, find.textContaining('только вы')),
            findsNothing,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    Finder expectPrivateTagsHeader(Profile subject) {
      final title = find.text('Your private tags');
      expect(title, findsOneWidget);
      final card = cardWith('Your private tags');
      final header = find.ancestor(of: title, matching: find.byType(Row)).first;
      expect(inWidget(card, header), findsOneWidget);
      expect(inWidget(header, find.text('Only you see these')), findsOneWidget);
      expect(
        inWidget(header, find.textContaining(subject.shownName)),
        findsNothing,
      );
      return card;
    }

    testWidgets('a non-friend has private tags but no capability editor', (
      tester,
    ) async {
      const subject = Profile(id: 'U-stranger', displayName: 'Stranger');
      await pumpBody(tester, subject: subject, peopleTagsEnabled: true);

      final card = expectPrivateTagsHeader(subject);
      expect(inWidget(card, tagsBlock), findsOneWidget);
      expect(inWidget(tagsBlock, find.text('+ Add tag')), findsOneWidget);
      expect(find.text('Can help with'), findsNothing);
      expect(find.text('Edit'), findsNothing);
    });

    testWidgets(
      'long profile names do not crowd capability labels on a phone',
      (
        tester,
      ) async {
        await useProfilePhone(tester);
        const longPeer = 'Алиса с очень длинным именем для проверки переноса';
        await pumpBody(
          tester,
          subject: _friend.copyWith(displayName: longPeer),
          locale: const Locale('ru'),
          peopleTagsEnabled: true,
        );
        final l10n = lookupL10n(const Locale('ru'));
        expect(find.text('Может помочь с'), findsOneWidget);
        expect(find.text(l10n.peopleTagsYourTags), findsNothing);
        final transport = find.text(l10n.capabilityTagTransport);
        expect(transport, findsOneWidget);
        await tester.ensureVisible(transport);
        await tester.pumpAndSettle();
        expect(
          tester.getSemantics(transport).label,
          contains(l10n.capabilityTagTransport),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('read-only capability labels retain at least 4.5:1 contrast', (
      tester,
    ) async {
      await pumpBody(tester, peopleTagsEnabled: true);
      final chip = tester.widget<FilterChip>(find.byType(FilterChip).first);
      final labelStyle = chip.labelStyle!;
      final bg = chip.selectedColor ?? chip.backgroundColor;
      expect(bg, isNotNull);
      expect(labelStyle.color, isNotNull);
      expect(contrastRatio(labelStyle.color!, bg!), greaterThanOrEqualTo(4.5));
    });

    testWidgets('the × removes the tag from the person', (tester) async {
      await pumpBody(tester, peopleTagsEnabled: true);

      final remove = inWidget(tagsBlock, find.byIcon(Icons.close));
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pumpAndSettle();

      expect(find.text('Neighbours'), findsNothing);
      expect(
        rig.repository.appliedOps.single.map(
          (o) => (o.tagId, o.personId, o.add),
        ),
        [('Ta', 'U-peer', false)],
      );
    });

    testWidgets('the private tags header explains who can see the tags', (
      tester,
    ) async {
      await pumpBody(tester, peopleTagsEnabled: true);
      final card = expectPrivateTagsHeader(_friend);
      expect(inWidget(card, tagsBlock), findsOneWidget);
      expect(inWidget(card, find.text('Can help with')), findsNothing);
    });

    testWidgets('a friend can edit capabilities even with no labels yet', (
      tester,
    ) async {
      await pumpBody(
        tester,
        peopleTagsEnabled: true,
        cues: PersonCapabilityCues.empty,
      );
      expect(find.text('Can help with'), findsOneWidget);
      final edit = inWidget(cardWith('Can help with'), find.text('Edit'));
      expect(edit, findsOneWidget);
      await tester.ensureVisible(edit);
      await tester.tap(edit);
      await tester.pumpAndSettle();
      expect(find.byType(EditCapabilitiesDialog), findsOneWidget);
    });

    testWidgets('the viewer’s own profile hides both tags cards', (
      tester,
    ) async {
      await pumpBody(
        tester,
        subject: _viewer.copyWith(myVote: 1),
        peopleTagsEnabled: true,
      );

      expect(find.text(_viewer.shownName), findsOneWidget);
      expect(tagsBlock, findsNothing);
      expect(find.text('Your private tags'), findsNothing);
      expect(find.text('Can help with'), findsNothing);
      expect(find.text('Edit'), findsNothing);
    });

    testWidgets('the profile suggestion shows a hint while Add is disabled', (
      tester,
    ) async {
      await withMutualTrustSuggestion(tester, () async {
        final add = inWidget(
          suggestion,
          find.widgetWithText(FilledButton, 'Add'),
        );
        await tester.ensureVisible(add);
        await tester.pumpAndSettle();
        expect(tester.widget<FilledButton>(add).onPressed, isNull);
        final hint = inWidget(suggestion, find.text('Select tags to add'));
        final hintVisibleWhileDisabled = hint.hitTestable().evaluate().length;

        final choice = inWidget(suggestion, find.text(_neighbours.name));
        await tester.ensureVisible(choice);
        await tester.pumpAndSettle();
        await tester.tap(choice);
        await tester.pumpAndSettle();
        expect(tester.widget<FilledButton>(add).onPressed, isNotNull);
        expect(
          hintVisibleWhileDisabled,
          1,
          reason: 'A visible hint explains why Add is disabled',
        );
        expect(
          inWidget(cardWith('Your private tags'), suggestion),
          findsOneWidget,
        );
      });
    });

    for (final brightness in Brightness.values) {
      for (final size in const [Size(390, 844), Size(1440, 900)]) {
        testWidgets('the mutual-trust suggestion is spaced inside private tags '
            'at ${size.width.toInt()} px in ${brightness.name} mode', (
          tester,
        ) async {
          setViewSize(tester, size);
          await tester.binding.setSurfaceSize(size);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          await withMutualTrustSuggestion(tester, () async {
            expect(tester.takeException(), isNull);
            final tagsRow = inWidget(tagsBlock, find.byType(Wrap));
            expect(tagsRow, findsOneWidget);
            final bottomOfTags = tester.getBottomLeft(tagsRow).dy;
            final topOfSuggestion = tester.getTopLeft(suggestion).dy;
            expect(
              topOfSuggestion - bottomOfTags,
              greaterThanOrEqualTo(12),
              reason: 'Leave room between the tags and the suggestion',
            );

            expect(find.text('Your private tags'), findsOneWidget);
            final card = cardWith('Your private tags');
            expect(inWidget(card, suggestion), findsOneWidget);
            expect(inWidget(card, tagsRow), findsOneWidget);
          }, brightness: brightness);
        });
      }
    }

    for (final (locale, title, privacy, help, hint) in const [
      (
        Locale('en'),
        'Your private tags',
        'Only you see these',
        'Can help with',
        'Select tags to add',
      ),
      (
        Locale('ru'),
        'Ваши личные метки',
        'Видите только вы',
        'Может помочь с',
        'Выберите метки, чтобы добавить',
      ),
    ]) {
      for (final brightness in Brightness.values) {
        testWidgets('the tags cards and suggestion show ${locale.languageCode} '
            'copy in ${brightness.name} mode at 375×667 with larger text', (
          tester,
        ) async {
          await tester.runAsync(loadBundledBodyFont);
          await useProfilePhone(tester);
          await withMutualTrustSuggestion(
            tester,
            () async {
              final scrollable = inWidget(
                find.byType(CustomScrollView),
                find.byType(Scrollable),
              );
              final position = tester
                  .state<ScrollableState>(scrollable)
                  .position;
              final context = tester.element(scrollable);
              expect(MediaQuery.sizeOf(context), kPhoneSurface);
              expect(MediaQuery.textScalerOf(context).scale(10), 13);
              expect(Theme.of(context).brightness, brightness);
              expect(position.maxScrollExtent, greaterThan(0));

              final card = cardWith(title);
              final notSeen = <String, Finder>{
                title: find.text(title),
                privacy: inWidget(card, find.text(privacy)),
                'private tags row': inWidget(card, addTagButton),
                hint: inWidget(suggestion, find.text(hint)),
                'suggested tag chip': inWidget(
                  suggestion,
                  find.text(_neighbours.name),
                ),
                'suggestion Add button': inWidget(
                  suggestion,
                  find.widgetWithText(
                    FilledButton,
                    lookupL10n(locale).peopleTagsSuggestionAdd,
                  ),
                ),
                help: find.text(help),
                'capability chip': inWidget(
                  cardWith(help),
                  find.byType(CapabilityTagFilterChip),
                ),
              };
              // Sweep overlapping viewports so no off-screen row is skipped.
              // Here the assertion is about Flutter layout, not web gestures.
              for (var offset = 0.0; ;) {
                position.jumpTo(offset);
                await tester.pumpAndSettle();
                expect(
                  tester.takeException(),
                  isNull,
                  reason: 'Scroll offset $offset',
                );
                notSeen.removeWhere(
                  (_, finder) => finder.hitTestable().evaluate().isNotEmpty,
                );
                final end = position.maxScrollExtent;
                if (offset >= end) break;
                offset = math.min(end, offset + position.viewportDimension / 2);
              }
              expect(
                notSeen.keys,
                isEmpty,
                reason: 'Profile content never visible',
              );
            },
            locale: locale,
            brightness: brightness,
            textScale: 1.3,
          );
        });
      }
    }

    testWidgets(
      'a capability from the server is read-only under Can help with',
      (
        tester,
      ) async {
        final sent = <WireSent>[];
        await withRemoteWire(
          const {
            'PersonCapabilityCues': {
              '__typename': 'query_root',
              'personCapabilityCues': {
                '__typename': 'v2_v2_PersonCapabilityCuesPayload',
                'privateLabels': <String>[],
                'forwardReasonsByMe': <Object>[],
                'commitRoles': <Object>[],
                'closeAckByMe': <Object>[],
                'closeAckAboutMe': <Object>[],
                'viewerVisible': [
                  {
                    '__typename': 'v2_v2_CapabilityForViewer',
                    'slug': 'transport',
                    'hasManualLabel': true,
                  },
                ],
              },
            },
            'SubjectiveTags': {
              '__typename': 'query_root',
              'subjectiveTags': <Object>[],
            },
          },
          sent,
          (remote) async {
            harness.capabilities = CapabilityRepository(
              remote,
              harness.realtimePort,
            );
            await pumpBody(tester, peopleTagsEnabled: true, fetch: true);
            expect(
              sent
                  .where(
                    (request) =>
                        request.operationName == 'PersonCapabilityCues',
                  )
                  .single
                  .variables['subjectUserId'],
              _friend.id,
            );
            final capability = find.byType(CapabilityTagFilterChip);
            expect(capability, findsOneWidget);
            final label = tester.widget<CapabilityTagFilterChip>(capability);
            expect(label.tag.slug, 'transport');
            expect(label.readOnly, isTrue);
            expect(label.isAutomatic, isFalse);
            expect(
              inWidget(
                capability,
                find.text(
                  lookupL10n(const Locale('en')).capabilityTagTransport,
                ),
              ),
              findsOneWidget,
            );
            final chip = inWidget(capability, find.byType(FilterChip));
            await tester.ensureVisible(chip);
            await tester.pumpAndSettle();
            expect(tester.widget<FilterChip>(chip).selected, isTrue);
            await tester.tapAt(tester.getCenter(chip));
            await tester.pumpAndSettle();
            expect(tester.widget<FilterChip>(chip).selected, isTrue);
            expect(find.byType(EditCapabilitiesDialog), findsNothing);
            final title = find.text('Can help with');
            expect(title, findsOneWidget);
            expect(
              inWidget(cardWith('Can help with'), capability),
              findsOneWidget,
            );
            expect(
              tester.getTopLeft(chip).dy,
              greaterThanOrEqualTo(tester.getBottomLeft(title).dy),
            );
          },
        );
      },
    );

    testWidgets('is absent when the feature is switched off', (tester) async {
      await pumpBody(tester, peopleTagsEnabled: false);

      expect(find.byType(PersonTagsBlock), findsNothing);
      expect(find.text('Your tags'), findsNothing);
    });

    testWidgets('is absent when phase 1 is explicitly disabled', (
      tester,
    ) async {
      await pumpBody(tester, peopleTagsEnabled: false);

      expect(find.byType(PersonTagsBlock), findsNothing);
      expect(find.text('Your tags'), findsNothing);
    });

    group('long own tag on phone', () {
      const longTag = PersonTag(
        id: 'Tlong',
        name:
            'Очень длинное название тега для проверки переноса на узком экране',
        glyph: 'Д',
        color: 0,
        ord: 0,
      );

      setUp(() async {
        await GetIt.I.reset();
        await rig.dispose();
        rig = await PeopleTagsTestRig.create(
          FakePeopleTagsRepository(
            tagList: [longTag],
            memberList: const [
              PersonTagMembers(tagId: 'Tlong', personIds: ['U-peer']),
            ],
          ),
        );
        GetIt.I.registerSingleton<PeopleTagsCase>(rig.peopleTags);
      });

      testWidgets(
        'a long private tag fits on a narrow Russian profile',
        (
          tester,
        ) async {
          await useProfilePhone(tester);
          await pumpBody(
            tester,
            locale: const Locale('ru'),
            peopleTagsEnabled: true,
          );

          expect(find.text(longTag.name), findsOneWidget);
          expect(find.text('Видите только вы'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    });
  });
}

class _FakeProfileCubit implements ProfileCubit {
  _FakeProfileCubit(Profile profile) : _state = ProfileState(profile: profile);

  final ProfileState _state;

  @override
  ProfileState get state => _state;

  @override
  Stream<ProfileState> get stream => Stream.value(_state);

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Harness {
  _Harness() {
    final realtime = buildTestRealtimeSync();
    realtimePort = realtime.port;
    realtimeCase = realtime.case_;
    authCase = buildTestAuthCase(authLocal, EmptyAuthRemote());
    contactsCase = ContactsCase(
      contactsRepository,
      authCase,
      contactStore,
      realtimeCase,
      env: const Env(),
      logger: Logger('test'),
    );
  }

  ProfileViewCase _buildCase(CapabilityRepositoryPort capabilities) =>
      ProfileViewCase(
        profiles,
        likes,
        capabilities,
        contactsCase,
        realtimeCase,
        FakePersonSharedContextPort(),
        env: const Env(),
        logger: Logger('test'),
      );

  final authLocal = StreamingAuthLocal();
  final contactsRepository = FakeContactsRepository();
  final contactStore = ContactNameStore();
  final profiles = _FakeProfileRepository();
  final likes = _FakeLikeRepository();
  late CapabilityRepositoryPort capabilities = _FakeCapabilityRepository();
  final blockCase = ControllableBlockCase();

  late final AuthCase authCase;
  late final TestRealtimeSyncPort realtimePort;
  late final RealtimeSyncCase realtimeCase;
  late final ContactsCase contactsCase;
  ProfileViewCubit? _cubit;

  ProfileViewCubit get cubit => _cubit!;

  void start({required String id, bool autoFetch = true}) {
    _cubit = ProfileViewCubit.test(
      id: id,
      profileViewCase: _buildCase(capabilities),
      blockCase: blockCase,
      effects: FakeUiEffectPort(),
      autoFetch: autoFetch,
    );
  }

  Future<void> dispose() async {
    await _cubit?.close();
    await contactsCase.dispose();
    await capabilities.dispose();
    await realtimePort.dispose();
    await contactStore.dispose();
    await profiles.dispose();
    await likes.dispose();
    await authLocal.dispose();
  }
}

final class _FakeProfileRepository implements ProfileRepositoryPort {
  final _changes = StreamController<RepositoryEvent<Profile>>.broadcast();

  @override
  Stream<RepositoryEvent<Profile>> get changes => _changes.stream;

  @override
  Future<Profile> fetchById(String id) async => profile;

  Profile profile = const Profile();

  @override
  Future<List<Profile>> fetchProfilesByIds(Set<String> ids) async => const [];

  @override
  Future<void> update(
    Profile profile, {
    String? displayName,
    String? description,
    bool dropImage = false,
    dynamic image,
    bool updateHandle = false,
    String? handle,
  }) async {}

  @override
  Future<void> delete(String id) async {}

  @override
  Future<void> setAvailabilityLimited({
    required String profileId,
    required bool isLimited,
  }) async {}

  @override
  Future<void> pauseAvailability({
    required String profileId,
    required DateTime resumeOn,
  }) async {}

  @override
  Future<void> resumeAvailability({required String profileId}) async {}

  @override
  Future<void> dispose() => _changes.close();
}

final class _FakeLikeRepository implements LikeRemoteRepository {
  final _changes = StreamController<RepositoryEvent<Likable>>.broadcast();

  @override
  Stream<RepositoryEvent<Likable>> get changes => _changes.stream;

  @override
  Future<void> dispose() => _changes.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FakeCapabilityRepository implements CapabilityRepositoryPort {
  final _changes = StreamController<void>.broadcast();
  List<TagProjection> subjectiveTags = const [];

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<PersonCapabilityCues> fetchCues(String subjectId) async =>
      PersonCapabilityCues.empty;

  @override
  Future<List<TagProjection>> fetchSubjectiveTags(String targetId) async =>
      subjectiveTags;

  @override
  Future<void> dispose() => _changes.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
