import 'dart:async';
import 'package:flutter/material.dart';

import 'package:tentura/app/di/phantom_actions.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/ui/model/person_action_policy.dart';
import 'package:tentura/ui/util/person_reach_presentation.dart';
import 'package:tentura/ui/widget/other_profile_availability_line.dart';
import 'package:tentura/ui/widget/tentura_info_hint_button.dart';
import 'package:tentura/ui/widget/trust_info_sheet.dart';
import 'package:tentura/ui/widget/trust_toggle_line.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import 'package:tentura/features/people_tags/ui/widget/person_tags_block.dart';
import 'package:tentura/features/people_tags/ui/widget/mutual_trust_tag_suggestion.dart';
import 'package:tentura/features/phantoms/domain/entity/person_note.dart';
import 'package:tentura/features/phantoms/ui/widget/person_notes_block.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile/ui/widget/profile_identity_header.dart';

import '../../domain/port/person_shared_context_port.dart';
import '../bloc/profile_view_cubit.dart';
import 'mutual_friends_button.dart';
import 'profile_info_sheet.dart';
import 'profile_view_app_bar.dart' show confirmAndRemoveProfileFriend;

/// [onlyForYou] follows the relationship in one column and leads the
/// supporting pane beside it.
enum ProfileViewBodyPart { all, hero, relationship, onlyForYou, supporting }

class ProfileViewBody extends StatelessWidget {
  const ProfileViewBody({
    this.showNetwork = true,
    this.part = ProfileViewBodyPart.all,
    this.identityKey,
    this.peopleTagsEnabled = kPeopleTagsEnabled,
    super.key,
  });

  final ProfileViewBodyPart part;

  /// Whether to include the Network menu when rendering supporting content.
  final bool showNetwork;
  final Key? identityKey;

  /// Shows the viewer's private tags on another person; off with the gate.
  final bool peopleTagsEnabled;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return BlocSelector<
      ProfileViewCubit,
      ProfileViewState,
      (Profile, List<PersonSharedContext>)
    >(
      selector: (state) => (state.profile, state.sharedContexts),
      builder: (context, selected) => SliverToBoxAdapter(
        child: BlocSelector<ProfileCubit, ProfileState, String>(
          selector: (s) => s.profile.id,
          builder: (context, myId) {
            final (profile, sharedContexts) = selected;
            final isSelf = profile.id.isNotEmpty && profile.id == myId;
            final todayUtc = availabilityTodayUtc();
            final policy = PersonActionPolicy.from(
              profile,
              isSelf: isSelf,
              isBlocked: false,
              todayUtc: todayUtc,
            );

            final other = !isSelf && profile.id.isNotEmpty;
            final inlineAction = context.windowClass != WindowClass.compact;
            final showHero =
                part == ProfileViewBodyPart.all ||
                part == ProfileViewBodyPart.hero;
            final showRelationship =
                part == ProfileViewBodyPart.all ||
                part == ProfileViewBodyPart.relationship;
            final showOnlyForYou =
                part == ProfileViewBodyPart.all ||
                part == ProfileViewBodyPart.onlyForYou;
            final showSupporting =
                part == ProfileViewBodyPart.all ||
                part == ProfileViewBodyPart.supporting;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showHero) ...[
                  ProfileIdentityHeader(
                    profile: profile,
                    isSelf: isSelf,
                    showSelfRing: false,
                    identityKey: identityKey,
                    availability: other
                        ? OtherProfileAvailabilityLine(
                            profile: profile,
                            todayUtc: todayUtc,
                            padding: EdgeInsets.only(top: context.tt.tightGap),
                          )
                        : null,
                    actions:
                        other && policy.canDirectSendRequest && inlineAction
                        ? _buildProfileRequestAction(
                            context,
                            l10n,
                            profile.id,
                            policy,
                            topGap: 0,
                          )
                        : null,
                  ),
                  if (other && policy.canDirectSendRequest && !inlineAction)
                    _buildProfileRequestAction(
                      context,
                      l10n,
                      profile.id,
                      policy,
                    ),
                ],
                if (showRelationship) ...[
                  if (other) ...[
                    _ProfileTrustRelationLine(
                      // Request actions can move around this stateful card.
                      key: ValueKey(profile.id),
                      profile: profile,
                      showConnectionDetails: peopleTagsEnabled,
                      reach: _ProfileVisibilitySection(
                        l10n: l10n,
                        profile: profile,
                        policy: policy,
                        sharedContexts: sharedContexts,
                      ),
                    ),
                    if (!policy.canDirectSendRequest)
                      _buildProfileRequestAction(
                        context,
                        l10n,
                        profile.id,
                        policy,
                      ),
                  ],
                ],
                if (showOnlyForYou &&
                    other &&
                    (peopleTagsEnabled || personNotesAvailable()))
                  _OnlyForYouSection(
                    profile: profile,
                    showTags: peopleTagsEnabled,
                    separated: part == ProfileViewBodyPart.all,
                  ),
                if (showSupporting) ...[
                  if (part == ProfileViewBodyPart.supporting &&
                      profile.id.isNotEmpty)
                    MutualFriendsButton(userId: profile.id),
                  if (showNetwork && profile.id.isNotEmpty)
                    ProfileViewNetworkGroup(profile: profile),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  /// The single entry to the person-forward picker, driven by profile policy.
  Widget _buildProfileRequestAction(
    BuildContext context,
    L10n l10n,
    String personId,
    PersonActionPolicy policy, {
    double? topGap,
  }) {
    void openRequestPicker() =>
        context.read<ScreenCubit>().showForwardToPerson(personId);

    final Widget child;
    if (policy.canDirectSendRequest) {
      child = FilledButton.icon(
        onPressed: openRequestPicker,
        icon: const Icon(Icons.send_outlined),
        label: Text(l10n.profileSendRequestTo),
      );
    } else if (policy.showRequestOptions) {
      child = FilledButton.tonalIcon(
        onPressed: openRequestPicker,
        icon: const Icon(Icons.alt_route_outlined),
        label: Text(l10n.profileRequestOptions),
      );
    } else if (policy.showSubjectCantSeeViewerReason) {
      child = Text(
        l10n.profileRequestUnavailable,
        style: TenturaText.bodySmall(context.tt.textMuted),
      );
    } else {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: EdgeInsets.only(top: topGap ?? context.tt.rowGap),
      child: child,
    );
  }
}

/// The trust vote and reach facts for this relationship, on one surface.
class _ProfileTrustRelationLine extends StatefulWidget {
  const _ProfileTrustRelationLine({
    required this.profile,
    required this.showConnectionDetails,
    required this.reach,
    super.key,
  });

  final Profile profile;
  final bool showConnectionDetails;
  final Widget reach;

  @override
  State<_ProfileTrustRelationLine> createState() =>
      _ProfileTrustRelationState();
}

class _ProfileTrustRelationState extends State<_ProfileTrustRelationLine> {
  PersonAutoFacts? _auto;

  @override
  void initState() {
    super.initState();
    _updateFacts();
  }

  @override
  void didUpdateWidget(_ProfileTrustRelationLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateFacts();
  }

  void _updateFacts() {
    if (!widget.showConnectionDetails) {
      _auto = null;
      return;
    }
    _auto ??= PersonAutoFacts(widget.profile.id);
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    final cubit = context.read<ProfileViewCubit>();
    final (pending, preferLiveTrust) = context
        .select<ProfileViewCubit, (bool, bool)>(
          (cubit) =>
              (cubit.state.trustWritePending, cubit.state.preferLiveTrust),
        );
    final tt = context.tt;
    return TenturaTechCard(
      // Standard insets wrap the RU trust label at 375 beside the switch.
      padding: context.windowClass == WindowClass.compact
          ? tt.cardPadding.copyWith(left: tt.iconTextGap, right: tt.iconTextGap)
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TrustToggleLine(
            trusts: profile.viewerExplicitlyTrustsSubject,
            useRowTitle: true,
            onTextTap: () => showTrustInfoSheet(context),
            onChanged: pending
                ? null
                : (on) => on
                      ? unawaited(cubit.addFriend())
                      : unawaited(
                          confirmAndRemoveProfileFriend(
                            context,
                            cubit,
                            profile.shownName,
                          ),
                        ),
          ),
          widget.reach,
          if (_auto case final auto?)
            PersonAutoTagsRow.forFacts(
              auto,
              trust: preferLiveTrust
                  ? (
                      viewerTrusts: profile.viewerExplicitlyTrustsSubject,
                      trustsViewer: profile.subjectExplicitlyTrustsViewer,
                    )
                  : null,
            ),
        ],
      ),
    );
  }
}

/// Whether the viewer and this person can reach each other, with reasons behind ⓘ.
class _ProfileVisibilitySection extends StatelessWidget {
  const _ProfileVisibilitySection({
    required this.l10n,
    required this.profile,
    required this.policy,
    required this.sharedContexts,
  });

  final L10n l10n;
  final Profile profile;
  final PersonActionPolicy policy;
  final List<PersonSharedContext> sharedContexts;

  List<String> _reasons() {
    final name = profile.shownName;
    return [
      ...switch (policy.visibilityState) {
        PersonVisibilityState.mutual =>
          profile.isMutualFriend ||
                  (policy.viewerExplicitlyTrustsSubject &&
                      policy.subjectExplicitlyTrustsViewer)
              ? [l10n.profileReachReasonMutualTrust]
              : [l10n.profileReachReasonMeritRank],
        PersonVisibilityState.sharedContext => [
          l10n.profileVisibilitySharedContextNote,
        ],
        PersonVisibilityState.viewerOnly => [
          l10n.profileVisibilityYouCanSee(name),
          l10n.profileVisibilityCantSeeYou(name),
          l10n.profileReachClosedHint,
        ],
        PersonVisibilityState.subjectOnly => [
          l10n.profileVisibilityTheyCanSeeYou(name),
          l10n.profileVisibilityYouDontSeeThem(name),
          l10n.profileReachClosedHint,
        ],
        PersonVisibilityState.neither => [l10n.profileReachClosedHint],
      },
      if (policy.subjectExplicitlyTrustsViewer &&
          !policy.viewerExplicitlyTrustsSubject)
        l10n.trustSentenceOneWayIn,
      l10n.profileReachTrustNote,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final reach = policy.visibilityState;
    return ProfileFactRow(
      compactLeading: true,
      icon: reach.reachIcon,
      text: reach.reachText(
        l10n,
        sharedRequestTitle: sharedContexts.firstOrNull?.title,
      ),
      trailing: TenturaInfoHintButton.action(
        label: l10n.profileReachInfoTitle,
        onPressed: () => showProfileInfoSheet(
          context,
          title: l10n.profileReachInfoTitle,
          lines: _reasons(),
        ),
      ),
    );
  }
}

/// What the viewer keeps about this person: own tags and a note, on one card.
class _OnlyForYouSection extends StatelessWidget {
  const _OnlyForYouSection({
    required this.profile,
    required this.showTags,
    required this.separated,
  });

  final Profile profile;
  final bool showTags;

  /// Adds the section gap when the parts of the page share one column.
  final bool separated;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    return Padding(
      padding: EdgeInsets.only(top: separated ? tt.sectionGap : 0),
      child: TenturaTechCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              spacing: tt.iconTextGap,
              children: [
                Icon(Icons.lock_outline, size: tt.iconSize, color: tt.icon),
                Expanded(
                  child: Semantics(
                    container: true,
                    header: true,
                    child: Text(
                      l10n.profileOnlyForYouTitle,
                      style: TenturaText.titleSmall(tt.text),
                    ),
                  ),
                ),
              ],
            ),
            if (showTags) ...[
              SizedBox(height: tt.rowGap),
              Text(
                l10n.profilePrivateTagsTitle,
                style: TenturaText.meta(tt.textMuted),
              ),
              PersonTagsBlock(
                personId: profile.id,
                showHeading: false,
                showAutomatic: false,
                appearance: PersonTagChipAppearance.field,
              ),
              TenturaAnimatedHeight(
                child: MutualTrustTagSuggestion(
                  personId: profile.id,
                  personName: profile.shownName,
                  isMutual: profile.isMutualFriend,
                  inline: true,
                ),
              ),
            ],
            PersonNotesBlock(subject: UserNoteSubject(profile.id)),
          ],
        ),
      ),
    );
  }
}

/// The other profile's navigation: invite tree, shared Requests and mutual
/// trust.
class ProfileViewNetworkGroup extends StatelessWidget {
  const ProfileViewNetworkGroup({required this.profile, super.key});

  final Profile profile;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final screenCubit = context.read<ScreenCubit>();
    // The group title brings the section gap.
    return TenturaMenuGroup.section(
      title: l10n.profileSectionNetwork,
      children: [
        TenturaMenuTile(
          icon: Icons.device_hub_outlined,
          title: l10n.showInviteGenealogy,
          onTap: () => screenCubit.showInviteGenealogyWith(profile.id),
        ),
        TenturaMenuTile(
          icon: Icons.campaign_outlined,
          title: l10n.showBeaconsInvolvedIn,
          onTap: () => screenCubit.showInvolvedBeaconsOf(profile.id),
        ),
      ],
    );
  }
}
