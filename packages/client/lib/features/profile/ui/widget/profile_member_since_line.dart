import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/profile_member_since.dart';

/// Calm metadata under the profile name: membership and presence, if known.
class ProfileMemberSinceLine extends StatelessWidget {
  const ProfileMemberSinceLine({
    required this.profile,
    this.now,
    this.presence = '',
    super.key,
  });

  final Profile profile;
  final DateTime? now;
  final String presence;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final joinedAt = profile.joinedAt;
    final parts = [
      if (joinedAt != null)
        profileMemberSinceDisplayLine(
          l10n: L10n.of(context)!,
          joinedAt: joinedAt,
          now: now ?? DateTime.now(),
        ),
      if (presence.isNotEmpty) presence,
    ];
    if (parts.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: tt.tightGap),
      child: Text(
        parts.join(' · '),
        key: const Key('profile_member_since_line'),
        style: TenturaText.meta(tt.textMuted),
        softWrap: true,
      ),
    );
  }
}
