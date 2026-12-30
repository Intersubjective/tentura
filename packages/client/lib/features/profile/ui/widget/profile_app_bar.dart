import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/auth/ui/dialog/sign_out_dialog.dart';
import 'package:tentura/features/friends/ui/bloc/friends_cubit.dart';
import 'package:tentura/features/phantoms/ui/widget/add_person_entry.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/profile_app_bar_title.dart';
import 'package:tentura/ui/widget/share_code_icon_button.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';

PreferredSizeWidget buildProfileAppBar(
  BuildContext context, {
  required Profile profile,
  bool showTitle = false,
}) {
  final l10n = L10n.of(context)!;

  return TenturaTopBar.of(
    context,
    key: Key('ProfileAppBar:${profile.id}'),
    tone: TenturaTopBarTone.primary,
    title: showTitle
        ? ProfileAppBarTitle(profile: profile)
        : const SizedBox.shrink(),
    actions: [
      ShareCodeIconButton.id(
        profile.id,
        displayName: profile.displayName,
      ),
      TenturaTopBarControl(
        label: l10n.personCreateEntry,
        tooltip: l10n.personCreateEntry,
        icon: Icons.person_add,
        collapsed: true,
        onPressed: profile.id.isEmpty
            ? null
            : () => unawaited(
                showNonMapAddPerson(
                  context,
                  accountId: profile.id,
                  friendNames: () =>
                      GetIt.I<FriendsCubit>().state.friends.values.map(
                        (friend) => friend.shownName,
                      ),
                ),
              ),
      ),
      Builder(
        builder: (anchor) => IconButton(
          icon: const Icon(Icons.more_vert),
          tooltip: MaterialLocalizations.of(context).showMenuTooltip,
          padding: EdgeInsets.zero,
          onPressed: () async {
            final selected = await showAnchoredPopupMenu<String>(
              anchorContext: anchor,
              sheetTitle: l10n.beaconHudOverflowMore,
              items: [
                PopupMenuItem<String>(
                  value: 'rating',
                  child: TenturaMenuItemLabel(
                    icon: Icons.leaderboard,
                    label: l10n.rating,
                  ),
                ),
                PopupMenuItem<String>(
                  value: 'logout',
                  child: TenturaMenuItemLabel(
                    icon: Icons.logout,
                    label: l10n.logout,
                  ),
                ),
              ],
            );
            if (selected == null) return;
            if (!context.mounted) return;
            switch (selected) {
              case 'rating':
                context.read<ScreenCubit>().showRating();
              case 'logout':
                unawaited(confirmAndSignOut(context));
            }
          },
        ),
      ),
    ],
  );
}
