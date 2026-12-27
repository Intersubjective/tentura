import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile_view/data/repository/mutual_friends_repository.dart';
import 'package:tentura/features/profile_view/ui/widget/mutual_friends_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart' show showSnackBar;

/// Loads mutual trust for the profile and opens its full list when populated.
class MutualFriendsButton extends StatefulWidget {
  const MutualFriendsButton({required this.userId, super.key})
    : _onDemand = false;

  /// A compact action embedded in a notice or invitation, not a profile card.
  const MutualFriendsButton.onDemand({required this.userId, super.key})
    : _onDemand = true;

  final bool _onDemand;

  final String userId;

  @override
  State<MutualFriendsButton> createState() => _MutualFriendsButtonState();
}

class _MutualFriendsButtonState extends State<MutualFriendsButton> {
  static const _maxAvatars = 5;
  Future<List<Profile>?>? _profiles;

  // Model failure before the next build: a fast failure on Retry can
  // complete before FutureBuilder subscribes to the replacement future.
  Future<List<Profile>?> _fetch() async {
    try {
      return await GetIt.I<MutualFriendsRepository>().fetchMutualFriends(
        widget.userId,
      );
    } catch (error) {
      if (mounted && widget._onDemand) {
        showSnackBar(
          context,
          isError: true,
          text: L10n.of(context)!.errorGenericAction,
          detail: error.toString(),
        );
      }
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    if (!widget._onDemand) _profiles = _fetch();
  }

  @override
  void didUpdateWidget(covariant MutualFriendsButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId ||
        oldWidget._onDemand != widget._onDemand) {
      _profiles = widget._onDemand ? null : _fetch();
    }
  }

  void _reload() {
    final fetch = _fetch();
    setState(() {
      _profiles = fetch;
    });
  }

  @override
  Widget build(BuildContext context) =>
      widget._onDemand ? _loaded() : TenturaAnimatedHeight(child: _loaded());

  Widget _loaded() => FutureBuilder<List<Profile>?>(
    future: _profiles,
    builder: (context, snapshot) {
      final l10n = L10n.of(context)!;
      final tt = context.tt;
      final loading = snapshot.connectionState == ConnectionState.waiting;
      final profiles = snapshot.connectionState == ConnectionState.done
          ? snapshot.data
          : null;
      if (widget._onDemand) {
        final hasProfiles = profiles != null && profiles.isNotEmpty;
        return TenturaMenuTile(
          icon: Icons.people_outline,
          title: l10n.showMutualFriends,
          subtitle: profiles?.isEmpty == true ? l10n.noMutualFriends : null,
          opensPage: hasProfiles,
          onTap: hasProfiles
              ? () => showMutualFriendsSheet(context, profiles)
              : loading || profiles != null
              ? null
              : _reload,
          trailing: hasProfiles
              ? TenturaAvatarStack(profiles: profiles, max: _maxAvatars)
              : loading
              ? SizedBox.square(
                  dimension: tt.iconSize,
                  child: const TenturaCircularProgress(),
                )
              : null,
        );
      }
      if (loading) {
        return TenturaTechCard(
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.mutualFriendsTitle,
                      style: TenturaText.titleSmall(tt.text),
                    ),
                  ),
                  SizedBox(width: tt.iconTextGap),
                  SizedBox.square(
                    dimension: tt.iconSize,
                    child: const TenturaCircularProgress(),
                  ),
                ],
              ),
              // The room for the avatars.
              SizedBox(height: tt.rowGap + tt.avatarTinySize),
            ],
          ),
        );
      }
      if (profiles == null) {
        return TenturaNotice.card(
          title: l10n.mutualFriendsTitle,
          message: l10n.screenLoadErrorUnknownTitle,
          actionLabel: l10n.profileMutualTrustRetry,
          onAction: _reload,
        );
      }
      if (profiles.isEmpty) {
        return TenturaTechCard(
          child: Text(
            l10n.noMutualFriends,
            style: TenturaText.meta(tt.textMuted),
          ),
        );
      }
      return TenturaTechCard(
        onTap: () => showMutualFriendsSheet(context, profiles),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.mutualFriendsTitle,
                    style: TenturaText.titleSmall(tt.text),
                  ),
                ),
                SizedBox(width: tt.iconTextGap),
                TenturaCountBadge.neutral(count: profiles.length),
                SizedBox(width: tt.iconTextGap),
                Icon(Icons.chevron_right, size: tt.iconSize, color: tt.icon),
              ],
            ),
            SizedBox(height: tt.rowGap),
            Row(
              children: [
                TenturaAvatarStack(
                  profiles: profiles,
                  max: _maxAvatars,
                  sizeBucket: TenturaAvatarSize.tiny,
                ),
                SizedBox(width: tt.avatarTextGap),
                Expanded(
                  child: Text(
                    profiles
                        .take(_maxAvatars)
                        .map((profile) => profile.displayName)
                        .where((name) => name.isNotEmpty)
                        .join(', '),
                    style: TenturaText.meta(tt.textMuted),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
}
