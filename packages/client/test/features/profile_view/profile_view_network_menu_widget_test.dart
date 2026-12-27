import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile_view/ui/widget/mutual_friends_button.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_view_body.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/profile_view_fixture.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

void main() {
  testWidgets('other profile network menu has no trust-graph entry (ru)', (
    tester,
  ) async {
    final screenCubit = ScreenCubit(FakeUiEffectPort());
    addTearDown(screenCubit.close);

    const subject = Profile(id: 'U2', displayName: 'Friend');
    final l10n = await L10n.delegate.load(const Locale('ru'));
    await usePhoneSurface(tester);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: BlocProvider<ScreenCubit>.value(
          value: screenCubit,
          child: const Scaffold(
            body: ProfileViewNetworkGroup(profile: subject),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Связи'), findsNothing);
    expect(find.text(l10n.showInviteGenealogy), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the profile puts mutual trust above the two-row Network card on mobile',
    (
      tester,
    ) async {
      await pumpOtherProfile(tester, size: const Size(390, 844));
      final network = find.byType(ProfileViewNetworkGroup);
      final mutual = find.byType(MutualFriendsButton);
      expect(network, findsOneWidget);
      expect(mutual, findsOneWidget);
      expect(find.descendant(of: network, matching: mutual), findsNothing);
      final tiles = find.descendant(
        of: network,
        matching: find.byType(TenturaMenuTile),
      );
      expect(
        find.descendant(of: tiles, matching: find.text('Invite tree')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: tiles,
          matching: find.text("Requests from this person"),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: network,
          matching: find.text(lookupL10n(const Locale('en')).showMutualFriends),
        ),
        findsNothing,
      );
      expect(tiles, findsNWidgets(2));
      expect(
        tester.getTopLeft(mutual).dy,
        lessThan(tester.getTopLeft(network).dy),
      );
    },
  );
}
