import 'package:tentura/domain/capability/forward_band_row.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/ui/bloc/state_base.dart';

import '../../domain/entity/candidate_involvement.dart';
import '../../domain/entity/forward_candidate.dart';
import '../../domain/forward_target_profile.dart';

export 'package:tentura/ui/bloc/state_base.dart';

part 'forward_state.freezed.dart';

enum ForwardFilter { all, bestNext, unseen, alreadyInvolved }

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

/// Counts for compact scope links (full candidate list; scope only).
@immutable
class ForwardScopeCounts {
  const ForwardScopeCounts({
    required this.unseen,
    required this.involved,
  });

  final int unseen;
  final int involved;
}

/// Built once per UI rebuild via [ForwardState.computeBeaconListSections] —
/// single search pass, one sort per bucket (no repeated getter work).
class ForwardBeaconListSections {
  const ForwardBeaconListSections({
    required this.recommended,
    required this.other,
    required this.unavailable,
    required this.notReachable,
    required this.filteredFlatList,
  });

  final List<ForwardCandidate> recommended;
  final List<ForwardCandidate> other;

  /// Reachable beacon author or someone who declined — not in [other].
  final List<ForwardCandidate> unavailable;
  final List<ForwardCandidate> notReachable;

  /// Non-empty when [ForwardFilter] is not [ForwardFilter.all].
  final List<ForwardCandidate> filteredFlatList;

  bool get isEmptyAllLayout =>
      recommended.isEmpty &&
      other.isEmpty &&
      unavailable.isEmpty &&
      notReachable.isEmpty;
}

@freezed
abstract class ForwardState extends StateBase with _$ForwardState {
  const factory ForwardState({
    @Default('') String beaconId,
    @Default('') String context,
    @Default('') String note,
    @Default([]) List<ForwardCandidate> candidates,
    @Default([]) List<ForwardCandidate> lineageSuggestions,
    @Default({}) Set<String> selectedIds,

    /// Tag id → every member of a tag the list is narrowed by. Local to the
    /// picker, separate from [selectedIds] and never sent.
    @Default(<String, Set<String>>{}) Map<String, Set<String>> tagFilter,
    @Default(<String>{}) Set<String> droppedPreselectedIds,
    @Default(<String, String>{}) Map<String, String> perRecipientNotes,
    @Default(<String>[]) List<String> lastDeliveredRecipientIds,
    @Default(<String, List<String>>{})
    Map<String, List<String>> recipientReasons,
    @Default(ForwardFilter.unseen) ForwardFilter activeFilter,
    Beacon? beacon,
    @Default(StateIsSuccess()) StateStatus status,
    @Default(ForwardCandidatesLoading()) ForwardCandidatesLoad candidatesLoad,
    String? editingRecipientId,
    @Default('') String editNote,
    List<String>? editReasons,
    ForwardDeliveryOutcome? lastDeliveryOutcome,
    @Default(false) bool hasMyOutgoingForward,
    @Default(false) bool viewerIsAuthor,
    @Default(false) bool preapprove,
    @Default(false) bool viewerHasActiveHelpOffer,
    @Default([]) List<ForwardBandRow> band,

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

  Set<String> get bandMemberIds => band.map((row) => row.userId).toSet();

  static int _compareByMr(ForwardCandidate a, ForwardCandidate b) =>
      b.mrScore.compareTo(a.mrScore);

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
                    c.profile.shownName.toLowerCase().contains(
                      trimmed.toLowerCase(),
                    ) ||
                    c.displayName.toLowerCase().contains(
                      trimmed.toLowerCase(),
                    ) ||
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
  /// people the tab cannot show reads as a bug or a leak. A Post's author is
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
      c.profile.viewerCanSeeSubject || c.profile.sharesActiveContext;

  List<ForwardCandidate> _candidatesBase() =>
      List<ForwardCandidate>.from(candidates);

  /// Main + lineage rows deduped by id (main list wins over lineage row).
  List<ForwardCandidate> _mergedCandidatesForInvolvedScope() {
    final byId = {for (final c in _candidatesBase()) c.id: c};
    for (final c in lineageSuggestions) {
      byId.putIfAbsent(c.id, () => c);
    }
    return byId.values.toList();
  }

  /// Tab counts for the scope link row (`ForwardScopeLinks`). When `query` is
  /// non-empty, counts people who match the query within each tab’s list
  /// (embedded search #1084).
  ForwardScopeCounts scopeCountsForSearch(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      final base = _candidatesBase();
      return ForwardScopeCounts(
        unseen: base.where((c) => c.isUnseen).length,
        involved: base.where(_inInvolvedScope).length,
      );
    }
    int unseenCount() => filterCandidatesByQuery(
      copyWith(activeFilter: ForwardFilter.unseen).visibleRecipients,
      trimmed,
    ).length;
    int involvedCount() => filterCandidatesByQuery(
      copyWith(
        activeFilter: ForwardFilter.alreadyInvolved,
      ).visibleRecipients,
      trimmed,
    ).length;
    return ForwardScopeCounts(
      unseen: unseenCount(),
      involved: involvedCount(),
    );
  }

  /// Full-list scope sizes (no search filter).
  ForwardScopeCounts get scopeCounts => scopeCountsForSearch('');

  /// Recipients for the active scope, MR-sorted except Post bud invites,
  /// which keep the server's member order.
  ///
  /// Unseen / all scopes exclude lineage block rows (shown separately).
  /// Involved scope merges lineage rows so current-beacon involvement is
  /// visible even when the person also appears in lineage suggestions.
  List<ForwardCandidate> get visibleRecipients {
    final setsAside = profile.setsAsideBandAndLineage;
    final lineageIds = setsAside
        ? lineageSuggestions.map((c) => c.id).toSet()
        : const <String>{};
    final bandIds = setsAside ? bandMemberIds : const <String>{};
    final Iterable<ForwardCandidate> picked;
    switch (activeFilter) {
      case ForwardFilter.all:
      case ForwardFilter.bestNext:
        picked = _candidatesBase()
            .where((c) => !lineageIds.contains(c.id))
            .where((c) => !bandIds.contains(c.id))
            .where((c) => c.canForwardTo);
      case ForwardFilter.unseen:
        picked = _candidatesBase()
            .where((c) => !lineageIds.contains(c.id))
            .where((c) => !bandIds.contains(c.id))
            .where((c) => c.isUnseen);
      case ForwardFilter.alreadyInvolved:
        picked = _mergedCandidatesForInvolvedScope().where(
          _inInvolvedScope,
        );
    }
    final list = picked.toList();
    if (profile != ForwardTargetProfile.postBudInvite) {
      _sortByMr(list);
    }
    return list;
  }

  List<ForwardCandidate> _filteredFlatFromBase(List<ForwardCandidate> base) {
    final Iterable<ForwardCandidate> picked;
    switch (activeFilter) {
      case ForwardFilter.all:
        return [];
      case ForwardFilter.bestNext:
        picked = base.where((c) => c.canForwardTo);
      case ForwardFilter.unseen:
        picked = base.where((c) => c.isUnseen);
      case ForwardFilter.alreadyInvolved:
        picked = base.where(_inInvolvedScope);
    }
    final list = picked.toList();
    _sortByMr(list);
    return list;
  }

  ForwardBeaconListSections computeBeaconListSections() {
    final base = _candidatesBase();
    if (activeFilter != ForwardFilter.all) {
      return ForwardBeaconListSections(
        recommended: const [],
        other: const [],
        unavailable: const [],
        notReachable: const [],
        filteredFlatList: _filteredFlatFromBase(base),
      );
    }

    final recommended = <ForwardCandidate>[];
    final other = <ForwardCandidate>[];
    final unavailable = <ForwardCandidate>[];
    final notReachable = <ForwardCandidate>[];

    for (final c in base) {
      if (!c.isReachable) {
        notReachable.add(c);
      } else if (c.involvement == CandidateInvolvement.author ||
          c.involvement == CandidateInvolvement.declined) {
        unavailable.add(c);
      } else if (c.canForwardTo) {
        recommended.add(c);
      } else {
        other.add(c);
      }
    }

    _sortByMr(recommended);
    _sortByMr(other);
    _sortByMr(unavailable);
    _sortByMr(notReachable);

    return ForwardBeaconListSections(
      recommended: recommended,
      other: other,
      unavailable: unavailable,
      notReachable: notReachable,
      filteredFlatList: const [],
    );
  }

  int get selectedCount => selectedIds.length;

  bool get hasTagFilter => tagFilter.isNotEmpty;

  /// Everyone in at least one tag of [tagFilter], whether or not they can be
  /// picked, MR-sorted.
  List<ForwardCandidate> get tagFilteredRecipients {
    final members = {for (final ids in tagFilter.values) ...ids};
    final list = _mergedCandidatesForInvolvedScope()
        .where((c) => members.contains(c.id))
        .toList();
    _sortByMr(list);
    return list;
  }

  /// The people of [tagFilteredRecipients] that «Select all» picks: those who
  /// can be picked and are not in the chain yet.
  List<ForwardCandidate> selectableFromTagFilter(DateTime todayUtc) => [
    for (final c in tagFilteredRecipients)
      if (c.isUnseen && c.canForwardToOn(todayUtc)) c,
  ];

  /// Up to three eligible people outside [memberIds], those matching the
  /// Request's capability labels first, then by score.
  List<ForwardCandidate> outsideTagSuggestions(Iterable<String> memberIds) {
    final members = memberIds.toSet();
    final needs = beacon?.needs ?? const <String>{};
    int matches(ForwardCandidate c) =>
        c.topCapabilities.where(needs.contains).length;
    final list =
        candidates
            .where((c) => !members.contains(c.id) && c.canForwardTo)
            .toList()
          ..sort((a, b) {
            final byMatch = matches(b).compareTo(matches(a));
            return byMatch != 0 ? byMatch : _compareByMr(a, b);
          });
    return list.take(3).toList();
  }
}
