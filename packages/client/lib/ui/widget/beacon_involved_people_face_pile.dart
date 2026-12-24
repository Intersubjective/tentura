import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_involved_profiles.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/overlapping_people_avatars.dart';

/// Overlapping mini-avatars for author + admitted helpers (HUD strip / General card).
class BeaconInvolvedPeopleFacePile extends StatelessWidget {
  const BeaconInvolvedPeopleFacePile({
    required this.author,
    required this.involvedProfiles,
    required this.currentUserId,
    this.helperCount,
    this.onTap,
    this.showPresence = false,
    super.key,
  });

  final Profile? author;
  final List<Profile> involvedProfiles;
  final String currentUserId;

  /// Non-author helper total for overflow. Defaults to `involvedProfiles.length`.
  final int? helperCount;
  final VoidCallback? onTap;

  /// Online dots per face (U093). Only where the screen also watches the
  /// team's presence (the request header); elsewhere a dot would show only
  /// for people some other screen happens to watch.
  final bool showPresence;

  static bool hasVisibleProfiles({
    required Profile? author,
    required List<Profile> involvedProfiles,
  }) => author != null || involvedProfiles.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final metaAvatar = context.tt.metadataAvatarSize;
    final author = this.author;
    final count = helperCount ?? involvedProfiles.length;
    final display = author == null
        ? _helpersOnly(count)
        : beaconInvolvedPeopleDisplay(
            author: author,
            helpOfferUsers: involvedProfiles,
            helpOfferCount: count,
          );
    if (display.visible.isEmpty) {
      return const SizedBox.shrink();
    }
    final child = OverlappingPeopleAvatars(
      profiles: display.visible,
      overflowCount: display.overflow,
      size: metaAvatar,
      starredProfileId: author?.id,
      selfUserId: currentUserId,
      showPresence: showPresence,
      semanticsLabel: l10n.facepileSemantics(
        display.visible.length,
        display.overflow,
      ),
    );

    if (onTap == null) return child;
    final radius = BorderRadius.circular(TenturaRadii.cardDense);
    return InkWell(
      onTap: onTap,
      borderRadius: radius,
      child: child,
    );
  }

  ({List<Profile> visible, int overflow}) _helpersOnly(int count) {
    final visible = involvedProfiles
        .take(kBeaconInvolvedPeopleMaxVisible)
        .toList();
    return (
      visible: visible,
      overflow: count > visible.length ? count - visible.length : 0,
    );
  }
}
