import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_temporary_outline.dart';
import 'package:tentura/features/phantoms/ui/widget/private_person_avatar.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';

import '../../domain/entity/forward_candidate.dart';

/// The face of [candidate], [small] in the send form. Someone without an
/// account has the private face from the viewer's own list in a dashed ring.
Widget buildForwardPersonAvatar(
  BuildContext context,
  ForwardCandidate candidate, {
  bool small = false,
}) {
  final placeholder = candidate.placeholder;
  if (placeholder == null) {
    return small
        ? SelfAwareAvatar.small(profile: candidate.profile)
        : SelfAwareAvatar.medium(profile: candidate.profile);
  }
  final tt = context.tt;
  return Stack(
    children: [
      PrivatePersonAvatar.phantom(
        size: small ? tt.metadataAvatarSize : tt.avatarSize,
        displayName: candidate.displayName,
        objectKey: placeholder.avatarObjectKey,
        emoji: placeholder.emoji,
        backgroundColor: tt.neutralCounter,
        initialsSwatch: TenturaSwatch(
          container: tt.neutralCounter,
          onContainer: tt.onNeutralCounter,
        ),
      ),
      Positioned.fill(
        child: ConstellationTemporaryOutline(
          color: tt.textMuted,
          dash: tt.tightGap * 1.5,
          gap: tt.tightGap,
          strokeWidth: 1,
        ),
      ),
    ],
  );
}
