import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

/// Shared orientation body: title, intro, how-it-works steps, and nav map.
///
/// Callback-only — parent owns tab switching via [onOpenTab].
class HowTenturaWorksContent extends StatelessWidget {
  const HowTenturaWorksContent({
    required this.title,
    required this.intro,
    this.onOpenTab,
    super.key,
  });

  final String title;
  final String intro;
  final void Function(HomeTab)? onOpenTab;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tt = context.tt;

    final openTab = onOpenTab;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: theme.textTheme.titleLarge,
        ),
        SizedBox(height: tt.rowGap),
        Text(
          intro,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        SizedBox(height: tt.sectionGap),
        Text(
          l10n.orientationHowTitle,
          style: theme.textTheme.titleSmall,
        ),
        SizedBox(height: tt.rowGap),
        _OrientStep(number: 1, text: l10n.orientationHowStep1),
        SizedBox(height: tt.rowGap),
        _OrientStep(number: 2, text: l10n.orientationHowStep2),
        SizedBox(height: tt.rowGap),
        _OrientStep(number: 3, text: l10n.orientationHowStep3),
        SizedBox(height: tt.sectionGap),
        Text(
          l10n.orientationWhereTitle,
          style: theme.textTheme.titleSmall,
        ),
        SizedBox(height: tt.rowGap),
        for (final (tab, icon, label, description) in [
          (
            HomeTab.work,
            Icons.work_outline,
            l10n.myWork,
            l10n.orientationWhereWork,
          ),
          (
            HomeTab.inbox,
            Icons.notifications_outlined,
            l10n.inbox,
            l10n.orientationWhereInbox,
          ),
          (
            HomeTab.constellation,
            TenturaIcons.graph,
            l10n.constellationNavLabel,
            l10n.orientationWhereField,
          ),
          (
            HomeTab.network,
            Icons.people_outline,
            l10n.network,
            l10n.orientationWhereNetwork,
          ),
        ])
          TenturaMenuTile(
            icon: icon,
            title: label,
            subtitle: description,
            semanticsLabel: l10n.orientationWhereSemantics(label, description),
            enabled: true,
            onTap: openTab == null ? null : () => openTab(tab),
          ),
      ],
    );
  }
}

class _OrientStep extends StatelessWidget {
  const _OrientStep({required this.number, required this.text});

  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tt = context.tt;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: tt.iconSize,
          child: Text(
            '$number',
            style: theme.textTheme.bodyMedium,
          ),
        ),
        SizedBox(width: tt.iconTextGap),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodyMedium,
          ),
        ),
      ],
    );
  }
}
