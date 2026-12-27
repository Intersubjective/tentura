import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/auth/ui/dialog/sign_out_dialog.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';

/// The panel of the account menu, the same at the rail's foot and in the top
/// bar.
MenuStyle accountMenuStyle(BuildContext context) => MenuStyle(
  surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
  shape: WidgetStatePropertyAll(
    RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(context.tt.cardRadius),
    ),
  ),
  minimumSize: const WidgetStatePropertyAll(
    Size(TenturaSpacing.menuMinWidth, 0),
  ),
  maximumSize: const WidgetStatePropertyAll(
    Size(TenturaSpacing.menuMaxWidth, double.infinity),
  ),
);

/// Items for the unified account menu (#1079): profile, settings, sign out.
/// The avatar stands in the icon column, so all the texts share one edge.
List<Widget> buildAccountMenuChildren(BuildContext context) {
  final l10n = L10n.of(context)!;
  final tt = context.tt;
  final profile = GetIt.I<ProfileCubit>().state.profile;
  final style = ButtonStyle(
    padding: WidgetStatePropertyAll(
      EdgeInsets.symmetric(
        horizontal: TenturaSpacing.cardPadding,
        vertical: tt.iconTextGap,
      ),
    ),
    minimumSize: const WidgetStatePropertyAll(
      Size(0, kMinInteractiveDimension),
    ),
  );

  void closeMenu() => MenuController.maybeOf(context)?.close();

  return [
    MenuItemButton(
      style: style,
      onPressed: () {
        closeMenu();
        unawaited(GetIt.I<AppNavigator>().openMyProfile());
      },
      child: Row(
        children: [
          SelfAwareAvatar.small(profile: profile),
          SizedBox(width: tt.avatarTextGap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  profile.shownNameOr(l10n.profile),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(
                  l10n.accountMenuViewProfile,
                  style: TenturaText.bodySmall(tt.textMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
    MenuItemButton(
      style: style,
      onPressed: () {
        closeMenu();
        GetIt.I<ScreenCubit>().showSettings();
      },
      child: TenturaMenuItemLabel(
        icon: Icons.settings_outlined,
        label: l10n.labelSettings,
      ),
    ),
    const PopupMenuDivider(),
    MenuItemButton(
      style: style,
      onPressed: () async {
        closeMenu();
        await confirmAndSignOut(context);
      },
      child: TenturaMenuItemLabel(
        icon: Icons.logout,
        label: l10n.logout,
        destructive: true,
      ),
    ),
  ];
}
