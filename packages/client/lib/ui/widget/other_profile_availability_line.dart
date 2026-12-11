import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/availability_line.dart';

/// Renders another person's availability only when they have a visible status.
/// [TenturaStatusText] owns the styling; this adapter resolves the optional
/// localized text and applies the surface's spacing only when it is visible.
class OtherProfileAvailabilityLine extends StatelessWidget {
  const OtherProfileAvailabilityLine({
    required this.profile,
    required this.todayUtc,
    required this.padding,
    super.key,
  });

  final Profile profile;
  final DateTime todayUtc;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final line = otherAvailabilityStatusLine(
      L10n.of(context)!,
      profile.availability,
      todayUtc,
    );
    if (line == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: padding,
      child: TenturaStatusText(line, maxLines: null),
    );
  }
}
