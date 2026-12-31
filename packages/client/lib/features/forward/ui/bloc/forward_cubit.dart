import 'dart:async';

import 'package:collection/collection.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/app/di/phantom_actions.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_search_result.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tag_suggestion_event.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/ui/bloc/reload_when_online.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';

import '../../domain/entity/forward_inbound_source.dart';
import '../../domain/forward_draft_policy.dart';
import '../../domain/forward_target_profile.dart';
import '../../domain/use_case/forward_case.dart';
import '../../domain/entity/candidate_involvement.dart';
import '../../domain/entity/forward_candidate.dart';
import '../../domain/entity/forward_handover_link.dart';
import '../../domain/exception.dart';
import '../message/forward_messages.dart';
import 'forward_load_scope.dart';
import 'forward_state.dart';
import 'package:tentura/features/notification/ui/report_notification_moment.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

export 'forward_state.dart';

enum ForwardSelectionResult { selected, deselected, unavailable }

class ForwardCubit extends Cubit<ForwardState> {
  ForwardCubit({
    required String beaconId,
    String context = '',
    ForwardCase? forwardCase,
    UiEffectPort? effects,
    @visibleForTesting bool debugSkipInitialLoad = false,
    @visibleForTesting ForwardState? debugInitialState,
    this.preselectLineageSuggestions = false,
    this.initialSelectedIds = const {},
    this.initialTagIds = const {},
    Map<String, String> initialNotes = const {},
    this.embedded = false,
    this.checkForwardPermission = false,
    ForwardTargetProfile? targetProfile,
    this.budPostId,
    this.budPostAuthorId = '',
    DateTime Function()? clock,
  }) : assert(
         (targetProfile == ForwardTargetProfile.postBudInvite) ==
             (budPostId != null),
         'postBudInvite needs the bud Post id, and only it takes one',
       ),
       _forwardCase =
           forwardCase ??
           (debugSkipInitialLoad ? null : GetIt.I<ForwardCase>()),
       _effects = effects ?? GetIt.I<UiEffectPort>(),
       _clock = clock ?? DateTime.now,
       super(
         debugInitialState ??
             ForwardState(
               beaconId: beaconId,
               context: context,
               targetProfile: targetProfile,
               perRecipientNotes: {
                 for (final e in initialNotes.entries)
                   if (initialSelectedIds.contains(e.key)) e.key: e.value,
               },
             ),
       ) {
    if (!debugSkipInitialLoad) {
      unawaited(_loadCandidates());
    }
    _subscribeLiveUpdates();
    _reloadWhenOnline = ReloadWhenOnline(
      lastLoadFailed: () => switch (state.candidatesLoad) {
        ForwardCandidatesError(:final error) =>
          error is! ForwardPermissionDenied,
        _ => false,
      },
      reload: () => unawaited(retryLoadCandidates()),
    );
  }

  /// When true, first candidate load pre-checks lineage auto-select rows.
  final bool preselectLineageSuggestions;

  /// The Post whose members are invited to a budded Request
  /// ([ForwardTargetProfile.postBudInvite]); their list replaces the Forward
  /// candidates and the first load pre-ticks the server's pretick.
  final String? budPostId;

  /// Who started [budPostId]; [ForwardState.viewerIsAuthor] tells whether that
  /// is the viewer, known before the members load.
  final String budPostAuthorId;

  bool get _preselectsAutoSelect =>
      preselectLineageSuggestions || budPostId != null;

  /// User-explicit recipient ids passed from profile → new request flow.
  final Set<String> initialSelectedIds;

  /// Own tags opened from the tag lens: once the candidates have loaded,
  /// the list is narrowed by them and their eligible people are selected.
  final Set<String> initialTagIds;

  /// When true, [forward] does not emit [NavigateBack] (beacon-create tab host).
  final bool embedded;

  /// The standalone route must check the server flag before loading recipients.
  final bool checkForwardPermission;

  final ForwardCase? _forwardCase;

  final UiEffectPort _effects;

  late final ReloadWhenOnline _reloadWhenOnline;

  final DateTime Function() _clock;

  /// Current time shared by forwarding availability and Post lifetime copy.
  DateTime get now => _clock();

  bool _appliedInitialAutoPreselect = false;
  bool _appliedInitialUserPreselect = false;
  bool _appliedInitialTags = false;
  bool _suppressForwardChangeReload = false;

  StreamSubscription<String>? _forwardChangesSub;

  StreamSubscription<void>? _contactChangesSub;

  StreamSubscription<void>? _blockChangesSub;

  StreamSubscription<void>? _peopleTagsSub;

  StreamSubscription<RealtimeEntityKind>? _relationshipChangesSub;

  PeopleTagsCase? get _peopleTags =>
      GetIt.I.isRegistered<PeopleTagsCase>() ? GetIt.I<PeopleTagsCase>() : null;

  DateTime _todayUtc() => availabilityTodayUtc(_clock);

  void _subscribeLiveUpdates() {
    _peopleTagsSub = _peopleTags?.changes.listen((_) => _syncTagFilter());
    final forwardCase = _forwardCase;
    if (forwardCase == null) {
      return;
    }
    _forwardChangesSub = forwardCase.forwardChanges
        .where((id) => id == state.beaconId)
        .listen((_) {
          if (!isClosed && !_suppressForwardChangeReload) {
            unawaited(_loadCandidates(forceReload: true));
          }
        });
    _contactChangesSub = forwardCase.contactChanges.listen((_) {
      if (isClosed) {
        return;
      }
      emit(
        state.copyWith(
          candidates: ForwardCase.applyContactOverlayAll(state.candidates),
          lineageSuggestions: ForwardCase.applyContactOverlayAll(
            state.lineageSuggestions,
          ),
        ),
      );
    });
    _blockChangesSub = forwardCase.blockChanges.listen((_) {
      if (!isClosed) {
        unawaited(_loadCandidates(forceReload: true));
      }
    });
  }

  void _emitSnackError(Object error) {
    _effects.emit(ShowError(error));
    if (!isClosed) {
      emit(state.copyWith(status: const StateIsSuccess()));
    }
  }

  bool _isInitialCandidatesLoad(ForwardCandidatesLoad load) =>
      load is ForwardCandidatesLoading || load is ForwardCandidatesError;

  ForwardCandidatesLoad _candidatesLoadFor({
    required List<ForwardCandidate> candidates,
    required List<ForwardCandidate> lineageSuggestions,
  }) => candidates.isEmpty && lineageSuggestions.isEmpty
      ? const ForwardCandidatesEmpty()
      : const ForwardCandidatesReady();

  final _loads = ForwardLoadScope();
  String? _loadMemoKey;
  int _loadGeneration = 0;
  int _placeholderLoadGeneration = 0;

  Future<void> reloadCandidates({bool forceReload = true}) =>
      _loadCandidates(forceReload: forceReload);

  /// Retry after [ForwardCandidatesError] without clearing draft selections.
  Future<void> retryLoadCandidates() => reloadCandidates();

  Set<String> _selectableIdsOn(
    DateTime todayUtc, {
    required List<ForwardCandidate> candidates,
    required List<ForwardCandidate> lineageSuggestions,
  }) => {
    for (final c in candidates)
      if (c.canForwardToOn(todayUtc)) c.id,
    for (final c in lineageSuggestions)
      if (c.canForwardToOn(todayUtc)) c.id,
  };

  Map<String, ForwardCandidate> _candidateById({
    required List<ForwardCandidate> candidates,
    required List<ForwardCandidate> lineageSuggestions,
  }) => {
    for (final c in candidates) c.id: c,
    for (final c in lineageSuggestions) c.id: c,
  };

  /// Initial preselect ids dropped only because availability blocks new requests
  /// on [todayUtc] for a loaded candidate row (not missing or other ineligibility).
  Set<String> _availabilityDroppedPreselectedIds({
    required Set<String> initialIds,
    required Map<String, ForwardCandidate> candidateById,
    required DateTime todayUtc,
  }) => initialIds.where(
    (id) {
      final candidate = candidateById[id];
      return candidate != null &&
          candidate.profile.availability.blocksNewRequestsOn(todayUtc);
    },
  ).toSet();

  Future<void> _loadCandidates({bool forceReload = false}) async {
    final forwardCase = _forwardCase;
    if (forwardCase == null || isClosed) {
      return;
    }
    final generation = ++_loadGeneration;
    final placeholderGeneration = ++_placeholderLoadGeneration;
    bool isCurrentLoad() => !isClosed && generation == _loadGeneration;

    final isInitialLoad = _isInitialCandidatesLoad(state.candidatesLoad);
    emit(
      state.copyWith(
        status: StateStatus.isLoading,
        candidatesLoad: isInitialLoad
            ? const ForwardCandidatesLoading()
            : state.candidatesLoad,
      ),
    );
    try {
      // Bound the local account lookup too: it runs before any HTTP timeout.
      final myId = await _loads.wait(forwardCase.getCurrentAccountId());
      if (myId == null || !isCurrentLoad()) {
        return;
      }
      final budPostId = this.budPostId;
      if (budPostId != null) {
        emit(
          state.copyWith(
            viewerIsAuthor: myId.isNotEmpty && myId == budPostAuthorId,
          ),
        );
      }
      final candidatesFuture = budPostId != null
          ? forwardCase.loadPostBudInviteCandidates(budPostId)
          : forwardCase.loadForwardCandidates(
              beaconId: state.beaconId,
              context: state.context,
              isPost: state.profile == ForwardTargetProfile.post,
              checkPermissionAt: checkForwardPermission ? now : null,
            );
      final load = await _loads.wait(candidatesFuture);
      if (load == null || !isCurrentLoad()) {
        return;
      }
      final memoKey =
          '$myId|${state.beaconId}|${load.beacon.lineageParentBeaconId ?? ''}';
      if (!forceReload &&
          _loadMemoKey == memoKey &&
          state.candidates.isNotEmpty) {
        emit(state.copyWith(status: const StateIsSuccess()));
        return;
      }
      _loadMemoKey = memoKey;

      // Kept until this load has read them again.
      final candidates = [...load.candidates, ..._placeholders];
      final todayUtc = _todayUtc();
      final candidateById = _candidateById(
        candidates: candidates,
        lineageSuggestions: load.lineageSuggestions,
      );
      final selectableIds = _selectableIdsOn(
        todayUtc,
        candidates: candidates,
        lineageSuggestions: load.lineageSuggestions,
      );
      final preservedSelection = state.selectedIds.intersection(selectableIds);
      final shouldAutoPreselect =
          _preselectsAutoSelect &&
          !_appliedInitialAutoPreselect &&
          preservedSelection.isEmpty;
      final autoPreselect = shouldAutoPreselect
          ? load.autoSelectIds.intersection(selectableIds)
          : const <String>{};
      if (_preselectsAutoSelect && !_appliedInitialAutoPreselect) {
        _appliedInitialAutoPreselect = true;
      }

      final shouldUserPreselect =
          initialSelectedIds.isNotEmpty &&
          !_appliedInitialUserPreselect &&
          preservedSelection.isEmpty;
      final userPreselect = shouldUserPreselect
          ? initialSelectedIds.intersection(selectableIds)
          : const <String>{};
      final droppedPreselected = shouldUserPreselect
          ? _availabilityDroppedPreselectedIds(
              initialIds: initialSelectedIds,
              candidateById: candidateById,
              todayUtc: todayUtc,
            )
          : state.droppedPreselectedIds;
      if (initialSelectedIds.isNotEmpty && !_appliedInitialUserPreselect) {
        _appliedInitialUserPreselect = true;
      }

      final nextSelectedIds = preservedSelection.isNotEmpty
          ? preservedSelection
          : {...autoPreselect, ...userPreselect};

      emit(
        state.copyWith(
          beacon: load.beacon,
          candidates: _withSenders(candidates),
          lineageSuggestions: _withSenders(load.lineageSuggestions),
          selectedIds: nextSelectedIds,
          droppedPreselectedIds: droppedPreselected,
          note: state.note.isNotEmpty ? state.note : load.suggestedNote,
          hasMyOutgoingForward: load.hasMyOutgoingForward,
          viewerIsAuthor: budPostId != null
              ? state.viewerIsAuthor
              : load.viewerIsAuthor,
          postMemberCount: load.postMemberCount,
          viewerHasActiveHelpOffer: load.viewerHasActiveHelpOffer,
          candidatesLoad: _candidatesLoadFor(
            candidates: candidates,
            lineageSuggestions: load.lineageSuggestions,
          ),
          status: const StateIsSuccess(),
        ),
      );
      if (isInitialLoad) unawaited(_loadSuggestions());
      unawaited(_loadSenders(forwardCase, isCurrentLoad));
      final placeholders = _loadPlaceholders(
        forwardCase,
        () =>
            isCurrentLoad() &&
            placeholderGeneration == _placeholderLoadGeneration,
      );
      if (initialTagIds.isNotEmpty && !_appliedInitialTags) {
        // A tag may hold them too.
        await placeholders;
        if (!isCurrentLoad()) return;
      } else {
        unawaited(placeholders);
      }
      await _applyInitialTags();
    } catch (e) {
      if (!isCurrentLoad()) return;
      if (e is ForwardPermissionDenied) {
        _showForwardDenial(e);
      } else if (isInitialLoad) {
        emit(
          state.copyWith(
            candidatesLoad: ForwardCandidatesError(e),
            status: const StateIsSuccess(),
          ),
        );
      } else {
        _emitSnackError(e);
      }
    }
  }

  static const _suggestionsDebounce = Duration(milliseconds: 300);

  /// What the search field of the open picker says; null before there is one.
  String? _searchQuery;
  Timer? _suggestionsTimer;
  int _suggestionsGeneration = 0;

  /// A picker opened with an empty field: suggests for the Request's text as
  /// it is now.
  void startSearch() {
    _setSearchQuery('');
    unawaited(_loadSuggestions());
  }

  /// Suggests for [text] once typing pauses, or for the Request's own text
  /// when it is blank.
  void search(String text) {
    final query = text.trim();
    if (query == _searchQuery) return;
    _setSearchQuery(query);
    _suggestionsTimer = Timer(_suggestionsDebounce, _loadSuggestions);
  }

  /// People found for another text are no longer an answer.
  void _setSearchQuery(String query) {
    _searchQuery = query;
    _suggestionsTimer?.cancel();
    _suggestionsGeneration++;
    if (state.suggestions.isNotEmpty) emit(state.copyWith(suggestions: []));
  }

  /// One request for a burst of changes; a steady stream cannot postpone it.
  void _refreshSuggestions() {
    if (_suggestionsTimer?.isActive ?? false) return;
    _suggestionsTimer = Timer(_suggestionsDebounce, _loadSuggestions);
  }

  /// Ranks «Can help». The people are already on screen and stay usable
  /// without it; a failure also drops the evidence it could not confirm.
  Future<void> _loadSuggestions() async {
    final forwardCase = _forwardCase;
    final query = _searchQuery;
    if (forwardCase == null ||
        query == null ||
        isClosed ||
        state.beaconId.isEmpty ||
        !state.candidatesLoad.isLoaded ||
        state.profile != ForwardTargetProfile.request) {
      return;
    }
    final generation = ++_suggestionsGeneration;
    var people = const <ConstellationFieldSearchPersonHit>[];
    try {
      _relationshipChangesSub ??= forwardCase.relationshipChanges.listen(
        (kind) {
          if (kind == RealtimeEntityKind.constellationField) {
            unawaited(_loadCandidates(forceReload: true));
          }
          _refreshSuggestions();
        },
      );
      people = await forwardCase.fetchSuggestions(
        beaconId: state.beaconId,
        context: state.context,
        query: query,
      );
    } catch (_) {
      // Nobody is suggested.
    }
    if (isClosed || generation != _suggestionsGeneration) return;
    emit(state.copyWith(suggestions: people));
  }

  /// Recipient id → who forwarded to them, from the last loaded graph.
  Map<String, Profile> _senders = const {};

  List<ForwardCandidate> _withSenders(List<ForwardCandidate> candidates) => [
    for (final c in candidates)
      c.involvement == CandidateInvolvement.forwarded &&
              c.forwardedBy != _senders[c.id]
          ? c.copyWith(forwardedBy: _senders[c.id])
          : c,
  ];

  /// Names who brought people into the chain. The list is already on screen
  /// and stays as it is when the graph cannot be read.
  Future<void> _loadSenders(
    ForwardCase forwardCase,
    bool Function() isCurrentLoad,
  ) async {
    final hasOthersForward = [
      ...state.candidates,
      ...state.lineageSuggestions,
    ].any((c) => c.involvement == CandidateInvolvement.forwarded);
    if (!hasOthersForward || state.beaconId.isEmpty) return;
    try {
      final senders = await forwardCase.fetchForwardSenders(
        beaconId: state.beaconId,
      );
      if (!isCurrentLoad()) return;
      _senders = senders;
    } catch (_) {
      // Who forwarded is extra; «In the chain» alone is still true.
      return;
    }
    emit(
      state.copyWith(
        candidates: _withSenders(state.candidates),
        lineageSuggestions: _withSenders(state.lineageSuggestions),
      ),
    );
  }

  /// The viewer's own people without an account, from the last load.
  List<ForwardCandidate> _placeholders = const [];

  bool get _supportsOwnPlaceholders =>
      state.profile.canSelectNewContact(embedded: embedded) &&
      budPostId == null &&
      state.beaconId.isNotEmpty &&
      (_forwardCase?.supportsOwnPlaceholders ?? false);

  bool get canAddOwnRecipient =>
      _supportsOwnPlaceholders &&
      (state.beacon?.viewerCanForwardAt(now) ?? false);

  /// Re-read the server's eligible recipients after Add person saves. Replays
  /// can re-read the same id but never turn an existing selection off.
  Future<void> refreshAndSelectPlaceholder(
    String createdId, {
    String? expectedAccountId,
  }) async {
    final forwardCase = _forwardCase;
    if (forwardCase == null || isClosed || !canAddOwnRecipient) return;
    final beaconId = state.beaconId;
    final generation = ++_placeholderLoadGeneration;
    bool isCurrentLoad() =>
        !isClosed &&
        generation == _placeholderLoadGeneration &&
        state.beaconId == beaconId &&
        canAddOwnRecipient;

    final accountId = await forwardCase.getCurrentAccountId();
    if (!isCurrentLoad() ||
        accountId.isEmpty ||
        (expectedAccountId != null && accountId != expectedAccountId)) {
      return;
    }
    await _loadPlaceholders(
      forwardCase,
      isCurrentLoad,
      createdId: createdId,
      accountId: accountId,
    );
  }

  /// Updates the optional recipient list without reloading the send form.
  Future<void> _loadPlaceholders(
    ForwardCase forwardCase,
    bool Function() isCurrentLoad, {
    String? createdId,
    String? accountId,
  }) async {
    if (!isCurrentLoad() || !_supportsOwnPlaceholders) return;
    final beaconId = state.beaconId;
    Future<bool> sameAccount() async =>
        accountId == null ||
        await forwardCase.getCurrentAccountId() == accountId;

    final List<ForwardCandidate> placeholders;
    try {
      placeholders = await forwardCase.fetchOwnPlaceholders(
        beaconId: beaconId,
        fresh: createdId != null,
      );
    } catch (error) {
      if (createdId != null &&
          isCurrentLoad() &&
          await sameAccount() &&
          isCurrentLoad()) {
        _effects.emit(
          ShowError(
            error,
            onRetry: () => unawaited(
              refreshAndSelectPlaceholder(
                createdId,
                expectedAccountId: accountId,
              ),
            ),
          ),
        );
      }
      return;
    }
    if (!isCurrentLoad() || !await sameAccount() || !isCurrentLoad()) return;
    _placeholders = placeholders;
    final candidates = [
      for (final c in state.candidates)
        if (!c.isPlaceholder) c,
      ..._placeholders,
    ];
    final selectable = _selectableIdsOn(
      _todayUtc(),
      candidates: candidates,
      lineageSuggestions: state.lineageSuggestions,
    );
    emit(
      state.copyWith(
        candidates: candidates,
        selectedIds: {
          ...state.selectedIds.intersection(selectable),
          if (createdId != null &&
              selectable.contains(createdId) &&
              placeholders.any((candidate) => candidate.id == createdId))
            createdId,
        },
        candidatesLoad: _candidatesLoadFor(
          candidates: candidates,
          lineageSuggestions: state.lineageSuggestions,
        ),
      ),
    );
  }

  /// One link per person: the server has no batch for them, and one failure
  /// must not cost the others their link.
  Future<({List<ForwardHandoverLink> links, Set<String> failedIds})>
  _forwardToPlaceholders(List<ForwardCandidate> people) async {
    final links = <ForwardHandoverLink>[];
    final failedIds = <String>{};
    for (final person in people) {
      try {
        final link = await PhantomActions().forwardRequest(
          phantomId: person.id,
          beaconId: state.beaconId,
          note: effectiveForwardNote(
            personal: state.perRecipientNotes[person.id],
            shared: state.note,
          ),
          preapprove: canPreapprove && state.preapprove,
        );
        links.add((
          phantomId: person.id,
          name: person.displayName,
          link: link,
        ));
      } catch (_) {
        failedIds.add(person.id);
      }
    }
    return (links: links, failedIds: failedIds);
  }

  void _showForwardDenial(ForwardPermissionDenied denied) {
    if (isClosed) return;
    emit(
      state.copyWith(
        beacon: denied.beacon,
        candidatesLoad: ForwardCandidatesError(denied),
        status: const StateIsSuccess(),
      ),
    );
  }

  Future<void> _applyInitialTags() async {
    if (_appliedInitialTags || initialTagIds.isEmpty) return;
    _appliedInitialTags = true;
    final peopleTags = _peopleTags;
    if (peopleTags == null) return;
    if (!peopleTags.hasLoaded) {
      try {
        await peopleTags.ensureLoaded();
      } catch (_) {
        return; // The whole list is a fair fallback.
      }
      if (isClosed) return;
    }
    final filter = {
      for (final tag in peopleTags.tags)
        if (initialTagIds.contains(tag.id))
          tag.id: peopleTags.peopleInTag(tag.id),
    };
    if (filter.isEmpty) return;
    final members = {for (final ids in filter.values) ...ids};
    final today = _todayUtc();
    emit(
      state.copyWith(
        tagFilter: filter,
        selectedIds: {
          ...state.selectedIds,
          for (final c in [...state.candidates, ...state.lineageSuggestions])
            if (members.contains(c.id) && c.canForwardToOn(today)) c.id,
        },
      ),
    );
  }

  List<String> _stableRequestedRecipientOrder({
    required Set<String> droppedPreselectedIds,
    required Set<String> selectedIds,
    required List<ForwardCandidate> candidates,
    required List<ForwardCandidate> lineageSuggestions,
  }) {
    final seen = <String>{};
    final ordered = <String>[];

    void addId(String id) {
      if (seen.add(id)) {
        ordered.add(id);
      }
    }

    for (final candidate in candidates) {
      if (droppedPreselectedIds.contains(candidate.id)) {
        addId(candidate.id);
      }
    }
    for (final candidate in lineageSuggestions) {
      if (droppedPreselectedIds.contains(candidate.id)) {
        addId(candidate.id);
      }
    }
    for (final id in droppedPreselectedIds) {
      addId(id);
    }
    for (final candidate in candidates) {
      if (selectedIds.contains(candidate.id)) {
        addId(candidate.id);
      }
    }
    for (final candidate in lineageSuggestions) {
      if (selectedIds.contains(candidate.id)) {
        addId(candidate.id);
      }
    }
    for (final id in selectedIds) {
      addId(id);
    }
    return ordered;
  }

  ForwardDeliveryOutcome _buildDeliveryOutcome({
    required List<String> requestedRecipientIds,
    required List<String> deliveredRecipientIds,
    required List<String> availabilitySkippedRecipientIds,
    List<String> alreadyForwardedRecipientIds = const [],
    List<String> blockedSkippedRecipientIds = const [],
    bool failed = false,
  }) => ForwardDeliveryOutcome(
    requestedRecipientIds: requestedRecipientIds,
    deliveredRecipientIds: deliveredRecipientIds,
    availabilitySkippedRecipientIds: availabilitySkippedRecipientIds,
    alreadyForwardedRecipientIds: alreadyForwardedRecipientIds,
    blockedSkippedRecipientIds: blockedSkippedRecipientIds,
    failed: failed,
  );

  String _recipientDisplayName(String recipientId) {
    final candidate = _findCandidate(recipientId);
    final shownName = candidate?.profile.shownName.trim();
    if (shownName != null && shownName.isNotEmpty) {
      return shownName;
    }
    return recipientId;
  }

  Future<void> _emitDeliveryMessage(ForwardDeliveryOutcome outcome) async {
    if (outcome.failed) {
      return;
    }
    final delivered = outcome.deliveredCount;
    final requested = outcome.requestedCount;
    final skipped = outcome.availabilitySkippedCount;
    final alreadyForwardedNames = outcome.alreadyForwardedRecipientIds
        .map(_recipientDisplayName)
        .toList();
    final blockedNames = outcome.blockedSkippedRecipientIds
        .map(_recipientDisplayName)
        .toList();
    final pausedOnly = alreadyForwardedNames.isEmpty && blockedNames.isEmpty;
    if (delivered == 0 && (!pausedOnly || skipped == 0)) {
      // Nobody received it: say why, or that no reason was given. Never
      // silence and never an error.
      _effects.emit(
        ShowMessage(
          ForwardNotDeliveredMessage(
            skippedName: skipped == 1
                ? _recipientDisplayName(
                    outcome.availabilitySkippedRecipientIds.single,
                  )
                : null,
            skippedCount: skipped > 1 ? skipped : null,
            alreadyForwardedNames: alreadyForwardedNames,
            blockedNames: blockedNames,
          ),
        ),
      );
      return;
    }
    if (delivered == 0) {
      if (skipped == 1) {
        final skippedId = outcome.availabilitySkippedRecipientIds.single;
        _effects.emit(
          ShowMessage(
            ForwardPartialDeliveryMessage(
              deliveredCount: delivered,
              requestedCount: requested,
              skippedName: _recipientDisplayName(skippedId),
            ),
          ),
        );
        return;
      }
      _effects.emit(
        ShowMessage(
          ForwardPartialDeliveryManyMessage(
            deliveredCount: delivered,
            requestedCount: requested,
            skippedCount: skipped,
          ),
        ),
      );
      return;
    }

    String? skippedName;
    int? skippedCount;
    if (skipped == 1) {
      skippedName = _recipientDisplayName(
        outcome.availabilitySkippedRecipientIds.single,
      );
    } else if (skipped > 1) {
      skippedCount = skipped;
    }

    if (state.profile == ForwardTargetProfile.post) {
      _effects.emit(
        ShowMessage(
          ForwardPostSentMessage(
            skippedName: skippedName,
            skippedCount: skippedCount,
            alreadyForwardedNames: alreadyForwardedNames,
            blockedNames: blockedNames,
          ),
        ),
      );
      return;
    }
    final inWatching = !state.viewerIsAuthor && !state.viewerHasActiveHelpOffer;
    final tagCandidates = kPeopleTagsEnabled
        ? PeopleTagSuggestionPlacements.forwardCandidates(
            outcome.deliveredRecipientIds,
          )
        : const <String>[];
    var suggestionsEnabled = false;
    if (!inWatching &&
        tagCandidates.isNotEmpty &&
        GetIt.I.isRegistered<PeopleTagsCase>()) {
      final tags = GetIt.I<PeopleTagsCase>();
      try {
        // Refresh even a loaded snapshot: "Don't suggest again" can have
        // changed the server preference since this store was last read.
        await tags.loadSuggestionState();
        suggestionsEnabled = tags.suggestionsEnabled;
      } catch (_) {
        // Suggestion availability must not turn a delivered forward into an
        // error or offer an action whose eligibility could not be checked.
      }
    }
    final message = inWatching
        ? ForwardLocationMessage(
            beaconId: state.beaconId,
            skippedName: skippedName,
            skippedCount: skippedCount,
            alreadyForwardedNames: alreadyForwardedNames,
            blockedNames: blockedNames,
          )
        : tagCandidates.isEmpty || !suggestionsEnabled
        ? ForwardLocationMyWorkMessage(
            skippedName: skippedName,
            skippedCount: skippedCount,
            alreadyForwardedNames: alreadyForwardedNames,
            blockedNames: blockedNames,
          )
        : ForwardLocationMyWorkAddToTagMessage(
            beaconId: state.beaconId,
            recipientIds: tagCandidates,
            recipientNames: tagCandidates.map(_recipientDisplayName).join(', '),
            skippedName: skippedName,
            skippedCount: skippedCount,
            alreadyForwardedNames: alreadyForwardedNames,
            blockedNames: blockedNames,
          );
    _effects.emit(ShowMessage(message));
  }

  @override
  Future<void> close() async {
    // A second close() must be a no-op: canceling an already-cancelled
    // subscription a second time has been observed to hang rather than
    // resolve (unlike a plain StreamSubscription).
    if (isClosed) return;
    _suggestionsTimer?.cancel();
    _loads.close();
    await _reloadWhenOnline.close();
    await _forwardChangesSub?.cancel();
    await _contactChangesSub?.cancel();
    await _blockChangesSub?.cancel();
    await _peopleTagsSub?.cancel();
    await _relationshipChangesSub?.cancel();
    return super.close();
  }

  void clearLineageSuggestions() {
    final lineageIds = state.lineageSuggestions.map((c) => c.id).toSet();
    final selected = Set<String>.from(state.selectedIds)..removeAll(lineageIds);
    emit(
      state.copyWith(
        selectedIds: selected,
        note: '',
      ),
    );
  }

  ForwardCandidate? _findCandidate(String userId) =>
      state.lineageSuggestions.where((c) => c.id == userId).firstOrNull ??
      state.candidates.where((c) => c.id == userId).firstOrNull;

  /// Clears every selected recipient along with their per-recipient state,
  /// mirroring the reset [forward] performs on a successful send.
  void clearSelection() {
    if (state.selectedIds.isEmpty) return;
    emit(
      state.copyWith(
        selectedIds: {},
        perRecipientNotes: {},
        note: '',
      ),
    );
  }

  /// Applies selection against the current candidate snapshot.
  ///
  /// Deselect is always allowed. Select re-resolves the candidate and repeats
  /// the UTC availability/reachability gate; server Forward validation remains
  /// the final enforcement boundary.
  ForwardSelectionResult toggleSelection(String userId) {
    final selected = Set<String>.from(state.selectedIds);
    if (selected.contains(userId)) {
      selected.remove(userId);
    } else {
      final candidate = _findCandidate(userId);
      if (candidate == null || !candidate.canForwardToOn(_todayUtc())) {
        return ForwardSelectionResult.unavailable;
      }
      selected.add(userId);
    }
    emit(state.copyWith(selectedIds: selected));
    return selected.contains(userId)
        ? ForwardSelectionResult.selected
        : ForwardSelectionResult.deselected;
  }

  /// Narrows the list by tag [tagId], or stops doing so. Several tags show
  /// everyone in any of them. The selection does not change.
  void toggleTagFilter(String tagId, Iterable<String> memberIds) {
    final filter = Map<String, Set<String>>.from(state.tagFilter);
    if (filter.remove(tagId) == null) filter[tagId] = memberIds.toSet();
    emit(state.copyWith(tagFilter: filter, showsChain: false));
  }

  /// Lists only the people in the chain, in place of any tag filter, or goes
  /// back to everyone. The selection does not change.
  void showChain({required bool show}) =>
      emit(state.copyWith(showsChain: show, tagFilter: const {}));

  void clearTagFilter() {
    if (state.hasTagFilter) emit(state.copyWith(tagFilter: const {}));
  }

  /// «Select all» over [people]: those whom the Request has not reached yet.
  void selectAllOf(Iterable<ForwardCandidate> people) {
    final today = _todayUtc();
    emit(
      state.copyWith(
        selectedIds: {
          ...state.selectedIds,
          for (final c in people)
            if (c.canPickInBulkOn(today)) c.id,
        },
      ),
    );
  }

  /// Own tags edited while they narrow the list (from a person's card or
  /// menu) keep it true.
  void _syncTagFilter() {
    final peopleTags = _peopleTags;
    if (peopleTags == null || !state.hasTagFilter || isClosed) return;
    final own = {for (final tag in peopleTags.tags) tag.id};
    final next = {
      for (final MapEntry(key: id, value: members) in state.tagFilter.entries)
        if (own.contains(id))
          id: peopleTags.peopleInTag(id)
        else if (id.startsWith('auto-'))
          id: members,
    };
    if (!const DeepCollectionEquality().equals(next, state.tagFilter)) {
      emit(state.copyWith(tagFilter: next));
    }
  }

  /// Replaces the selected set; stored notes stay until draft reset.
  void setSelection(Set<String> ids) {
    emit(state.copyWith(selectedIds: Set.of(ids)));
  }

  bool get canPreapprove =>
      !embedded && state.viewerIsAuthor && state.beacon?.isRequest == true;

  void setPreapprove(bool value) {
    if (canPreapprove) emit(state.copyWith(preapprove: value));
  }

  void setNote(String note) {
    emit(state.copyWith(note: note));
  }

  void setRecipientNote(String userId, String note) {
    final next = Map<String, String>.from(state.perRecipientNotes);
    if (note.trim().isEmpty) {
      next.remove(userId);
    } else {
      next[userId] = note;
    }
    emit(state.copyWith(perRecipientNotes: next));
  }

  void clearRecipientNote(String userId) {
    if (!state.perRecipientNotes.containsKey(userId)) return;
    final next = Map<String, String>.from(state.perRecipientNotes)
      ..remove(userId);
    emit(state.copyWith(perRecipientNotes: next));
  }

  void startEditForward(String recipientId) {
    final candidate = _findCandidate(recipientId);
    if (candidate == null) return;
    emit(
      state.copyWith(
        editingRecipientId: recipientId,
        editNote: candidate.myForwardNote ?? '',
      ),
    );
  }

  void setEditNote(String note) => emit(state.copyWith(editNote: note));

  void cancelEditForward() => emit(state.copyWith(editingRecipientId: null));

  Future<void> saveForwardEdit() async {
    final forwardCase = _forwardCase;
    if (forwardCase == null) return;
    final recipientId = state.editingRecipientId;
    if (recipientId == null) return;
    final edgeId = _findCandidate(recipientId)?.forwardEdgeId;
    if (edgeId == null) return;

    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      await forwardCase.updateForward(
        edgeId: edgeId,
        note: state.editNote.trim().isEmpty ? null : state.editNote.trim(),
      );
      emit(state.copyWith(editingRecipientId: null));
      await reloadCandidates();
    } catch (e) {
      _emitSnackError(e);
    }
  }

  Future<void> cancelForward(String recipientId) async {
    final forwardCase = _forwardCase;
    if (forwardCase == null) return;
    final edgeId = _findCandidate(recipientId)?.forwardEdgeId;
    if (edgeId == null) return;

    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      final ok = await forwardCase.cancelForward(edgeId);
      if (!ok) {
        _emitSnackError(
          Exception(
            'Forward cannot be cancelled: already read or forwarded onward',
          ),
        );
        return;
      }
      await reloadCandidates();
    } catch (e) {
      _emitSnackError(e);
    }
  }

  Future<List<ForwardInboundSource>> fetchInboundSources() async {
    final forwardCase = _forwardCase;
    if (forwardCase == null || state.profile == ForwardTargetProfile.post) {
      return const [];
    }
    return forwardCase.fetchInboundForwardSources(beaconId: state.beaconId);
  }

  /// The embedded composer obtains its canonical id after picking recipients.
  void bindBeacon(String beaconId) {
    if (state.beaconId != beaconId) emit(state.copyWith(beaconId: beaconId));
  }

  Future<bool> forward({List<String>? attributionParentEdgeIds}) async {
    final forwardCase = _forwardCase;
    if (forwardCase == null) {
      return false;
    }
    if (state.selectedIds.isEmpty && state.droppedPreselectedIds.isEmpty) {
      return false;
    }
    final beacon = state.beacon;
    if (!embedded) {
      if (beacon == null) return false;
      if (!beacon.viewerCanForwardAt(now)) {
        _showForwardDenial(ForwardPermissionDenied(beacon));
        return false;
      }
    }

    final todayUtc = _todayUtc();
    final candidateById = _candidateById(
      candidates: state.candidates,
      lineageSuggestions: state.lineageSuggestions,
    );
    final requestedIds = _stableRequestedRecipientOrder(
      droppedPreselectedIds: state.droppedPreselectedIds,
      selectedIds: state.selectedIds,
      candidates: state.candidates,
      lineageSuggestions: state.lineageSuggestions,
    );

    final hardInvalidRecipientIds = <String>[];
    for (final id in state.selectedIds) {
      final candidate = candidateById[id];
      if (candidate == null) {
        hardInvalidRecipientIds.add(id);
        continue;
      }
      if (!candidate.profile.availability.blocksNewRequestsOn(todayUtc) &&
          !candidate.canForwardToOn(todayUtc)) {
        hardInvalidRecipientIds.add(id);
      }
    }
    for (final id in state.droppedPreselectedIds) {
      if (candidateById[id] == null) {
        hardInvalidRecipientIds.add(id);
      }
    }
    if (hardInvalidRecipientIds.isNotEmpty) {
      _emitSnackError(const IneligibleRecipientsException());
      return false;
    }

    final localAvailabilitySkipped = <String>[];
    final recipientIdsToSend = <String>[];
    final placeholders = <ForwardCandidate>[];
    for (final id in requestedIds) {
      final candidate = candidateById[id];
      if (candidate != null && candidate.isPlaceholder) {
        placeholders.add(candidate);
        continue;
      }
      if (candidate != null &&
          candidate.profile.availability.blocksNewRequestsOn(todayUtc)) {
        localAvailabilitySkipped.add(id);
        continue;
      }
      if (candidate != null) {
        recipientIdsToSend.add(id);
      }
    }

    // The delivery outcome counts accounts; the others get links.
    final requestedRecipientIds = [
      for (final id in requestedIds)
        if (candidateById[id]?.isPlaceholder != true) id,
    ];

    emit(state.copyWith(status: StateStatus.isLoading, handoverLinks: []));
    _suppressForwardChangeReload = true;
    try {
      if (recipientIdsToSend.isEmpty && placeholders.isEmpty) {
        final outcome = _buildDeliveryOutcome(
          requestedRecipientIds: requestedRecipientIds,
          deliveredRecipientIds: const [],
          availabilitySkippedRecipientIds: requestedRecipientIds,
        );
        if (!isClosed) {
          emit(
            state.copyWith(
              lastDeliveryOutcome: outcome,
              status: const StateIsSuccess(),
            ),
          );
        }
        if (!embedded) {
          await _emitDeliveryMessage(outcome);
        }
        return true;
      }

      final perNotes = <String, String>{};
      if (state.profile.showsPersonalNotes) {
        for (final id in recipientIdsToSend) {
          if (!state.selectedIds.contains(id)) continue;
          final personal = state.perRecipientNotes[id];
          if (personal != null && personal.trim().isNotEmpty) {
            perNotes[id] = personal.trim();
          }
        }
      }
      final composedNote = state.note.trim();
      // Accounts first: when that fails, nobody was sent anything.
      final result = recipientIdsToSend.isEmpty
          ? null
          : await forwardCase.forwardBeacon(
              beaconId: state.beaconId,
              recipientIds: recipientIdsToSend,
              preapprove: canPreapprove && state.preapprove,
              note: composedNote.isEmpty ? null : composedNote,
              perRecipientNotes: perNotes.isEmpty ? null : perNotes,
              context: state.context.isEmpty ? null : state.context,
              attributionParentEdgeIds: attributionParentEdgeIds,
            );
      final (:links, :failedIds) = await _forwardToPlaceholders(placeholders);
      final availabilitySkippedRecipientIds = requestedRecipientIds
          .where(
            (id) =>
                localAvailabilitySkipped.contains(id) ||
                (result?.availabilitySkippedRecipientIds.contains(id) ?? false),
          )
          .toList();
      final outcome = _buildDeliveryOutcome(
        requestedRecipientIds: requestedRecipientIds,
        deliveredRecipientIds: result?.deliveredRecipientIds ?? const [],
        availabilitySkippedRecipientIds: availabilitySkippedRecipientIds,
        alreadyForwardedRecipientIds:
            result?.alreadyForwardedRecipientIds ?? const [],
        blockedSkippedRecipientIds:
            result?.blockedSkippedRecipientIds ?? const [],
      );
      if (!isClosed) {
        emit(
          state.copyWith(
            // Kept for the retry of a failed link.
            preapprove: failedIds.isNotEmpty && state.preapprove,
            handoverLinks: links,
            lastDeliveryOutcome: outcome,
            status: const StateIsSuccess(),
          ),
        );
      }
      if (!embedded && requestedRecipientIds.isNotEmpty) {
        await _emitDeliveryMessage(outcome);
      }
      if (failedIds.isNotEmpty) {
        _effects.emit(
          ShowMessage(
            ForwardLinksFailedMessage([
              for (final person in placeholders)
                if (failedIds.contains(person.id)) person.displayName,
            ]),
          ),
        );
      }
      // Standalone D7: reload chain and show the chain. Embedded create
      // pops immediately; skip the second full load. Whoever got no link stays
      // picked, with their note, in the list.
      if (!embedded &&
          (outcome.deliveredRecipientIds.isNotEmpty ||
              placeholders.isNotEmpty)) {
        await reloadCandidates();
        if (!isClosed) {
          emit(
            state.copyWith(
              showsChain: failedIds.isEmpty,
              tagFilter: {},
              lastDeliveredRecipientIds: outcome.deliveredRecipientIds,
              selectedIds: failedIds,
              perRecipientNotes: {
                for (final MapEntry(:key, :value)
                    in state.perRecipientNotes.entries)
                  if (failedIds.contains(key)) key: value,
              },
              note: failedIds.isEmpty ? '' : state.note,
            ),
          );
        }
      }
      // The editor reports its own embedded send; Posts are not offered for.
      if (!embedded &&
          state.profile != ForwardTargetProfile.post &&
          outcome.deliveredRecipientIds.isNotEmpty) {
        reportNotificationMoment(NotificationOfferTrigger.requestShared);
      }
      return true;
    } catch (e) {
      if (embedded && !isClosed) {
        emit(
          state.copyWith(
            lastDeliveryOutcome: _buildDeliveryOutcome(
              requestedRecipientIds: requestedRecipientIds,
              deliveredRecipientIds: const [],
              availabilitySkippedRecipientIds: const [],
              failed: true,
            ),
            status: const StateIsSuccess(),
          ),
        );
      }
      _emitSnackError(e);
      return false;
    } finally {
      _suppressForwardChangeReload = false;
    }
  }
}
