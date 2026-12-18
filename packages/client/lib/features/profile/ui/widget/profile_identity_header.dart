import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/profile_presence_line.dart';
import 'package:tentura/ui/widget/show_more_text.dart';
import 'package:tentura/ui/widget/tentura_fullscreen_image_viewer.dart';
import 'package:tentura/ui/widget/tentura_selection_area.dart';
import 'package:tentura/ui/widget/url_link_annotations.dart';

import 'profile_member_since_line.dart';

/// The shared profile hero, evolved from ProfileViewBody's avatar section.
/// Unlike TenturaPageTitle, it pairs a profile avatar with identity metadata.
class ProfileIdentityHeader extends StatelessWidget {
  const ProfileIdentityHeader({
    required this.profile,
    required this.isSelf,
    required this.showSelfRing,
    this.identityKey,
    this.availability,
    this.actions,
    this.now,
    super.key,
  });

  final Profile profile;
  final bool isSelf;
  final bool showSelfRing;
  final Key? identityKey;
  final Widget? availability;
  final Widget? actions;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final presence = profilePresenceDisplayLine(
      l10n: l10n,
      locale: Localizations.localeOf(context),
      status: profile.presenceStatus,
      lastSeenAt: profile.presenceLastSeenAt,
      now: now,
    );
    final name = profile.shownName;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          key: identityKey,
          children: [
            TenturaAvatar.big(
              profile: profile,
              isSelf: isSelf,
              showSelfRing: showSelfRing,
              onTap: profile.hasAvatar
                  ? () => openProfileAvatarFullscreen(context, profile)
                  : null,
            ),
            SizedBox(width: tt.sectionGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name.isEmpty ? l10n.noName : name,
                    style: TenturaText.detailTitle(context),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  ProfileMemberSinceLine(
                    profile: profile,
                    now: now,
                    presence: presence,
                  ),
                  ?availability,
                  if (actions case final actions?) ...[
                    SizedBox(height: tt.rowGap),
                    actions,
                  ],
                ],
              ),
            ),
          ],
        ),
        if (profile.description.isNotEmpty) ...[
          SizedBox(height: tt.rowGap),
          TenturaSelectionArea(
            child: ShowMoreText(
              profile.description,
              style: TenturaText.body(tt.text),
              colorClickableText: Theme.of(context).colorScheme.primary,
              annotations: buildUrlAnnotations(linkColor: tt.info),
            ),
          ),
        ],
      ],
    );
  }
}
