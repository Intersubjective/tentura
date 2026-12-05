import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_view_body.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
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

    expect(find.text(l10n.showConnections), findsNothing);
    expect(find.text(l10n.showInviteGenealogy), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
