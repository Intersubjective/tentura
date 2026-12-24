import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;

import '../test/support/phone_surface.dart';
import '../test/support/requests_filter_sheet.dart';
import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final phone in [smallRequestsPhone, kPhoneSurface]) {
    testWidgets(
      'touch can reach the Russian Requests choices over Home navigation '
      'at ${phone.width.toInt()}×${phone.height.toInt()}',
      (tester) async {
        await launchApp(app.main);
        final settings = GetIt.I<SettingsRepositoryPort>();
        if (await settings.getAssistantConnectionHintDismissed()) {
          await settings.setAssistantConnectionHintDismissed(false);
          await launchApp(app.main);
        }
        tester.view.physicalSize = phone * tester.view.devicePixelRatio;
        addTearDown(tester.view.resetPhysicalSize);
        await logout(tester);
        await GetIt.I<SettingsCubit>().setLocalePreference('ru');
        final auth = GetIt.I<AuthCubit>();
        expect(auth.state.currentAccountId, isEmpty);
        unawaited(
          auth.signUp(
            displayName: 'Requests ${phone.width.toInt()}',
            invitationCode: '',
            discoverability: false,
          ),
        );
        await pumpUntil(
          tester,
          () => auth.state.currentAccountId.isNotEmpty,
          label: 'registration completes through the local API',
        );
        await goToPath(tester, kPathMyWork);
        await pumpUntilVisible(tester, networkOffer.hitTestable());
        expectRequestsWithNetworkOffer(tester, phone);
        await openRequestsFilterSheet(tester);
        final placement = requestsSheetPlacement(tester);
        for (final label in requestsFilterOptions) {
          await revealRequestsFilterOption(tester, label, phone);
        }
        await tapRequestsFilterControl(
          tester,
          await revealRequestsFilterOption(tester, allRequestsScope, phone),
        );
        expect(requestsFilterSheet, findsNothing);
        expect(placement.bottom, closeTo(phone.height, 0.01));
        expect(placement.tappableDestinations, 0);
      },
    );
  }
}
