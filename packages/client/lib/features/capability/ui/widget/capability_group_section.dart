import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_group.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/features/capability/ui/widget/capability_selection_count_badge.dart';
import 'package:tentura/features/capability/ui/widget/capability_tag_chip.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';
import 'package:tentura/ui/widget/accordion_expansion.dart';

/// A capability group with count badges and selectable tags.
///
/// Composes [AccordionExpansionTile] with the capability-specific counters,
/// chip styling, and selection limit used by both capability screens.
class CapabilityGroupSection extends StatelessWidget {
  const CapabilityGroupSection({
    required this.group,
    required this.tags,
    required this.selectedSlugs,
    required this.onToggle,
    this.initiallyExpanded = false,
    this.automaticSlugs = const {},
    this.maxSelection,
    this.showTotal = false,
    this.fillChipWidth = true,
    super.key,
  });

  final CapabilityGroup group;
  final List<CapabilityTag> tags;
  final bool initiallyExpanded;
  final Set<String> selectedSlugs;
  final Set<String> automaticSlugs;
  final int? maxSelection;
  final void Function(String slug, bool selected) onToggle;

  /// Shows the routing screen's selected/total badge in place of picker badges.
  final bool showTotal;

  final bool fillChipWidth;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final groupSlugs = tags.map((t) => t.slug).toSet();
    final selectedCount = selectedSlugs.intersection(groupSlugs).length;
    final autoCount = automaticSlugs.intersection(groupSlugs).length;
    final selectionLimit = maxSelection;
    final atSelectionLimit =
        selectionLimit != null && selectedSlugs.length >= selectionLimit;

    return AccordionExpansionTile(
      id: group.name,
      initiallyExpanded: initiallyExpanded,
      // Collapsed groups must not keep chip Wrap in the tree — with the
      // default maintainState:true, opening browse built all FilterChips
      // at once and froze the UI for a noticeable beat (no network involved).
      maintainState: false,
      title: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  group.labelOf(l10n),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  group.descriptionOf(l10n),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          // Widest plausible badges (`★ 9`) reserve space so selection
          // counters never shift the title or chip wrap below.
          CapabilityReservedCountSlot(
            visible: showTotal || selectedCount > 0,
            count: selectedCount,
            total: showTotal ? groupSlugs.length : null,
          ),
          if (!showTotal)
            CapabilityReservedCountSlot(
              visible: autoCount > 0,
              count: autoCount,
              preExisting: true,
            ),
        ],
      ),
      children: [
        Padding(
          padding: EdgeInsets.only(
            left: context.tt.tightGap,
            right: context.tt.tightGap,
            bottom: context.tt.rowGap,
          ),
          // Full width: ExpansionTile centres its children column, which
          // would centre a shrink-wrapped Wrap and float short rows (#436).
          child: SizedBox(
            width: fillChipWidth ? double.infinity : null,
            child: Wrap(
              spacing: context.tt.tightGap,
              runSpacing: context.tt.tightGap,
              children: [
                for (final tag in tags)
                  CapabilityTagFilterChip(
                    tag: tag,
                    l10n: l10n,
                    theme: theme,
                    selected: selectedSlugs.contains(tag.slug),
                    isAutomatic: automaticSlugs.contains(tag.slug),
                    onSelected:
                        atSelectionLimit && !selectedSlugs.contains(tag.slug)
                        ? null
                        : (v) => onToggle(tag.slug, v),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
