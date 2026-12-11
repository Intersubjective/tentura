import 'package:flutter/material.dart';

import 'package:tentura/domain/capability/capability_group.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/features/capability/ui/widget/capability_group_section.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';
import 'package:tentura/ui/widget/accordion_expansion.dart';

/// A grouped, selectable chip set for capability tags.
///
/// [selectedSlugs] is the current selection; [onChanged] fires on every toggle.
///
/// Groups are collapsible accordion sections. The first group holding a
/// selected or pre-existing ([automaticSlugs]) tag starts open; with nothing
/// chosen the first group starts open, so the picker never opens on a bare
/// list of folded categories (#741). Collapsed headers show small count
/// badges for selections and pre-existing hints. While [query] is set every
/// matching group is open, and a query matching nothing says so.
class CapabilityChipSet extends StatelessWidget {
  const CapabilityChipSet({
    required this.selectedSlugs,
    required this.onChanged,
    this.automaticSlugs = const {},
    this.availableSlugs,
    this.maxSelection,
    this.query = '',
    super.key,
  });

  final Set<String> selectedSlugs;

  /// When non-null, unselected tags cannot be toggled on once selection length reaches this.
  final int? maxSelection;
  final String query;

  /// Slugs that were added automatically (via forward/offer-help/close-ack).
  /// These chips are shown in a secondary color to distinguish them from
  /// manually-added ones.
  final Set<String> automaticSlugs;

  /// When supplied, only these server-authorized slugs are shown. A null
  /// value keeps the complete catalog for existing callers.
  final Set<String>? availableSlugs;

  final void Function(Set<String> slugs) onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final searching = query.trim().isNotEmpty;

    final sections = <Widget>[];
    // In accordion mode only one group is open, and a tile's own
    // `initiallyExpanded` is not read there: open the first group that holds
    // a selected or pre-existing tag, so a reopened picker shows the choice
    // instead of a folded group with a count badge (#436).
    String? heldGroupId;
    String? firstGroupId;
    for (final group in CapabilityGroup.values) {
      final tags = _matchingTags(group, l10n);
      if (tags.isEmpty) continue;
      firstGroupId ??= group.name;
      final hasHeldTags = tags.any(
        (tag) =>
            selectedSlugs.contains(tag.slug) ||
            automaticSlugs.contains(tag.slug),
      );
      if (hasHeldTags) heldGroupId ??= group.name;
      sections.add(
        CapabilityGroupSection(
          group: group,
          tags: tags,
          initiallyExpanded: searching || hasHeldTags,
          selectedSlugs: selectedSlugs,
          automaticSlugs: automaticSlugs,
          maxSelection: maxSelection,
          onToggle: (slug, selected) {
            final next = Set<String>.from(selectedSlugs);
            selected ? next.add(slug) : next.remove(slug);
            onChanged(next);
          },
        ),
      );
    }

    if (searching && sections.isEmpty) {
      return Text(
        l10n.capabilitySearchEmpty,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }

    return AccordionExpansionGroup(
      // A fresh group when the search clears, so it opens the group holding
      // a tag picked while searching rather than the one open before (#741).
      key: ValueKey(searching),
      accordionMode: !searching,
      // With nothing chosen, open the first group rather than show only
      // folded headers (#741).
      initialExpandedId: heldGroupId ?? firstGroupId,
      child: Theme(
        // One interaction theme for the whole set — avoids ThemeData.copyWith
        // per group on every rebuild (was amplifying browse-open jank).
        data: theme.copyWith(
          splashFactory: NoSplash.splashFactory,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          focusColor: Colors.transparent,
          splashColor: Colors.transparent,
          colorScheme: theme.colorScheme.copyWith(
            surfaceTint: Colors.transparent,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: sections,
        ),
      ),
    );
  }

  List<CapabilityTag> _matchingTags(CapabilityGroup group, L10n l10n) {
    final normalized = query.trim().toLowerCase();
    final groupMatches =
        normalized.isEmpty ||
        group.labelOf(l10n).toLowerCase().contains(normalized) ||
        group.descriptionOf(l10n).toLowerCase().contains(normalized);
    return CapabilityTag.values.where((tag) {
      if (tag.group != group) return false;
      if (availableSlugs != null && !availableSlugs!.contains(tag.slug)) {
        return false;
      }
      return groupMatches ||
          tag.labelOf(l10n).toLowerCase().contains(normalized);
    }).toList();
  }
}
