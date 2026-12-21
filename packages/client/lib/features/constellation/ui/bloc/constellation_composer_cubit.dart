import 'dart:async';
import 'dart:ui' show Offset, VoidCallback;

import 'package:tentura_root/domain/constellation/layout/layout_geometry.dart';

import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../../domain/recipient_intent.dart';
import '../util/layout_geometry_adapters.dart';

/// What the full create form needs from the composer.
///
/// Both Post and Request hand off immediately with the current recipient
/// selection — no composer draft continuity. Each create screen starts its
/// own draft. Anchoring the result at the drop point is a separate, manual
/// step afterward (drag the new node, same as any other beacon on the field).
class ConstellationComposerHandoff {
  const ConstellationComposerHandoff.post({required this.recipientIds})
    : kind = BeaconKind.post,
      draftId = null,
      notes = const {};

  const ConstellationComposerHandoff.request({
    required this.recipientIds,
    this.notes = const {},
    this.draftId,
  }) : kind = BeaconKind.request;

  final BeaconKind kind;

  /// Optional draft id when continuing an existing Request draft; usually
  /// null so `BeaconCreateScreen` starts fresh.
  final String? draftId;
  final Set<String> recipientIds;
  final Map<String, String> notes;

  /// Opens the full create screen (Post or Request) for this hand-off.
  Future<void> open(
    AppNavigator navigator, {
    void Function(Set<String>, Map<String, String>)? onRecipientsChanged,
    VoidCallback? onPublished,
  }) {
    if (kind == BeaconKind.post) {
      return navigator.createPost(
        initialRecipientIds: recipientIds,
        onRecipientsChanged: onRecipientsChanged,
        onPublished: onPublished,
      );
    }
    return navigator.createBeacon(
      draftId: draftId ?? '',
      initialRecipientIds: recipientIds,
      initialNotes: notes,
      onRecipientsChanged: onRecipientsChanged,
      onPublished: onPublished,
    );
  }
}

/// Opens the full create form of a hand-off through [navigator]: the composer
/// sheet builds it, the Field runs it.
typedef FullFormOpener = Future<void> Function(AppNavigator navigator);

/// Scene presentation is independent of the intent that addresses the draft.
final class ConstellationComposerState {
  const ConstellationComposerState({
    required this.intent,
    required this.center,
    required this.positions,
    this.manualSelectionEnabled = false,
  });

  final RecipientIntent intent;
  final LPoint center;
  final Map<String, LPoint> positions;
  final bool manualSelectionEnabled;

  Set<String> get selected => intent.selected;
  Set<String> get eligible => intent.eligible;
  Set<String> get manualAdded => intent.manualAdded;
  Map<String, Set<String>> get tagMembers => intent.tagMembers;

  ConstellationComposerState copyWith({
    RecipientIntent? intent,
    LPoint? center,
    Map<String, LPoint>? positions,
    bool? manualSelectionEnabled,
  }) => ConstellationComposerState(
    intent: intent ?? this.intent,
    center: center ?? this.center,
    positions: positions ?? this.positions,
    manualSelectionEnabled:
        manualSelectionEnabled ?? this.manualSelectionEnabled,
  );
}

/// Owns the graph composer: recipient selection, the draft position and the
/// lazily created server draft with its embedded [ForwardCubit].
///
/// The server draft is created on the first content edit.
class ConstellationComposerCubit extends Cubit<ConstellationComposerState> {
  ConstellationComposerCubit({
    required Map<String, Offset> positions,
    required Set<String> eligible,
    required this.createCubitFactory,
    required this.forwardCubitFactory,
    this.peopleSnapshot,
    this.personName,
  }) : _candidatesLoad = peopleSnapshot == null
           ? const ForwardCandidatesReady()
           : const ForwardCandidatesLoading(),
       super(
         ConstellationComposerState(
           center: Offset.zero.lPoint,
           positions: Map.unmodifiable(positions.lPoints),
           intent: RecipientIntent(eligible),
         ),
       );

  final BeaconCreateCubit Function(BeaconKind kind) createCubitFactory;

  final ForwardCubit Function(String beaconId) forwardCubitFactory;

  final String Function(String id)? personName;

  /// Current people positions and verified eligibility, read when the
  /// composer starts; without it the constructor's `positions` and `eligible`
  /// stay in force. People without a position remain available for explicit
  /// selection. A thrown read becomes [ForwardCandidatesError].
  final Future<({Map<String, Offset> positions, Set<String> eligible})>
  Function()?
  peopleSnapshot;

  /// The [peopleSnapshot] read of this session. Until it is loaded nobody is
  /// eligible and the composer cannot be confirmed.
  ForwardCandidatesLoad get candidatesLoad => _candidatesLoad;
  ForwardCandidatesLoad _candidatesLoad;

  /// Epoch of the newest [peopleSnapshot] read; older results are dropped.
  int _peopleLoad = 0;

  BeaconCreateCubit? _createCubit;

  Future<void>? _creating;

  bool _cancelled = false;

  BeaconKind _kind = BeaconKind.post;

  ConstellationComposerState get selection => state;

  BeaconKind get kind => _kind;

  /// Null until the server draft exists.
  ForwardCubit? forwardCubit;

  /// The create cubit of the current session; null before [start].
  BeaconCreateCubit? get createCubit => _createCubit;

  void start(BeaconKind kind, Offset scenePos) {
    _kind = kind;
    _cancelled = false;
    final session = _createCubit = createCubitFactory(kind);
    if (peopleSnapshot != null) {
      _candidatesLoad = const ForwardCandidatesLoading();
    }
    emit(
      ConstellationComposerState(
        center: scenePos.lPoint,
        positions: state.positions,
        intent: RecipientIntent(
          peopleSnapshot == null ? state.eligible : const {},
        ),
      ),
    );
    if (peopleSnapshot != null) unawaited(_loadPeople(session));
  }

  /// Re-reads eligibility without changing the viewer's picks.
  void refreshPeople() {
    final session = _createCubit;
    if (peopleSnapshot == null || session == null || _cancelled || isClosed) {
      return;
    }
    unawaited(_loadPeople(session));
  }

  /// Reads the people once. Who is reachable can change after the composer
  /// opens; [refreshPeople] picks that up.
  Future<void> _loadPeople(BeaconCreateCubit session) async {
    final load = ++_peopleLoad;
    bool current() =>
        !_cancelled &&
        !isClosed &&
        identical(session, _createCubit) &&
        load == _peopleLoad;
    final ({Map<String, Offset> positions, Set<String> eligible}) snapshot;
    try {
      snapshot = await peopleSnapshot!();
    } on Object catch (error) {
      if (!current()) return;
      _candidatesLoad = ForwardCandidatesError(error);
      _setIntent(state.intent.withEligible(const {}));
      return;
    }
    if (!current()) return;
    _candidatesLoad = snapshot.eligible.isEmpty
        ? const ForwardCandidatesEmpty()
        : const ForwardCandidatesReady();
    emit(
      state.copyWith(
        positions: Map.unmodifiable(snapshot.positions.lPoints),
        intent: state.intent.withEligible(snapshot.eligible),
      ),
    );
    _push();
  }

  void moveDraft(Offset scenePos) {
    if (_cancelled) return;
    emit(state.copyWith(center: scenePos.lPoint));
  }

  void _setIntent(RecipientIntent intent) {
    emit(state.copyWith(intent: intent));
    _push();
  }

  /// Each tag contributes only the eligible people at pick time, so a pick is
  /// refused while eligibility is still loading (it would freeze nobody).
  void toggleTag(String tagId, Iterable<String> memberIds) {
    if (_cancelled || isClosed) return;
    final intent = state.intent;
    if (_candidatesLoad is ForwardCandidatesLoading &&
        !intent.tagMembers.containsKey(tagId)) {
      return;
    }
    _setIntent(
      intent.tagMembers.containsKey(tagId)
          ? intent.removeByTag(tagId)
          : intent.addByTag(tagId, memberIds),
    );
  }

  void toggleManualSelection() => emit(
    state.copyWith(manualSelectionEnabled: !state.manualSelectionEnabled),
  );

  void updatePersonPositions(Map<String, Offset> positions) {
    if (isClosed || _cancelled) return;
    final updated = {
      for (final entry in positions.entries)
        if (state.eligible.contains(entry.key) &&
            state.positions[entry.key] != entry.value.lPoint)
          entry.key: entry.value.lPoint,
    };
    if (updated.isEmpty) return;
    emit(
      state.copyWith(
        positions: Map.unmodifiable({...state.positions, ...updated}),
      ),
    );
  }

  void toggleMapRecipient(String id) {
    if (_cancelled ||
        !state.manualSelectionEnabled ||
        !state.eligible.contains(id)) {
      return;
    }
    _setIntent(state.intent.toggle(id));
  }

  void restoreRecipients(Set<String> ids, Map<String, String> notes) {
    if (isClosed || _cancelled) return;
    var next = state.intent;
    for (final id in {...state.selected, ...ids}) {
      if (next.selected.contains(id) != ids.contains(id)) {
        next = next.toggle(id);
      }
    }
    _setIntent(next);
    for (final entry in notes.entries) {
      forwardCubit?.setRecipientNote(entry.key, entry.value);
    }
  }

  Future<ConstellationComposerHandoff?> prepareFullFormHandoff() async =>
      fullFormHandoff();

  /// Recipient chip removals use the same persistent selection overrides.
  Future<void> toggle(String personId) async {
    if (_cancelled) return;
    _setIntent(state.intent.toggle(personId));
  }

  /// First content edit; creates the draft if it does not exist yet.
  Future<void> contentChanged() => _touch();

  /// Ends the session after a send: drops the create and forward cubits so
  /// the sheet and draft disappear.
  Future<void> finish() async {
    if (isClosed) return;
    final forward = forwardCubit;
    final create = _createCubit;
    forwardCubit = null;
    _createCubit = null;
    emit(
      ConstellationComposerState(
        center: state.center,
        positions: state.positions,
        intent: RecipientIntent(state.eligible),
      ),
    );
    await forward?.close();
    await create?.close();
  }

  /// Untouched: no server call. Touched: deletes the draft, after waiting for
  /// a creation that is still in flight.
  Future<void> cancel() async {
    if (_cancelled) return;
    _cancelled = true;
    await _creating;
    final create = _createCubit;
    if (create != null && (create.state.draftId?.isNotEmpty ?? false)) {
      await create.deleteDraft();
    }
  }

  Future<void> _touch() async {
    if (_cancelled || _createCubit == null) return;
    final inFlight = _creating ??= _createDraft().whenComplete(
      () => _creating = null,
    );
    await inFlight;
  }

  Future<void> _createDraft() async {
    final id = await _createCubit!.ensureDraft(
      context: '',
      showMessage: false,
      quiet: true,
    );
    if (_cancelled || isClosed || id == null || forwardCubit != null) return;
    forwardCubit = forwardCubitFactory(id);
    _push();
  }

  /// Hands off immediately with the current recipient selection — no draft
  /// continuity for Post or Request. Null only before [start].
  ConstellationComposerHandoff? fullFormHandoff() {
    if (_createCubit == null) return null;
    final recipients = Set<String>.from(state.selected);
    if (_kind == BeaconKind.post) {
      return ConstellationComposerHandoff.post(recipientIds: recipients);
    }
    final forward = forwardCubit;
    return ConstellationComposerHandoff.request(
      recipientIds: forward != null
          ? {...forward.state.selectedIds}
          : recipients,
      notes: forward != null ? {...forward.state.perRecipientNotes} : const {},
      draftId: _createCubit?.state.draftId,
    );
  }

  void _push() => forwardCubit?.setSelection(state.selected);

  @override
  Future<void> close() async {
    await forwardCubit?.close();
    await _createCubit?.close();
    return super.close();
  }
}
