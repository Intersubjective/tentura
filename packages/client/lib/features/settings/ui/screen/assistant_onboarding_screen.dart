import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../sheet/assistant_onboarding.dart';
import 'settings_screen.dart';

/// The assistant onboarding steps beside the Settings list. A narrow window
/// opens the same content as a sheet and reaches this page only by its link.
@RoutePage()
class AssistantOnboardingScreen extends StatelessWidget {
  const AssistantOnboardingScreen({super.key});

  @override
  Widget build(BuildContext context) => SettingsDetailFrame(
    detail: SettingsDetail.inviteNetwork,
    builder: (context, leading) => Scaffold(
      appBar: TenturaTopBar.of(
        context,
        leading: leading,
        title: Text(L10n.of(context)!.assistantOnboardingTitle),
      ),
      body: SafeArea(
        child: TenturaContentColumn(
          child: TenturaSheetBody.form(
            header: null,
            footer: const AssistantOnboardingActions(),
            child: AssistantOnboardingSteps(
              onAddPerson: () => unawaited(showAddPersonFromSettings(context)),
            ),
          ),
        ),
      ),
    ),
  );
}
