import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// Your own trust vote toward a person as one line with a toggle (#140).
/// Replaces the "Trust this user" buttons on the profile and in person
/// mini-profiles. Callers confirm withdrawal (the toggle only reports intent).
class TrustToggleLine extends StatelessWidget {
  const TrustToggleLine({
    required this.trusts,
    required this.onChanged,
    this.onTextTap,
    this.useRowTitle = false,
    this.switchKey,
    super.key,
  });

  final bool trusts;

  /// `null` disables the toggle (e.g. while a change is in flight).
  final ValueChanged<bool>? onChanged;
  final VoidCallback? onTextTap;
  final bool useRowTitle;
  final Key? switchKey;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final tt = context.tt;
    final stateLabel = trusts
        ? l10n.trustSentenceOneWayOut
        : l10n.profileTrustNotYet;
    final textTap = onTextTap;
    final label = Text(
      stateLabel,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: useRowTitle
          ? theme.textTheme.titleSmall
          : theme.textTheme.bodySmall?.copyWith(color: tt.textMuted),
    );
    final icon = Icon(
      trusts ? Icons.handshake_outlined : Icons.person_outline,
      size: tt.iconSize,
      color: tt.icon,
    );
    return Row(
      children: [
        if (useRowTitle)
          Padding(
            padding: EdgeInsetsDirectional.only(end: tt.tightGap * 2),
            child: icon,
          )
        else
          SizedBox.square(
            dimension: kMinInteractiveDimension,
            child: Center(child: icon),
          ),
        Expanded(
          child: ExcludeSemantics(
            child: textTap == null
                ? label
                : InkWell(
                    onTap: textTap,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: kMinInteractiveDimension,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: label,
                      ),
                    ),
                  ),
          ),
        ),
        MergeSemantics(
          child: Semantics(
            label: stateLabel,
            customSemanticsActions: textTap == null
                ? null
                : {CustomSemanticsAction(label: l10n.trustInfoTitle): textTap},
            child: Tooltip(
              message: trusts ? l10n.removeFromMyField : l10n.trustThisUser,
              excludeFromSemantics: true,
              child: Switch.adaptive(
                key: switchKey,
                value: trusts,
                onChanged: onChanged,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
