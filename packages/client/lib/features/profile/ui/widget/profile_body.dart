import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/auth/ui/dialog/sign_out_dialog.dart';
import 'package:tentura/features/home/ui/widget/home_rail_layout.dart';
import 'package:tentura/features/home/ui/sheet/how_tentura_works_sheet.dart';
import 'package:tentura/domain/entity/availability.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/phantoms/ui/widget/add_person_entry.dart';
import 'package:tentura/features/phantoms/ui/widget/joiner_review_entry_scope.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/util/availability_line.dart';
import 'package:tentura/ui/widget/share_code_icon_button.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura_root/domain/enums.dart';

import '../bloc/profile_cubit.dart';
import '../sheet/availability_sheet.dart';
import 'profile_identity_header.dart';

TenturaTone _ownAvailabilityPrimaryTone(
  Availability availability,
  DateTime todayUtc,
) => switch (availability.effectiveOn(todayUtc)) {
  AvailabilityView.open => TenturaTone.neutral,
  AvailabilityView.limited => TenturaTone.info,
  AvailabilityView.paused => TenturaTone.warn,
};

/// Own-profile availability status and Change action (architecture §9.2).
class OwnProfileAvailabilityControl extends StatelessWidget {
  const OwnProfileAvailabilityControl({
    required this.profile,
    required this.todayUtc,
    this.onChange,
    super.key,
  });

  final Profile profile;
  final DateTime todayUtc;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final availability = profile.availability;
    final primaryLine = ownAvailabilityPrimaryLine(
      l10n,
      availability,
      todayUtc,
    );
    final secondaryLine = ownAvailabilitySecondaryLine(
      l10n,
      availability,
      todayUtc,
    );

    return TenturaTechCard(
      child: Row(
        crossAxisAlignment: secondaryLine == null
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.event_available_outlined,
            size: tt.iconSize,
            color: tt.icon,
          ),
          SizedBox(width: tt.iconTextGap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TenturaStatusText(
                  primaryLine,
                  tone: _ownAvailabilityPrimaryTone(availability, todayUtc),
                  maxLines: null,
                  softWrap: true,
                ),
                if (secondaryLine != null) ...[
                  SizedBox(height: tt.rowGap),
                  TenturaStatusText(
                    secondaryLine,
                    tone: TenturaTone.info,
                    maxLines: null,
                    softWrap: true,
                  ),
                ],
              ],
            ),
          ),
          TenturaTextAction(
            key: const Key('availability_change_action'),
            label: l10n.availabilityChangeAction,
            minInteractive: true,
            onPressed: onChange,
          ),
        ],
      ),
    );
  }
}

/// The own-profile sections, which can share a column or be laid out separately.
enum ProfileBodyPart { all, identity, hero, availability, menus }

class ProfileBody extends StatelessWidget {
  const ProfileBody({
    required this.profile,
    this.profileCubit,
    this.clock,
    this.identityKey,
    this.part = ProfileBodyPart.all,
    super.key,
  });

  final Profile profile;
  final ProfileCubit? profileCubit;
  final DateTime Function()? clock;
  final Key? identityKey;
  final ProfileBodyPart part;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final screenCubit = context.read<ScreenCubit>();
    final sectionTop = EdgeInsets.only(top: tt.sectionGap);
    final edit = FilledButton.tonal(
      onPressed: screenCubit.showProfileEditor,
      child: Text(l10n.profileOverflowEdit),
    );
    final desktop = HomeRailLayout.usesExtendedRail(context);
    final inlineEdit = !desktop && context.windowClass != WindowClass.compact;
    return SliverToBoxAdapter(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (part == ProfileBodyPart.all ||
              part == ProfileBodyPart.identity ||
              part == ProfileBodyPart.hero) ...[
            ProfileIdentityHeader(
              profile: profile,
              isSelf: true,
              showSelfRing: false,
              now: clock?.call(),
              identityKey: identityKey,
              actions: inlineEdit ? edit : null,
            ),
            if (profile.description.isEmpty) ...[
              SizedBox(height: tt.rowGap),
              Text(
                l10n.profileBioEmptyPrompt,
                style: TenturaText.bodySmall(tt.textMuted),
              ),
            ],
            if (desktop) ...[
              SizedBox(height: tt.rowGap),
              Wrap(
                spacing: tt.iconTextGap,
                runSpacing: tt.rowGap,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  edit,
                  ShareCodeIconButton.id(
                    profile.id,
                    displayName: profile.displayName,
                    showLabel: true,
                  ),
                  TenturaCommandButton(
                    label: l10n.personCreateEntry,
                    icon: const Icon(Icons.person_add),
                    onPressed: profile.id.isEmpty
                        ? null
                        : () => unawaited(
                            showAccountAddPerson(context, profile.id),
                          ),
                  ),
                ],
              ),
            ] else if (!inlineEdit) ...[
              SizedBox(height: tt.rowGap),
              Align(alignment: AlignmentDirectional.centerStart, child: edit),
            ],
          ],
          if (part == ProfileBodyPart.all ||
              part == ProfileBodyPart.identity ||
              part == ProfileBodyPart.availability) ...[
            if (JoinerReviewEntryScope.openReviewOf(context)
                case final openReview?)
              Padding(
                padding: sectionTop,
                child: TenturaTechCard(
                  padding: EdgeInsets.zero,
                  child: TenturaMenuTile(
                    key: const ValueKey('pending-joiner-review-entry'),
                    icon: Icons.person_search_outlined,
                    title: l10n.joinerReviewOpen,
                    onTap: openReview,
                  ),
                ),
              ),
            Padding(
              padding: sectionTop,
              child: BlocBuilder<ProfileCubit, ProfileState>(
                bloc: profileCubit ?? GetIt.I<ProfileCubit>(),
                builder: (context, state) {
                  final todayUtc = availabilityTodayUtc(clock);
                  return OwnProfileAvailabilityControl(
                    profile: state.profile,
                    todayUtc: todayUtc,
                    onChange: () => showAvailabilitySheet(
                      context,
                      profileCubit: profileCubit ?? GetIt.I<ProfileCubit>(),
                      clock: clock,
                    ),
                  );
                },
              ),
            ),
          ],
          if (part == ProfileBodyPart.all || part == ProfileBodyPart.menus) ...[
            Padding(
              padding: sectionTop,
              child: TenturaMenuGroup(
                title: l10n.profileSectionNetwork,
                children: [
                  TenturaMenuTile(
                    icon: Icons.people_outline,
                    title: l10n.profileMyPeople,
                    onTap: () =>
                        unawaited(GetIt.I<AppNavigator>().openMyPeople()),
                  ),
                  TenturaMenuTile(
                    icon: Icons.mail_outline,
                    title: l10n.invitationScreenTitle,
                    onTap: () =>
                        unawaited(GetIt.I<AppNavigator>().openInvitations()),
                  ),
                  TenturaMenuTile(
                    icon: Icons.device_hub_outlined,
                    title: l10n.showInviteGenealogy,
                    onTap: screenCubit.showInviteGenealogy,
                  ),
                  TenturaMenuTile(
                    icon: Icons.campaign_outlined,
                    title: l10n.showBeacons,
                    onTap: () => screenCubit.showBeaconsOf(profile.id),
                  ),
                  if (desktop)
                    TenturaMenuTile(
                      icon: Icons.leaderboard,
                      title: l10n.rating,
                      onTap: screenCubit.showRating,
                    ),
                  TenturaMenuTile(
                    icon: Icons.fact_check_outlined,
                    title: l10n.myFactsTitle,
                    onTap: screenCubit.showMyFacts,
                  ),
                ],
              ),
            ),
            Padding(
              padding: sectionTop,
              child: TenturaMenuGroup(
                title: l10n.settingsSectionApp,
                children: [
                  TenturaMenuTile(
                    icon: Icons.help_outline,
                    title: l10n.orientationReopen,
                    onTap: () => showHowTenturaWorksSheet(
                      context,
                      onOpenTab: (tab) =>
                          unawaited(GetIt.I<AppNavigator>().openHomeTab(tab)),
                    ),
                  ),
                  TenturaMenuTile(
                    icon: Icons.settings_outlined,
                    title: l10n.labelSettings,
                    onTap: screenCubit.showSettings,
                  ),
                ],
              ),
            ),
            if (desktop)
              Padding(
                padding: sectionTop,
                child: TenturaMenuGroup(
                  children: [
                    TenturaMenuTile(
                      icon: Icons.logout,
                      title: l10n.logout,
                      destructive: true,
                      onTap: () => unawaited(confirmAndSignOut(context)),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
