import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_search_result.dart';
import 'package:tentura/ui/bloc/state_base.dart';

import '../../domain/entity/candidate_involvement.dart';
import '../../domain/entity/forward_candidate.dart';
import '../../domain/entity/forward_handover_link.dart';
import '../../domain/forward_target_profile.dart';

export 'package:tentura/ui/bloc/state_base.dart';

part 'forward_state.freezed.dart';

/// Mutually exclusive load lifecycle for forward candidate lists.
///
/// Separate from [StateStatus] on [ForwardState], which tracks send/edit/cancel
/// actions only.
sealed class ForwardCandidatesLoad {
  const ForwardCandidatesLoad();

  /// The list is in, possibly empty.
  bool get isLoaded =>
      this is ForwardCandidatesReady || this is ForwardCandidatesEmpty;
}

class ForwardCandidatesLoading extends ForwardCandidatesLoad {
  const ForwardCandidatesLoading();
}

class ForwardCandidatesReady extends ForwardCandidatesLoad {
  const ForwardCandidatesReady();
}

class ForwardCandidatesEmpty extends ForwardCandidatesLoad {
  const ForwardCandidatesEmpty();
}

class ForwardCandidatesError extends ForwardCandidatesLoad {
  const ForwardCandidatesError(this.error);

  final Object error;
}

/// Result of the most recent forward call (embedded create + non-embedded send).
@immutable
class ForwardDeliveryOutcome {
  const ForwardDeliveryOutcome({
    required this.requestedRecipientIds,
    required this.deliveredRecipientIds,
    required this.availabilitySkippedRecipientIds,
    this.alreadyForwardedRecipientIds = const [],
    this.blockedSkippedRecipientIds = const [],
    this.failed = false,
  });

  final List<String> requestedRecipientIds;
  final List<String> deliveredRecipientIds;
  final List<String> availabilitySkippedRecipientIds;

  /// Skipped by the server: this sender already forwarded to them.
  final List<String> alreadyForwardedRecipientIds;

  /// Skipped by the server: blocked by or hidden from the sender.
  final List<String> blockedSkippedRecipientIds;
  final bool failed;

  int get requestedCount => requestedRecipientIds.length;

  int get deliveredCount => deliveredRecipientIds.length;

  int get availabilitySkippedCount => availabilitySkippedRecipientIds.length;
}

@freezed
abstract class ForwardState extends StateBase with _$ForwardState {
  const factory ForwardState({
    @Default('') String beaconId,
    @Default('') String context,
    @Default('') String note,
    @Default([]) List<ForwardCandidate> candidates,
    @Default([]) List<ForwardCandidate> lineageSuggestions,

    /// Server order and visible evidence for the current search only. Never
    /// used as the source of eligibility, selection or delivery data.
    @Default([]) List<ConstellationFieldSearchPersonHit> suggestions,
    @Default({}) Set<String> selectedIds,

    /// Tag id → every member of a tag the list is narrowed by. Local to the
    /// picker, separate from [selectedIds] and never sent.
    @Default(<String, Set<String>>{}) Map<String, Set<String>> tagFilter,
    @Default(<String>{}) Set<String> droppedPreselectedIds,
    @Default(<String, String>{}) Map<String, String> perRecipientNotes,
    @Default(<String>[]) List<String> lastDeliveredRecipientIds,

    /// Only the people already in the chain are listed. Never on together
    /// with [tagFilter].
    @Default(false) bool showsChain,
    Beacon? beacon,
    @Default(StateIsSuccess()) StateStatus status,
    @Default(ForwardCandidatesLoading()) ForwardCandidatesLoad candidatesLoad,
    String? editingRecipientId,
    @Default('') String editNote,
    ForwardDeliveryOutcome? lastDeliveryOutcome,

    /// Links from the last send, for the viewer to pass on.
    @Default([]) List<ForwardHandoverLink> handoverLinks,
    @Default(false) bool hasMyOutgoingForward,
    @Default(false) bool viewerIsAuthor,
    @Default(false) bool preapprove,
    @Default(false) bool viewerHasActiveHelpOffer,

    /// [ForwardTargetProfile.postBudInvite] only: everyone in the Post, the
    /// viewer and members who cannot be invited included; 0 until loaded.
    @Default(0) int postMemberCount,
    ForwardTargetProfile? targetProfile,
  }) = _ForwardState;

  const ForwardState._();

  ForwardTargetProfile get profile =>
      targetProfile ??
      (beacon?.kind == BeaconKind.post
          ? ForwardTargetProfile.post
          : ForwardTargetProfile.request);

  /// The people to send to, in the order they were picked.
  List<ForwardCandidate> get selectedRecipients {
    if (selectedIds.isEmpty) return const [];
    final byId = {
      for (final c in [...lineageSuggestions, ...candidates]) c.id: c,
    };
    return [for (final id in selectedIds) ?byId[id]];
  }

  /// The viewer's people without an account have no score: they follow the
  /// others, by name.
  static int _compareByMr(ForwardCandidate a, ForwardCandidate b) {
    final byScore = b.mrScore.compareTo(a.mrScore);
    if (byScore != 0) return byScore;
    if (a.isPlaceholder != b.isPlaceholder) return a.isPlaceholder ? 1 : -1;
    return a.isPlaceholder ? a.displayName.compareTo(b.displayName) : 0;
  }

  static void _sortByMr(List<ForwardCandidate> list) => list.sort(_compareByMr);

  /// People who became explicit mutual trust within the last seven days (#894).
  static const Duration newMutualWindow = Duration(days: 7);

  static bool isNewMutualCandidate(ForwardCandidate c, DateTime now) {
    final since = c.mutualSince;
    if (since == null) return false;
    final utc = since.toUtc();
    final nowUtc = now.toUtc();
    if (nowUtc.isBefore(utc)) return false;
    return nowUtc.difference(utc) < newMutualWindow;
  }

  static int compareNewMutualNewestFirst(
    ForwardCandidate a,
    ForwardCandidate b,
  ) {
    final aSince = a.mutualSince;
    final bSince = b.mutualSince;
    if (aSince == null && bSince == null) return 0;
    if (aSince == null) return 1;
    if (bSince == null) return -1;
    return bSince.compareTo(aSince);
  }

  /// Whether [query] is part of the person's name, as shown or their own.
  static bool matchesName(ForwardCandidate c, String query) {
    final needle = query.trim().toLowerCase();
    return c.profile.shownName.toLowerCase().contains(needle) ||
        c.displayName.toLowerCase().contains(needle);
  }

  /// Full-screen search: filter [candidates] by name/description (MR-sorted).
  static List<ForwardCandidate> filterCandidatesByQuery(
    List<ForwardCandidate> candidates,
    String query,
  ) {
    final trimmed = query.trim();
    final list = trimmed.isEmpty
        ? List<ForwardCandidate>.from(candidates)
        : candidates
              .where(
                (c) =>
                    matchesName(c, trimmed) ||
                    c.profile.description.toLowerCase().contains(
                      trimmed.toLowerCase(),
                    ),
              )
              .toList();
    _sortByMr(list);
    return list;
  }

  /// Involved / touched path: anyone except purely unseen recipients and the
  /// beacon author (candidates may still list the author for some graphs).
  static bool matchesInvolvedScope(ForwardCandidate c) =>
      c.involvement != CandidateInvolvement.unseen &&
      c.involvement != CandidateInvolvement.author;

  /// [matchesInvolvedScope] for this beacon: on a Post the author counts as
  /// already involved (listed, still not forwardable). Requests unchanged.
  ///
  /// #722: only people the viewer can see as people count and are listed —
  /// those they trust or rank, or share an active Request with. A count of
  /// people the list cannot show reads as a bug or a leak. A Post's author is
  /// on the Post itself, so they always count.
  bool _inInvolvedScope(ForwardCandidate c) {
    final isPostAuthor =
        profile == ForwardTargetProfile.post &&
        c.involvement == CandidateInvolvement.author;
    if (isPostAuthor) return true;
    return matchesInvolvedScope(c) && viewerCanSeeCandidate(c);
  }

  /// #722: the viewer can see [c] as a person (trust or a positive rank
  /// toward them, or a shared active Request).
  static bool viewerCanSeeCandidate(ForwardCandidate c) =>
      c.isPlaceholder ||
      c.profile.viewerCanSeeSubject ||
      c.profile.sharesActiveContext;

  /// Main + lineage rows deduped by id (main list wins over lineage row).
  List<ForwardCandidate> _allCandidates() {
    final byId = {for (final c in candidates) c.id: c};
    for (final c in lineageSuggestions) {
      byId.putIfAbsent(c.id, () => c);
    }
    return byId.values.toList();
  }

  /// Everyone already in the chain, MR-sorted: the count and the rows of the
  /// chain row. An invite step has no chain.
  List<ForwardCandidate> get chainRecipients {
    if (!profile.showsChain) return const [];
    final list = _allCandidates().where(_inInvolvedScope).toList();
    _sortByMr(list);
    return list;
  }

  /// «Can help»: the server's people in its order, then those known only from
  /// earlier Requests. The server's people must be listed anyway.
  List<ForwardCandidate> get suggestedRecipients {
    final byId = {
      for (final c in candidates)
        if (_isListed(c)) c.id: c,
      for (final c in lineageSuggestions) c.id: c,
    };
    return [
      for (final hit in suggestions) ?byId.remove(hit.id),
      for (final c in lineageSuggestions) ?byId.remove(c.id),
    ];
  }

  bool _isListed(ForwardCandidate c) =>
      c.isUnseen || _inInvolvedScope(c) || viewerCanSeeCandidate(c);

  /// The listed people, MR-sorted except Post bud invites, which keep the
  /// server's member order. Suggested people have a section of their own.
  ///
  /// Someone in the chain whom the viewer cannot see as a person stays out
  /// (#722).
  List<ForwardCandidate> get visibleRecipients {
    if (showsChain) return chainRecipients;
    final suggested = profile.setsAsideLineage
        ? {for (final c in suggestedRecipients) c.id}
        : const <String>{};
    final list = [
      for (final c in candidates)
        if (!suggested.contains(c.id) && _isListed(c)) c,
    ];
    if (profile != ForwardTargetProfile.postBudInvite) {
      _sortByMr(list);
    }
    return list;
  }

  int get selectedCount => selectedIds.length;

  bool get hasTagFilter => tagFilter.isNotEmpty;

  /// Everyone in at least one tag of [tagFilter], whether or not they can be
  /// picked, MR-sorted.
  List<ForwardCandidate> get tagFilteredRecipients {
    final members = {for (final ids in tagFilter.values) ...ids};
    final list = _allCandidates().where((c) => members.contains(c.id)).toList();
    _sortByMr(list);
    return list;
  }

  /// Up to three eligible people outside [memberIds], by score.
  List<ForwardCandidate> outsideTagSuggestions(Iterable<String> memberIds) {
    final members = memberIds.toSet();
    final list = candidates
        .where((c) => !members.contains(c.id) && c.canForwardTo)
        .toList();
    _sortByMr(list);
    return list.take(3).toList();
  }
}
