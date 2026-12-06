import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/design_system/components/tentura_avatar.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';

/// [SelfAwareAvatar] with a live online indicator from [PresenceCubit].
class PresenceAvatar extends StatelessWidget {
  const PresenceAvatar({
    required this.profile,
    required this.userId,
    super.key,
    this.sizeBucket = TenturaAvatarSize.medium,
    this.size,
    this.showAuthorStar = false,
    this.boxFit = BoxFit.cover,
    this.onTap,
  });

  const PresenceAvatar.small({
    required this.profile,
    required this.userId,
    super.key,
    this.size,
    this.showAuthorStar = false,
    this.boxFit = BoxFit.cover,
    this.onTap,
  }) : sizeBucket = TenturaAvatarSize.small;

  const PresenceAvatar.medium({
    required this.profile,
    required this.userId,
    super.key,
    this.size,
    this.showAuthorStar = false,
    this.boxFit = BoxFit.cover,
    this.onTap,
  }) : sizeBucket = TenturaAvatarSize.medium;

  final Profile profile;
  final String userId;
  final TenturaAvatarSize sizeBucket;
  final double? size;
  final bool showAuthorStar;
  final BoxFit boxFit;

  /// Opens the person's profile; the avatar is then a named button (#416).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isOnline = context.select<PresenceCubit, bool>(
      (cubit) => cubit.state[userId] == UserPresenceStatus.online,
    );
    return SelfAwareAvatar(
      profile: profile,
      sizeBucket: sizeBucket,
      size: size,
      showAuthorStar: showAuthorStar,
      boxFit: boxFit,
      isOnline: isOnline,
      onTap: onTap,
    );
  }
}
