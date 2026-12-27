import 'dart:math';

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
/// A name never breaks inside a word: it steps down to the section title size,
/// then moves below the avatar.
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

  /// Line breaks are allowed at spaces and after hyphens.
  static double _longestWordWidth(
    BuildContext context,
    String name,
    TextStyle style,
  ) => name
      .split(RegExp(r'\s+|(?<=-)'))
      .fold(
        0,
        (width, word) =>
            max(width, TenturaTopBarControl.textWidth(context, word, style)),
      );

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _build);

  Widget _build(BuildContext context, BoxConstraints constraints) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final presence = profilePresenceDisplayLine(
      l10n: l10n,
      locale: Localizations.localeOf(context),
      status: profile.presenceStatus,
      lastSeenAt: profile.presenceLastSeenAt,
      now: now,
    );
    final name = profile.shownName.isEmpty ? l10n.noName : profile.shownName;
    final compact = context.windowClass == WindowClass.compact;
    final avatarSize = compact ? tt.thumbnailSize : tt.avatarBigSize;
    final gap = compact ? tt.avatarTextGap : tt.sectionGap;
    final besideAvatar = constraints.maxWidth - avatarSize - gap;
    final detailTitle = TenturaText.detailTitle(context);
    final sectionTitle = TenturaText.sectionTitle(tt.text);
    final nameStyle =
        _longestWordWidth(context, name, detailTitle) <= besideAvatar
        ? detailTitle
        : sectionTitle;
    final stacked =
        nameStyle == sectionTitle &&
        _longestWordWidth(context, name, sectionTitle) > besideAvatar;
    final avatar = TenturaAvatar(
      sizeBucket: TenturaAvatarSize.big,
      size: avatarSize,
      profile: profile,
      isSelf: isSelf,
      showSelfRing: showSelfRing,
      onTap: profile.hasAvatar
          ? () => openProfileAvatarFullscreen(context, profile)
          : null,
    );
    final identity = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          name,
          style: nameStyle,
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
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (stacked)
          Column(
            key: identityKey,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              avatar,
              SizedBox(height: tt.rowGap),
              identity,
            ],
          )
        else
          Row(
            key: identityKey,
            children: [
              avatar,
              SizedBox(width: gap),
              Expanded(child: identity),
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
