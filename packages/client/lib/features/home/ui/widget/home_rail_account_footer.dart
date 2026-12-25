import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'account_menu.dart';
import 'account_nav_bar_avatar.dart';
import 'own_paused_chip.dart';

/// The account at the foot of Home's [NavigationRail] ([NavigationRail.trailing]).
///
/// Laid out like a destination so it reads as part of the rail: a hairline
/// sets it apart from the destinations, the avatar sits in the same 56×32
/// indicator slot as their icons (filled while the profile is open), and the
/// label follows the rail's label metrics — the person's name beside the
/// avatar on an extended rail, «Профиль» under it on a collapsed one.
/// On short rails a tap opens Me directly. Long-press and secondary click
/// open the account menu.
class HomeRailAccountFooter extends StatelessWidget {
  const HomeRailAccountFooter({
    required this.extended,
    required this.selected,
    required this.onPressed,
    required this.tapOpensProfile,
    super.key,
  });

  static const footerKey = Key('home-rail-account');

  final bool extended;
  final bool selected;

  final bool tapOpensProfile;

  /// Opens the Me tab.
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final hasAccount =
        GetIt.I.isRegistered<ProfileCubit>() &&
        GetIt.I.isRegistered<AuthCubit>();
    if (!hasAccount) {
      return _RailAccountBody(
        extended: extended,
        selected: selected,
        name: '',
        hasAccount: false,
        tapOpensProfile: true,
        onActivate: onPressed,
      );
    }
    return BlocSelector<ProfileCubit, ProfileState, Profile>(
      bloc: GetIt.I<ProfileCubit>(),
      selector: (state) => state.profile,
      builder: (context, profile) => _RailAccountBody(
        extended: extended,
        selected: selected,
        name: profile.shownName.trim(),
        hasAccount: true,
        tapOpensProfile: tapOpensProfile,
        onActivate: onPressed,
      ),
    );
  }
}

class _RailAccountBody extends StatelessWidget {
  const _RailAccountBody({
    required this.extended,
    required this.selected,
    required this.name,
    required this.hasAccount,
    required this.tapOpensProfile,
    required this.onActivate,
  });

  final bool extended;
  final bool selected;
  final String name;
  final bool hasAccount;
  final bool tapOpensProfile;
  final VoidCallback onActivate;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;

    Widget visual({VoidCallback? openMenu, bool menuOpen = false}) {
      final useMenu = openMenu != null && !tapOpensProfile;
      return _RailAccountVisual(
        extended: extended,
        selected: selected,
        name: name,
        footerKey: HomeRailAccountFooter.footerKey,
        semanticsLabel: name.isEmpty ? l10n.profile : '${l10n.profile}, $name',
        semanticsHint: useMenu ? l10n.semanticsAccountMenuHint : null,
        menuOpen: useMenu ? menuOpen : null,
        onActivate: useMenu ? openMenu : onActivate,
        onOpenMenu: openMenu,
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasAccount)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: tt.cardGap),
            child: OwnPausedChip(iconOnly: !extended),
          ),
        SizedBox(
          width: extended ? tt.extendedRailWidth : tt.railWidth,
          child: Divider(
            height: tt.cardGap * 2,
            indent: tt.cardGap,
            endIndent: tt.cardGap,
          ),
        ),
        if (hasAccount)
          TenturaMenuAnchor(
            style: MenuStyle(
              surfaceTintColor: const WidgetStatePropertyAll(
                Colors.transparent,
              ),
              shape: WidgetStatePropertyAll(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(context.tt.cardRadius),
                ),
              ),
            ),
            menuChildren: buildAccountMenuChildren(context),
            builder: (context, controller, _) => visual(
              menuOpen: controller.isOpen,
              openMenu: () {
                if (controller.isOpen) {
                  controller.close();
                } else {
                  controller.open();
                }
              },
            ),
          )
        else
          visual(),
      ],
    );
  }
}

/// Shared chrome: indicator slot, label, semantics, hit targets.
class _RailAccountVisual extends StatelessWidget {
  const _RailAccountVisual({
    required this.extended,
    required this.selected,
    required this.name,
    required this.footerKey,
    required this.semanticsLabel,
    required this.onActivate,
    this.semanticsHint,
    this.menuOpen,
    this.onOpenMenu,
  });

  final bool extended;
  final bool selected;
  final String name;
  final Key footerKey;
  final String semanticsLabel;
  final String? semanticsHint;
  final bool? menuOpen;
  final VoidCallback? onOpenMenu;
  final VoidCallback onActivate;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final theme = Theme.of(context);
    final railTheme = NavigationRailTheme.of(context);
    final labelStyle = selected
        ? railTheme.selectedLabelTextStyle
        : railTheme.unselectedLabelTextStyle;

    final avatar = AccountNavBarAvatar(selected: selected);
    final indicator = Container(
      width: tt.navIndicatorSize.width,
      height: tt.navIndicatorSize.height,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        color: selected
            ? railTheme.indicatorColor ?? theme.colorScheme.secondaryContainer
            : Colors.transparent,
      ),
      child: avatar,
    );

    final label = extended && name.isNotEmpty ? name : l10n.profile;

    final Widget body = extended
        ? SizedBox(
            width: tt.extendedRailWidth,
            height: kMinInteractiveDimension + tt.tightGap,
            child: Row(
              children: [
                SizedBox(
                  width: tt.railWidth,
                  child: Center(child: indicator),
                ),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: labelStyle,
                  ),
                ),
                SizedBox(width: tt.screenHPadding),
              ],
            ),
          )
        : Padding(
            padding: EdgeInsets.symmetric(vertical: tt.tightGap),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                indicator,
                SizedBox(height: tt.tightGap),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: labelStyle,
                ),
              ],
            ),
          );

    return Semantics(
      container: true,
      button: true,
      selected: selected,
      expanded: menuOpen,
      label: semanticsLabel,
      hint: semanticsHint,
      child: Tooltip(
        message: name.isEmpty ? l10n.profile : name,
        excludeFromSemantics: true,
        child: InkWell(
          key: footerKey,
          onTap: onActivate,
          onLongPress: onOpenMenu ?? onActivate,
          onSecondaryTap: onOpenMenu ?? onActivate,
          customBorder: const StadiumBorder(),
          child: ExcludeSemantics(child: body),
        ),
      ),
    );
  }
}
