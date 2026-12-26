import 'dart:async';
import 'package:flutter/material.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/domain/capability/person_capability_cues.dart';
import 'package:tentura/domain/capability/projection_tier.dart';
import 'package:tentura/domain/capability/tag_projection.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/ui/model/person_action_policy.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';
import 'package:tentura/features/capability/ui/widget/capability_tag_chip.dart';
import 'package:tentura/ui/util/person_reach_presentation.dart';
import 'package:tentura/ui/util/ui_utils.dart';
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
import '../dialog/edit_capabilities_dialog.dart';
import 'mutual_friends_button.dart';
import 'profile_help_evidence.dart';
import 'profile_info_sheet.dart';
import 'profile_view_app_bar.dart' show confirmAndRemoveProfileFriend;
import 'seen_helping_with_strip.dart';

enum ProfileViewBodyPart { all, hero, relationship, supporting }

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
                  const _SeenHelpingWithSection(),
                ],
                if (showSupporting) ...[
                  if (other) ...[
                    _ProfileCapabilitySection(
                      profile: profile,
                      peopleTagsEnabled: peopleTagsEnabled,
                    ),
                    PersonNotesBlock(subject: UserNoteSubject(profile.id)),
                  ],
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
    PersonActionPolicy policy,
  ) {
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
      padding: EdgeInsets.only(top: context.tt.tightGap),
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
      padding: EdgeInsets.symmetric(
        horizontal: tt.iconTextGap,
        vertical: tt.cardPadding.vertical / 2,
      ),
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

class _ProfileCapabilitySection extends StatelessWidget {
  const _ProfileCapabilitySection({
    required this.profile,
    required this.peopleTagsEnabled,
  });

  final Profile profile;
  final bool peopleTagsEnabled;

  void _edit(BuildContext context, List<CapabilityWithSource> viewerVisible) {
    final cubit = context.read<ProfileViewCubit>();
    unawaited(
      EditCapabilitiesDialog.show(
        context,
        subjectId: profile.id,
        subjectName: profile.shownName,
        currentVisible: viewerVisible,
        onSaved: (slugs, automaticSlugs) => cubit.updateViewerVisible(
          slugs
              .map(
                (s) => CapabilityWithSource(
                  slug: s,
                  hasManualLabel: !automaticSlugs.contains(s),
                ),
              )
              .toList(),
        ),
      ).catchError((Object e) {
        if (context.mounted) {
          showSnackBar(context, text: e.toString(), isError: true, error: e);
        }
      }),
    );
  }

  void _explain(
    BuildContext context,
    L10n l10n,
    CapabilityTag tag,
    ProjectionTier tier,
  ) {
    final cubit = context.read<ProfileViewCubit>();
    unawaited(
      showProfileInfoSheet(
        context,
        title: tag.labelOf(l10n),
        lines: [
          _tierCopy(l10n, tier).sentence,
          l10n.profileHelpEvidencePrivacy,
        ],
        details: cubit.fetchTagExplanation(tag.slug),
        afterDetails: profileHelpEvidence(
          tag: tag,
          fetch: (cursor) => cubit.fetchTagEvidence(tag.slug, cursor),
        ),
        alwaysBottomSheet: true,
      ),
    );
  }

  static ({String label, String sentence}) _tierCopy(
    L10n l10n,
    ProjectionTier tier,
  ) => switch (tier) {
    ProjectionTier.ownOutcome => (
      label: l10n.profileHelpTierOwnOutcomeLabel,
      sentence: l10n.profileHelpTierOwnOutcomeSentence,
    ),
    ProjectionTier.networkOutcome => (
      label: l10n.profileHelpTierNetworkOutcomeLabel,
      sentence: l10n.profileHelpTierNetworkOutcomeSentence,
    ),
    ProjectionTier.ownRouting => (
      label: l10n.profileHelpTierOwnRoutingLabel,
      sentence: l10n.profileHelpTierOwnRoutingSentence,
    ),
    ProjectionTier.networkSeed => (
      label: l10n.profileHelpTierNetworkSeedLabel,
      sentence: l10n.profileHelpTierNetworkSeedSentence,
    ),
  };

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final tt = context.tt;
    final (viewerVisible, projections) = context
        .select<
          ProfileViewCubit,
          (List<CapabilityWithSource>, List<TagProjection>)
        >(
          (cubit) => (
            cubit.state.cues.viewerVisible,
            cubit.state.subjectiveTags,
          ),
        );
    final projectedSlugs = projections.map((row) => row.tagSlug).toSet();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (peopleTagsEnabled) ...[
          SizedBox(height: tt.rowGap),
          TenturaTechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: tt.rowGap,
              children: [
                Row(
                  spacing: tt.iconTextGap,
                  children: [
                    Expanded(
                      child: Text(
                        l10n.profilePrivateTagsTitle,
                        style: TenturaText.titleSmall(tt.text),
                      ),
                    ),
                    Flexible(
                      child: Text(
                        l10n.profilePrivateTagsHint,
                        textAlign: TextAlign.end,
                        style: TenturaText.meta(tt.textMuted),
                      ),
                    ),
                  ],
                ),
                PersonTagsBlock(
                  personId: profile.id,
                  showHeading: false,
                  showAutomatic: false,
                ),
                MutualTrustTagSuggestion(
                  personId: profile.id,
                  personName: profile.shownName,
                  isMutual: profile.isMutualFriend,
                  inline: true,
                ),
              ],
            ),
          ),
        ],
        if (profile.isFriend || projections.isNotEmpty) ...[
          SizedBox(height: tt.rowGap),
          TenturaTechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.profileCanHelpWith,
                        style: TenturaText.titleSmall(tt.text),
                      ),
                    ),
                    if (profile.isFriend)
                      TextButton(
                        onPressed: () => _edit(context, viewerVisible),
                        child: Text(l10n.profileEditLabels),
                      ),
                  ],
                ),
                if (projections.isNotEmpty ||
                    (profile.isFriend && viewerVisible.isNotEmpty)) ...[
                  SizedBox(height: tt.tightGap),
                  Wrap(
                    spacing: tt.tightGap,
                    runSpacing: tt.tightGap,
                    children: [
                      // Bucket by tier without disturbing the server's
                      // ordering of evidence within a tier.
                      for (final tier in ProjectionTier.values)
                        for (final row in projections)
                          if (CapabilityTag.fromSlug(row.tagSlug)
                              case final tag? when row.tier == tier)
                            CapabilityTagFilterChip(
                              tag: tag,
                              l10n: l10n,
                              theme: theme,
                              selected: false,
                              isAutomatic: true,
                              secondaryLabel: _tierCopy(l10n, tier).label,
                              onSelected: (_) =>
                                  _explain(context, l10n, tag, tier),
                            ),
                      if (profile.isFriend)
                        for (final c in viewerVisible)
                          if (CapabilityTag.fromSlug(c.slug) case final tag?
                              when !projectedSlugs.contains(c.slug))
                            CapabilityTagFilterChip(
                              tag: tag,
                              l10n: l10n,
                              theme: theme,
                              selected: true,
                              isAutomatic: !c.hasManualLabel,
                              readOnly: true,
                              onSelected: null,
                            ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _SeenHelpingWithSection extends StatelessWidget {
  const _SeenHelpingWithSection();

  @override
  Widget build(BuildContext context) {
    return BlocSelector<ProfileViewCubit, ProfileViewState, bool>(
      selector: (state) => state.subjectiveTags.isNotEmpty,
      builder: (context, showStrip) {
        if (!showStrip) return const SizedBox.shrink();
        return BlocSelector<
          ProfileViewCubit,
          ProfileViewState,
          List<TagProjection>
        >(
          selector: (state) => state.subjectiveTags,
          builder: (context, subjectiveTags) => Padding(
            padding: EdgeInsets.only(top: context.tt.rowGap),
            child: SeenHelpingWithStrip(projections: subjectiveTags),
          ),
        );
      },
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
    return Padding(
      padding: EdgeInsets.only(top: context.tt.sectionGap),
      child: TenturaMenuGroup(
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
      ),
    );
  }
}
