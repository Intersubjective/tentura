import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/domain/capability/person_capability_cues.dart';
import 'package:tentura/domain/capability/projection_tier.dart';
import 'package:tentura/domain/capability/tag_projection.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/features/block/domain/entity/user_block.dart';
import 'package:tentura/features/profile/domain/exception.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_shared_beacons_cubit.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_statements_cubit.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/features/profile_view/ui/screen/profile_view_screen.dart';
import 'package:tentura/features/profile_view/ui/widget/blocked_profile_view_body.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_view_body.dart';
import 'package:tentura/features/profile_view/ui/widget/seen_helping_with_strip.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';

import '../../support/mock_stack_router_scope.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/profile_screen_harness.dart';
import '../../support/profile_tier_findings.dart';
import '../../support/profile_tier_localizations.dart';

const _en = Locale('en');
const _ru = Locale('ru');
const _ranked = [
  (CapabilityTag.transport, ProjectionTier.ownOutcome),
  (CapabilityTag.techHelp, ProjectionTier.networkOutcome),
  (CapabilityTag.legalNavigation, ProjectionTier.ownRouting),
  (CapabilityTag.pets, ProjectionTier.networkSeed),
];
final _unordered = [
  for (final (tag, tier) in [_ranked[3], _ranked[0], _ranked[2], _ranked[1]])
    TagProjection(subjectUserId: tierProfile.id, tagSlug: tag.slug, tier: tier),
];

void main() {
  for (final (size, locale) in const [
    (kPhoneSurface, _ru),
    (Size(1440, 900), _en),
  ]) {
    testWidgets(
      'one Can help with card shows all four evidence tiers in reading order '
      'without clipping (${locale.languageCode}, ${size.width.toInt()}×${size.height.toInt()})',
      (tester) async {
        if (size == kPhoneSurface) {
          await usePhoneSurface(tester);
        } else {
          useProfileViewport(tester, size);
        }
        final harness = _Harness();
        await harness.open(tester, locale: locale);
        final l10n = lookupL10n(locale);
        expect(tester.takeException(), isNull);
        expect(helpHeading(l10n), findsOneWidget);
        expect(helpCard(l10n), findsOneWidget);
        final card = helpCard(l10n);
        expect(inside(card, helpChips), findsNWidgets(4));

        final labelCopies = <String>{};
        Rect? previous;
        for (final (tag, tier) in _ranked) {
          final chip = helpChip(l10n, tag);
          expect(
            chip,
            findsOneWidget,
            reason: '${tag.slug} belongs in the Can help with card',
          );
          expect(
            find.ancestor(
              of: find.text(tag.labelOf(l10n), findRichText: true),
              matching: helpChips,
            ),
            findsOneWidget,
            reason: '${tag.slug} must not appear in a second chip list',
          );
          final bounds = tester.getRect(chip);
          if (previous != null) {
            expect(
              previous.bottom <= bounds.top ||
                  (previous.top < bounds.bottom &&
                      bounds.top < previous.bottom &&
                      previous.right <= bounds.left),
              isTrue,
              reason:
                  '${tag.slug} should follow the preceding chip in reading order',
            );
          }
          previous = bounds;
          final label = tierLabel(l10n, locale, tag, tier);
          expect(label, findsOneWidget);
          expect(labelCopies.add(renderedCopy(tester, label)), isTrue);
          _expectUnclipped(tester, label, helpCard(l10n));
        }

        final sentences = <String>{};
        final expectedCalls = <(String, String)>[];
        for (final (tag, tier) in _ranked) {
          // Distinct response text also catches a sheet that reuses the result
          // of the previous tap instead of asking about the selected tag.
          final explanation = '${tag.labelOf(l10n)} — Ada · 16.12.2026';
          harness.capabilities.explanation = explanation;
          await _tap(tester, helpChip(l10n, tag));
          expectedCalls.add((tierProfile.id, tag.slug));
          expect(harness.capabilities.calls, expectedCalls);
          expect(detailsSheet, findsOneWidget);
          expect(
            ModalRoute.of(tester.element(detailsSheet)),
            isA<PopupRoute<Object?>>().having(
              (route) => route.barrierDismissible,
              'dismissible modal barrier',
              isTrue,
            ),
          );
          expect(
            inside(detailsSheet, find.text(tag.labelOf(l10n))),
            findsOneWidget,
          );
          expect(inside(detailsSheet, find.text(explanation)), findsOneWidget);
          final sentence = tierSentence(locale, tier);
          expect(sentence, findsOneWidget);
          expect(sentences.add(renderedCopy(tester, sentence)), isTrue);
          expect(personalViewNotice(locale), findsOneWidget);
          expect(tester.takeException(), isNull);
          await _closeDetails(tester);
        }
      },
    );
  }

  for (final locale in [_en, _ru]) {
    testWidgets(
      'help evidence uses the active ${locale.languageCode} translations',
      (tester) async {
        final harness = _Harness();
        await harness.open(
          tester,
          locale: locale,
          localizationsOverride: const ProfileTierCopyDelegate(),
        );
        final l10n = lookupL10n(locale);
        for (final (tag, tier) in _ranked) {
          final chip = helpChip(l10n, tag);
          expect(
            inside(
              chip,
              find.text(probeTierLabel(locale, tier), findRichText: true),
            ),
            findsOneWidget,
          );
          await _tap(tester, chip);
          expect(
            inside(
              detailsSheet,
              find.text(probeTierSentence(locale, tier), findRichText: true),
            ),
            findsOneWidget,
          );
          expect(
            inside(
              detailsSheet,
              find.text(probePrivacyNotice(locale), findRichText: true),
            ),
            findsOneWidget,
          );
          await _closeDetails(tester);
        }
      },
    );
  }

  testWidgets(
    'a missing explanation opens tier details without stale text or an error',
    (tester) async {
      const previousExplanation = 'Rina confirmed this on Airport pickup.';
      final harness = _Harness();
      final l10n = lookupL10n(_en);
      await harness.open(tester);
      expect(harness.cubit.state.cues.viewerVisible, isEmpty);

      harness.capabilities.explanation = previousExplanation;
      expect(
        tierLabel(l10n, _en, CapabilityTag.pets, ProjectionTier.networkSeed),
        findsOneWidget,
      );
      await _tap(tester, helpChip(l10n, CapabilityTag.pets));
      expect(
        inside(detailsSheet, find.text(previousExplanation)),
        findsOneWidget,
      );
      await _closeDetails(tester);

      harness.capabilities.explanation = null;
      const tag = CapabilityTag.transport;
      expect(
        tierLabel(l10n, _en, tag, ProjectionTier.ownOutcome),
        findsOneWidget,
      );
      await _tap(tester, helpChip(l10n, tag));
      expect(harness.capabilities.calls, [
        (tierProfile.id, 'pets'),
        (tierProfile.id, 'transport'),
      ]);
      expect(detailsSheet, findsOneWidget);
      expect(tierSentence(_en, ProjectionTier.ownOutcome), findsOneWidget);
      expect(personalViewNotice(_en), findsOneWidget);
      expect(
        inside(detailsSheet, find.text(tag.labelOf(l10n))),
        findsOneWidget,
      );
      expect(
        inside(detailsSheet, find.text(previousExplanation)),
        findsNothing,
      );
      expect(
        inside(detailsSheet, find.text(l10n.profileHelpEvidenceDetails)),
        findsOneWidget,
      );
      expect(
        tester
            .widgetList<RichText>(inside(detailsSheet, find.byType(RichText)))
            .map((text) => text.text.toPlainText())
            .where((text) => text.trim().isNotEmpty),
        everyElement(
          isIn([
            tag.labelOf(l10n),
            renderedCopy(tester, tierSentence(_en, ProjectionTier.ownOutcome)),
            renderedCopy(tester, personalViewNotice(_en)),
            l10n.profileHelpEvidenceDetails,
            l10n.buttonClose,
            l10n.buttonOk,
          ]),
        ),
        reason: 'Null evidence must not add an explanation or placeholder.',
      );
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  testWidgets(
    'a foreign profile with no projections or cues has no evidence chip',
    (tester) async {
      final harness = _Harness(tags: const []);
      await harness.open(tester);
      final l10n = lookupL10n(_en);
      expect(harness.cubit.state.hasLoadedIdentity, isTrue);
      expect(harness.cubit.state.subjectiveTags, isEmpty);
      expect(inside(helpCard(l10n), helpChips), findsNothing);
      _expectNoEvidenceDetails(harness);

      // Same profile and empty cues: only the arrival of projections should
      // make the evidence visible and actionable.
      harness.capabilities.tags = _unordered;
      await harness.cubit.fetch();
      await tester.pumpAndSettle();
      await _tap(tester, helpChip(l10n, CapabilityTag.transport));
      expect(detailsSheet, findsOneWidget);
      expect(harness.capabilities.calls, [(tierProfile.id, 'transport')]);
    },
  );

  testWidgets(
    'own profile keeps its read-only helping strip, not a details trigger',
    (
      tester,
    ) async {
      final harness = _Harness();
      await harness.open(tester, viewer: tierProfile);
      final l10n = lookupL10n(_en);
      final strip = find.byType(SeenHelpingWithStrip);
      expect(harness.cubit.state.subjectiveTags, isNotEmpty);
      expect(strip, findsOneWidget);
      expect(
        inside(
          strip,
          find.text(
            l10n.capabilityCueSeenHelpingWith(
              [
                CapabilityTag.pets,
                CapabilityTag.transport,
                CapabilityTag.legalNavigation,
              ].map((tag) => tag.labelOf(l10n)).join(' · '),
            ),
          ),
        ),
        findsOneWidget,
      );
      expect(helpHeading(l10n), findsNothing);
      expect(helpChips, findsNothing);
      await _tap(tester, strip);
      _expectNoEvidenceDetails(harness);

      // The identical projections become actionable when viewing another person.
      await harness.open(tester);
      await _tap(tester, helpChip(l10n, CapabilityTag.transport));
      expect(detailsSheet, findsOneWidget);
    },
  );

  for (final blocked in [true, false]) {
    testWidgets(
      '${blocked ? 'Blocked' : 'Unavailable'} profiles expose no help evidence or details trigger',
      (tester) async {
        await usePhoneSurface(tester);
        final harness = _Harness(blocked: blocked, unavailable: true);
        await harness.open(tester, screen: true);
        final l10n = lookupL10n(_en);
        expect(
          blocked
              ? find.byType(BlockedProfileViewBody)
              : find.text(l10n.profileUnavailableTitle),
          findsOneWidget,
        );
        expect(helpHeading(l10n), findsNothing);
        expect(helpChips, findsNothing);
        expect(find.byType(SeenHelpingWithStrip), findsNothing);
        _expectNoEvidenceDetails(harness);

        // For a blocked profile the simulated server does not restore access
        // until the block itself is removed. An ordinary failure can recover
        // as soon as the profile request succeeds again.
        if (blocked) harness.blocked = false;
        harness.profiles.unavailable = false;
        await harness.cubit.fetch();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tierLabel(
            l10n,
            _en,
            CapabilityTag.transport,
            ProjectionTier.ownOutcome,
          ),
          findsOneWidget,
        );
      },
    );
  }
}

void _expectNoEvidenceDetails(_Harness harness) {
  for (final tier in ProjectionTier.values) {
    expect(tierLabelText(_en, tier), findsNothing);
  }
  expect(detailsSheet, findsNothing);
  expect(harness.capabilities.calls, isEmpty);
}

Future<void> _closeDetails(WidgetTester tester) async {
  Navigator.of(tester.element(detailsSheet)).pop();
  await tester.pumpAndSettle();
  expect(detailsSheet, findsNothing);
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void _expectUnclipped(WidgetTester tester, Finder label, Finder card) {
  final paragraph = tester.renderObject<RenderParagraph>(label);
  final copy = renderedCopy(tester, label).trimRight();
  final lastCharacter = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: copy.length - 1, extentOffset: copy.length),
  );
  expect(lastCharacter, isNotEmpty, reason: 'The label must not be ellipsized');
  final cardBounds = tester.getRect(card).inflate(0.5);
  final labelBounds = tester.getRect(label).inflate(0.5);
  for (final box in paragraph.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: copy.length),
  )) {
    final bounds = box.toRect().shift(paragraph.localToGlobal(Offset.zero));
    expect(cardBounds.contains(bounds.topLeft), isTrue);
    expect(cardBounds.contains(bounds.bottomRight), isTrue);
    expect(labelBounds.contains(bounds.topLeft), isTrue);
    expect(labelBounds.contains(bounds.bottomRight), isTrue);
  }
}

class _Harness {
  _Harness({
    this.blocked = false,
    bool unavailable = false,
    List<TagProjection>? tags,
  }) : capabilities = _Capabilities(tags ?? _unordered) {
    profiles.unavailable = unavailable;
    GetIt.I.pushNewScope(
      init: (scope) =>
          scope.registerSingleton<CapabilityRepositoryPort>(capabilities),
    );
    addTearDown(GetIt.I.popScope);
    cubit = createWireProfileCubit(
      tierProfile.id,
      profiles,
      blockList: () => [if (blocked) const BlockIntent(blocked: tierProfile)],
      createCapabilities: (_) => capabilities,
    );
  }

  bool blocked;
  final profiles = _Profiles();
  final _Capabilities capabilities;
  late final ProfileViewCubit cubit;

  Future<void> open(
    WidgetTester tester, {
    Profile viewer = tierViewer,
    Locale locale = _en,
    bool screen = false,
    LocalizationsDelegate<L10n>? localizationsOverride,
  }) async {
    final own = LoadedOwnProfile(viewer);
    final shared = EmptySharedRequests();
    addTearDown(own.close);
    addTearDown(shared.close);
    if (cubit.state.isLoading) {
      await cubit.stream.firstWhere((state) => !state.isLoading);
    }
    await tester.pumpPeopleTagsWidget(
      profileTestApp(
        viewer: own,
        locale: locale,
        localizationsOverride: localizationsOverride,
        home: MultiBlocProvider(
          providers: [
            BlocProvider<ProfileViewCubit>.value(value: cubit),
            BlocProvider<ProfileStatementsCubit>(create: (_) => NoStatements()),
            BlocProvider<ProfileSharedBeaconsCubit>.value(value: shared),
          ],
          child: screen
              ? wrapWithMockStackRouter(ProfileViewScreen(id: tierProfile.id))
              : const Scaffold(
                  body: TenturaContentColumn(
                    child: CustomScrollView(slivers: [ProfileViewBody()]),
                  ),
                ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

class _Profiles extends Fake implements ProfileRepositoryPort {
  bool unavailable = false;

  @override
  Future<Profile> fetchById(String id) async {
    if (unavailable) throw const ProfileFetchException('Profile unavailable');
    return tierProfile;
  }
}

class _Capabilities extends Fake implements CapabilityRepositoryPort {
  _Capabilities(this.tags);

  final calls = <(String, String)>[];
  String? explanation;
  List<TagProjection> tags;

  @override
  Stream<void> get changes => const Stream.empty();

  @override
  Future<PersonCapabilityCues> fetchCues(String subjectId) async =>
      PersonCapabilityCues.empty;

  @override
  Future<List<TagProjection>> fetchSubjectiveTags(String targetId) async =>
      tags;

  @override
  Future<String?> fetchTagExplanation({
    required String targetId,
    required String slug,
  }) async {
    calls.add((targetId, slug));
    return explanation;
  }
}
