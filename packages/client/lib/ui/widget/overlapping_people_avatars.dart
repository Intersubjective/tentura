import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// A face pile with optional author and live presence markers.
class OverlappingPeopleAvatars extends StatelessWidget {
  const OverlappingPeopleAvatars({
    required this.profiles,
    this.overflowCount = 0,
    this.sizeBucket = TenturaAvatarSize.small,
    this.size,
    this.overlap = 6,
    this.starredProfileId,
    this.selfUserId,
    this.semanticsLabel,
    this.showPresence = false,
    super.key,
  });

  final List<Profile> profiles;
  final int overflowCount;
  final TenturaAvatarSize sizeBucket;
  final double? size;
  final double overlap;
  final String? starredProfileId;
  final String? selfUserId;
  final String? semanticsLabel;
  final bool showPresence;

  @override
  Widget build(BuildContext context) {
    final presence = showPresence ? _presenceOf(context) : null;

    Widget pile([String? onlineLabel]) => TenturaAvatarStack(
      profiles: profiles,
      max: profiles.length,
      overflowCount: overflowCount,
      sizeBucket: sizeBucket,
      size: size,
      overlap: overlap,
      selfUserId: selfUserId,
      semanticsLabel: semanticsLabel,
      semanticsSuffix: onlineLabel,
      overlayBuilder: (avatarSize, width) {
        final step = avatarSize - overlap;
        final dotSize = avatarSize * _dotFraction;
        return [
          for (var i = 0; i < profiles.length; i++)
            if (profiles[i].id == starredProfileId)
              ProfileAuthorStarBadge(
                avatarSize: avatarSize,
                slotEnd: width - i * step - avatarSize,
              ),
          if (presence != null)
            for (var i = 0; i < profiles.length; i++)
              PositionedDirectional(
                start: i * step + avatarSize - dotSize,
                bottom: 0,
                child: _PresenceDotSlot(
                  userId: profiles[i].id,
                  size: dotSize,
                  presence: presence,
                ),
              ),
        ];
      },
    );

    if (presence == null) return pile();
    return BlocSelector<PresenceCubit, Map<String, UserPresenceStatus>, int>(
      bloc: presence,
      selector: (state) => onlineCount(state, profiles),
      builder: (context, online) => pile(
        online == 0 ? null : L10n.of(context)?.facepileOnlineCount(online),
      ),
    );
  }

  /// Same share of the face as the dot on a single [TenturaAvatar].
  static const _dotFraction = 0.28;

  /// How many of [profiles] [state] reports online.
  static int onlineCount(
    Map<String, UserPresenceStatus> state,
    Iterable<Profile> profiles,
  ) => profiles.where((p) => state[p.id] == UserPresenceStatus.online).length;

  static PresenceCubit? _presenceOf(BuildContext context) {
    try {
      return context.read<PresenceCubit>();
    } on ProviderNotFoundException {
      return null;
    }
  }
}

class _PresenceDotSlot extends StatelessWidget {
  const _PresenceDotSlot({
    required this.userId,
    required this.size,
    required this.presence,
  });

  final String userId;
  final double size;
  final PresenceCubit presence;

  @override
  Widget build(BuildContext context) =>
      BlocSelector<PresenceCubit, Map<String, UserPresenceStatus>, bool>(
        bloc: presence,
        selector: (state) => state[userId] == UserPresenceStatus.online,
        builder: (_, isOnline) =>
            isOnline ? TenturaPresenceDot(size: size) : const SizedBox.shrink(),
      );
}
