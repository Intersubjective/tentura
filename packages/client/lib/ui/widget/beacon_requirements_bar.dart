import 'dart:math' show min;

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';

/// Read-only row of capability icons for [needs] slugs (comma-split beacon field).
///
/// Shows up to [maxIcons] icons; remaining count is shown as `+N`.
/// Unknown slugs are skipped (no placeholder).
class BeaconRequirementsBar extends StatelessWidget {
  const BeaconRequirementsBar({
    required this.needs,
    this.maxIcons = 5,
    super.key,
  });

  final Set<String> needs;

  /// Maximum icons to render before `+N` overflow text.
  final int maxIcons;

  @override
  Widget build(BuildContext context) {
    if (needs.isEmpty) {
      return const SizedBox.shrink();
    }

    final tt = context.tt;
    final tags = <CapabilityTag>[];
    for (final slug in needs) {
      final t = CapabilityTag.fromSlug(slug.trim());
      if (t != null) {
        tags.add(t);
      }
    }
    if (tags.isEmpty) {
      return const SizedBox.shrink();
    }

    final l10n = L10n.of(context)!;
    final visibleCount = maxIcons < 1
        ? tags.length
        : min(tags.length, maxIcons);
    final overflow = tags.length - visibleCount;

    final iconChildren = <Widget>[
      for (var i = 0; i < visibleCount; i++)
        Tooltip(
          message: tags[i].labelOf(l10n),
          child: Icon(
            tags[i].icon,
            size: 22,
            color: context.capabilityColors
                .swatchFor(tags[i].group)
                .onContainer,
          ),
        ),
      if (overflow > 0)
        Text(
          '+$overflow',
          style: TenturaText.labelSmall(tt.textMuted),
        ),
    ];

    return Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: iconChildren,
    );
  }
}
