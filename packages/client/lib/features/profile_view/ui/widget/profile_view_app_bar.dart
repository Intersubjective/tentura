import 'dart:async';
import 'package:flutter/material.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/features/people_tags/ui/widget/add_to_tag_sheet.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/auto_leading_with_fallback.dart';
import 'package:tentura/ui/widget/profile_app_bar_title.dart';
import 'package:tentura/ui/widget/share_code_icon_button.dart';

import 'package:tentura/features/friends/ui/dialog/friend_removal_confirmation.dart';
import 'package:tentura/features/block/ui/sheet/block_user_sheet.dart';

import '../bloc/profile_view_cubit.dart';
import '../dialog/rename_contact_dialog.dart';

Future<void> confirmAndRemoveProfileFriend(
  BuildContext context,
  ProfileViewCubit cubit,
  String name,
) async {
  final confirmed = await showFriendRemovalConfirmation(context, name);
  if (confirmed != true || !context.mounted) return;
  try {
    await cubit.removeFriend();
  } catch (e) {
    if (context.mounted) {
      showSnackBar(context, isError: true, text: e.toString(), error: e);
    }
  }
}

@visibleForTesting
List<PopupMenuEntry<void>> profileViewPopupMenuEntries({
  required BuildContext context,
  required ProfileViewState state,
  required String viewerId,
  required L10n l10n,
  required ProfileViewCubit profileViewCubit,
  required ScreenCubit screenCubit,
  bool peopleTagsEnabled = kPeopleTagsEnabled,
}) {
  final profile = state.profile;
  return <PopupMenuEntry<void>>[
    if (profile.id != viewerId)
      PopupMenuItem<void>(
        onTap: () => unawaited(
          RenameContactDialog.show(
            context,
            profile: profile,
          ).then((changed) {
            if (changed ?? false) {
              unawaited(profileViewCubit.fetch());
            }
          }),
        ),
        child: Text(l10n.renameContactMenuItem),
      ),
    if (peopleTagsEnabled && profile.id != viewerId)
      PopupMenuItem<void>(
        onTap: () => unawaited(
          showAddToTagSheet(context, personId: profile.id),
        ),
        child: Text(l10n.peopleTagsAddToTag),
      ),
    if (profile.isFriend)
      PopupMenuItem<void>(
        onTap: () => unawaited(
          confirmAndRemoveProfileFriend(
            context,
            profileViewCubit,
            profile.shownName,
          ),
        ),
        child: Text(l10n.removeFromMyField),
      ),
    if (profile.id != viewerId)
      PopupMenuItem<void>(
        onTap: () => unawaited(
          showBlockUserSheet(context, profile),
        ),
        child: Text(l10n.blockUserMenuItem),
      ),
    PopupMenuItem<void>(
      onTap: () => screenCubit.showComplaint(profile.id),
      child: Text(l10n.buttonComplaint),
    ),
  ];
}

PreferredSizeWidget buildProfileViewAppBar(
  BuildContext context, {
  bool peopleTagsEnabled = kPeopleTagsEnabled,
}) {
  final l10n = L10n.of(context)!;
  final screenCubit = context.read<ScreenCubit>();
  final profileViewCubit = context.read<ProfileViewCubit>();

  return TenturaTopBar.of(
    context,
    leading: const AutoLeadingWithFallback(fallbackPath: kPathHome),
    title: BlocBuilder<ProfileViewCubit, ProfileViewState>(
      bloc: profileViewCubit,
      buildWhen: (previous, current) =>
          previous.profile != current.profile ||
          previous.blockedProfile != current.blockedProfile,
      builder: (context, state) => ProfileAppBarTitle(
        profile: state.blockedProfile ?? state.profile,
      ),
    ),
    actions: [
      BlocSelector<ProfileViewCubit, ProfileViewState, bool>(
        bloc: profileViewCubit,
        selector: (state) => state.isBlockedFallback,
        builder: (context, isBlockedFallback) {
          if (isBlockedFallback) {
            return const SizedBox.shrink();
          }
          return BlocSelector<
            ProfileViewCubit,
            ProfileViewState,
            (String, String)
          >(
            bloc: profileViewCubit,
            selector: (state) => (state.profile.id, state.profile.shownName),
            builder: (context, p) =>
                ShareCodeIconButton.id(p.$1, displayName: p.$2),
          );
        },
      ),
      BlocSelector<ProfileViewCubit, ProfileViewState, bool>(
        bloc: profileViewCubit,
        selector: (state) => state.isBlockedFallback,
        builder: (context, isBlockedFallback) {
          if (isBlockedFallback) {
            return const SizedBox.shrink();
          }
          return PopupMenuButton<void>(
            itemBuilder: (menuContext) => profileViewPopupMenuEntries(
              context: context,
              state: context.read<ProfileViewCubit>().state,
              viewerId: GetIt.I<ProfileCubit>().state.profile.id,
              l10n: l10n,
              profileViewCubit: profileViewCubit,
              screenCubit: screenCubit,
              peopleTagsEnabled: peopleTagsEnabled,
            ),
          );
        },
      ),
    ],
    progress: BlocSelector<ProfileViewCubit, ProfileViewState, bool>(
      bloc: profileViewCubit,
      selector: (state) => state.isLoading,
      builder: TenturaTopBar.loadingBar,
    ),
  );
}
