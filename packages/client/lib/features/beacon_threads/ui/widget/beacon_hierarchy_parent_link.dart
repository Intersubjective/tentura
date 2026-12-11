import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_parent_reference.dart';

import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/beacon_parent_link_row.dart';

/// Immediate-parent link for a child request header (plan §6.1).
///
/// A Request budded from a Post reads «Вырос из поста» above the Post's
/// title; an unreadable parent shows the generic unavailable row, whatever
/// its kind.
class BeaconHierarchyParentLink extends StatelessWidget {
  const BeaconHierarchyParentLink({
    required this.reference,
    super.key,
  });

  final BeaconParentReference reference;

  @override
  Widget build(BuildContext context) {
    if (reference.state == BeaconParentReferenceState.none) {
      return const SizedBox.shrink();
    }
    final l10n = L10n.of(context)!;
    final parentBeaconId = reference.beaconId;
    if (reference.state == BeaconParentReferenceState.unavailable ||
        parentBeaconId == null ||
        parentBeaconId.isEmpty) {
      return BeaconParentLinkRow.unlinked(title: l10n.beaconParentUnavailable);
    }
    final title = reference.title?.trim() ?? '';
    final isPost = reference.isPost;
    return BeaconParentLinkRow.linked(
      parentBeaconId: parentBeaconId,
      semanticsLabel: isPost
          ? l10n.beaconGrewFromPost
          : l10n.beaconParentRequest,
      icon: Icons.subdirectory_arrow_left_outlined,
      title: title.isEmpty && !isPost ? l10n.beaconParentRequest : title,
      eyebrow: isPost ? l10n.beaconGrewFromPost : null,
      titleMaxLines: 2,
      tapKey: TestIds.key(TestIds.childRequestParentLink),
    );
  }
}
