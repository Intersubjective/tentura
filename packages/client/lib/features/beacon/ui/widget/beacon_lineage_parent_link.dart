import 'package:flutter/material.dart';

import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_parent_link_row.dart';

/// Clickable reference to the lineage parent beacon (no title fetch).
class BeaconLineageParentLink extends StatelessWidget {
  const BeaconLineageParentLink({
    required this.parentBeaconId,
    super.key,
  });

  final String parentBeaconId;

  @override
  Widget build(BuildContext context) {
    if (parentBeaconId.isEmpty) return const SizedBox.shrink();
    final l10n = L10n.of(context)!;
    return BeaconParentLinkRow.linked(
      parentBeaconId: parentBeaconId,
      semanticsLabel: l10n.beaconLineageParentLinkSemantics,
      icon: Icons.account_tree_outlined,
      title: l10n.beaconLineageParentLinkLabel,
    );
  }
}
