import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// Explains the eye and mutual-trust marks on the Rating screen.
class ContactBadgeLegend extends StatelessWidget {
  const ContactBadgeLegend({this.compact = false, super.key});

  final bool compact;

  /// Sample profiles that carry each badge (also used by the scatter legend).
  static const mutualProfile = Profile(
    id: 'legend-mutual',
    displayName: 'M',
    isMutualFriend: true,
  );

  static const eyeOpenProfile = Profile(
    id: 'legend-seeing',
    displayName: 'O',
    score: 1,
    rScore: 1,
  );

  static const eyeClosedProfile = Profile(
    id: 'legend-unseen',
    displayName: 'C',
  );

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final rows = [
      _BadgeRow(
        label: compact ? l10n.graphLegendEdgeMutual : l10n.graphLegendMutual,
        profile: mutualProfile,
        compact: compact,
      ),
      _BadgeRow(
        label: compact ? l10n.profileReachOpen : l10n.graphLegendEyeOpen,
        profile: eyeOpenProfile,
        compact: compact,
      ),
      _BadgeRow(
        label: compact ? l10n.profileReachClosed : l10n.graphLegendEyeClosed,
        profile: eyeClosedProfile,
        compact: compact,
      ),
    ];
    if (compact) {
      return Wrap(
        alignment: WrapAlignment.center,
        spacing: tt.rowGap,
        runSpacing: tt.tightGap,
        children: rows,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          l10n.graphLegendBadgesTitle,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        SizedBox(height: tt.rowGap),
        Column(spacing: tt.tightGap, children: rows),
      ],
    );
  }
}

class _BadgeRow extends StatelessWidget {
  const _BadgeRow({
    required this.label,
    required this.profile,
    required this.compact,
  });

  final String label;
  final Profile profile;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final theme = Theme.of(context);
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        crossAxisAlignment: compact
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          TenturaAvatar(
            profile: profile,
            sizeBucket: compact
                ? TenturaAvatarSize.small
                : TenturaAvatarSize.medium,
            meritDebugChrome: true,
          ),
          SizedBox(width: compact ? tt.tightGap : tt.avatarTextGap),
          Flexible(
            child: Padding(
              padding: compact
                  ? EdgeInsets.zero
                  : EdgeInsets.only(top: tt.tightGap),
              child: Text(
                label,
                style: compact
                    ? TenturaText.bodySmall(theme.colorScheme.onSurfaceVariant)
                    : theme.textTheme.bodyMedium,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
