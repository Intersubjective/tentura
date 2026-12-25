import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/person_capability_cues.dart';
import 'package:tentura/domain/capability/tag_projection.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/availability.dart';
import 'package:tentura/domain/entity/likable.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile/data/repository/profile_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/features/profile_view/domain/port/person_shared_context_port.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_view_case.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_view_body.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_info_sheet.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/other_profile_availability_line.dart';

import '../../support/avatar_rating_paints.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../block/support/controllable_block_case.dart';
import '../../support/phone_surface.dart';
import '../../support/person_reach_expectations.dart';
import '../../support/profile_reach_wire.dart';
import '../../support/remote_wire_harness.dart';
import '../contacts/contacts_case_test.dart';
import '../../support/people_tags_widget_harness.dart';

void main() {
  group('ProfileViewBody action policy hierarchy', () {
    late _ProfileViewBodyHarness harness;
    late _MockScreenCubit screenCubit;

    setUp(() {
      harness = _ProfileViewBodyHarness();
      screenCubit = _MockScreenCubit();
    });

    tearDown(() async {
      await harness.dispose();
    });

    Future<void> pumpLoadedBody(
      WidgetTester tester, {
      required Profile viewer,
      required Locale locale,
      bool peopleTagsEnabled = true,
      TextScaler? textScaler,
    }) async {
      await tester.pumpPeopleTagsWidget(
        MaterialApp(
          locale: locale,
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Builder(
            builder: (context) => MediaQuery(
              data: textScaler == null
                  ? const MediaQueryData(size: Size(400, 900))
                  : MediaQuery.of(context).copyWith(textScaler: textScaler),
              child: TenturaResponsiveScope(
                child: MultiBlocProvider(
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
                        if (peopleTagsEnabled)
                          const ProfileViewBody()
                        else
                          const ProfileViewBody(peopleTagsEnabled: false),
                      ],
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

    Future<void> pumpBody(
      WidgetTester tester, {
      required Profile subject,
      required Profile viewer,
      List<PersonSharedContext> sharedContexts = const [],
      PersonCapabilityCues cues = PersonCapabilityCues.empty,
      Locale locale = const Locale('en'),
      bool peopleTagsEnabled = true,
      TextScaler? textScaler,
    }) async {
      harness.start(id: subject.id, autoFetch: false);
      harness.cubit.emit(
        ProfileViewState(
          profile: subject,
          sharedContexts: sharedContexts,
          cues: cues,
        ),
      );

      await pumpLoadedBody(
        tester,
        viewer: viewer,
        locale: locale,
        peopleTagsEnabled: peopleTagsEnabled,
        textScaler: textScaler,
      );
    }

    group('Reach text on the profile', () {
      const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
      for (final example in reachExamples) {
        testWidgets('describes ${example.description} with a link icon', (
          tester,
        ) async {
          await usePhoneSurface(tester);
          final sent = <WireSent>[];
          await tester.runAsync(() async {
            await withRemoteWire(
              {'UserFetchById': profileReachWire(example.profile)},
              sent,
              (remote) async {
                await harness.dispose();
                harness = _ProfileViewBodyHarness(
                  profiles: ProfileRepository(remote),
                )..start(id: example.profile.id, autoFetch: false);
                await harness.cubit.fetch().timeout(const Duration(seconds: 5));
              },
            );
          });
          expect(sent.single.operationName, 'UserFetchById');
          expect(sent.single.variables['id'], example.profile.id);
          expect(harness.cubit.state.loadError, isNull);
          expect(
            harness.cubit.state.profile.displayName,
            example.profile.displayName,
          );
          expect(
            harness.cubit.state.profile.sharesActiveContext,
            example.profile.sharesActiveContext,
          );
          expect(harness.cubit.state.sharedContexts, isEmpty);
          expect(harness.sharedContexts.reads, [example.profile.id]);
          await pumpLoadedBody(
            tester,
            viewer: viewer,
            locale: const Locale('ru'),
            textScaler: const TextScaler.linear(1.3),
          );
          expect(tester.takeException(), isNull);
          final row = find.ancestor(
            of: find.byIcon(Icons.info_outline),
            matching: find.byType(ProfileFactRow),
          );
          expect(row, findsOneWidget);
          Finder inRow(Finder matching) =>
              find.descendant(of: row, matching: matching);
          final label = inRow(find.text(example.text));
          expect(
            (
              label.evaluate().length,
              inRow(find.byIcon(example.icon)).evaluate().length,
              inRow(find.byIcon(Icons.visibility_outlined)).evaluate().length,
              inRow(
                find.byIcon(Icons.visibility_off_outlined),
              ).evaluate().length,
            ),
            (1, 1, 0, 0),
            reason:
                'Expected the complete sentence "${example.text}" and its link icon',
          );
          if (example.text != reachExamples.first.text) {
            expectReachTextToWrapInFull(tester, label, example.text);
          }
        });

        for (final locale in [const Locale('ru'), const Locale('en')]) {
          testWidgets(
            'info for ${example.description} explains reach in ${locale.languageCode}',
            (tester) async {
              await pumpBody(
                tester,
                subject: example.profile,
                viewer: viewer,
                locale: locale,
              );
              final info = find.descendant(
                of: find.byType(ProfileFactRow),
                matching: find.byIcon(Icons.info_outline),
              );
              expect(info, findsOneWidget);
              await tester.ensureVisible(info);
              await tester.tap(info);
              await tester.pumpAndSettle();
              final sheet = find.byType(BottomSheet);
              expect(sheet, findsOneWidget);
              final lines = tester
                  .widgetList<Text>(
                    find.descendant(of: sheet, matching: find.byType(Text)),
                  )
                  .map((text) => text.data ?? text.textSpan!.toPlainText())
                  .toList();
              expect(lines.length, greaterThan(1));
              final eye = RegExp(r'глаз|\beyes?\b', caseSensitive: false);
              final sharedContactRemedy = RegExp(
                '(общ(ий|его|им) контакт|shared contact).{0,80}'
                '(помож|позвол|сдела|откро|станете|can see|can reach|lets? |makes? |will see)',
                caseSensitive: false,
              );
              expect(
                lines.where(
                  (line) =>
                      eye.hasMatch(line) || sharedContactRemedy.hasMatch(line),
                ),
                isEmpty,
              );
            },
          );
        }
      }

      testWidgets('updates the shared Request fallback when its title arrives', (
        tester,
      ) async {
        await usePhoneSurface(tester);
        const bond = Profile(
          id: 'U-peer',
          displayName: 'Алиса',
          sharesActiveContext: true,
        );
        final sent = <WireSent>[];
        late Completer<void> started;
        late Completer<List<PersonSharedContext>> titleRead;
        late Future<void> wire;
        late int before;
        try {
          await tester.runAsync(() async {
            started = Completer<void>();
            titleRead = Completer<List<PersonSharedContext>>();
            wire = withRemoteWire(
              {'UserFetchById': profileReachWire(bond)},
              sent,
              (remote) async {
                await harness.dispose();
                harness = _ProfileViewBodyHarness(
                  profiles: ProfileRepository(remote),
                )..start(id: bond.id, autoFetch: false);
                await harness.cubit.fetch().timeout(const Duration(seconds: 5));
                harness.sharedContexts
                  ..readStarted = started
                  ..pendingResult = titleRead.future;
                await harness.cubit.fetch().timeout(const Duration(seconds: 5));
              },
            );
            await started.future.timeout(const Duration(seconds: 5));
          });
          expect(harness.cubit.state.loadError, isNull);
          expect(harness.cubit.state.profile.sharesActiveContext, isTrue);
          expect(harness.cubit.state.isLoading, isTrue);
          expect(harness.cubit.state.sharedContexts, isEmpty);
          await pumpLoadedBody(
            tester,
            viewer: viewer,
            locale: const Locale('ru'),
            textScaler: const TextScaler.linear(1.3),
          );
          before = find.text(sharedRequestFallback).evaluate().length;
        } finally {
          await tester.runAsync(() async {
            titleRead.complete([(beaconId: 'B-shared', title: 'Сбор')]);
            await wire;
          });
        }
        expect(sent.first.operationName, 'UserFetchById');
        expect(harness.sharedContexts.reads, [bond.id, bond.id]);
        expect(harness.cubit.state.sharedContexts.single.title, 'Сбор');
        await tester.pump();
        expect(tester.takeException(), isNull);
        final title = find.text(sharedRequestWithTitle);
        expect(
          (
            before,
            title.evaluate().length,
            find.text(sharedRequestFallback).evaluate().length,
          ),
          (1, 1, 0),
          reason:
              'Expected "$sharedRequestFallback" followed by "$sharedRequestWithTitle"',
        );
        expectReachTextToWrapInFull(tester, title, sharedRequestWithTitle);
      });
    });

    testWidgets('profile hero shows the person without avatar rating marks', (
      tester,
    ) async {
      const subject = mutuallyTrustedRatedProfile;
      await pumpBody(
        tester,
        subject: subject,
        viewer: const Profile(id: 'U-viewer', displayName: 'Viewer'),
        peopleTagsEnabled: false,
      );
      final avatar = avatarFor(subject.id);
      expect(avatar, findsOneWidget);
      expect(avatarRatingPaints(tester, avatar), isEmpty);
    });

    Future<void> openReachInfo(WidgetTester tester) async {
      final info = find.descendant(
        of: find.byType(ProfileFactRow),
        matching: find.byIcon(Icons.info_outline),
      );
      await tester.ensureVisible(info);
      await tester.tap(info);
      await tester.pumpAndSettle();
    }

    Finder reachIcon(IconData icon) => find.descendant(
      of: find.ancestor(
        of: find.byIcon(Icons.info_outline),
        matching: find.byType(ProfileFactRow),
      ),
      matching: find.byIcon(icon),
    );

    int countFilledButtons(WidgetTester tester) =>
        tester.widgetList<FilledButton>(find.byType(FilledButton)).length;

    group('Request reachability', () {
      for (final hasBond in [false, true]) {
        testWidgets(
          hasBond
              ? 'the profile offers Send when the bond has no Request title'
              : 'a Request title alone does not grant Send on the profile',
          (tester) async {
            const locale = Locale('ru');
            await usePhoneSurface(tester);
            await pumpBody(
              tester,
              subject: Profile(
                id: 'U-peer',
                displayName: 'Алиса',
                sharesActiveContext: hasBond,
              ),
              viewer: const Profile(id: 'U-viewer', displayName: 'Viewer'),
              locale: locale,
              peopleTagsEnabled: false,
              sharedContexts: hasBond
                  ? const []
                  : const [(beaconId: 'B1', title: 'Помощь')],
            );

            expect(tester.takeException(), isNull);
            final l10n = lookupL10n(locale);
            expect(find.byType(TenturaAvatar), findsOneWidget);
            final send = find.widgetWithText(
              FilledButton,
              l10n.profileSendRequestTo,
            );
            if (!hasBond) {
              expect(send, findsNothing);
              expect(find.text(l10n.profileSendRequestTo), findsNothing);
              return;
            }
            expect(send, findsOneWidget);
            expect(tester.widget<FilledButton>(send).onPressed, isNotNull);
            await tester.ensureVisible(send);
            await tester.tap(send);
            await tester.pump();
            verify(screenCubit.showForwardToPerson('U-peer')).called(1);
          },
        );
      }
    });

    for (final locale in const [Locale('en'), Locale('ru')]) {
      testWidgets(
        'bond-only peer shows shared-context lines and Send (${locale.languageCode})',
        (tester) async {
          const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
          const subject = Profile(
            id: 'U-peer',
            displayName: 'Peer',
            sharesActiveContext: true,
          );
          await pumpBody(
            tester,
            subject: subject,
            viewer: viewer,
            locale: locale,
            sharedContexts: const [
              (beaconId: 'B1', title: 'Fix the roof'),
              (beaconId: 'B2', title: 'Second'),
            ],
          );

          final l10n = lookupL10n(locale);
          expect(
            find.textContaining('Fix the roof'),
            findsOneWidget,
          );
          expect(
            find.text(l10n.profileVisibilitySharedContextNote),
            findsNothing,
          );
          expect(reachIcon(Icons.link_off), findsNothing);
          expect(find.text(l10n.profileSendRequestTo), findsOneWidget);

          await openReachInfo(tester);
          expect(
            find.text(l10n.profileVisibilitySharedContextNote),
            findsOneWidget,
          );
        },
      );
    }

    testWidgets('mutual trust shows your vote and the capability editor', (
      tester,
    ) async {
      const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
      const subject = Profile(
        id: 'U-peer',
        displayName: 'Peer',
        myVote: 1,
        isMutualFriend: true,
        score: 1,
        rScore: 1,
      );
      await pumpBody(tester, subject: subject, viewer: viewer);
      final l10n = lookupL10n(const Locale('en'));

      expect(find.text(l10n.trustSentenceOneWayOut), findsOneWidget);
      expect(find.text(l10n.trustSentenceMutual), findsNothing);
      expect(reachIcon(Icons.link), findsOneWidget);
      expect(countFilledButtons(tester), 1);
      expect(find.text(l10n.profileSendRequestTo), findsOneWidget);
      expect(find.text('Can help with'), findsOneWidget);
      expect(find.text(l10n.profileEditLabels), findsOneWidget);
      expect(find.text(l10n.capabilityTagsDisclosure('Peer')), findsNothing);

      await openReachInfo(tester);
      expect(find.text('Because you trust each other.'), findsOneWidget);
      final avatar = find.byType(TenturaAvatar).first;
      expect(tester.getSize(avatar), const Size(104, 104));
    });

    for (final locale in const [Locale('en'), Locale('ru')]) {
      testWidgets(
        'capability title, chips, and Edit appear in ${locale.languageCode}',
        (tester) async {
          const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
          const subject = Profile(
            id: 'U-peer',
            displayName: 'Peer',
            myVote: 1,
            isMutualFriend: true,
          );
          await pumpBody(
            tester,
            subject: subject,
            viewer: viewer,
            locale: locale,
            cues: const PersonCapabilityCues(
              viewerVisible: [
                CapabilityWithSource(slug: 'transport', hasManualLabel: true),
                CapabilityWithSource(slug: 'storage', hasManualLabel: false),
              ],
            ),
          );
          final l10n = lookupL10n(locale);
          expect(
            find.text(
              locale.languageCode == 'ru' ? 'Может помочь с' : 'Can help with',
            ),
            findsOneWidget,
          );
          expect(find.text(l10n.profileEditLabels), findsOneWidget);
          expect(find.text(l10n.capabilityTagTransport), findsOneWidget);
          expect(find.text(l10n.capabilityTagStorage), findsOneWidget);
        },
      );
    }

    testWidgets('no shared context keeps trust-only visibility line', (
      tester,
    ) async {
      const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
      const subject = Profile(id: 'U-peer', displayName: 'Peer');
      await pumpBody(tester, subject: subject, viewer: viewer);

      final l10n = lookupL10n(const Locale('en'));
      expect(reachIcon(Icons.link_off), findsOneWidget);
      expect(find.text(l10n.profileTrustNotYet), findsOneWidget);
      expect(
        find.text(l10n.profileVisibilitySharedContextNote),
        findsNothing,
      );
    });

    testWidgets(
      'capabilities remain editable on a Russian phone with private tags disabled',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
        const subject = Profile(
          id: 'U-peer',
          displayName: 'Алиса Длинное Имя Для Проверки Переноса',
          myVote: 1,
          isMutualFriend: true,
        );
        await pumpBody(
          tester,
          subject: subject,
          viewer: viewer,
          locale: const Locale('ru'),
          peopleTagsEnabled: false,
          cues: const PersonCapabilityCues(
            viewerVisible: [
              CapabilityWithSource(slug: 'transport', hasManualLabel: true),
            ],
          ),
        );
        final l10n = lookupL10n(const Locale('ru'));
        expect(
          find.text('Может помочь с'),
          findsOneWidget,
        );
        expect(find.text(l10n.profileEditLabels), findsOneWidget);
        expect(find.text(l10n.capabilityTagTransport), findsOneWidget);
        expect(find.textContaining('только вы'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets("another person's profile offers no saved-facts entry", (
      tester,
    ) async {
      const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
      const subject = Profile(id: 'U-peer', displayName: 'Peer');
      for (final (locale, label) in [
        (const Locale('en'), 'My facts'),
        (const Locale('ru'), 'Мои факты'),
      ]) {
        await pumpBody(
          tester,
          subject: subject,
          viewer: viewer,
          locale: locale,
        );

        expect(find.text('Peer'), findsWidgets);
        expect(find.text(label), findsNothing);
      }
    });

    testWidgets('self profile hides policy actions', (tester) async {
      const viewer = Profile(id: 'U-self', displayName: 'Self');
      await pumpBody(tester, subject: viewer, viewer: viewer);

      final l10n = lookupL10n(const Locale('en'));
      expect(countFilledButtons(tester), 0);
      expect(find.byTooltip(l10n.trustThisUser), findsNothing);
      expect(find.text(l10n.profileSendRequestTo), findsNothing);
      expect(find.text(l10n.profileRequestOptions), findsNothing);
    });

    testWidgets(
      'mutual MR without outgoing trust: Send primary + secondary Trust',
      (
        tester,
      ) async {
        const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
        const subject = Profile(
          id: 'U-peer',
          displayName: 'Peer',
          score: 1,
          rScore: 1,
        );
        await pumpBody(tester, subject: subject, viewer: viewer);

        final l10n = lookupL10n(const Locale('en'));
        expect(countFilledButtons(tester), 1);
        expect(find.text(l10n.profileSendRequestTo), findsOneWidget);
        expect(find.byTooltip(l10n.trustThisUser), findsOneWidget);
        expect(find.text(l10n.profileRequestOptions), findsNothing);
        expect(reachIcon(Icons.link), findsOneWidget);
        await openReachInfo(tester);
        expect(
          find.text(
            'Through your trust networks: each of you is linked to the other, directly or through people you trust.',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('mutual with outgoing trust: Send only, no secondary Trust', (
      tester,
    ) async {
      const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
      const subject = Profile(
        id: 'U-peer',
        displayName: 'Peer',
        myVote: 1,
        subjectExplicitlyTrustsViewer: true,
      );
      await pumpBody(tester, subject: subject, viewer: viewer);

      final l10n = lookupL10n(const Locale('en'));
      expect(countFilledButtons(tester), 1);
      expect(find.text(l10n.profileSendRequestTo), findsOneWidget);
      expect(find.byTooltip(l10n.trustThisUser), findsNothing);
      expect(find.text(l10n.profileRequestOptions), findsNothing);
    });

    testWidgets(
      'subject-only without outgoing trust: Trust primary + Request options',
      (
        tester,
      ) async {
        const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
        const subject = Profile(
          id: 'U-peer',
          displayName: 'Peer',
          rScore: 1,
        );
        await pumpBody(tester, subject: subject, viewer: viewer);

        final l10n = lookupL10n(const Locale('en'));
        expect(find.bySubtype<FilledButton>(), findsOneWidget);
        expect(find.byTooltip(l10n.trustThisUser), findsOneWidget);
        expect(find.text(l10n.profileRequestOptions), findsOneWidget);
        expect(find.text(l10n.profileSendRequestTo), findsNothing);
        expect(reachIcon(Icons.link_off), findsOneWidget);
        await openReachInfo(tester);
        expect(
          find.text(l10n.profileVisibilityTheyCanSeeYou('Peer')),
          findsOneWidget,
        );
      },
    );

    testWidgets('neither visibility: Trust primary, no dead-end options', (
      tester,
    ) async {
      const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
      const subject = Profile(id: 'U-peer', displayName: 'Peer');
      await pumpBody(tester, subject: subject, viewer: viewer);

      final l10n = lookupL10n(const Locale('en'));
      expect(countFilledButtons(tester), 0);
      expect(find.byTooltip(l10n.trustThisUser), findsOneWidget);
      expect(find.text(l10n.profileRequestOptions), findsNothing);
      expect(find.text(l10n.profileRequestUnavailable), findsNothing);
      expect(reachIcon(Icons.link_off), findsOneWidget);
    });

    testWidgets(
      'viewer-only with outgoing trust: no Filled CTA, reason, no options',
      (
        tester,
      ) async {
        const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
        const subject = Profile(
          id: 'U-peer',
          displayName: 'Peer',
          myVote: 1,
          score: 1,
        );
        await pumpBody(tester, subject: subject, viewer: viewer);

        final l10n = lookupL10n(const Locale('en'));
        expect(countFilledButtons(tester), 0);
        expect(find.byTooltip(l10n.trustThisUser), findsNothing);
        expect(find.text(l10n.profileSendRequestTo), findsNothing);
        expect(find.text(l10n.profileRequestUnavailable), findsOneWidget);
        expect(find.text(l10n.labelForward), findsNothing);
        // #679: the forward screen is fully disabled while they cannot see you.
        expect(find.text(l10n.profileRequestOptions), findsNothing);
        expect(reachIcon(Icons.link_off), findsOneWidget);
        await openReachInfo(tester);
        expect(
          find.text(l10n.profileVisibilityYouCanSee('Peer')),
          findsOneWidget,
        );
      },
    );

    testWidgets('Send primary opens person-forward once', (
      tester,
    ) async {
      const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
      const subject = Profile(
        id: 'U-peer',
        displayName: 'Peer',
        score: 1,
        rScore: 1,
      );
      await pumpBody(tester, subject: subject, viewer: viewer);

      final l10n = lookupL10n(const Locale('en'));
      await tester.tap(find.text(l10n.profileSendRequestTo));
      await tester.pump();

      verify(screenCubit.showForwardToPerson(subject.id)).called(1);
    });

    testWidgets(
      'tonal Request options opens person-forward once on RU phone',
      (tester) async {
        await usePhoneSurface(tester);
        const locale = Locale('ru');
        const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
        const subject = Profile(id: 'U-peer', displayName: 'Алиса', rScore: 1);
        await pumpBody(
          tester,
          subject: subject,
          viewer: viewer,
          locale: locale,
          textScaler: const TextScaler.linear(1.3),
        );

        final l10n = lookupL10n(locale);
        final button = find.bySubtype<FilledButton>();
        expect(button, findsOneWidget);
        expect(
          find.descendant(
            of: button,
            matching: find.text(l10n.profileRequestOptions),
          ),
          findsOneWidget,
        );
        final surface = find.descendant(
          of: button,
          matching: find.byType(Material),
        );
        final scheme = Theme.of(tester.element(button)).colorScheme;
        expect(
          tester.widget<Material>(surface).color,
          scheme.secondaryContainer,
        );
        expect(find.text(l10n.profileSendRequestTo), findsNothing);
        expect(find.text(l10n.labelForward), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pump();
        verify(screenCubit.showForwardToPerson(subject.id)).called(1);
      },
    );

    for (final isLimited in [true, false]) {
      testWidgets(
        'wire profile availability (limited: $isLimited) keeps Send primary',
        (tester) async {
          await usePhoneSurface(tester);
          const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
          const subject = Profile(
            id: 'U-peer',
            displayName: 'Peer',
            score: 1,
            rScore: 1,
          );
          final sent = <WireSent>[];
          await tester.runAsync(() async {
            await withRemoteWire(
              {'UserFetchById': profileReachWire(subject, limited: isLimited)},
              sent,
              (remote) async {
                await harness.dispose();
                harness = _ProfileViewBodyHarness(
                  profiles: ProfileRepository(remote),
                )..start(id: subject.id, autoFetch: false);
                await harness.cubit.fetch().timeout(const Duration(seconds: 5));
              },
            );
          });
          expect(sent.single.operationName, 'UserFetchById');
          expect(harness.cubit.state.loadError, isNull);
          expect(harness.cubit.state.profile.availability.isLimited, isLimited);

          const locale = Locale('ru');
          await pumpLoadedBody(
            tester,
            viewer: viewer,
            locale: locale,
            textScaler: const TextScaler.linear(1.3),
          );

          final l10n = lookupL10n(locale);
          final line = find.byType(OtherProfileAvailabilityLine);
          expect(line, findsOneWidget);
          final status = find.descendant(
            of: line,
            matching: find.byType(TenturaStatusText),
          );
          if (isLimited) {
            expect(
              find.descendant(
                of: status,
                matching: find.text(l10n.availabilityLimitedTitle),
              ),
              findsOneWidget,
            );
          } else {
            expect(status, findsNothing);
            expect(tester.getSize(line).height, 0);
          }
          expect(countFilledButtons(tester), 1);
          expect(find.text(l10n.profileSendRequestTo), findsOneWidget);
          expect(find.text(l10n.profileRequestOptions), findsNothing);
          expect(find.text(l10n.labelForward), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'paused mutual MR removes send doors but keeps secondary Trust',
      (tester) async {
        final todayUtc = availabilityTodayUtc();
        const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
        final subject = Profile(
          id: 'U-peer',
          displayName: 'Peer',
          score: 1,
          rScore: 1,
          availability: Availability(
            resumeOn: todayUtc.add(const Duration(days: 3)),
          ),
        );
        await pumpBody(tester, subject: subject, viewer: viewer);

        final l10n = lookupL10n(const Locale('en'));
        expect(
          find.textContaining('Not taking new requests until'),
          findsOneWidget,
        );
        expect(find.text(l10n.profileSendRequestTo), findsNothing);
        expect(find.text(l10n.profileRequestOptions), findsNothing);
        expect(find.text(l10n.profileRequestUnavailable), findsNothing);
        expect(find.text(l10n.labelForward), findsNothing);
        expect(find.bySubtype<FilledButton>(), findsNothing);
        expect(find.byTooltip(l10n.trustThisUser), findsOneWidget);
      },
    );

    testWidgets(
      'paused viewer-only removes unavailable copy and request options',
      (tester) async {
        final todayUtc = availabilityTodayUtc();
        const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
        final subject = Profile(
          id: 'U-peer',
          displayName: 'Peer',
          myVote: 1,
          score: 1,
          availability: Availability(
            resumeOn: todayUtc.add(const Duration(days: 3)),
          ),
        );
        await pumpBody(tester, subject: subject, viewer: viewer);

        final l10n = lookupL10n(const Locale('en'));
        expect(
          find.textContaining('Not taking new requests until'),
          findsOneWidget,
        );
        expect(find.text(l10n.profileRequestUnavailable), findsNothing);
        expect(find.text(l10n.profileRequestOptions), findsNothing);
        expect(find.text(l10n.profileSendRequestTo), findsNothing);
        expect(find.byTooltip(l10n.trustThisUser), findsNothing);
        expect(countFilledButtons(tester), 0);
      },
    );

    testWidgets(
      'paused subject-only keeps Trust primary without request options',
      (
        tester,
      ) async {
        final todayUtc = availabilityTodayUtc();
        const viewer = Profile(id: 'U-viewer', displayName: 'Viewer');
        final subject = Profile(
          id: 'U-peer',
          displayName: 'Peer',
          rScore: 1,
          availability: Availability(
            resumeOn: todayUtc.add(const Duration(days: 3)),
          ),
        );
        await pumpBody(tester, subject: subject, viewer: viewer);

        final l10n = lookupL10n(const Locale('en'));
        expect(find.byTooltip(l10n.trustThisUser), findsOneWidget);
        expect(find.text(l10n.profileRequestOptions), findsNothing);
        expect(find.text(l10n.profileSendRequestTo), findsNothing);
      },
    );
  });
}

class _MockScreenCubit extends Mock implements ScreenCubit {
  @override
  Stream<ScreenState> get stream => const Stream.empty();

  @override
  void showForwardToPerson(String id) =>
      super.noSuchMethod(Invocation.method(#showForwardToPerson, [id]));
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

class _ProfileViewBodyHarness {
  _ProfileViewBodyHarness({ProfileRepositoryPort? profiles})
    : profiles = profiles ?? _FakeProfileRepository() {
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
    case_ = ProfileViewCase(
      this.profiles,
      likes,
      capabilities,
      contactsCase,
      realtimeCase,
      sharedContexts,
      env: const Env(),
      logger: Logger('test'),
    );
  }

  final authLocal = StreamingAuthLocal();
  final contactsRepository = FakeContactsRepository();
  final contactStore = ContactNameStore();
  final sharedContexts = _RecordingSharedContexts();
  final ProfileRepositoryPort profiles;
  final likes = _FakeLikeRepository();
  final capabilities = _FakeCapabilityRepository();
  final blockCase = ControllableBlockCase();

  late final AuthCase authCase;
  late final TestRealtimeSyncPort realtimePort;
  late final RealtimeSyncCase realtimeCase;
  late final ContactsCase contactsCase;
  late final ProfileViewCase case_;
  ProfileViewCubit? _cubit;

  ProfileViewCubit get cubit => _cubit!;

  void start({required String id, bool autoFetch = true}) {
    _cubit = autoFetch
        ? ProfileViewCubit(
            id: id,
            profileViewCase: case_,
            blockCase: blockCase,
            effects: FakeUiEffectPort(),
          )
        : ProfileViewCubit.test(
            id: id,
            profileViewCase: case_,
            blockCase: blockCase,
            effects: FakeUiEffectPort(),
            autoFetch: false,
          );
  }

  Future<void> dispose() async {
    await _cubit?.close();
    await contactsCase.dispose();
    await realtimePort.dispose();
    await contactStore.dispose();
    await profiles.dispose();
    await likes.dispose();
    await capabilities.dispose();
    await authLocal.dispose();
  }
}

final class _RecordingSharedContexts implements PersonSharedContextPort {
  final reads = <String>[];
  Completer<void>? readStarted;
  Future<List<PersonSharedContext>>? pendingResult;

  @override
  Future<List<PersonSharedContext>> fetchSharedContexts(String userId) async {
    reads.add(userId);
    readStarted?.complete();
    return pendingResult ?? const [];
  }
}

final class _FakeProfileRepository implements ProfileRepositoryPort {
  final _changes = StreamController<RepositoryEvent<Profile>>.broadcast();

  @override
  Stream<RepositoryEvent<Profile>> get changes => _changes.stream;

  @override
  Future<Profile> fetchById(String id) async => const Profile();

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

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<PersonCapabilityCues> fetchCues(String subjectId) async =>
      PersonCapabilityCues.empty;

  @override
  Future<List<TagProjection>> fetchSubjectiveTags(String targetId) async =>
      const [];

  @override
  Future<void> dispose() => _changes.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
