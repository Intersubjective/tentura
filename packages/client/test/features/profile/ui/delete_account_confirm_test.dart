import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/settings/ui/screen/settings_screen.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../support/confirm_flow.dart';
import '../../../support/mock_stack_router_scope.dart';
import '../../settings/noisy_wall_screen_support.dart';
import '../../settings/settings_reset_counters_support.dart';

class _Deletion extends Mock implements ScreenCubit {
  @override
  void showAccountDeletionRequest(String profileId) => super.noSuchMethod(
    Invocation.method(#showAccountDeletionRequest, [profileId]),
  );
}

class _Account extends Fake implements AuthCubit {
  @override
  AuthState get state =>
      AuthState(updatedAt: DateTime.utc(2026), currentAccountId: 'U1');

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

class _Viewer extends Fake implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(profile: Profile(id: 'U1'));

  @override
  Stream<ProfileState> get stream => const Stream.empty();
}

class _Settings extends Fake implements SettingsCubit {
  @override
  Future<String?> tryGetCurrentAccountSeed() async => null;

  @override
  SettingsState get state => const SettingsState();

  @override
  Stream<SettingsState> get stream => const Stream.empty();
}

void main() {
  testWidgets(
    'account deletion matches message deletion and only Delete requests it',
    (tester) async {
      await useConfirmPhone(tester);
      final deletion = _Deletion();
      final viewer = _Viewer();
      final getIt = GetIt.I..pushNewScope();
      addTearDown(getIt.popScope);
      getIt
        ..registerSingleton<AuthCubit>(_Account())
        ..registerSingleton<ProfileCubit>(viewer)
        ..registerSingleton<SettingsCubit>(_Settings())
        ..registerSingleton<ScreenCubit>(deletion);
      addTearDown(registerNoisyWallForScreenTest());
      addTearDown(registerReconcilePortForScreenTest());

      final l10n = lookupL10n(const Locale('ru'));
      await tester.pumpWidget(
        confirmFlowApp(
          wrapWithMockStackRouter(
            BlocProvider<ProfileCubit>.value(
              value: viewer,
              child: const SettingsScreen(peopleTagsEnabled: false),
            ),
          ),
        ),
      );
      final entry = find.text(l10n.settingsRequestProfileDeletion);
      final cancel = find.text(l10n.buttonCancel);
      final confirm = find.text(l10n.buttonDelete);
      await tester.pumpAndSettle();
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      await tapAndSettle(tester, entry);
      expect(find.text(l10n.confirmProfileRemoval), findsOneWidget);
      expect(find.text(l10n.profileRemovalHint), findsOneWidget);
      await tapAndSettle(tester, cancel);
      verifyZeroInteractions(deletion);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.text(l10n.confirmProfileRemoval), findsNothing);

      await tapAndSettle(tester, entry);
      final confirmLast = confirmFollowsCancel(tester, cancel, confirm);
      final sharedDialog = find.byType(TenturaConfirmDialog).evaluate().length;
      // Capture style before closing, but still exercise the legacy action as
      // part of the baseline run.
      final style = captureDestructiveColors(tester, l10n.buttonDelete);
      await tapAndSettle(tester, confirm);
      verify(deletion.showAccountDeletionRequest('U1')).called(1);
      verifyNoMoreInteractions(deletion);
      expect(find.text(l10n.confirmProfileRemoval), findsNothing);
      expect(confirmLast, isTrue, reason: 'Cancel must appear before Delete');
      expect(style.actual, style.expected);
      expect(sharedDialog, 1);
    },
  );
}
