import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile/ui/screen/profile_screen.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_shared_beacons_cubit.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_statements_cubit.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/features/profile_view/ui/screen/profile_view_screen.dart';
import 'package:tentura/ui/widget/profile_app_bar_title.dart';

import '../../../support/mock_stack_router_scope.dart';
import '../../../support/people_tags_widget_harness.dart';
import '../../../support/profile_screen_harness.dart';

// Opacity zero can still hit-test in Flutter, even though no text is painted.
bool _isVisible(Finder text) {
  final hidden = find.byWidgetPredicate(
    (widget) => switch (widget) {
      Opacity(:final opacity) => opacity == 0,
      FadeTransition(:final opacity) => opacity.value == 0,
      _ => false,
    },
  );
  return text.hitTestable().evaluate().any(
    (element) => find
        .ancestor(
          of: find.byElementPredicate(
            (candidate) => identical(candidate, element),
          ),
          matching: hidden,
        )
        .evaluate()
        .isEmpty,
  );
}

void main() {
  for (final own in [false, true]) {
    testWidgets(
      '${own ? 'Own profile' : 'Other profile'} keeps the app bar unnamed until the identity scrolls away',
      (tester) async {
        useProfileViewport(tester, const Size(390, 430));
        final profile = Profile(
          id: 'U-profile',
          displayName: 'Ada',
          description: List.filled(
            6,
            'I fix bicycles and teach people how to repair them.',
          ).join(' '),
          sharesActiveContext: true,
        );
        final viewer = LoadedOwnProfile(
          own ? profile : const Profile(id: 'U-viewer'),
        );
        final other = LoadedOtherProfile(profile);
        final shared = EmptySharedRequests();
        addTearDown(viewer.close);
        addTearDown(other.close);
        addTearDown(shared.close);
        GetIt.I.pushNewScope(
          init: (scope) => scope.registerSingleton<ProfileCubit>(viewer),
        );
        addTearDown(GetIt.I.popScope);
        registerEmptyPeopleTags();
        await tester.pumpWidget(
          profileTestApp(
            viewer: viewer,
            home: wrapWithMockStackRouter(
              MultiBlocProvider(
                providers: [
                  BlocProvider<ProfileViewCubit>.value(value: other),
                  BlocProvider<ProfileStatementsCubit>(
                    create: (_) => NoStatements(),
                  ),
                  BlocProvider<ProfileSharedBeaconsCubit>.value(value: shared),
                ],
                child: own
                    ? const ProfileScreen()
                    : ProfileViewScreen(id: profile.id),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final bar = find.byType(TenturaTopBar);
        expect(bar, findsOneWidget);
        final title = inside(bar, find.byType(ProfileAppBarTitle));
        final name = inside(bar, find.text(profile.displayName));
        final scroll = tester.state<ScrollableState>(
          find.byType(Scrollable).first,
        );
        expect(scroll.position.pixels, 0);
        final titleWasVisibleAtTop = _isVisible(name);

        // Drive an exact offset: drag slop and fling physics vary by platform.
        expect(scroll.position.maxScrollExtent, greaterThanOrEqualTo(300));
        scroll.position.jumpTo(300);
        await tester.pumpAndSettle();
        expect(scroll.position.pixels, 300);
        expect(title, findsOneWidget);
        expect(_isVisible(name), isTrue);
        expect(
          titleWasVisibleAtTop,
          isFalse,
          reason: 'The name is already in the visible hero at scroll zero.',
        );
      },
    );
  }
}
