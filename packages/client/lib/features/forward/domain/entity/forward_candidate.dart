import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:tentura/domain/entity/person_visibility_state.dart'
    as visibility;
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/util/availability_presets.dart';

import '../forward_draft_policy.dart';
import 'candidate_involvement.dart';
import 'forward_reach.dart';
import 'lineage_suggestion_group.dart';

part 'forward_candidate.freezed.dart';

/// How the viewer marked their own person who has no account.
typedef ForwardPlaceholder = ({String? emoji, String? avatarObjectKey});

@freezed
abstract class ForwardCandidate with _$ForwardCandidate {
  const factory ForwardCandidate({
    required Profile profile,
    @Default(CandidateInvolvement.unseen) CandidateInvolvement involvement,
    String? myForwardNote,
    String? forwardEdgeId,
    @Default([]) List<String> topCapabilities,
    DateTime? recipientReadAt,
    @Default(false) bool hasOnwardChild,
    @Default(false) bool recipientDeclined,

    /// Who else forwarded the Request to this person; null until the forward
    /// graph is loaded, or when the viewer may not know.
    Profile? forwardedBy,
    @Default(false) bool recipientHasActiveHelpOffer,
    LineageSuggestionGroup? lineageGroup,
    String? lineageReasonCode,
    String? lineageReasonArg,
    @Default(false) bool lineageAutoSelect,

    /// A member of the Post being budded: invitable whatever the viewer's
    /// visibility or MeritRank of them (the server already vetted the list).
    @Default(false) bool isBudPostMember,
    DateTime? mutualSince,
    ForwardReach? reach,

    /// Set for the viewer's own person without an account (a phantom): they
    /// get a link through the viewer instead of a forward.
    ForwardPlaceholder? placeholder,
  }) = _ForwardCandidate;

  const ForwardCandidate._();

  String get id => profile.id;

  String get displayName => profile.displayName;

  bool get isPlaceholder => placeholder != null;

  bool get isReachable =>
      isBudPostMember || isPlaceholder || visibility.isReachable(profile);

  double get mrScore => profile.score;

  bool canForwardToOn(DateTime todayUtc) =>
      isReachable &&
      !profile.availability.blocksNewRequestsOn(todayUtc) &&
      involvement != CandidateInvolvement.forwardedByMe &&
      involvement != CandidateInvolvement.author &&
      involvement != CandidateInvolvement.declined &&
      involvement != CandidateInvolvement.helpOffered &&
      involvement != CandidateInvolvement.withdrawn &&
      involvement != CandidateInvolvement.offerDeclinedByAuthor;

  bool get canForwardTo => canForwardToOn(availabilityTodayUtc());

  /// Whether «Select all» picks this person. Someone the Request has already
  /// reached can still be picked one by one.
  bool canPickInBulkOn(DateTime todayUtc) =>
      isUnseen && canForwardToOn(todayUtc);

  /// The viewer's own forward to this person can still be edited or cancelled.
  bool get canManageMyForward =>
      forwardEdgeId != null &&
      involvement == CandidateInvolvement.forwardedByMe &&
      forwardEdgeIsCancellable(
        recipientReadAt: recipientReadAt,
        hasOnwardChild: hasOnwardChild,
        recipientHasActiveHelpOffer: recipientHasActiveHelpOffer,
        recipientDeclined: recipientDeclined,
      );

  bool get isUnseen => involvement == CandidateInvolvement.unseen;

  /// Server reach kind, or legacy picker grouping when [reach] is absent.
  ForwardReachKind get effectiveReachKind =>
      reach?.kind ??
      (profile.isFriend ? ForwardReachKind.direct : ForwardReachKind.wider);

  int get reachViaCount => reach?.viaCount ?? 0;

  List<Profile> get reachViaProfiles => reach?.via ?? const [];

  ForwardSharedRequest? get reachSharedRequest => reach?.sharedRequest;
}
