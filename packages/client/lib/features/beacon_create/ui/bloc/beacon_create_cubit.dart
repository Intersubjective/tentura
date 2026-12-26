import 'dart:async' show Completer, Timer, unawaited;
import 'dart:math' show max;

import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:get_it/get_it.dart';
import 'package:tentura_root/domain/capability/capability_slugs.dart';
import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/beacon_creation_context.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_root/domain/entity/localizable.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/beacon_schedule.dart';
import 'package:tentura/domain/entity/coordinates.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/post_bud_result.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/port/beacon_image_port.dart';
import 'package:tentura/domain/use_case/beacon_create_case.dart';
import 'package:tentura/domain/use_case/beacon_hierarchy_case.dart';
import 'package:tentura/features/beacon/domain/beacon_hierarchy_exception.dart';
import 'package:tentura/features/beacon/domain/exception.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/domain/use_case/message_prefill_case.dart';
import 'package:tentura/domain/use_case/post_bud_case.dart';
import 'package:tentura/domain/use_case/post_publish_case.dart';
import 'package:tentura/features/beacon_plan/domain/entity/plan_fork_copy.dart';
import 'package:tentura/features/beacon_threads/domain/entity/committed_mention.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/util/string_input_validator.dart'
    show StringInputValidator;

import '../message/beacon_create_message.dart';
import 'beacon_create_state.dart';
import 'package:tentura/features/notification/ui/report_notification_moment.dart';

export 'package:tentura/ui/bloc/state_base.dart';

export 'beacon_create_state.dart';

class BeaconCreateCubit extends Cubit<BeaconCreateState> {
  BeaconCreateCubit({
    this.kind = BeaconKind.request,
    BeaconCreateCase? beaconCreateCase,
    BeaconHierarchyCase? hierarchyCase,
    PostPublishCase? postPublishCase,
    MessagePrefillCase? messagePrefillCase,
    PostBudCase? postBudCase,
    this.postBuddingEnabled = kPostBuddingEnabled,
    BeaconCreationContext? childCreationContext,
    String? draftBeaconIdToLoad,
    String? editBeaconIdToLoad,
    String? forkSourceIdToLoad,
    this._forkPlanStepTimes,
    List<String> forkFactIds = const [],
    this._forkTitle,
    UiEffectPort? effects,
    DateTime Function()? clock,
  }) : _case = beaconCreateCase ?? GetIt.I<BeaconCreateCase>(),
       _clock = clock ?? DateTime.now,
       _hierarchyCase =
           hierarchyCase ??
           (childCreationContext != null
               ? GetIt.I<BeaconHierarchyCase>()
               : null),
       _injectedPostPublishCase = postPublishCase,
       _injectedPrefillCase = messagePrefillCase,
       _injectedPostBudCase = postBudCase,
       _effects = effects ?? GetIt.I<UiEffectPort>(),
       super(
         BeaconCreateState(
           creationContext: childCreationContext,
           forkFactIds: forkFactIds,
           status:
               (draftBeaconIdToLoad != null &&
                       draftBeaconIdToLoad.isNotEmpty) ||
                   (editBeaconIdToLoad != null &&
                       editBeaconIdToLoad.isNotEmpty) ||
                   (forkSourceIdToLoad != null && forkSourceIdToLoad.isNotEmpty)
               ? StateStatus.isLoading
               : const StateIsSuccess(),
         ),
       ) {
    if (draftBeaconIdToLoad != null && draftBeaconIdToLoad.isNotEmpty) {
      unawaited(Future<void>.microtask(() => loadDraft(draftBeaconIdToLoad)));
    } else if (editBeaconIdToLoad != null && editBeaconIdToLoad.isNotEmpty) {
      unawaited(Future<void>.microtask(() => loadEdit(editBeaconIdToLoad)));
    } else if (forkSourceIdToLoad != null && forkSourceIdToLoad.isNotEmpty) {
      unawaited(
        Future<void>.microtask(() => loadForkSource(forkSourceIdToLoad)),
      );
    } else if (childCreationContext != null) {
      unawaited(Future<void>.microtask(_initChildComposer));
    }
    if (childCreationContext != null) {
      unawaited(Future<void>.microtask(_loadChildParentTitle));
    }
  }

  /// A Post is composed in the room composer, not in the request form.
  final BeaconKind kind;

  final BeaconCreateCase _case;

  final BeaconHierarchyCase? _hierarchyCase;

  final PostPublishCase? _injectedPostPublishCase;

  /// Resolved on first use: drafting a Post never publishes.
  PostPublishCase? get _postPublishCase =>
      _injectedPostPublishCase ??
      (kind == BeaconKind.post ? GetIt.I<PostPublishCase>() : null);

  final MessagePrefillCase? _injectedPrefillCase;

  MessagePrefillCase get _prefillCase =>
      _injectedPrefillCase ?? GetIt.I<MessagePrefillCase>();

  final PostBudCase? _injectedPostBudCase;

  PostBudCase get _postBudCase =>
      _injectedPostBudCase ?? GetIt.I<PostBudCase>();

  /// `kPostBuddingEnabled`, injectable so tests can open the gate.
  final bool postBuddingEnabled;

  /// Latch for [submitBud]: a repeat tap while one runs is dropped.
  bool _budSubmitBusy = false;

  final UiEffectPort _effects;

  Completer<String?>? _draftCreateInFlight;

  /// A copy (#493): the source to lineage-fork at the copy's first save;
  /// null once forked (or for any other editor).
  String? _forkSourceId;

  /// Plan step times chosen before the copy opened; null copies no plan.
  final List<PlanStepTime>? _forkPlanStepTimes;

  /// Localized «Copy of …» title for the copy.
  final String Function(String sourceTitle)? _forkTitle;

  /// Today for «Create from this request»; injectable for tests.
  final DateTime Function() _clock;

  /// The copy as it opened; while the form still matches it nothing is
  /// saved, so opening and leaving an untouched copy leaves no draft.
  BeaconCreateState? _forkBaseline;
  BeaconCreateState? _requestDraftBaseline;
  bool _descriptionLimitRefused = false;

  static int postBodyLength(String body) => body.trim().characters.length;

  static bool _postBodyTooLong(String body) =>
      postBodyLength(body) > kBeaconDescriptionMaxLength;

  bool get descriptionTooLong =>
      _descriptionLimitRefused ||
      (kind == BeaconKind.post && _postBodyTooLong(state.description));

  /// Latch for [saveEdit]: overlapping calls join the in-flight persist
  /// instead of starting a second update (GitHub #174 double-tap).
  Future<void>? _saveEditInFlight;

  /// Latches for the user-initiated draft save, publish and send: a repeat
  /// call while one is running is dropped, so a double tap sends one request
  /// (GitHub #242). Unlike [_saveEditInFlight] the repeat does not join the
  /// run, because its caller would repeat the navigation that follows it.
  Future<void>? _draftSaveInFlight;
  bool _makeLiveBusy = false;
  bool _sendRequestBusy = false;
  bool _publishPostBusy = false;

  Timer? _autosaveTimer;

  String _autosaveContext = '';

  bool _autosaveArmed = false;

  bool _autosaveAfterInFlight = false;

  /// Set by [discardDraft] and [deleteDraft]: the user threw the request
  /// away, so no autosave may bring a draft back (#428, #625).
  bool _discarded = false;

  BeaconSaveCommand? _exactRetrySnapshot;

  Timer? _postDraftTimer;
  Future<void>? _postWrites;
  final _postDeliveredRecipients = <String>{};
  int _postRevision = 0;
  int _postSavedRevision = 0;
  final _postAttachmentIds = <RoomPendingUpload, String>{};

  /// Loads the title of the Request a new child request will belong to into
  /// [BeaconCreateState.childParentTitle], for the «Child request of …» line
  /// (#735). It stays empty for a Post bud or when the parent cannot be read.
  Future<void> _loadChildParentTitle() async {
    final parentId = switch (state.creationContext) {
      BeaconCreationContextChild(:final parentBeaconId) => parentBeaconId,
      BeaconCreationContextPromotedChild(:final parentBeaconId) =>
        parentBeaconId,
      _ => null,
    };
    if (parentId == null || parentId.isEmpty) return;
    final String title;
    try {
      final parent = await _case.fetchById(parentId);
      if (parent.kind == BeaconKind.post) return;
      title = parent.title.trim();
    } on Object {
      // The line is a hint; the form works without it.
      return;
    }
    if (title.isEmpty || isClosed) return;
    emit(state.copyWith(childParentTitle: title));
  }

  Future<void> _initChildComposer() async {
    final context = state.creationContext;
    final hierarchy = _hierarchyCase;
    if (context == null || hierarchy == null || isClosed) return;
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      if (postBuddingEnabled && (state.draftId ?? '').isEmpty) {
        final parentId = switch (context) {
          BeaconCreationContextChild(:final parentBeaconId) => parentBeaconId,
          BeaconCreationContextPromotedChild(:final parentBeaconId) =>
            parentBeaconId,
          _ => null,
        };
        if (parentId != null) {
          final parent = await _case.fetchById(parentId);
          if (isClosed) return;
          if (parent.kind == BeaconKind.post) {
            final sourceId = switch (context) {
              BeaconCreationContextPromotedChild(:final sourceMessageId) =>
                sourceMessageId,
              _ => '',
            };
            await _initPostBud(
              postId: parentId,
              sourceMessageId: sourceId,
              post: parent,
            );
            return;
          }
        }
      }
      final session = await hierarchy.openComposer(
        creationContext: context,
        restoredDraftBeaconId: state.draftId,
      );
      if (isClosed) return;
      final seed = session.descriptionSeed;
      // A one-line source message also gives the title, cut by the same rule
      // as a Post bud (#735); the message stays the description as before,
      // and a longer message gives no title.
      final prefill =
          seed != null && !seed.trim().contains('\n') && state.title.isEmpty
          ? MessagePrefillCase.fromText(seed)
          : null;
      emit(
        state.copyWith(
          clientCommandId: session.clientCommandId,
          promotionSource: session.promotionSource,
          title: prefill?.title ?? state.title,
          description: seed ?? state.description,
          status: const StateIsSuccess(),
        ),
      );
      validate();
    } catch (e) {
      _emitSnackError(e);
    }
  }

  /// The parent is a Post: optionally prefill from an own source message and
  /// load whom to invite. Nothing is saved before [submitBud].
  Future<void> _initPostBud({
    required String postId,
    required String sourceMessageId,
    required Beacon post,
  }) async {
    var title = state.title;
    var description = state.description;
    final source = sourceMessageId.trim();
    if (source.isNotEmpty) {
      final prefill = await _prefillCase.sourceMessage(
        parentBeaconId: postId,
        sourceMessageId: source,
      );
      if (isClosed) return;
      title = prefill.title;
      description = prefill.description;
    }
    if (isClosed) return;
    emit(
      state.copyWith(
        title: title,
        description: description,
        isDiscoverable: false,
        postBud: PostBudForm(
          postId: postId,
          sourceMessageId: source,
          clientCommandId: _postBudCase.newClientCommandId(),
          postForwardingClosed:
              post.forwardPolicy == BeaconForwardPolicyValue.closed,
          postAuthorId: post.author.id,
        ),
        status: const StateIsSuccess(),
      ),
    );
    validate();
    await _loadBudFacts(postId);
  }

  /// The Post's facts for the «Facts to bring» checklist; a failed read
  /// leaves the checklist out (see [_readFacts]).
  Future<void> _loadBudFacts(String postId) async {
    final facts = await _readFacts(postId);
    final bud = state.postBud;
    if (facts == null || bud == null || isClosed) return;
    emit(state.copyWith(postBud: bud.copyWith(facts: facts)));
  }

  void setBudFactIds(List<String> factIds) {
    final bud = state.postBud;
    if (bud == null) return;
    emit(state.copyWith(postBud: bud.copyWith(factIds: factIds)));
  }

  void setBudClosePost(bool value) {
    final bud = state.postBud;
    if (bud == null) return;
    emit(state.copyWith(postBud: bud.copyWith(closePostChoice: value)));
  }

  /// Buds the Request from the Post message. Returns the result once the
  /// server answered (navigation stays with the caller), null when nothing
  /// was sent or it failed. A repeat call while one runs is dropped; a retry
  /// after a failure reuses the same `clientCommandId`, so the server replays
  /// instead of budding twice. The invitees are the ones ticked in
  /// [forwardCubit], the invite step's picker; nothing is sent until its
  /// members have loaded.
  Future<PostBudResult?> submitBud({
    required String context,
    required ForwardCubit forwardCubit,
  }) async {
    if (_budSubmitBusy) return null;
    _budSubmitBusy = true;
    try {
      return await _submitBud(context: context, invite: forwardCubit.state);
    } finally {
      _budSubmitBusy = false;
    }
  }

  Future<PostBudResult?> _submitBud({
    required String context,
    required ForwardState invite,
  }) async {
    final bud = state.postBud;
    if (bud == null || isClosed || !invite.candidatesLoad.isLoaded) {
      return null;
    }
    validate();
    if (state.publishBlocker != null) {
      revealValidationHints();
      return null;
    }
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      final description = state.description.trim();
      final location = state.location.trim();
      final source = bud.sourceMessageId.trim();
      final result = await _postBudCase.budFromPost(
        postId: bud.postId,
        sourceMessageId: source.isEmpty ? null : source,
        clientCommandId: bud.clientCommandId,
        title: state.title.trim(),
        description: description.isEmpty ? null : description,
        context: context.isEmpty ? null : context,
        coordinates: state.coordinates,
        startAt: state.startAt,
        endAt: state.endAt,
        tags: state.tags.isEmpty ? null : state.tags.join(','),
        needs: state.needs.isEmpty ? null : state.needs.join(','),
        primaryNeedSlug: state.primaryNeedSlug,
        addressLabel: location.isEmpty ? null : location,
        isDiscoverable: state.isDiscoverable,
        invitees: bud.invitees(invite),
        closePost: bud.closePost(invite),
        factIds: bud.factIds,
      );
      if (!isClosed) {
        emit(
          state.copyWith(
            draftId: result.childBeaconId,
            isLive: result.childBeaconId != null,
            status: const StateIsSuccess(),
          ),
        );
      }
      return result;
    } catch (e) {
      _emitSnackError(e);
      return null;
    }
  }

  bool get _usesChildSaveFlow =>
      state.isChildMode &&
      state.clientCommandId != null &&
      (state.draftId == null || state.draftId!.isEmpty);

  BeaconChildSaveCommand? _childSaveCommand({
    required String context,
    required String id,
    required bool draftSafeTitle,
    bool draft = false,
  }) {
    final creationContext = state.creationContext;
    if (creationContext == null) {
      return null;
    }
    return BeaconChildSaveCommand(
      creationContext: creationContext,
      clientCommandId: state.clientCommandId ?? '',
      saveCommand: _command(
        context: context,
        id: id,
        draftSafeTitle: draftSafeTitle,
        draft: draft,
      ),
      exactRetrySnapshot: _exactRetrySnapshot,
    );
  }

  void _clearExactRetrySnapshot() => _exactRetrySnapshot = null;

  void _rememberExactRetrySnapshot(BeaconSaveCommand command) {
    if (_usesChildSaveFlow && command.fields.id.isEmpty) {
      _exactRetrySnapshot = command;
    }
  }

  /// Shows [error] as a snackbar without touching the cubit status.
  void reportError(Object error) => _effects.emit(ShowError(error));

  void _emitSnackError(Object error) {
    final userFacingError = switch (error) {
      BeaconChildPromotionConflict(:final existingChildBeaconId) =>
        BeaconSourceAlreadyPromotedException(
          existingChildBeaconId: existingChildBeaconId,
        ),
      _ => error,
    };
    if (userFacingError is RemoteApiException &&
        userFacingError.code == '1301' &&
        userFacingError.message == 'Description is too long') {
      _descriptionLimitRefused = true;
    } else {
      _effects.emit(ShowError(userFacingError));
    }
    if (!isClosed) {
      emit(state.copyWith(status: const StateIsSuccess()));
    }
  }

  void _emitSnackMessage(LocalizableMessage message) {
    _effects.emit(ShowMessage(message));
    if (!isClosed) {
      emit(state.copyWith(status: const StateIsSuccess()));
    }
  }

  void _emitNavigateBack() {
    _effects.emit(const NavigateBack());
    if (!isClosed) {
      emit(state.copyWith(status: const StateIsSuccess()));
    }
  }

  void setAutosaveContext(String context) {
    _autosaveContext = context;
    _autosaveArmed = true;
  }

  void revealValidationHints() {
    if (!isClosed && !state.showValidationHints) {
      emit(state.copyWith(showValidationHints: true));
    }
  }

  void _scheduleAutosave() {
    if (!_autosaveArmed) return;
    if (!_shouldQuietPersist) return;
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(const Duration(seconds: 1), () {
      unawaited(_quietPersist());
    });
  }

  Future<void> flushAutosave() async {
    _autosaveTimer?.cancel();
    _autosaveTimer = null;
    await _draftSaveInFlight;
    await _quietPersist();
  }

  /// Whether leaving the editor now keeps a draft: one already exists or is
  /// being created, or the form is complete enough for autosave to save it.
  /// A shorter form is not kept, so the editor must not offer «Keep draft»
  /// for it (#607).
  bool get keepsDraftOnLeave {
    if (state.draftId?.isNotEmpty ?? false) return true;
    if (_draftCreateInFlight != null) return true;
    return _shouldQuietPersist;
  }

  bool _postHasContent = false;

  /// Whether the browser should warn before unload (#1059): form text that is
  /// not yet on the server, or waiting on the autosave debounce.
  bool get hasUnpersistedEdits {
    if (isClosed || _discarded) return false;
    if (kind == BeaconKind.post) {
      if (state.isLive) return false;
      if (!_postHasContent && state.draftId == null) return false;
      if (_postDraftTimer?.isActive ?? false) return true;
      if (_draftCreateInFlight != null) return true;
      return state.isAutosaving ||
          _postRevision != _postSavedRevision ||
          state.postAttachments.any((item) => item.attachmentId == null);
    }
    if (state.isEditMode || state.isLive || state.isPostBud) return false;
    if (isUntouchedCopy) return false;
    final baseline = _requestDraftBaseline;
    return baseline == null
        ? state.title.trim().isNotEmpty || state.description.trim().isNotEmpty
        : _draftContent(state) != baseline;
  }

  /// Autosave only once the server would accept the draft: a standalone
  /// request needs a description (`BeaconCreationPolicy`), so saving right
  /// after the title was typed failed and left a sticky "Description is
  /// required" error snackbar over the form while the user was still typing
  /// (UI review, creation flow). Child requests may have an empty one.
  bool get _shouldQuietPersist {
    if (isClosed || _discarded || state.isEditMode || state.isLive) {
      return false;
    }
    if (state.isPostBud) return false;
    if (isUntouchedCopy) return false;
    if (state.title.trim().length < kTitleMinLength) return false;
    return state.isChildMode || state.description.trim().isNotEmpty;
  }

  Future<void> _quietPersist() async {
    if (!_shouldQuietPersist || !hasUnpersistedEdits) return;
    if (_draftSaveInFlight != null) {
      // Issue #164: re-run once the in-flight persist lands, or an edit made
      // meanwhile (e.g. an image removal) would never be saved.
      _autosaveAfterInFlight = true;
      return;
    }
    await saveDraft(
      context: _autosaveContext,
      showMessage: false,
      quiet: true,
    );
  }

  @override
  Future<void> close() {
    _autosaveTimer?.cancel();
    _postDraftTimer?.cancel();
    return super.close();
  }

  static String _draftSafeTitle(String raw) {
    final t = raw.trim();
    if (t.length >= kTitleMinLength) {
      return t;
    }
    return 'Draft';
  }

  Future<void> loadDraft(String id) async {
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      final beacon = await _case.fetchById(id);
      if (beacon.status != BeaconStatus.draft) {
        _emitSnackError(Exception('Request is not a draft'));
        return;
      }
      _postHasContent =
          beacon.description.trim().isNotEmpty ||
          beacon.postDraftAttachments.isNotEmpty;
      _postSavedRevision = _postRevision;
      final loaded = _loadedState(beacon).copyWith(
        draftId: beacon.id,
        postForwardPolicy: beacon.forwardPolicy,
        postLifetimeHours: beacon.postLifetimeHours ?? 72,
        postAttachments: beacon.postDraftAttachments,
      );
      _requestDraftBaseline = _draftContent(loaded);
      emit(loaded);
      validate();
      unawaited(_showDraftFacts(beacon.id));
    } catch (e) {
      _emitSnackError(e);
    }
  }

  /// The facts reach the section through the fact list query; it is a hint,
  /// so a missing collaborator or a failed read leaves the section empty.
  Future<List<BeaconFactCard>?> _readFacts(String beaconId) async {
    if (!GetIt.I.isRegistered<BeaconThreadsCase>()) return null;
    try {
      return await GetIt.I<BeaconThreadsCase>().fetchFactCards(beaconId);
    } on Object {
      return null;
    }
  }

  Future<void> _showDraftFacts(String beaconId, {int? ticked}) async {
    final facts = await _readFacts(beaconId);
    if (facts == null || isClosed) return;
    emit(
      state.copyWith(
        broughtFacts: facts,
        // This count describes the fork, not subsequent edits to its facts.
        factsNotBrought: ticked == null
            ? state.factsNotBrought
            : max(0, ticked - facts.length),
      ),
    );
  }

  Future<void> _showTickedFacts(String sourceId) async {
    final ids = state.forkFactIds;
    if (ids.isEmpty) return;
    final facts = await _readFacts(sourceId);
    if (facts == null || isClosed || _forkSourceId == null) return;
    emit(
      state.copyWith(
        broughtFacts: [
          for (final f in facts)
            if (state.forkFactIds.contains(f.id)) f,
        ],
      ),
    );
  }

  /// ✕ on a brought fact: before the fork it only edits the selection; for a
  /// draft it removes the fact from the draft.
  Future<void> removeBroughtFact(String factCardId) async {
    final draftId = state.draftId;
    if (_forkSourceId != null || draftId == null) {
      emit(
        state.copyWith(
          forkFactIds: [
            for (final id in state.forkFactIds)
              if (id != factCardId) id,
          ],
          broughtFacts: [
            for (final f in state.broughtFacts)
              if (f.id != factCardId) f,
          ],
        ),
      );
      return;
    }
    try {
      await GetIt.I<BeaconThreadsCase>().removeFact(
        beaconId: draftId,
        factCardId: factCardId,
      );
    } catch (e) {
      _emitSnackError(e);
      return;
    }
    await _showDraftFacts(draftId);
  }

  /// Opens a local copy of [id] (#493): the server draft is forked only at
  /// the first edit or save.
  Future<void> loadForkSource(String id) async {
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      final source = await _case.fetchById(id);
      if (kind == BeaconKind.post) {
        final (body, previews) = await _postCopyContent(source);
        if (!isClosed) _adoptPostSource(source, body, previews);
        return;
      }
      final forkTitle = _forkTitle;
      final title = _cutCodeUnits(
        forkTitle == null ? source.title : forkTitle(source.title),
        kBeaconTitleMaxLength,
      );
      _forkSourceId = source.id;
      // A When? that is already over is not copied: the copy opens as
      // Anytime. Dates are compared by calendar day, so today still counts.
      final last = source.endAt ?? source.startAt;
      final today = _calendarDay(_clock());
      final keepWhen = last == null || !_calendarDay(last).isBefore(today);
      final startAt = keepWhen ? source.startAt : null;
      final endAt = keepWhen ? source.endAt : null;
      // The source's images are re-uploaded by the fork; until then the copy
      // shows none rather than pointing at the source's.
      emit(
        _loadedState(source).copyWith(
          title: title,
          lineageParentBeaconId: source.id,
          forkSourceTitle: source.title,
          images: const [],
          coverKey: null,
          coverThumb: null,
          initialServerImageIds: const {},
          startAt: startAt,
          endAt: endAt,
          deadlineDate: keepWhen ? source.deadlineDate : null,
          cachedDeadlineDate: keepWhen ? source.deadlineDate : null,
          cachedDeadlineAt: startAt == null ? endAt : null,
          cachedEventStartAt: startAt,
          cachedEventEndAt: startAt != null ? endAt : null,
        ),
      );
      validate();
      _forkBaseline = _comparable(state);
      unawaited(_showTickedFacts(source.id));
    } catch (e) {
      _leaveRefusedEdit(ShowError(e));
    }
  }

  /// A published Post keeps its content in the root message, not the draft.
  /// Only a textless copy needs file previews before the server fork.
  Future<(String, List<RoomPendingUpload>)> _postCopyContent(
    Beacon post,
  ) async {
    final rootId = post.postRootMessageId;
    if (rootId == null) {
      return (
        post.description,
        post.description.trim().isEmpty
            ? post.postDraftAttachments
            : const <RoomPendingUpload>[],
      );
    }
    final root = await GetIt.I<BeaconThreadsCase>().fetchMessageTarget(
      beaconId: post.id,
      messageId: rootId,
    );
    if (root == null) {
      throw const BeaconFetchException('The Post text is unavailable');
    }
    return (
      root.body,
      [
        if (root.body.trim().isEmpty)
          for (final attachment in root.attachments)
            RoomPendingUpload.saved(
              attachmentId: attachment.id,
              fileName: attachment.fileName,
              mimeType: attachment.mime,
              imageUrl: attachment.isImage && attachment.imageId.isNotEmpty
                  ? serverImageUrl(
                      authorId: attachment.imageAuthorId,
                      imageId: attachment.imageId,
                    )
                  : null,
            ),
      ],
    );
  }

  void _adoptPostSource(
    Beacon source,
    String body,
    List<RoomPendingUpload> previews,
  ) {
    _forkSourceId = source.id;
    _postHasContent = body.trim().isNotEmpty || previews.isNotEmpty;
    emit(
      state.copyWith(
        lineageParentBeaconId: source.id,
        description: body,
        postAttachments: previews,
        postForwardPolicy: source.forwardPolicy,
        postLifetimeHours: source.postLifetimeHours ?? 72,
        status: const StateIsSuccess(),
      ),
    );
  }

  /// True while a «Create from this request» copy is still exactly as it
  /// opened and has no server draft yet.
  bool get isUntouchedCopy {
    final baseline = _forkBaseline;
    return _forkSourceId != null &&
        baseline != null &&
        _comparable(state) == baseline;
  }

  /// [s] without the save / validation bookkeeping, so only form content
  /// counts as an edit.
  static BeaconCreateState _comparable(BeaconCreateState s) => s.copyWith(
    isAutosaving: false,
    lastAutosavedAt: null,
    showValidationHints: false,
    canTryToPublish: false,
    broughtFacts: const [],
    factsNotBrought: 0,
    status: const StateIsSuccess(),
  );

  // Compare only editable fields; server ids, save status, and asynchronously
  // loaded facts do not represent edits to a persisted draft.
  static BeaconCreateState _draftContent(BeaconCreateState s) =>
      const BeaconCreateState().copyWith(
        title: s.title,
        description: s.description,
        tags: s.tags,
        needs: s.needs,
        primaryNeedSlug: s.primaryNeedSlug,
        coordinates: s.coordinates,
        location: s.location,
        startAt: s.startAt,
        endAt: s.endAt,
        deadlineDate: s.deadlineDate,
        isDiscoverable: s.isDiscoverable,
        images: s.images,
        coverSource: s.coverSource,
        coverKey: s.coverKey,
        coverThumb: s.coverThumb,
      );

  void _acceptDraftSave(BeaconCreateState submitted, BeaconCreateState saved) {
    if (kind == BeaconKind.request) {
      _requestDraftBaseline = _draftContent(
        _draftContent(state) == _draftContent(submitted) ? saved : submitted,
      );
    }
    emit(saved);
  }

  static DateTime _calendarDay(DateTime value) {
    final local = value.toLocal();
    return DateTime(local.year, local.month, local.day);
  }

  /// [s] cut to at most [max] UTF-16 code units (the unit the server checks),
  /// never between the two halves of a surrogate pair.
  static String _cutCodeUnits(String s, int max) {
    if (s.length <= max) return s;
    var end = max;
    final last = s.codeUnitAt(end - 1);
    if (last >= 0xD800 && last <= 0xDBFF) end--;
    return s.substring(0, end);
  }

  Future<void> loadEdit(String id) async {
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      final beacon = await _case.fetchById(id);
      if (!beacon.status.allowsEdit) {
        _leaveRefusedEdit(const ShowMessage(BeaconNotEditableMessage()));
        return;
      }
      emit(
        _loadedState(beacon).copyWith(
          editId: beacon.id,
          cachedEventStartAt: beacon.startAt,
          cachedEventEndAt: beacon.startAt != null ? beacon.endAt : null,
        ),
      );
      validate();
    } catch (e) {
      _leaveRefusedEdit(ShowError(e));
    }
  }

  /// Leaves the editor when an edit cannot be loaded, so the screen never
  /// falls back to an empty create form whose autosave would create a new
  /// draft (#348).
  void _leaveRefusedEdit(UiEffect notice) {
    _effects
      ..emit(notice)
      ..emit(const NavigateBack());
    if (!isClosed) {
      emit(state.copyWith(status: const StateIsSuccess()));
    }
  }

  BeaconCreateState _loadedState(Beacon beacon) {
    final coords = beacon.coordinates;
    final coordinates = coords != null && coords.isNotEmpty ? coords : null;
    return state.copyWith(
      lineageParentBeaconId: beacon.lineageParentBeaconId,
      title: beacon.title,
      description: beacon.description,
      tags: beacon.tags,
      needs: beacon.needs,
      coordinates: coordinates,
      location: coordinates != null ? beacon.addressLabel ?? '' : '',
      startAt: beacon.startAt,
      endAt: beacon.endAt,
      deadlineDate: beacon.deadlineDate,
      cachedDeadlineAt: beacon.startAt == null ? beacon.endAt : null,
      cachedDeadlineDate: beacon.deadlineDate,
      primaryNeedSlug: beacon.primaryNeedSlug,
      coverKey: beacon.coverImage?.key,
      coverSource: beacon.coverSource,
      coverThumb: beacon.coverThumb,
      images: [...beacon.images],
      initialServerImageIds: {
        for (final img in beacon.images)
          if (img.id.isNotEmpty) img.id,
      },
      isDiscoverable: beacon.isDiscoverable,
      status: StateStatus.isSuccess,
    );
  }

  /// A failed save also drops the previous save's time, so the footer does
  /// not say "Draft saved" beside the failure (#494).
  BeaconCreateState get _afterFailedSave =>
      state.copyWith(isAutosaving: false, lastAutosavedAt: null);

  /// Takes the fork's id and the images it re-uploaded, keeping any photo
  /// picked locally before the fork landed.
  BeaconCreateState _adoptFork(Beacon forked) {
    final local = [
      for (final img in state.images)
        if (img.id.isEmpty) img,
    ];
    final localCover = state.coverImage;
    return state.copyWith(
      draftId: forked.id,
      images: [...forked.images, ...local],
      coverKey: localCover?.key ?? forked.coverImage?.key,
      coverThumb: localCover != null ? state.coverThumb : forked.coverThumb,
      initialServerImageIds: {
        for (final img in forked.images)
          if (img.id.isNotEmpty) img.id,
      },
    );
  }

  BeaconCreateState _applyServerMedia(
    BeaconCreateState from,
    Beacon beacon,
    List<ImageEntity> published, {
    ImageEntity? coverThumb,
    BeaconSaveCommand? sent,
  }) {
    final serverIds = {
      for (final img in published)
        if (img.id.isNotEmpty) img.id,
    };
    if (sent != null && _mediaDiverged(from, sent)) {
      return _mergeStaleMedia(from, sent, published, coverThumb, serverIds);
    }
    return from.copyWith(
      images: published,
      coverKey: beacon.coverImage?.key,
      coverSource: beacon.coverSource,
      coverThumb: coverThumb ?? beacon.coverThumb,
      initialServerImageIds: serverIds,
      status: const StateIsSuccess(),
    );
  }

  /// Issue #164: media edited locally while [sent] was in flight.
  static bool _mediaDiverged(BeaconCreateState local, BeaconSaveCommand sent) {
    if (local.coverKey != sent.coverKey ||
        local.coverThumb?.key != sent.coverThumb?.key ||
        local.coverSource != sent.coverSource ||
        local.images.length != sent.images.length) {
      return true;
    }
    for (var i = 0; i < local.images.length; i++) {
      if (local.images[i].key != sent.images[i].key) return true;
    }
    return false;
  }

  /// Keeps the newer local media (removals, reorder, cover choice) and only
  /// adopts server ids for images that [sent] staged, so the follow-up save
  /// neither restores deleted images nor re-uploads staged ones.
  static BeaconCreateState _mergeStaleMedia(
    BeaconCreateState local,
    BeaconSaveCommand sent,
    List<ImageEntity> published,
    ImageEntity? publishedThumb,
    Set<String> serverIds,
  ) {
    // Reconcile keeps `published` index-aligned with `sent.images`.
    final staged = <String, ImageEntity>{
      if (published.length == sent.images.length)
        for (var i = 0; i < published.length; i++)
          sent.images[i].key: published[i],
    };
    final localCover = local.coverKey;
    final localThumb = local.coverThumb;
    return local.copyWith(
      images: [for (final img in local.images) staged[img.key] ?? img],
      coverKey: localCover == null
          ? null
          : staged[localCover]?.key ?? localCover,
      coverThumb: localThumb != null && localThumb.key == sent.coverThumb?.key
          ? publishedThumb ?? localThumb
          : localThumb,
      initialServerImageIds: serverIds,
      status: const StateIsSuccess(),
    );
  }

  ///
  ///
  void setTitle(String value) {
    if (state.title == value) return;
    emit(state.copyWith(title: value));
    validate();
    _scheduleAutosave();
  }

  ///
  ///
  void setDescription(String value) {
    if (state.description == value) return;
    _descriptionLimitRefused = false;
    emit(state.copyWith(description: value));
    validate();
    _scheduleAutosave();
  }

  void setNeeds(Set<String> value) {
    final needs = Set<String>.from(value);
    emit(
      state.copyWith(
        needs: needs,
        primaryNeedSlug: _promotedPrimary(needs, state.primaryNeedSlug),
      ),
    );
    _scheduleAutosave();
  }

  void removeNeed(String slug) {
    if (!state.needs.contains(slug)) {
      return;
    }
    final next = Set<String>.from(state.needs)..remove(slug);
    emit(
      state.copyWith(
        needs: next,
        primaryNeedSlug: _promotedPrimary(next, state.primaryNeedSlug),
      ),
    );
    _scheduleAutosave();
  }

  /// D-1/N3: keep a still-valid primary, otherwise promote the canonical-first
  /// remaining capability. Empty needs means no primary.
  static String? _promotedPrimary(Set<String> needs, String? current) {
    if (needs.isEmpty) return null;
    if (current != null && needs.contains(current)) return current;
    return canonicalFirstCapabilitySlug(needs);
  }

  ///
  ///
  void setDateRange({DateTime? startAt, DateTime? endAt}) {
    emit(
      state.copyWith(
        startAt: startAt,
        endAt: endAt,
        deadlineDate: null,
        cachedDeadlineDate: startAt == null && endAt != null
            ? null
            : state.cachedDeadlineDate,
        cachedEventStartAt: startAt ?? state.cachedEventStartAt,
        cachedEventEndAt: startAt != null ? endAt : state.cachedEventEndAt,
        cachedDeadlineAt: startAt == null && endAt != null
            ? endAt
            : state.cachedDeadlineAt,
      ),
    );
    _scheduleAutosave();
  }

  /// Deadline timing: only [endAt] is set ("needs to happen by"); `startAt` is
  /// cleared so the card derives a deadline (vs an event) from nullability.
  void setDeadline(DateTime? endAt, {bool dateOnly = false}) {
    final deadlineDate = dateOnly && endAt != null
        ? DateTime.utc(endAt.year, endAt.month, endAt.day)
        : null;
    emit(
      state.copyWith(
        startAt: null,
        endAt: endAt,
        deadlineDate: deadlineDate,
        cachedDeadlineDate: endAt == null
            ? state.cachedDeadlineDate
            : deadlineDate,
        cachedDeadlineAt: endAt ?? state.cachedDeadlineAt,
      ),
    );
    _scheduleAutosave();
  }

  /// Event timing: [startAt] is the moment it happens; [endAt] (optional) makes
  /// it a window. The card derives an event from a non-null [startAt].
  void setEventDates({required DateTime startAt, DateTime? endAt}) {
    emit(
      state.copyWith(
        startAt: startAt,
        endAt: endAt,
        deadlineDate: null,
        cachedEventStartAt: startAt,
        cachedEventEndAt: endAt,
      ),
    );
    _scheduleAutosave();
  }

  /// Puts the schedule (dates and the kind-switch caches) back to [snapshot]'s,
  /// e.g. when the When? sheet is closed without OK (#607).
  void restoreTiming(BeaconCreateState snapshot) {
    emit(
      state.copyWith(
        startAt: snapshot.startAt,
        endAt: snapshot.endAt,
        deadlineDate: snapshot.deadlineDate,
        cachedDeadlineDate: snapshot.cachedDeadlineDate,
        cachedDeadlineAt: snapshot.cachedDeadlineAt,
        cachedEventStartAt: snapshot.cachedEventStartAt,
        cachedEventEndAt: snapshot.cachedEventEndAt,
      ),
    );
    _scheduleAutosave();
  }

  /// Clears all schedule dates (flexible / no date).
  void clearTiming() {
    emit(state.copyWith(startAt: null, endAt: null, deadlineDate: null));
    _scheduleAutosave();
  }

  /// Switches the declared meaning of schedule dates without destroying the
  /// user's previously entered values while the editor is open.
  void setTimingKind(BeaconScheduleKind kind) {
    final s = state;
    switch (kind) {
      case BeaconScheduleKind.none:
        emit(s.copyWith(startAt: null, endAt: null, deadlineDate: null));
      case BeaconScheduleKind.deadline:
        final fromEventEnd = s.endAt ?? s.cachedEventEndAt;
        final fromEventStart = s.startAt ?? s.cachedEventStartAt;
        final picked = fromEventEnd ?? fromEventStart ?? s.cachedDeadlineAt;
        final date =
            s.deadlineDate ??
            (fromEventEnd == null && fromEventStart == null
                ? s.cachedDeadlineDate
                : null);
        emit(
          s.copyWith(
            startAt: null,
            endAt: picked,
            deadlineDate: date,
            cachedDeadlineDate: picked == null ? s.cachedDeadlineDate : date,
            cachedDeadlineAt: picked ?? s.cachedDeadlineAt,
          ),
        );
      case BeaconScheduleKind.event:
        final cachedStart = s.cachedEventStartAt;
        if (cachedStart != null) {
          emit(
            s.copyWith(
              startAt: cachedStart,
              endAt: s.cachedEventEndAt,
              deadlineDate: null,
            ),
          );
          return;
        }

        final promote = s.cachedDeadlineAt ?? s.endAt;
        if (promote != null) {
          emit(
            s.copyWith(
              startAt: promote,
              endAt: null,
              deadlineDate: null,
              cachedEventStartAt: promote,
              cachedEventEndAt: null,
            ),
          );
        } else {
          emit(s.copyWith(startAt: null, endAt: null, deadlineDate: null));
        }
    }
    _scheduleAutosave();
  }

  ///
  ///
  void setLocation(Coordinates? value, String locationName) {
    emit(
      state.copyWith(
        coordinates: value,
        location: locationName,
      ),
    );
    _scheduleAutosave();
  }

  void setDiscoverable(bool value) {
    emit(state.copyWith(isDiscoverable: value));
    _scheduleAutosave();
  }

  /// Cover
  ///
  /// Photo preference requires nothing; the resolver falls back on its own.
  void selectPhotoCoverSource() {
    emit(state.copyWith(coverSource: BeaconCoverSource.photo));
    _scheduleAutosave();
  }

  /// Symbol preference requires a resolvable primary; the stored photo
  /// selection is deliberately kept.
  void selectSymbolCoverSource() {
    if (!state.canSelectSymbolSource) return;
    emit(state.copyWith(coverSource: BeaconCoverSource.symbol));
    _scheduleAutosave();
  }

  /// D-4: only a capability already in [BeaconCreateState.needs] may be primary.
  void setPrimaryNeedSlug(String slug) {
    if (!state.needs.contains(slug)) return;
    emit(
      state.copyWith(
        primaryNeedSlug: slug,
        coverSource: BeaconCoverSource.symbol,
      ),
    );
    _scheduleAutosave();
  }

  void setCoverImageKey(String key) {
    if (state.images.every((image) => image.key != key)) return;
    emit(
      state.copyWith(
        coverKey: key,
        coverSource: BeaconCoverSource.photo,
        coverThumb: null,
      ),
    );
    _scheduleAutosave();
  }

  void clearCoverThumb() {
    emit(state.copyWith(coverThumb: null));
    _scheduleAutosave();
  }

  ///
  ///
  static const kMaxImagesPerBeacon = 10;

  Future<void> pickImages() => _pickImages(asCover: false);

  /// Picking from the cover block is an explicit cover choice, so the first
  /// newly picked photo takes the selection.
  Future<void> pickCoverPhoto() => _pickImages(asCover: true);

  Future<void> _pickImages({required bool asCover}) async {
    await flushAutosave();
    try {
      final picked = await _case.pickImages();
      if (isClosed || picked.isEmpty) return;
      final combined = <ImageEntity>[...state.images, ...picked];
      if (combined.length > kMaxImagesPerBeacon) {
        combined.length = kMaxImagesPerBeacon;
      }
      final requested = picked.first.key;
      final kept = combined.any((image) => image.key == requested);
      final String? cover;
      if (asCover && kept) {
        cover = requested;
      } else if (state.coverImage == null) {
        // First image becomes the cover; a later one never steals it.
        cover = combined.first.key;
      } else {
        cover = state.coverKey;
      }
      final coverChanged = cover != state.coverKey;
      emit(
        state.copyWith(
          images: combined,
          coverKey: cover,
          coverThumb: coverChanged ? null : state.coverThumb,
          coverSource: asCover && kept
              ? BeaconCoverSource.photo
              : state.coverSource,
        ),
      );
      _scheduleAutosave();
    } catch (e) {
      _emitSnackError(e);
    }
  }

  /// Re-crops the selected cover at 1:1 into `coverThumb` only. Cancelling
  /// preserves images, cover key, thumb, and source exactly.
  Future<void> adjustCoverCrop(ImageCropUiPort cropUi) async {
    final image = state.coverImage;
    if (image == null) return;
    await flushAutosave();
    try {
      final replacement = await _case.adjustCoverCrop(
        image: image,
        imageUrl: serverImageUrl(authorId: image.authorId, imageId: image.id),
        cropUi: cropUi,
      );
      if (isClosed || replacement == null) return;
      emit(state.copyWith(coverThumb: replacement));
      _scheduleAutosave();
    } catch (e) {
      _emitSnackError(e);
    }
  }

  ///
  ///
  void removeImage(int index) {
    final removed = state.images[index];
    final images = [...state.images]..removeAt(index);
    final coverRemoved = state.coverKey == removed.key;
    emit(
      state.copyWith(
        images: images,
        // Deleting the cover selects the first remaining image by list order;
        // deleting the last one clears the key but keeps the preference.
        coverKey: coverRemoved
            ? (images.isEmpty ? null : images.first.key)
            : state.coverKey,
        coverThumb: coverRemoved ? null : state.coverThumb,
      ),
    );
    _scheduleAutosave();
  }

  ///
  ///
  void clearAllImages() {
    emit(state.copyWith(images: [], coverKey: null, coverThumb: null));
    _scheduleAutosave();
  }

  ///
  ///
  void reorderImages(int oldIndex, int newIndex) {
    final images = [...state.images];
    final item = images.removeAt(oldIndex);
    images.insert(newIndex, item);
    emit(state.copyWith(images: images));
    _scheduleAutosave();
  }

  /// Same bounds as [StringInputValidator] title/description checks on the form.
  bool _stateMeetsBaseFormRequirements() => state.meetsPublishFormRequirements;

  ///
  ///
  void validate([bool formValid = false]) {
    final canPublish = formValid || _stateMeetsBaseFormRequirements();
    if (state.canTryToPublish != canPublish) {
      emit(state.copyWith(canTryToPublish: canPublish));
    }
  }

  Beacon _beaconPayload({
    required String context,
    required DateTime now,
    required String id,
    required bool draftSafeTitle,
  }) {
    return Beacon(
      id: id,
      createdAt: now,
      updatedAt: now,
      context: context,
      tags: state.tags,
      needs: state.needs,
      kind: kind,
      forwardPolicy: state.postForwardPolicy,
      postLifetimeHours: state.postLifetimeHours,
      title: kind == BeaconKind.post
          ? ''
          : draftSafeTitle
          ? _draftSafeTitle(state.title)
          : state.title.trim(),
      coordinates: state.coordinates,
      addressLabel: state.location.trim().isEmpty
          ? null
          : state.location.trim(),
      description: draftSafeTitle
          ? state.description.trim()
          : state.description,
      startAt: state.startAt,
      endAt: state.endAt,
      deadlineDate: state.deadlineDate,
      images: state.images,
      primaryNeedSlug: state.primaryNeedSlug,
      coverSource: state.coverSource,
      // A Post is delivered to the people it is sent to, never shown on the
      // field.
      isDiscoverable: kind != BeaconKind.post && state.isDiscoverable,
    );
  }

  BeaconSaveCommand _command({
    required String context,
    required String id,
    required bool draftSafeTitle,
    bool draft = false,
  }) => BeaconSaveCommand(
    fields: _beaconPayload(
      context: context,
      now: DateTime.timestamp(),
      id: id,
      draftSafeTitle: draftSafeTitle,
    ),
    images: state.images,
    coverKey: state.coverKey,
    coverThumb: state.coverThumb,
    draft: draft,
  );

  /// Keeps the known beacon id and every already-staged image so a retry never
  /// re-creates the request or re-uploads a staged photo.
  void _emitSaveFailure(BeaconSaveFailure failure) {
    _keepSaveProgress(failure);
    _emitSnackError(failure.cause);
  }

  /// Keeps the beacon id and staged progress of [failure] for a retry.
  void _keepSaveProgress(BeaconSaveFailure failure) {
    if (!isClosed) {
      emit(
        state.copyWith(
          draftId: state.draftId ?? failure.beaconId,
          clientCommandId: failure.exactRetrySnapshot != null
              ? failure.clientCommandId
              : state.clientCommandId,
          images: failure.images,
          coverKey: failure.coverKey,
          coverThumb: failure.coverThumb,
        ),
      );
    }
    _rememberExactRetrySnapshot(
      failure.exactRetrySnapshot ??
          _command(
            context: _autosaveContext,
            id: failure.beaconId ?? '',
            draftSafeTitle: true,
          ),
    );
  }

  void _emitChildPromotionConflict(BeaconChildPromotionConflict conflict) {
    if (!isClosed) {
      emit(
        state.copyWith(
          draftId: state.draftId ?? conflict.draftBeaconId,
          childPromotionConflict: true,
          existingPromotedChildBeaconId: conflict.existingChildBeaconId,
          status: const StateIsSuccess(),
        ),
      );
    }
    _emitSnackError(conflict);
  }

  ///
  ///
  Future<String?> ensureDraft({
    required String context,
    bool showMessage = true,
    bool quiet = false,
  }) async {
    if (state.draftId != null && state.draftId!.isNotEmpty) {
      return state.draftId;
    }
    final inFlight = _draftCreateInFlight;
    if (inFlight != null) {
      return inFlight.future;
    }
    final gate = Completer<String?>();
    _draftCreateInFlight = gate;
    if (!isClosed) {
      emit(
        state.copyWith(
          status: quiet ? state.status : StateStatus.isLoading,
          isAutosaving: quiet,
        ),
      );
    }
    final submitted = state;
    try {
      final BeaconSaveResult result;
      final BeaconSaveCommand sent;
      if (_usesChildSaveFlow) {
        final childCommand = _childSaveCommand(
          context: context,
          id: '',
          draftSafeTitle: true,
          draft: true,
        )!;
        sent = childCommand.saveCommand;
        _rememberExactRetrySnapshot(sent);
        result = await _hierarchyCase!.ensureChildDraft(childCommand);
        _clearExactRetrySnapshot();
      } else if (_forkSourceId case final sourceId?) {
        // #493: the copy becomes a server draft only now, through the
        // lineage fork; the gate above keeps overlapping saves to one fork.
        final times = _forkPlanStepTimes;
        final forked = await _case.fork(
          sourceId,
          copyPlan: times != null,
          planStepTimes: times ?? const [],
          factIds: state.forkFactIds,
        );
        _forkSourceId = null;
        if (kind == BeaconKind.post) {
          // The server copy takes only the text and files, so the draft still
          // lacks the composer's forwarding and lifetime: mark it unsaved for
          // [_savePostFields] to write.
          _postSavedRevision = -1;
          if (!isClosed) {
            emit(
              _adoptFork(forked).copyWith(
                isAutosaving: false,
                status: const StateIsSuccess(),
                postAttachments: [
                  // Replace source previews with the server's copies. Only
                  // locally picked uploads still need to go onto this draft.
                  ...forked.postDraftAttachments,
                  ...state.postAttachments.whereType<PickedRoomUpload>(),
                ],
              ),
            );
          }
          gate.complete(forked.id);
          return forked.id;
        }
        final ticked = state.forkFactIds.length;
        if (!isClosed) emit(_adoptFork(forked).copyWith(forkFactIds: const []));
        unawaited(_showDraftFacts(forked.id, ticked: ticked));
        // The fork copies the source verbatim; push the copy's own fields
        // (the «Copy of …» title, any edits) onto it.
        sent = _command(context: context, id: forked.id, draftSafeTitle: true);
        result = await _case.saveDraft(sent);
      } else {
        final opHierarchy = kind == BeaconKind.request
            ? _hierarchyCase ??
                  (GetIt.I.isRegistered<BeaconHierarchyCase>()
                      ? GetIt.I<BeaconHierarchyCase>()
                      : null)
            : null;
        final command = _command(
          context: context,
          id: '',
          draftSafeTitle: true,
          draft: true,
        );
        sent = opHierarchy == null
            ? command
            : command.copyWith(
                fields: command.fields.copyWith(
                  clientOpId: await opHierarchy.standaloneCreateOpId(),
                ),
              );
        result = await _case.create(sent);
        await opHierarchy?.clearStandaloneCreateOpId();
      }
      if (!isClosed) {
        _acceptDraftSave(
          submitted,
          _applyServerMedia(
            state.copyWith(
              draftId: result.beacon.id,
              clientCommandId: _usesChildSaveFlow
                  ? null
                  : state.clientCommandId,
              isAutosaving: false,
              lastAutosavedAt: DateTime.timestamp(),
            ),
            result.beacon,
            result.images,
            coverThumb: result.coverThumb,
            sent: sent,
          ),
        );
      }
      if (showMessage) {
        _emitSnackMessage(const DraftSavedMessage());
      }
      final id = result.beacon.id;
      gate.complete(id);
      return id;
    } on BeaconSaveFailure catch (e) {
      gate.complete(null);
      if (!isClosed) {
        emit(_afterFailedSave);
      }
      _emitSaveFailure(e);
      return null;
    } on BeaconChildPromotionConflict catch (e) {
      gate.complete(null);
      if (!isClosed) {
        emit(_afterFailedSave);
      }
      _emitChildPromotionConflict(e);
      return null;
    } catch (e) {
      gate.complete(null);
      if (!isClosed) {
        emit(_afterFailedSave);
      }
      _emitSnackError(e);
      return null;
    } finally {
      if (identical(_draftCreateInFlight, gate)) {
        _draftCreateInFlight = null;
      }
    }
  }

  ///
  ///
  Future<void> saveDraft({
    required String context,
    bool showMessage = true,
    bool quiet = false,
  }) async {
    if (isClosed || _discarded) return;
    final saving = _draftSaveInFlight;
    if (saving != null) return saving;
    if (!quiet) {
      // This write carries everything a queued autosave would.
      _autosaveTimer?.cancel();
      _autosaveTimer = null;
    }
    final write = _saveDraft(
      context: context,
      showMessage: showMessage,
      quiet: quiet,
    );
    _draftSaveInFlight = write;
    try {
      await write;
    } finally {
      _draftSaveInFlight = null;
      if (_autosaveAfterInFlight) {
        _autosaveAfterInFlight = false;
        _scheduleAutosave();
      }
    }
  }

  Future<void> _saveDraft({
    required String context,
    required bool showMessage,
    required bool quiet,
  }) async {
    if (state.isLive) {
      if (quiet) return;
      await saveEdit(context: context, navigateBack: false);
      return;
    }
    final existing = state.draftId;
    if (existing == null || existing.isEmpty) {
      await ensureDraft(
        context: context,
        showMessage: showMessage,
        quiet: quiet,
      );
      return;
    }

    if (!isClosed) {
      emit(
        state.copyWith(
          status: quiet ? state.status : StateStatus.isLoading,
          isAutosaving: quiet,
        ),
      );
    }
    final submitted = state;
    try {
      final BeaconSaveResult result;
      final BeaconSaveCommand sent;
      if (state.isChildMode) {
        final childCommand = _childSaveCommand(
          context: context,
          id: existing,
          draftSafeTitle: true,
        )!;
        sent = childCommand.saveCommand;
        result = state.clientCommandId != null
            ? await _hierarchyCase!.saveChildDraft(childCommand)
            : await _case.saveDraft(sent);
        _clearExactRetrySnapshot();
      } else {
        sent = _command(context: context, id: existing, draftSafeTitle: true);
        result = await _case.saveDraft(sent);
      }
      if (!isClosed) {
        _acceptDraftSave(
          submitted,
          _applyServerMedia(
            state.copyWith(
              isAutosaving: false,
              lastAutosavedAt: DateTime.timestamp(),
            ),
            result.beacon,
            result.images,
            coverThumb: result.coverThumb,
            sent: sent,
          ),
        );
      }
      if (showMessage) {
        _emitSnackMessage(const DraftSavedMessage());
      }
    } on BeaconSaveFailure catch (e) {
      if (!isClosed) {
        emit(_afterFailedSave);
      }
      if (_isAlreadyPublished(e.cause)) {
        emit(state.copyWith(isLive: true, status: const StateIsSuccess()));
        return;
      }
      _emitSaveFailure(e);
    } on BeaconChildPromotionConflict catch (e) {
      if (!isClosed) {
        emit(_afterFailedSave);
      }
      _emitChildPromotionConflict(e);
    } catch (e) {
      if (!isClosed) {
        emit(_afterFailedSave);
      }
      _emitSnackError(e);
    }
  }

  /// Deletes the saved draft from the editor's Draft menu (#625). Autosave
  /// stops first, so nothing writes to the deleted id afterwards; an
  /// autosave already on the wire is waited for. Returns true once the draft
  /// is gone. With [navigateBack] false the caller leaves the screen.
  Future<bool> deleteDraft({bool navigateBack = true}) async {
    final id = state.draftId;
    if (id == null || id.isEmpty) return false;
    final wasDiscarded = _discarded;
    _discarded = true;
    _autosaveTimer?.cancel();
    _autosaveTimer = null;
    _autosaveAfterInFlight = false;
    await _draftSaveInFlight;
    if (!isClosed) emit(state.copyWith(status: StateStatus.isLoading));
    try {
      await _case.delete(id);
      final creationContext = state.creationContext;
      if (creationContext != null) {
        await _hierarchyCase?.clearCommandIdentity(creationContext);
      }
      _clearExactRetrySnapshot();
      if (!isClosed) emit(state.copyWith(draftId: null));
      if (navigateBack) {
        _emitNavigateBack();
      } else if (!isClosed) {
        emit(state.copyWith(status: const StateIsSuccess()));
      }
      return true;
    } catch (e) {
      // The draft is still there: keep autosaving it.
      _discarded = wasDiscarded;
      _emitSnackError(e);
      return false;
    }
  }

  /// Throws the request away when the user leaves with «Discard» (#428):
  /// stops autosave for good, then deletes the draft if one exists or is
  /// being created. Unlike [deleteDraft] it does not navigate; the caller
  /// leaves the screen.
  Future<void> discardDraft() async {
    _discarded = true;
    _autosaveTimer?.cancel();
    _autosaveTimer = null;
    _autosaveAfterInFlight = false;
    // Capture the create result before waiting: the write clears its latch
    // when it finishes, and a closed cubit cannot emit the new draft id.
    final creating = _draftCreateInFlight?.future;
    await _draftSaveInFlight;
    final id = state.draftId ?? await creating;
    if (id == null || id.isEmpty) return;
    try {
      await _case.delete(id);
      final creationContext = state.creationContext;
      if (creationContext != null) {
        await _hierarchyCase?.clearCommandIdentity(creationContext);
      }
      _clearExactRetrySnapshot();
      if (!isClosed) emit(state.copyWith(draftId: null));
    } catch (e) {
      _emitSnackError(e);
    }
  }

  /// One writer owns draft fields, attachment identities and publication.
  Future<T> _writePost<T>(Future<T> Function() command) async {
    final previous = _postWrites;
    final completed = Completer<void>();
    _postWrites = completed.future;
    if (previous != null) await previous;
    try {
      return await command();
    } finally {
      completed.complete();
      if (identical(_postWrites, completed.future)) _postWrites = null;
    }
  }

  void setPostBody(String body) {
    if (state.description == body || state.isLive) return;
    _descriptionLimitRefused = false;
    _postRevision++;
    emit(state.copyWith(description: body));
    postContentChanged(
      hasContent: body.trim().isNotEmpty || state.postAttachments.isNotEmpty,
    );
  }

  void setPostForwardPolicy(BeaconForwardPolicyValue policy) {
    if (state.postForwardPolicy == policy || state.isLive) return;
    emit(state.copyWith(postForwardPolicy: policy));
    _postRevision++;
    _schedulePostSave();
  }

  void setPostLifetime(int hours) {
    if (state.postLifetimeHours == hours || state.isLive) return;
    emit(state.copyWith(postLifetimeHours: hours));
    _postRevision++;
    _schedulePostSave();
  }

  void postContentChanged({required bool hasContent}) {
    _postHasContent = hasContent;
    _schedulePostSave();
  }

  void _schedulePostSave() {
    _postDraftTimer?.cancel();
    if (isClosed ||
        _discarded ||
        state.isLive ||
        (!_postHasContent && state.draftId == null)) {
      return;
    }
    _postDraftTimer = Timer(const Duration(milliseconds: 1500), () {
      unawaited(_flushPostDraft(_postRevision));
    });
  }

  Future<void> _savePostFields() async {
    if (_discarded || isClosed || state.isLive) return;
    if (!_postHasContent && state.draftId == null) return;
    final id = await ensureDraft(context: '', showMessage: false, quiet: true);
    if (id == null ||
        _postSavedRevision == _postRevision ||
        _postBodyTooLong(state.description)) {
      return;
    }
    final revision = _postRevision;
    emit(state.copyWith(isAutosaving: true));
    try {
      await _case.saveDraft(
        _command(context: '', id: id, draftSafeTitle: false),
      );
      _postSavedRevision = revision;
    } finally {
      if (!isClosed) emit(state.copyWith(isAutosaving: false));
    }
  }

  Future<void> flushPostDraft() => _flushPostDraft(null);

  Future<void> _flushPostDraft(int? scheduledRevision) async {
    _postDraftTimer?.cancel();
    try {
      await _writePost(() async {
        if (scheduledRevision != null && scheduledRevision != _postRevision) {
          return;
        }
        await _savePostFields();
      });
    } catch (error) {
      _emitSnackError(error);
    }
  }

  Future<void> addPostAttachment(RoomPendingUpload upload) async {
    if (state.isLive ||
        state.isLoading ||
        _discarded ||
        state.postAttachments.contains(upload)) {
      return;
    }
    if (state.postAttachments.length >= kMaxRoomMessageAttachments) return;
    _postHasContent = true;
    emit(state.copyWith(postAttachments: [...state.postAttachments, upload]));
    _schedulePostSave();
    try {
      await _writePost(() async {
        if (_discarded || isClosed) return;
        final id = await ensureDraft(
          context: '',
          showMessage: false,
          quiet: true,
        );
        if (id == null) return;
        final savedId =
            upload.attachmentId ??
            await _case.addPostDraftAttachment(id, upload);
        _postAttachmentIds[upload] = savedId;
        if (!isClosed) {
          emit(
            state.copyWith(
              postAttachments: [
                for (final item in state.postAttachments)
                  if (identical(item, upload))
                    upload.identified(savedId)
                  else
                    item,
              ],
            ),
          );
        }
      });
    } catch (error) {
      // A failed save leaves the upload without a server id, which would
      // block Send and Keep for good: drop it so the user can pick it again.
      if (!isClosed) {
        final remaining = state.postAttachments
            .where((item) => !identical(item, upload))
            .toList();
        _postHasContent =
            state.description.trim().isNotEmpty || remaining.isNotEmpty;
        emit(state.copyWith(postAttachments: remaining));
      }
      _emitSnackError(error);
    }
  }

  Future<void> removePostAttachment(RoomPendingUpload upload) async {
    try {
      await _writePost(() async {
        final attachmentId = upload.attachmentId ?? _postAttachmentIds[upload];
        final id = state.draftId;
        if (id != null && attachmentId != null) {
          await _case.removePostDraftAttachment(id, attachmentId);
        }
        if (!isClosed) {
          final remaining = state.postAttachments
              .where(
                (item) =>
                    !identical(item, upload) &&
                    (attachmentId == null || item.attachmentId != attachmentId),
              )
              .toList();
          _postHasContent =
              state.description.trim().isNotEmpty || remaining.isNotEmpty;
          emit(state.copyWith(postAttachments: remaining));
        }
        _postAttachmentIds.removeWhere(
          (item, savedId) => savedId == attachmentId,
        );
      });
    } catch (error) {
      _emitSnackError(error);
    }
  }

  /// Whether a server draft exists or is being created for this Post.
  bool get hasPostDraft =>
      (state.draftId?.isNotEmpty ?? false) || _draftCreateInFlight != null;

  /// Drops the Post draft (if one was created) when the user abandons the
  /// screen; navigation stays with the caller.
  Future<void> discardPost() async {
    final wasDiscarded = _discarded;
    _discarded = true;
    _postDraftTimer?.cancel();
    try {
      await _writePost(() async {
        final id = state.draftId;
        if (id != null) await _case.delete(id);
        if (!isClosed) emit(state.copyWith(draftId: null, postAttachments: []));
      });
    } catch (error) {
      // The draft is still on the server: the open composer keeps saving it,
      // and Keep still has the newer edits to persist.
      _discarded = wasDiscarded;
      _emitSnackError(error);
    }
  }

  /// Publishes the Post in one `postPublish` call. Returns true once it is
  /// sent. The [attachments] are already saved on the server draft, which
  /// moves them onto the root message; they only let a Post without text
  /// through.
  ///
  /// Safe to call again after a failure with the same content: a lost
  /// `postPublish` is re-sent with identical arguments.
  ///
  /// A call while one is running is dropped (returns false): two quick taps
  /// would otherwise both publish.
  Future<bool> publishPost({
    required String body,
    required List<CommittedMention> mentions,
    required ForwardCubit forwardCubit,
    required BeaconForwardPolicyValue forwardPolicy,
    required List<RoomPendingUpload> attachments,
    int lifetimeHours = 72,
  }) async {
    if (_publishPostBusy || _postBodyTooLong(body)) return false;
    _publishPostBusy = true;
    try {
      return await _publishPost(
        body: body,
        mentions: mentions,
        forwardCubit: forwardCubit,
        forwardPolicy: forwardPolicy,
        attachments: attachments,
        lifetimeHours: lifetimeHours,
      );
    } finally {
      _publishPostBusy = false;
    }
  }

  Future<bool> _publishPost({
    required String body,
    required List<CommittedMention> mentions,
    required ForwardCubit forwardCubit,
    required BeaconForwardPolicyValue forwardPolicy,
    required List<RoomPendingUpload> attachments,
    int lifetimeHours = 72,
  }) async {
    if (state.isLive) {
      final id = state.draftId;
      if (id == null) return false;
      if (forwardCubit.state.selectedIds.every(
        _postDeliveredRecipients.contains,
      )) {
        return true;
      }
      forwardCubit.bindBeacon(id);
      final sent = await forwardCubit.forward();
      if (sent) _postDeliveredRecipients.addAll(forwardCubit.state.selectedIds);
      return sent;
    }
    if (body.trim().isEmpty &&
        attachments.isEmpty &&
        state.postAttachments.isEmpty) {
      return false;
    }
    setPostBody(body);
    setPostForwardPolicy(forwardPolicy);
    setPostLifetime(lifetimeHours);
    for (final upload in attachments) {
      if (!state.postAttachments.any(
        (item) =>
            identical(item, upload) ||
            (upload.attachmentId != null &&
                item.attachmentId == upload.attachmentId),
      )) {
        await addPostAttachment(upload);
      }
    }
    try {
      await _writePost(
        () => _publishSavedPost(
          mentions: mentions,
          recipientIds: forwardCubit.state.selectedIds,
          notes: forwardCubit.state.profile.showsPersonalNotes
              ? forwardCubit.state.perRecipientNotes
              : const {},
        ),
      );
      return state.isLive;
    } catch (error) {
      _emitSnackError(error);
      return false;
    }
  }

  Future<void> _publishSavedPost({
    List<CommittedMention> mentions = const [],
    Set<String> recipientIds = const {},
    Map<String, String> notes = const {},
  }) async {
    if (state.isLive) return;
    await _savePostFields();
    final id = state.draftId;
    if (id == null || _discarded) return;
    if (state.postAttachments.any((upload) => upload.attachmentId == null)) {
      throw StateError('Wait for the draft attachments to finish uploading');
    }
    final postCase = _postPublishCase;
    if (postCase == null) return;
    emit(state.copyWith(status: StateStatus.isLoading));
    final published = await postCase.publish(
      beaconId: id,
      body: state.description,
      mentions: mentions,
      recipientIds: recipientIds,
      notes: notes,
      forwardPolicy: state.postForwardPolicy,
      lifetime: Duration(hours: state.postLifetimeHours),
    );
    _postDeliveredRecipients.addAll(recipientIds);
    _postDraftTimer?.cancel();
    if (!isClosed) {
      emit(
        state.copyWith(
          draftId: published.beaconId,
          isLive: true,
          status: const StateIsSuccess(),
        ),
      );
    }
  }

  /// Publish the draft, then forward to recipients selected in [forwardCubit].
  Future<ForwardDeliveryOutcome?> sendRequest({
    required String context,
    required ForwardCubit forwardCubit,
  }) async {
    if (_sendRequestBusy) return null;
    _sendRequestBusy = true;
    try {
      return await _sendRequest(context: context, forwardCubit: forwardCubit);
    } finally {
      _sendRequestBusy = false;
    }
  }

  Future<ForwardDeliveryOutcome?> _sendRequest({
    required String context,
    required ForwardCubit forwardCubit,
  }) async {
    if (forwardCubit.state.selectedIds.isEmpty) {
      return null;
    }

    emit(state.copyWith(status: StateStatus.isLoading));
    // Reported once, after publish and send: an offer opened in between would
    // close with the editor.
    var shared = false;
    try {
      if (state.isLive) {
        await saveEdit(context: context, navigateBack: false);
      } else {
        final draftId =
            state.draftId ??
            await ensureDraft(context: context, showMessage: false);
        if (draftId == null || draftId.isEmpty) {
          return null;
        }

        _descriptionLimitRefused = false;
        await saveDraft(context: context, showMessage: false);
        if (_descriptionLimitRefused) return null;
        // The save reported success; the publish still has to run.
        emit(state.copyWith(status: StateStatus.isLoading));
        await _publishRequestDraft(context: context, id: draftId);
        shared = true;
        emit(state.copyWith(isLive: true));
      }

      if (await forwardCubit.forward()) shared = true;
      final outcome = forwardCubit.state.lastDeliveryOutcome;

      emit(state.copyWith(status: const StateIsSuccess()));

      return outcome;
    } on BeaconSaveFailure catch (e) {
      _emitSaveFailure(e);
      return null;
    } catch (e) {
      _emitSnackError(e);
      return null;
    } finally {
      if (shared) {
        reportNotificationMoment(NotificationOfferTrigger.requestShared);
      }
    }
  }

  /// Persists edits to an open (published) beacon.
  Future<void> saveEdit({
    required String context,
    bool navigateBack = true,
  }) {
    final inFlight = _saveEditInFlight;
    if (inFlight != null) return inFlight;
    final run = _saveEdit(context: context, navigateBack: navigateBack);
    _saveEditInFlight = run;
    return run.whenComplete(() {
      if (identical(_saveEditInFlight, run)) {
        _saveEditInFlight = null;
      }
    });
  }

  Future<void> _saveEdit({
    required String context,
    required bool navigateBack,
  }) async {
    final id = state.editId ?? (state.isLive ? state.draftId : null);
    if (id == null || id.isEmpty) {
      return;
    }
    if (state.editSaveBlocker != null) {
      if (!isClosed) {
        emit(state.copyWith(showValidationHints: true));
      }
      return;
    }
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      final result = await _case.saveEdit(
        _command(context: context, id: id, draftSafeTitle: false),
      );
      emit(
        _applyServerMedia(
          state,
          result.beacon,
          result.images,
          coverThumb: result.coverThumb,
        ),
      );
      if (navigateBack) {
        _effects.emit(const ShowMessage(BeaconChangesSavedMessage()));
        _emitNavigateBack();
      }
    } on BeaconSaveFailure catch (e) {
      if (e.phase == BeaconSavePhase.fields) {
        _emitSaveFailure(e);
      } else {
        // The fields are already saved; only the photos/cover did not go
        // through. Keep them in the editor for Save changes to send again
        // instead of a raw error that reads as a failed save (#510).
        _keepSaveProgress(e);
        _emitSnackMessage(const BeaconPhotosNotUpdatedMessage());
      }
    } catch (e) {
      _emitSnackError(e);
    }
  }

  Future<void> makeLive({required String context}) async {
    if (_makeLiveBusy) return;
    _makeLiveBusy = true;
    try {
      await _makeLive(context: context);
    } finally {
      _makeLiveBusy = false;
    }
  }

  Future<void> _makeLive({required String context}) async {
    if (kind == BeaconKind.post) {
      try {
        await _writePost(_publishSavedPost);
      } catch (error) {
        _emitSnackError(error);
      }
      return;
    }
    if (state.isLive) {
      return;
    }
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      final id = await ensureDraft(context: context, showMessage: false);
      if (id == null || id.isEmpty) {
        return;
      }

      try {
        final BeaconSaveResult result;
        if (state.isChildMode) {
          final childCommand = _childSaveCommand(
            context: context,
            id: id,
            draftSafeTitle: false,
          )!;
          result = state.clientCommandId != null
              ? await _hierarchyCase!.saveChildDraft(childCommand)
              : await _case.saveDraft(childCommand.saveCommand);
          _clearExactRetrySnapshot();
        } else {
          result = await _case.saveDraft(
            _command(context: context, id: id, draftSafeTitle: false),
          );
        }
        // The save reported success; the publish still has to run.
        emit(
          _applyServerMedia(
            state,
            result.beacon,
            result.images,
            coverThumb: result.coverThumb,
          ).copyWith(status: StateStatus.isLoading),
        );
      } on BeaconSaveFailure catch (e) {
        if (!_isAlreadyPublished(e.cause)) {
          _emitSaveFailure(e);
          return;
        }
      } on BeaconChildPromotionConflict catch (e) {
        _emitChildPromotionConflict(e);
        return;
      }

      await _publishRequestDraft(context: context, id: id);
      emit(
        state.copyWith(
          draftId: id,
          isLive: true,
          childPromotionConflict: false,
          status: const StateIsSuccess(),
        ),
      );
      _emitSnackMessage(const RequestMadeLiveMessage());
      reportNotificationMoment(NotificationOfferTrigger.requestShared);
    } on BeaconSaveFailure catch (e) {
      if (_isAlreadyPublished(e.cause)) {
        emit(state.copyWith(isLive: true, status: const StateIsSuccess()));
        _emitSnackMessage(const RequestMadeLiveMessage());
        return;
      }
      _emitSaveFailure(e);
    } on BeaconChildPromotionConflict catch (e) {
      _emitChildPromotionConflict(e);
    } catch (e) {
      _emitSnackError(e);
    }
  }

  Future<void> _publishRequestDraft({
    required String context,
    required String id,
  }) async {
    final childCommand = _childSaveCommand(
      context: context,
      id: id,
      draftSafeTitle: false,
    );
    if (childCommand != null) {
      final hierarchyCase = _hierarchyCase ?? GetIt.I<BeaconHierarchyCase>();
      await hierarchyCase.publishChildDraft(
        beaconId: id,
        command: childCommand,
        images: state.images,
        coverKey: state.coverKey,
        coverThumb: state.coverThumb,
      );
    } else {
      await _case.publishDraft(id);
    }
  }

  bool _isAlreadyPublished(Object cause) =>
      cause.toString().contains('not an editable draft');
}
