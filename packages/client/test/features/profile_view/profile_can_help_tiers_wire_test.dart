import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/domain/capability/projection_tier.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/features/capability/data/repository/capability_repository.dart';
import 'package:tentura/features/profile/data/repository/profile_repository.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_view_body.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';

import '../../support/people_tags_widget_harness.dart';
import '../../support/profile_reach_wire.dart';
import '../../support/profile_screen_harness.dart';
import '../../support/profile_tier_findings.dart';
import '../../support/remote_wire_harness.dart';

void main() {
  testWidgets(
    'profile shows wire evidence tiers and the selected Request details',
    (
      tester,
    ) async {
      const locale = Locale('en');
      final l10n = lookupL10n(locale);
      const explanation =
          'Rina confirmed this on Airport pickup · 16 Dec 2026.';
      final sent = <WireSent>[];
      await withRemoteWire(
        {
          'UserFetchById': profileReachWire(
            tierProfile,
          ),
          'PersonCapabilityCues': const {
            '__typename': 'query_root',
            'personCapabilityCues': {
              '__typename': 'v2_v2_PersonCapabilityCuesPayload',
              'privateLabels': <String>[],
              'forwardReasonsByMe': <Object>[],
              'commitRoles': <Object>[],
              'closeAckByMe': <Object>[],
              'closeAckAboutMe': <Object>[],
              'viewerVisible': <Object>[],
            },
          },
          'SubjectiveTags': {
            '__typename': 'query_root',
            'subjectiveTags': [
              for (final (slug, tier) in const [
                ('pets', 'networkSeed'),
                ('transport', 'ownOutcome'),
              ])
                {
                  '__typename': 'v2_TagProjection',
                  'subjectUserId': tierProfile.id,
                  'tagSlug': slug,
                  'tier': tier,
                },
            ],
          },
          'TagExplanation': const {
            '__typename': 'query_root',
            'tagExplanation': explanation,
          },
        },
        sent,
        (remote) async {
          final profiles = ProfileRepository(remote);
          addTearDown(profiles.dispose);
          final viewer = LoadedOwnProfile(tierViewer);
          addTearDown(viewer.close);
          final cubit = createWireProfileCubit(
            tierProfile.id,
            profiles,
            createCapabilities: (sync) {
              final repository = CapabilityRepository(remote, sync);
              addTearDown(repository.dispose);
              GetIt.I.pushNewScope(
                init: (scope) => scope
                    .registerSingleton<CapabilityRepositoryPort>(repository),
              );
              addTearDown(GetIt.I.popScope);
              return repository;
            },
          );
          if (cubit.state.isLoading) {
            await cubit.stream.firstWhere((state) => !state.isLoading);
          }
          expect(cubit.state.hasLoadedIdentity, isTrue);
          expect(cubit.state.profile.isFriend, isTrue);
          expect(
            sent
                .singleWhere(
                  (request) => request.operationName == 'SubjectiveTags',
                )
                .variables,
            {'targetId': tierProfile.id},
          );
          expect(
            cubit.state.subjectiveTags.map((tag) => tag.tier),
            [
              ProjectionTier.networkSeed,
              ProjectionTier.ownOutcome,
            ],
            reason: 'The wire response must load before testing the profile UI',
          );

          await tester.pumpPeopleTagsWidget(
            profileTestApp(
              viewer: viewer,
              home: BlocProvider<ProfileViewCubit>.value(
                value: cubit,
                child: const Scaffold(
                  body: CustomScrollView(slivers: [ProfileViewBody()]),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(helpCard(l10n), findsOneWidget);
          expect(
            tierLabel(
              l10n,
              locale,
              CapabilityTag.transport,
              ProjectionTier.ownOutcome,
            ),
            findsOneWidget,
          );
          expect(
            tierLabel(
              l10n,
              locale,
              CapabilityTag.pets,
              ProjectionTier.networkSeed,
            ),
            findsOneWidget,
          );
          expect(
            sent.where((request) => request.operationName == 'TagExplanation'),
            isEmpty,
          );

          final chip = helpChip(l10n, CapabilityTag.transport);
          await tester.ensureVisible(chip);
          await tester.pumpAndSettle();
          await tester.tap(chip);
          await tester.pumpAndSettle();
          final detailRequests = sent.where(
            (request) => request.operationName == 'TagExplanation',
          );
          expect(detailRequests, hasLength(1));
          expect(detailRequests.single.variables, {
            'targetId': tierProfile.id,
            'slug': 'transport',
          });
          expect(detailsSheet, findsOneWidget);
          expect(
            inside(
              detailsSheet,
              find.text(CapabilityTag.transport.labelOf(l10n)),
            ),
            findsOneWidget,
          );
          expect(
            tierSentence(locale, ProjectionTier.ownOutcome),
            findsOneWidget,
          );
          expect(personalViewNotice(locale), findsOneWidget);
          expect(inside(detailsSheet, find.text(explanation)), findsOneWidget);
        },
      );
    },
  );
}
