import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/person_visibility_state.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/calendar_day_display.dart';
import 'package:tentura_root/domain/enums.dart';

import '../../domain/entity/candidate_involvement.dart';
import '../../domain/entity/forward_candidate.dart';
import '../../domain/entity/forward_reach.dart';
import '../widget/lineage_forward_section.dart' show lineageReasonLabel;
import 'forward_reach_label.dart';

/// D19 host inventory — every `ForwardRecipientRow` must pass one explicitly.
enum ForwardRecipientRowHost {
  pickerStandard,
  pickerLineage,
  lineagePreview,
}

/// The caption under a recipient's name: a [status] in its [tone], then a
/// muted [detail]. Either may be missing, never both.
@immutable
class ForwardRecipientCaption {
  const ForwardRecipientCaption({
    this.status,
    this.tone = TenturaTone.neutral,
    this.detail,
    this.wrap = false,
  });

  final String? status;
  final TenturaTone tone;
  final String? detail;
  final bool wrap;

  String get text => [?status, ?detail].join(' · ');
}

/// Where [candidate] stands with the forwarded Request or Post, or null when
/// they have nothing to do with it yet.
ForwardRecipientCaption? forwardRecipientChainStatus(
  L10n l10n,
  ForwardCandidate candidate, {
  bool isPost = false,
}) => switch (candidate.involvement) {
  CandidateInvolvement.unseen => null,
  CandidateInvolvement.forwarded => ForwardRecipientCaption(
    status: l10n.forwardInChain,
    tone: TenturaTone.info,
    detail: switch (candidate.forwardedBy?.shownName ?? '') {
      '' => null,
      final name => l10n.forwardChainFrom(name),
    },
  ),
  CandidateInvolvement.forwardedByMe => ForwardRecipientCaption(
    status: l10n.forwardInChain,
    tone: TenturaTone.info,
    detail: candidate.isPlaceholder
        ? l10n.forwardChainFromYou
        : candidate.hasOnwardChild
        ? l10n.forwardChainFromYouForwardedOn
        : candidate.recipientReadAt != null
        ? l10n.forwardChainFromYouRead
        : l10n.forwardChainFromYouNotRead,
  ),
  CandidateInvolvement.watching => ForwardRecipientCaption(
    status: l10n.forwardWatching,
    tone: TenturaTone.info,
  ),
  CandidateInvolvement.helpOffered => ForwardRecipientCaption(
    status: l10n.forwardHelpOffered,
    tone: TenturaTone.good,
  ),
  CandidateInvolvement.withdrawn => ForwardRecipientCaption(
    status: l10n.forwardWithdrawn,
  ),
  CandidateInvolvement.offerDeclinedByAuthor => ForwardRecipientCaption(
    status: l10n.forwardOfferDeclinedByAuthor,
  ),
  CandidateInvolvement.declined => ForwardRecipientCaption(
    status: l10n.forwardDeclined,
  ),
  CandidateInvolvement.author => ForwardRecipientCaption(
    status: isPost ? l10n.forwardAuthorPost : l10n.forwardAuthor,
  ),
};

/// The avatar badge of [candidate]'s place in the chain; the caption says the
/// same in words.
({IconData icon, TenturaTone tone})? forwardRecipientBadge(
  ForwardCandidate candidate,
) => switch (candidate.involvement) {
  CandidateInvolvement.forwarded ||
  CandidateInvolvement.forwardedByMe ||
  CandidateInvolvement.watching => (
    icon: Icons.arrow_forward,
    tone: TenturaTone.info,
  ),
  CandidateInvolvement.helpOffered => (
    icon: Icons.favorite,
    tone: TenturaTone.good,
  ),
  CandidateInvolvement.withdrawn ||
  CandidateInvolvement.offerDeclinedByAuthor ||
  CandidateInvolvement.declined => (
    icon: Icons.remove,
    tone: TenturaTone.neutral,
  ),
  CandidateInvolvement.unseen || CandidateInvolvement.author => null,
};

/// Through whom the viewer knows [candidate]; null for the viewer's own and
/// distant connections, whose section already says so.
String? forwardRecipientThroughLabel(L10n l10n, ForwardCandidate candidate) {
  final reach = candidate.reach;
  return switch (reach?.kind) {
    ForwardReachKind.viaConnection when candidate.reachViaProfiles.isNotEmpty =>
      forwardReachVouchedLabel(l10n, candidate),
    ForwardReachKind.sharedRequest
        when reach!.sharedRequest?.title.isNotEmpty ?? false =>
      l10n.forwardReachSharedRequest(reach.sharedRequest!.title),
    _
        when !candidate.isBudPostMember &&
            personVisibilityStateOf(candidate.profile) ==
                PersonVisibilityState.sharedContext =>
      l10n.personReachSharedContext,
    _ => null,
  };
}

/// The first caption that applies: chain status, why the person cannot be
/// picked, unanswered Requests, through whom.
ForwardRecipientCaption? forwardRecipientCaption({
  required ForwardCandidate candidate,
  required ForwardRecipientRowHost host,
  required DateTime todayUtc,
  required L10n l10n,
  bool isPost = false,
}) {
  if (host == ForwardRecipientRowHost.lineagePreview) {
    return ForwardRecipientCaption(
      detail: lineageReasonLabel(
        l10n,
        candidate.lineageReasonCode ?? '',
        arg: candidate.lineageReasonArg,
      ),
    );
  }

  final chain = forwardRecipientChainStatus(l10n, candidate, isPost: isPost);
  if (chain != null) return chain;

  if (!candidate.isReachable) {
    final reason = switch (personVisibilityStateOf(candidate.profile)) {
      PersonVisibilityState.viewerOnly => l10n.personReachViewerOnly,
      PersonVisibilityState.subjectOnly => l10n.personReachSubjectOnly,
      PersonVisibilityState.neither => l10n.personReachNeither,
      PersonVisibilityState.mutual ||
      PersonVisibilityState.sharedContext => null,
    };
    if (reason != null) return ForwardRecipientCaption(detail: reason);
  }

  final availability = candidate.profile.availability;
  if (availability.effectiveOn(todayUtc) == AvailabilityView.paused) {
    return ForwardRecipientCaption(
      detail: l10n.forwardNotTakingUntil(
        formatFutureCalendarDayShortLabel(
          l10n,
          availability.resumeOn!,
          todayUtc,
        ),
      ),
    );
  }

  if (candidate.isPlaceholder) {
    return ForwardRecipientCaption(detail: l10n.constellationPhantomStatus);
  }

  final count = candidate.profile.unansweredRequestCount;
  if (count != null) {
    return ForwardRecipientCaption(
      detail: l10n.forwardUnansweredRequests(count),
      wrap: true,
    );
  }

  final through = forwardRecipientThroughLabel(l10n, candidate);
  return through == null ? null : ForwardRecipientCaption(detail: through);
}

bool forwardRecipientCheckboxEnabled({
  required ForwardCandidate candidate,
  required DateTime todayUtc,
  required bool isSelected,
}) => candidate.canForwardToOn(todayUtc) || isSelected;
