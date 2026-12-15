import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

/// An entry for either the watchlist Details sheet or Request pinned facts.
class BeaconDetailsFactsAccessRow extends StatelessWidget {
  const BeaconDetailsFactsAccessRow({
    this.factsCount = 0,
    this.factsNewCount = 0,
    this.onOpenDetails,
    this.onOpenFacts,
    this.canAddFacts = false,
    super.key,
  });

  final int factsCount;
  final int factsNewCount;
  final VoidCallback? onOpenDetails;
  final VoidCallback? onOpenFacts;
  final bool canAddFacts;

  @override
  Widget build(BuildContext context) {
    final showFacts = (factsCount > 0 || canAddFacts) && onOpenFacts != null;
    final showDetails = onOpenDetails != null;
    if (!showDetails && !showFacts) {
      return const SizedBox.shrink();
    }

    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final scheme = Theme.of(context).colorScheme;

    Widget cell({
      required String testId,
      required String label,
      required IconData icon,
      required VoidCallback? onTap,
      int? count,
      int newCount = 0,
    }) {
      return Semantics(
        button: true,
        label: label,
        child: TenturaTechCard(
          key: ValueKey(testId),
          padding: EdgeInsets.zero,
          showShadow: true,
          borderOverride: tt.borderSubtle,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: TenturaSpacing.cardPadding,
              vertical: TenturaSpacing.row,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: tt.buttonHeight),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: tt.iconSize,
                    color: scheme.onSurfaceVariant,
                  ),
                  SizedBox(width: tt.iconTextGap),
                  Expanded(
                    child: Text(
                      label,
                      style: TenturaText.bodySmall(
                        scheme.onSurface,
                      ).copyWith(fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (count != null) ...[
                    SizedBox(width: tt.tightGap),
                    Text(
                      '$count',
                      style: TenturaText.bodySmall(
                        scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (newCount > 0) ...[
                    SizedBox(width: tt.tightGap),
                    Text(
                      l10n.beaconYouNewCount(newCount),
                      style: TenturaText.bodySmall(tt.info).copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  Icon(
                    Icons.chevron_right,
                    size: tt.iconSize,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return showDetails
        ? cell(
            testId: TestIds.beaconDetailsOpen,
            label: l10n.beaconDetailsSection,
            icon: Icons.description_outlined,
            onTap: onOpenDetails,
          )
        : cell(
            testId: TestIds.beaconFactsOpen,
            label: l10n.beaconFactsRowLabel,
            icon: Icons.push_pin_outlined,
            onTap: onOpenFacts,
            count: factsCount > 0 ? factsCount : null,
            newCount: factsNewCount,
          );
  }
}
