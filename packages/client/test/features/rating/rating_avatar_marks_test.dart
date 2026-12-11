import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/rating/ui/widget/rating_scatter_view.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/widget/contact_badge_legend.dart';
import 'package:tentura/ui/widget/presence_avatar.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';
import 'package:tentura_root/domain/enums.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/rating/ui/bloc/rating_cubit.dart';
import 'package:tentura/features/rating/ui/screen/rating_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/avatar_rating_paints.dart';
import '../../support/phone_surface.dart';
import '../../support/profile_reach_arb.dart';
import '../../support/typography_expectations.dart';

class _OnlinePresence extends Mock implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {
    'Umutual000001': UserPresenceStatus.online,
  };

  @override
  Stream<Map<String, UserPresenceStatus>> get stream => const Stream.empty();
}

class _RatingCubitStub extends Mock implements RatingCubit {
  _RatingCubitStub(List<Profile> profiles)
    : state = RatingState(items: profiles);

  @override
  final RatingState state;

  @override
  Stream<RatingState> get stream => const Stream.empty();
}

class _ProfileCubitStub extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState();

  @override
  Stream<ProfileState> get stream => const Stream<ProfileState>.empty();
}

class _NavRouter extends Mock implements StackRouter {
  @override
  PagelessRoutesObserver get pagelessRoutesObserver => PagelessRoutesObserver();

  @override
  bool canPop({
    bool ignoreChildRoutes = false,
    bool ignoreParentRoutes = false,
    bool ignorePagelessRoutes = false,
  }) => false;
}

Future<void> _pumpRating(
  WidgetTester tester, {
  required List<Profile> profiles,
  required Locale locale,
}) async {
  tester.view.physicalSize = kPhoneSurface;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = _NavRouter();
  final cubit = _RatingCubitStub(profiles);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      locale: locale,
      theme: TenturaTheme.light(),
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        minScaleFactor: 1.3,
        maxScaleFactor: 1.3,
        child: child!,
      ),
      home: RouterScope(
        controller: router,
        stateHash: 0,
        inheritableObserversBuilder: () => const [],
        child: StackRouterScope(
          controller: router,
          stateHash: 0,
          child: MultiBlocProvider(
            providers: [
              BlocProvider<RatingCubit>.value(value: cubit),
              BlocProvider<ProfileCubit>.value(value: _ProfileCubitStub()),
            ],
            child: const RatingScreen(),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUpAll(loadBundledBodyFont);
  testWidgets(
    'rating list and scatter retain avatar marks and the scatter legend',
    (
      tester,
    ) async {
      const locale = Locale('ru');
      const profile = mutuallyTrustedRatedProfile;
      const eyeProfile = Profile(
        id: 'Uvisible00001',
        displayName: 'Борис',
        score: 35,
        rScore: 60,
      );
      await _pumpRating(
        tester,
        profiles: const [profile, eyeProfile],
        locale: locale,
      );
      const ratingPaints = {'_AvatarBadgePainter', '_RatingArcsPainter'};
      expect(tester.takeException(), isNull);
      for (final person in [profile, eyeProfile]) {
        final avatar = avatarFor(person.id);
        expect(avatar, findsOneWidget);
        expect(avatarRatingPaints(tester, avatar), ratingPaints);
      }

      final l10n = lookupL10n(locale);
      await tester.tap(find.byTooltip(l10n.scatterView));
      await tester.pumpAndSettle();
      expect(find.byType(RatingScatterView), findsOneWidget);
      expect(tester.takeException(), isNull);
      for (final person in [profile, eyeProfile]) {
        final avatar = avatarFor(person.id);
        expect(avatar, findsOneWidget);
        expect(avatarRatingPaints(tester, avatar), ratingPaints);
      }
      final legend = find.descendant(
        of: find.byType(RatingScatterView),
        matching: find.byType(ContactBadgeLegend),
      );
      expect(legend, findsOneWidget);
      final reach = profileReachBadgeLabels(locale.languageCode);
      for (final (sample, labels) in [
        (
          ContactBadgeLegend.mutualProfile,
          {l10n.graphLegendEdgeMutual, l10n.graphLegendMutual},
        ),
        (
          ContactBadgeLegend.eyeOpenProfile,
          {reach.open, l10n.graphLegendEyeOpen},
        ),
        (
          ContactBadgeLegend.eyeClosedProfile,
          {reach.closed, l10n.graphLegendEyeClosed},
        ),
      ]) {
        final label = find.byWidgetPredicate(
          (widget) => widget is Text && labels.contains(widget.data),
          description: 'legend label for ${sample.id}',
        );
        expect(find.descendant(of: legend, matching: label), findsOneWidget);
        final avatar = find.descendant(
          of: legend,
          matching: avatarFor(sample.id),
        );
        expect(avatar, findsOneWidget);
        expect(
          avatarRatingPaints(tester, avatar),
          contains('_AvatarBadgePainter'),
        );
      }
    },
  );

  testWidgets('default avatars omit rating marks and keep online presence', (
    tester,
  ) async {
    const profile = mutuallyTrustedRatedProfile;
    for (final child in const [
      TenturaAvatar.medium(profile: profile),
      SelfAwareAvatar(profile: profile),
      PresenceAvatar(profile: profile, userId: 'Umutual000001'),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MultiBlocProvider(
            providers: [
              BlocProvider<ProfileCubit>.value(value: _ProfileCubitStub()),
              BlocProvider<PresenceCubit>.value(value: _OnlinePresence()),
            ],
            child: Scaffold(body: Center(child: child)),
          ),
        ),
      );
      final avatar = avatarFor(profile.id);
      expect(avatar, findsOneWidget);
      expect(avatarRatingPaints(tester, avatar), isEmpty);
      expect(
        find.descendant(of: avatar, matching: find.byType(TenturaPresenceDot)),
        child is PresenceAvatar ? findsOneWidget : findsNothing,
      );
    }
  });
}
