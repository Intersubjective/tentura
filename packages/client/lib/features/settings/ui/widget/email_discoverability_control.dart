import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../bloc/email_discoverability_cubit.dart';

class EmailDiscoverabilityControl extends StatelessWidget {
  const EmailDiscoverabilityControl({required this.l10n, super.key})
    : _inSetup = false;

  const EmailDiscoverabilityControl.setup({required this.l10n, super.key})
    : _inSetup = true;

  final L10n l10n;
  final bool _inSetup;

  @override
  Widget build(BuildContext context) {
    final cubit = GetIt.I.maybeGet<EmailDiscoverabilityCubit>();
    if (cubit == null) return const SizedBox.shrink();
    return TenturaAnimatedHeight(
      child: BlocBuilder<EmailDiscoverabilityCubit, EmailDiscoverabilityState?>(
        bloc: cubit,
        builder: (context, state) {
          if (state == null) return const SizedBox.shrink();
          return MergeSemantics(
            child: TenturaMenuTile(
              canRequestFocus: false,
              icon: Icons.alternate_email,
              title: _inSetup
                  ? l10n.emailDiscoverabilityExplainerTitle
                  : l10n.settingsEmailDiscoverability,
              subtitle: _inSetup
                  ? l10n.emailDiscoverabilityExplainerBody
                  : null,
              onTap: state.saving
                  ? null
                  : () => cubit.setEnabled(!state.enabled),
              opensPage: false,
              trailing: Switch(
                value: state.enabled,
                onChanged: state.saving ? null : cubit.setEnabled,
              ),
            ),
          );
        },
      ),
    );
  }
}
