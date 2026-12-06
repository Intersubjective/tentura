import 'package:flutter/material.dart';

import 'package:tentura/design_system/components/tentura_avatar.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/widget/self_user_highlight.dart';

/// [TenturaAvatar] with self halo when [profile] is the signed-in user.
///
/// Sole owner of [ProfileCubit] coupling for avatar identity; call sites pass
/// [profile] and decoration flags only.
class SelfAwareAvatar extends StatelessWidget {
  const SelfAwareAvatar({
    required this.profile,
    super.key,
    this.sizeBucket = TenturaAvatarSize.medium,
    this.size,
    this.showAuthorStar = false,
    this.meritDebugChrome = false,
    this.isOnline = false,
    this.boxFit = BoxFit.cover,
    this.onTap,
  });

  const SelfAwareAvatar.big({
    required this.profile,
    super.key,
    this.showAuthorStar = false,
    this.meritDebugChrome = false,
    this.isOnline = false,
    this.boxFit = BoxFit.cover,
    this.onTap,
  }) : sizeBucket = TenturaAvatarSize.big,
       size = kTenturaAvatarBigSize;

  const SelfAwareAvatar.medium({
    required this.profile,
    super.key,
    this.size,
    this.showAuthorStar = false,
    this.meritDebugChrome = false,
    this.isOnline = false,
    this.boxFit = BoxFit.cover,
    this.onTap,
  }) : sizeBucket = TenturaAvatarSize.medium;

  const SelfAwareAvatar.small({
    required this.profile,
    super.key,
    this.size,
    this.showAuthorStar = false,
    this.meritDebugChrome = false,
    this.isOnline = false,
    this.boxFit = BoxFit.cover,
    this.onTap,
  }) : sizeBucket = TenturaAvatarSize.small;

  const SelfAwareAvatar.tiny({
    required this.profile,
    super.key,
    this.size,
    this.showAuthorStar = false,
    this.meritDebugChrome = false,
    this.isOnline = false,
    this.boxFit = BoxFit.cover,
    this.onTap,
  }) : sizeBucket = TenturaAvatarSize.tiny;

  final Profile profile;
  final TenturaAvatarSize sizeBucket;
  final double? size;
  final bool showAuthorStar;
  final bool meritDebugChrome;
  final bool isOnline;
  final BoxFit boxFit;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ProfileCubit, ProfileState>(
      buildWhen: (p, c) => p.profile.id != c.profile.id,
      builder: (context, state) {
        final isSelf = SelfUserHighlight.profileIsSelf(
          profile,
          state.profile.id,
        );
        return TenturaAvatar(
          profile: profile,
          sizeBucket: sizeBucket,
          size: size,
          showAuthorStar: showAuthorStar,
          isSelf: isSelf,
          meritDebugChrome: meritDebugChrome,
          isOnline: isOnline,
          boxFit: boxFit,
          onTap: onTap,
        );
      },
    );
  }
}
