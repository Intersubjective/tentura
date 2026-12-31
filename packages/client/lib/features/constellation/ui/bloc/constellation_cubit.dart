import 'dart:async';
import 'dart:developer' show TimelineTask;
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:get_it/get_it.dart';
import 'package:rxdart/rxdart.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_window_class.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura/domain/contacts/contact_name_overlay.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/lazy_write_notice.dart';
import 'package:tentura/features/forward/domain/use_case/forward_case.dart';
import 'package:tentura/features/forward/domain/entity/forward_graph.dart';
import 'package:tentura/ui/bloc/reload_when_online.dart';
import 'package:tentura/ui/util/post_expiry_clock.dart';
import '../util/constellation_presentation_frame.dart';
import '../util/constellation_viewer_request.dart';

import '../../domain/constellation_anchor_composition.dart';
import '../../domain/constellation_consts.dart';
import '../../domain/constellation_density.dart';
import '../../domain/constellation_filters.dart';
import 'package:tentura_root/domain/constellation/constellation_gather.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import '../../domain/constellation_drag_cluster.dart';
import '../../domain/constellation_pin_position.dart';
import 'package:tentura_root/domain/constellation/constellation_rearrange_layout_jobs.dart';
import '../../domain/constellation_tidy_action.dart';
import '../../domain/constellation_tidy_offset_layer.dart';
import '../../domain/entity/constellation_layout_snapshot.dart';
import '../../domain/entity/constellation_tag_magnet.dart';
import '../../domain/use_case/constellation_arrangement_history.dart';
import '../scene/constellation_arrangement_layout.dart';
import '../scene/constellation_magnet_layout.dart';
import '../../domain/constellation_people.dart';
import '../../domain/constellation_multi_selection.dart';
import '../../domain/constellation_mutual_trust.dart';
import '../../domain/constellation_shown_field.dart';
import '../../domain/constellation_field_map_person.dart';
import '../../domain/constellation_tag_filter.dart';
import '../../domain/constellation_tag_view_scope.dart';
import '../../domain/layout/constellation_tag_view_layout.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import '../../domain/entity/constellation_anchor_projection.dart';
import '../../domain/entity/constellation_field.dart';
import '../../domain/entity/constellation_trust_chain_person.dart';
import '../util/layout_geometry_adapters.dart';
import '../../domain/use_case/constellation_member_webs_case.dart';
import '../../domain/use_case/constellation_mutual_trust_case.dart';
import '../../domain/use_case/constellation_new_people_case.dart';
import '../../domain/use_case/constellation_trust_chain_case.dart';
import '../../domain/entity/placement_outbox.dart';
import 'package:tentura_root/domain/constellation/layout/layout_geometry.dart';
import '../../domain/placement_overlay.dart';
import '../../domain/use_case/constellation_anchor_case.dart';
import '../../domain/use_case/constellation_placement_case.dart';
import '../../domain/use_case/constellation_tag_magnet_case.dart';
import '../../domain/use_case/constellation_field_store_case.dart';
import '../../domain/use_case/constellation_field_hide_case.dart';
import '../../domain/use_case/constellation_field_search_case.dart';
import '../../domain/entity/constellation_field_search_result.dart';
import '../../domain/use_case/constellation_person_field_items_case.dart';
import '../../domain/entity/constellation_field_hidden_item.dart';
import '../../domain/entity/constellation_field_target_kind.dart';
import '../../domain/constellation_forward_tree_marker.dart';
import '../../domain/constellation_forward_tree_overlay.dart';
import '../../domain/constellation_field_patches.dart';
import '../../domain/constellation_field_unread_glow.dart';
import '../../domain/use_case/constellation_visibility_case.dart';
import 'package:tentura/app/di/phantom_actions.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';

import '../../../graph/domain/entity/edge_details.dart';
import '../../../graph/domain/entity/node_details.dart';
import '../../../graph/ui/util/graph_scene_ids.dart';
import '../../../graph/ui/util/tentura_layout_algorithms.dart';
import '../util/constellation_graph_scene.dart';
import '../scene/constellation_interaction_controller.dart';
import '../scene/constellation_scene_controller.dart';
import '../scene/constellation_forward_tree_scene_layout.dart';
import '../scene/constellation_tag_view_field_layout.dart';
import '../util/constellation_perf.dart';
import '../widget/constellation_camera_controls.dart';
import 'constellation_field_search_session.dart';
import 'constellation_state.dart';
import 'package:tentura/features/notification/ui/report_notification_moment.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

export '../scene/constellation_scene_controller.dart'
    show ConstellationEdgeKind, kConstellationLayoutMaxHops;
export 'constellation_field_search_session.dart';
export 'constellation_state.dart';
export '../../domain/constellation_tag_view_scope.dart';

/// Server `HelpOfferCoordinationExceptionCode.offerKindChanged` wire code.
const kOfferKindChangedCoordinationCode = 1516;

/// User-visible copy when graph layout recovery is exhausted (tests assert this).
const kConstellationGraphLayoutFailureMessage =
    'Could not refresh the map layout. Try again or keep the current view.';

sealed class ConstellationRequestPreflight {
  const ConstellationRequestPreflight();

  const factory ConstellationRequestPreflight.ready({
    required ConstellationRequest request,
    required bool viewerHasActiveHelpOffer,
  }) = ConstellationRequestPreflightReady;

  const factory ConstellationRequestPreflight.authorizationDenied({
    required String message,
  }) = ConstellationRequestPreflightAuthorizationDenied;

  const factory ConstellationRequestPreflight.requestUnavailable({
    required String message,
  }) = ConstellationRequestPreflightUnavailable;
}

final class ConstellationRequestPreflightReady
    extends ConstellationRequestPreflight {
  const ConstellationRequestPreflightReady({
    required this.request,
    required this.viewerHasActiveHelpOffer,
  });

  final ConstellationRequest request;
  final bool viewerHasActiveHelpOffer;
}

final class ConstellationRequestPreflightAuthorizationDenied
    extends ConstellationRequestPreflight {
  const ConstellationRequestPreflightAuthorizationDenied({
    required this.message,
  });

  final String message;
}

final class ConstellationRequestPreflightUnavailable
    extends ConstellationRequestPreflight {
  const ConstellationRequestPreflightUnavailable({required this.message});

  final String message;
}

enum ConstellationOfferSubmitOutcome {
  success,
  offerKindChanged,
  validationFailed,
}

/// Per-node absence classification (architecture §5.2 — presentation only).
enum ConstellationNodeAbsence {
  none,
  filterHidden,
  spaceCollapsed,
  ring,
  capDisplaced,
  ringBudgetOmitted,
}

final class ConstellationCubit extends Cubit<ConstellationState> {
  ConstellationCubit({
    required ConstellationFieldStoreCase case_,
    required Profile viewer,
    this._anchorCase,
    this._placementCase,
    this._memberWebsCase,
    this._visibilityCase,
    this._fieldHideCase,
    this._fieldSearchCase,
    this._personFieldItemsCase,
    this._mutualTrustCase,
    this._trustChainCase,
    this._newPeopleCase,
    this._tagMagnetCase,
    Set<String> Function(String personId)? ownTagIdsOf,
    Set<String> Function(String tagId)? peopleInTag,
    ForwardCase? forwardCase,
    bool loadOnCreate = true,
    ConstellationViewMode initialViewMode = ConstellationViewMode.map,
    this.fieldMembershipV2Enabled = kFieldMembershipV2Enabled,
    this.semanticZoomEnabled = kFieldSemanticZoomEnabled,
    ConstellationPresentationComposer? composePresentation,
    ConstellationSceneController? scene,
  }) : _scene = scene ?? ConstellationSceneController(),
       _case = case_,
       _viewer = viewer,
       _composePresentation =
           composePresentation ??
           constellationPresentationComposer(
             semanticZoomEnabled: semanticZoomEnabled,
             fieldMembershipV2Enabled: fieldMembershipV2Enabled,
           ),
       _forwardCaseOverride = forwardCase,
       _magnetTagsOf = ownTagIdsOf ?? _noTagViewOwnTags,
       _ownTagIdsOfInjected = ownTagIdsOf,
       _fieldOwnTagIdsOf = ownTagIdsOf ?? _noTagViewOwnTags,
       _peopleInTagForLayout = peopleInTag,
       super(ConstellationState(viewMode: initialViewMode)) {
    ConstellationViewerRequest.bindStore(_case);
    _detachHistoryEffects = _placementCase?.attachHistoryEffects(
      applyTidyOffsets: (offsets) async {
        if (isClosed) return;
        _tidyOffsets.replaceAll(offsets);
        _reconcileLayout(immediateHandoff: true);
      },
      applyTagMagnets: (positions) async {
        if (isClosed) return;
        for (final MapEntry(:key, :value) in positions.entries) {
          _putTagMagnet(key, Offset(value.x, value.y));
        }
        _reconcileLayout(immediateHandoff: true);
      },
    );
    _anchorLifecycleToken = _anchorCase?.activate(viewerAccountId: viewer.id);
    _storeLease = _case.lease();
    _storeSub = _case.changes.listen(_onStoreChanged);
    _placementSub = _placementCase?.changes.listen(_onPlacementChanged);
    _magnetHintSub = _tagMagnetCase?.changes.listen(
      (_) => _loadTagMagnets(),
    );
    // Test hook: [GraphController.scene] is visible for layout-outcome wiring.
    // ignore: invalid_use_of_visible_for_testing_member
    graphController.scene.addListener(_onGraphSceneLayoutOutcomeChanged);
    graphController.addListener(_onGraphControllerChanged);
    _ensureContactNameSubscription();
    _reloadWhenOnline = ReloadWhenOnline(
      lastLoadFailed: () => state.loadError != null,
      reload: () => unawaited(load()),
    );
    if (loadOnCreate) {
      unawaited(load());
    }
    unawaited(_restoreVisibility());
  }

  final ConstellationFieldStoreCase _case;

  bool get phantomsEnabled => _case.phantomsEnabled;

  DateTime get fieldNowUtc => _case.nowUtc();

  Future<void> refreshAfterPhantomWrite() => fieldSearch.refreshAfterFieldRead(
    () => _case.requestRefresh(ConstellationRefreshReason.localWrite),
  );

  /// Marks someone «new on your Field» until the viewer selects them (#1369).
  Future<void> markSessionNewOnField(String personId) async {
    if (isClosed || personId.isEmpty || personId == viewerId) {
      return;
    }
    if (state.sessionNewOnFieldIds.contains(personId)) {
      return;
    }
    emit(
      state.copyWith(
        sessionNewOnFieldIds: {...state.sessionNewOnFieldIds, personId},
      ),
    );
  }

  bool isNewOnField(String personId) {
    if (personId.isEmpty || personId == viewerId) {
      return false;
    }
    if (state.sessionNewOnFieldIds.contains(personId)) {
      return true;
    }
    return fieldPersonById(personId)?.isNew ?? false;
  }

  Set<String> _sessionNewOnFieldIdsWithout(Iterable<String> personIds) {
    final remove = personIds.toSet();
    if (remove.isEmpty || !state.sessionNewOnFieldIds.any(remove.contains)) {
      return state.sessionNewOnFieldIds;
    }
    return {
      for (final id in state.sessionNewOnFieldIds)
        if (!remove.contains(id)) id,
    };
  }

  /// Recomposes at Post deadlines and as the last hour runs out, so a Post
  /// leaves the Field and fades with no network event.
  PostExpiryClock? _expiry;
  bool _expiryTickHeld = false;
  final ConstellationAnchorCase? _anchorCase;
  final ConstellationPlacementCase? _placementCase;
  late final VoidCallback? _detachHistoryEffects;
  final ConstellationMemberWebsCase? _memberWebsCase;
  final ConstellationVisibilityCase? _visibilityCase;
  final ConstellationFieldHideCase? _fieldHideCase;
  final ConstellationFieldSearchCase? _fieldSearchCase;
  final ConstellationPersonFieldItemsCase? _personFieldItemsCase;
  final ConstellationMutualTrustCase? _mutualTrustCase;
  final ConstellationTrustChainCase? _trustChainCase;
  final ConstellationNewPeopleCase? _newPeopleCase;
  final ConstellationTagMagnetCase? _tagMagnetCase;
  final Profile _viewer;

  /// Draws the presence of bond and temporary people (`kFieldMembershipV2Enabled`).
  final bool fieldMembershipV2Enabled;

  /// Overview community geometry (`kFieldSemanticZoomEnabled`).
  final bool semanticZoomEnabled;

  /// Lazily fetched member webs per selected Request id (kept for the
  /// cubit's lifetime; a field reload does not invalidate it).
  final Map<String, List<ConstellationMemberWeb>> _requestWebsById = {};
  final Set<String> _requestWebsInFlight = {};

  /// Who each selected person trusts both ways, as the server answered it,
  /// with the [_trustGeneration] it was asked under (kept for the cubit's
  /// lifetime and asked again once the field's trust edges change).
  final Map<String, ({int generation, Set<String> ids})> _mutualTrustById = {};
  final Set<String> _mutualTrustInFlight = {};
  bool _mutualTrustRedrawPending = false;
  ConstellationField? _trustGenerationField;
  int _trustGenerationValue = 0;

  /// Bumped whenever trust on the field may have changed: a new read (its
  /// `loadedAt`) or other trust edges (a patch to the viewer's own trust).
  /// Anchor and placement changes copy the field but keep both, so they never
  /// ask the server again.
  int get _trustGeneration {
    final field = state.field;
    final previous = _trustGenerationField;
    if (!identical(field, previous)) {
      _trustGenerationField = field;
      if (previous == null ||
          field == null ||
          previous.loadedAt != field.loadedAt ||
          !listEquals(previous.edges, field.edges)) {
        _trustGenerationValue++;
      }
    }
    return _trustGenerationValue;
  }

  ({Set<String> local, Set<String> fetched, Set<String> ids})? _mutualTrustMemo;

  /// The chain the server named for each person the field shows no chain to,
  /// viewer first (kept for the cubit's lifetime; empty when the server had
  /// none or failed, so the person is not asked again).
  final Map<String, List<ConstellationTrustChainPerson>> _serverTrustChains =
      {};
  final Set<String> _serverTrustChainInFlight = {};
  final ForwardCase? _forwardCaseOverride;

  late final StoreLease _storeLease;
  StreamSubscription<ConstellationFieldStoreState>? _storeSub;
  StreamSubscription<void>? _contactNameSub;
  late final ReloadWhenOnline _reloadWhenOnline;
  StreamSubscription<PlacementOutboxState>? _placementSub;
  StreamSubscription<void>? _magnetHintSub;

  /// Field (confirmed anchors plus unresolved placement intent) last composed;
  /// an update that leaves its layout inputs unchanged does not re-lay out.
  ConstellationField? _lastPresentationField;
  ConstellationField? _lastAppliedStoreField;
  final ConstellationPresentationComposer _composePresentation;
  int? _anchorLifecycleToken;
  int _layoutReconciliationCount = 0;
  Map<TimelineTask, Set<ConstellationAnchorTarget>>? _dropReflowSpans;
  final ConstellationSceneController _scene;
  ConstellationInteractionController get _interaction => _scene.interaction;

  int _writeCount = 0;

  int _rearrangePreviewToken = 0;
  bool _rearrangePreviewInFlight = false;

  /// Bottom of the draggable parent cluster in scene Y may not exceed this
  /// value (from Field body while «Arranging» and the toolbar is visible,
  /// #1043); null when not constraining.
  double? _arrangingDragMaxParentCentreSceneY;

  /// Measured bottom Field chrome (tag lens + arranging + selection) and
  /// minimap flag from ConstellationBody; combined with BuildContext in
  /// ConstellationCameraControls.cameraViewportInsets for callers outside the
  /// body subtree.
  double _fieldCameraBottomChromeHeight = 0;
  bool _fieldCameraMinimapExpanded = false;

  /// Full §C snapshot from the last body sync (panel + sheet as on the Field).
  /// Forward-tree fit uses this so it matches the map stack without a context.
  EdgeInsets _fieldCameraViewportSnapshot = EdgeInsets.zero;

  /// FCP §I: automatic initial framing and re-frame on newly arrived people.
  var _fieldInitialFrameCompleted = false;
  int? _userInputRevisionAtLastProgrammaticFrame;
  Set<String>? _fieldPeerIdsAtLastProgrammaticFrame;

  /// The camera and viewport size of the last fit-all, while it is the last
  /// programmatic camera (null after a targeted one). An untouched fit-all
  /// camera follows the Field: it fits again when the viewport changes size
  /// or late Field data re-seats people ([_fieldFitAwaitsLayout]).
  /// `fittedTags` holds the point of each tag control the fit made room for.
  final _lastFieldFit =
      ValueNotifier<
        ({
          int cameraRevision,
          double scale,
          Offset translation,
          Size? viewport,
          Map<String, Offset> fittedTags,
        })?
      >(null);

  bool _fieldOverlayVisible = false;
  Size? _fieldPhysicalSize;

  /// False while another Home tab or route covers the Field. Home then shows
  /// chrome the Field itself hides, so the kept-alive map is laid out shorter;
  /// that hidden size must not refit the camera or re-separate nodes (#1637),
  /// nor pan it to reveal a node.
  bool _screenVisible = true;

  /// Camera of an untouched Field, saved when the tab is left. The hidden
  /// map is laid out at another size; restoring this camera on return keeps
  /// the framing the viewer left (#1637).
  ({double scale, Offset sceneCentre})? _heldUntouchedFieldCamera;

  /// After an untouched tab return the saved camera is already the one the
  /// viewer left. A later automatic fit would move it by a fraction of a pixel.
  bool _keepRestoredFieldCamera = false;

  /// A window resize or late tag magnets need a fit after layout, unless
  /// the camera now belongs to the user.
  bool _fieldFitAwaitsLayout = false;

  /// A store publication or an outbox change arrived while the scene was
  /// frozen; the release applies them together in one compose and layout.
  bool _storeInputHeld = false;
  bool _outboxInputHeld = false;

  /// A dropped placement is with the outbox and the store has not published
  /// its settlement yet; its presentation holds must survive a cancel.
  bool _placementAwaitingStore = false;

  ConstellationLayoutPriorHints? _layoutPriorHints;
  Set<String> _forgetPriorHintNodeIds = {};
  bool _layoutRecoveryAttempted = false;
  bool _dispatchingLayoutRecovery = false;

  @visibleForTesting
  SceneLayoutAlgorithm? get testSceneLayoutAlgorithmOverride =>
      _scene.testSceneLayoutAlgorithmOverride;

  @visibleForTesting
  set testSceneLayoutAlgorithmOverride(SceneLayoutAlgorithm? value) =>
      _scene.testSceneLayoutAlgorithmOverride = value;

  Set<String> _composingCandidateIds = const {};
  String? _selectedRequestMemberId;

  Set<String> get _extraKeptPeerIds => {
    ..._composingCandidateIds,
    if (_selectedRequestMemberId != null &&
        _selectedRequestMemberId == state.selectedPersonId)
      _selectedRequestMemberId!,
  };

  Map<String, ConstellationPerson> _composerPeople = const {};

  /// Epoch of the newest [composerPeople] read.
  int _composerPeopleLoad = 0;

  final Set<String> _composerPlacedPersonIds = {};
  final Map<String, Offset> _composerPersonPositions = {};

  /// Graph ids of people the viewer moved by hand while composing; they stay
  /// where they were dropped until the session ends, over their pins.
  final Set<GraphNodeId> _composerMovedPersonIds = {};

  /// Graph id of the person a composer drag holds, and where it started.
  GraphNodeId? _composerDragGraphId;
  Offset? _composerDragStart;
  Set<String> _composingSelectedIds = const {};
  Offset _composingDraftCentre = Offset.zero;
  void Function(String personId)? _onComposingToggle;

  // Replacing a tree replaces its fetch and fit, not the original caller.
  ({
    ConstellationViewMode viewMode,
    String? personId,
    String? requestId,
    String? phantomId,
    bool showViewerTrustEdges,
    double scale,
    Offset origin,
  })?
  _forwardTreeCaller;

  Timer? _forwardTreeReplayTimer;
  int? _forwardTreeReplayTargetCount;

  /// Bumped when forward-tree replay updates edge pulse glow (#774).
  final ValueNotifier<int> forwardTreeEdgePulseTick = ValueNotifier(0);

  bool _forwardTreePulseTickerDisposed = false;

  ForwardCase get _forwardCase =>
      _forwardCaseOverride ?? GetIt.I<ForwardCase>();

  /// Widget tests: force reduced-motion branch without platform hooks.
  @visibleForTesting
  bool? reduceMotionMediaOverrideForTest;

  bool _reduceMotionMedia() =>
      reduceMotionMediaOverrideForTest ??
      WidgetsBinding
          .instance
          .platformDispatcher
          .accessibilityFeatures
          .disableAnimations;

  /// Latest edges shown during forward-tree replay (by `createdAt`); for tests.
  @visibleForTesting
  List<ForwardGraphEdge> forwardTreeVisibleEdgesForTest =
      const <ForwardGraphEdge>[];

  void _snapshotPositionsForForwardTreeOverlay() {
    final snap = graphController.renderSnapshot;
    final persons = <String, ({double x, double y})>{};
    final requests = <String, ({double x, double y})>{};
    final beacons = <String, ({double x, double y})>{};
    for (final entry in snap.topology.nodesById.entries) {
      final p = snap.resolvePosition(entry.key);
      if (p == null) continue;
      final (:x, :y) = (x: p.x, y: p.y);
      final node = entry.value.payload;
      switch (node) {
        case FieldPersonNode(:final person):
          persons[person.id] = (x: x, y: y);
        case FieldBeaconNode(request: final r?):
          requests[r.id] = (x: x, y: y);
        case FieldBeaconNode(post: final p0?):
          beacons[p0.id] = (x: x, y: y);
        default:
          break;
      }
    }
    final o = state.forwardTreeOverlay;
    if (o == null) return;
    emit(
      state.copyWith(
        forwardTreeOverlay: o.copyWith(
          savedPersonPositions: persons,
          savedRequestPositions: requests,
          savedBeaconPositions: beacons,
        ),
      ),
    );
  }

  Map<GraphNodeId, ScenePoint> _scenePointsFromForwardTreeSnapshot(
    ConstellationForwardTreeOverlay overlay,
  ) {
    final snap = graphController.renderSnapshot;
    final out = <GraphNodeId, ScenePoint>{};
    void addPerson(String id, ({double x, double y}) pt) {
      final gid = 'fp:$id';
      if (!snap.topology.nodesById.containsKey(gid)) return;
      out[gid] = ScenePoint(x: pt.x, y: pt.y);
    }

    void addRequest(String id, ({double x, double y}) pt) {
      final gid = 'fr:$id';
      if (!snap.topology.nodesById.containsKey(gid)) return;
      out[gid] = ScenePoint(x: pt.x, y: pt.y);
    }

    final savedP = overlay.savedPersonPositions;
    if (savedP != null) {
      for (final e in savedP.entries) {
        addPerson(e.key, e.value);
      }
    }
    final savedR = overlay.savedRequestPositions;
    if (savedR != null) {
      for (final e in savedR.entries) {
        addRequest(e.key, e.value);
      }
    }
    final savedB = overlay.savedBeaconPositions;
    if (savedB != null) {
      for (final e in savedB.entries) {
        addRequest(e.key, e.value);
      }
    }
    return out;
  }

  void _applyForwardTreeLayoutMode() {
    final o = state.forwardTreeOverlay;
    final g = o?.graph;
    if (o == null || g == null || g.edges.isEmpty) {
      _scene.forwardTreeAlgorithm = null;
      _scene.forwardTreeLayoutRestore = null;
      return;
    }
    if (o.arrangeAsTree) {
      if (o.savedPersonPositions == null) {
        _snapshotPositionsForForwardTreeOverlay();
      }
      final personIds = <GraphNodeId>{};
      for (final id in graphController.renderSnapshot.topology.nodesById.keys) {
        if (id.startsWith('fp:')) personIds.add(id);
      }
      _scene.forwardTreeLayoutRestore = null;
      _scene.forwardTreeAlgorithm = ConstellationForwardTreeRadialLayout(
        authorPersonId: g.authorId,
        edges: g.edges,
        personGraphIds: personIds,
      );
      return;
    }
    final snapOverlay = state.forwardTreeOverlay;
    if (snapOverlay?.savedPersonPositions != null) {
      final positions = _scenePointsFromForwardTreeSnapshot(snapOverlay!);
      if (positions.isNotEmpty) {
        _scene.forwardTreeAlgorithm = null;
        _scene.forwardTreeLayoutRestore = ConstellationFixedLayout(
          positions,
          // Resolve after reconciliation adds the tree-only people.
          fillMissingWith: () => constellationSceneLayoutAlgorithm,
        );
        return;
      }
    }
    _scene.forwardTreeAlgorithm = null;
    _scene.forwardTreeLayoutRestore = null;
  }

  /// Opens forward-tree overlay for [beaconId]. Fetches [ForwardGraph] via V2 API.
  Future<void> enterForwardTreeMode({
    required String beaconId,
    String? helpOffererFocusId,
  }) async {
    if (isClosed || beaconId.isEmpty) return;
    _forwardTreeCaller ??= (
      viewMode: state.viewMode,
      personId: state.selectedPersonId,
      requestId: state.selectedRequestId,
      phantomId: state.selectedPhantomId,
      showViewerTrustEdges: _showViewerTrustEdges,
      scale: graphController.cameraScale,
      origin: graphController.viewportLocalToScene(Offset.zero),
    );
    _clearForwardTreeScene();
    final loading = ConstellationForwardTreeOverlay(
      beaconId: beaconId,
      helpOffererFocusId: helpOffererFocusId,
      loading: true,
      reduceMotion: _reduceMotionMedia(),
    );
    _showViewerTrustEdges = false;
    emit(
      state.copyWith(
        viewMode: ConstellationViewMode.map,
        forwardTreeOverlay: loading,
        selectedRequestId: beaconId,
        selectedPersonId: null,
        selectedPhantomId: null,
      ),
    );
    _rebuildGraphWithoutLayout();
    // Even another fetch for the same Request has a different owner.
    bool current() => !isClosed && identical(state.forwardTreeOverlay, loading);
    final ForwardGraph graph;
    try {
      graph = await _forwardCase.fetchForwardGraph(beaconId: beaconId);
    } on Object catch (error) {
      if (!current()) return;
      emit(
        state.copyWith(
          forwardTreeOverlay: loading.copyWith(loading: false, error: error),
        ),
      );
      _reconcileLayout(immediateHandoff: true);
      return;
    }
    if (!current()) return;
    emit(
      state.copyWith(
        forwardTreeOverlay: loading.copyWith(
          loading: false,
          graph: graph,
          replayVisibleCount: loading.reduceMotion ? graph.edges.length : null,
        ),
      ),
    );
    if (graph.edges.isEmpty) return;
    _snapshotPositionsForForwardTreeOverlay();
    _applyForwardTreeLayoutMode();
    _reconcileLayout(immediateHandoff: true);
    if (loading.reduceMotion) {
      forwardTreeVisibleEdgesForTest = graph.edges;
      _scheduleForwardTreeCameraFit();
    } else {
      _startForwardTreeReplay(edgeCount: graph.edges.length);
    }
  }

  void _cancelForwardTreeReplay({bool bumpPulseTicker = true}) {
    _forwardTreeReplayTimer?.cancel();
    _forwardTreeReplayTimer = null;
    _forwardTreeReplayTargetCount = null;
    _forwardTreeReplayElapsedMs = 0;
    _scene.forwardTreeEdgePulseBySemanticId.clear();
    if (bumpPulseTicker && !_forwardTreePulseTickerDisposed) {
      forwardTreeEdgePulseTick.value++;
    }
  }

  int _forwardTreeReplayElapsedMs = 0;

  void _startForwardTreeReplay({required int edgeCount}) {
    _forwardTreeReplayTimer?.cancel();
    _forwardTreeReplayTimer = null;
    _forwardTreeReplayTargetCount = null;
    _forwardTreeReplayElapsedMs = 0;
    if (edgeCount <= 0) return;
    _forwardTreeReplayTargetCount = edgeCount;
    _forwardTreeReplayElapsedMs = 0;
    final tree = state.forwardTreeOverlay;
    if (tree == null) return;
    emit(
      state.copyWith(
        forwardTreeOverlay: tree.copyWith(
          replaying: true,
          replayVisibleCount: 0,
        ),
      ),
    );
    _scene.forwardTreeEdgePulseBySemanticId.clear();
    if (!_forwardTreePulseTickerDisposed) {
      forwardTreeEdgePulseTick.value++;
    }
    const totalMs = 3000;
    _forwardTreeReplayTimer = Timer.periodic(const Duration(milliseconds: 50), (
      t,
    ) {
      if (isClosed) {
        t.cancel();
        return;
      }
      _forwardTreeReplayElapsedMs += 50;
      final target = _forwardTreeReplayTargetCount ?? edgeCount;
      final next = math.min(
        target,
        (edgeCount * _forwardTreeReplayElapsedMs / totalMs).ceil(),
      );
      final current = state.forwardTreeOverlay;
      if (current == null) {
        t.cancel();
        return;
      }
      emit(
        state.copyWith(
          forwardTreeOverlay: current.copyWith(
            replayVisibleCount: next,
            replaying: next < target,
          ),
        ),
      );
      if (next > 0) {
        _rebuildGraphWithoutLayout();
      }
      final visible = _scene.forwardTreeVisibleSemanticIds;
      final g = state.forwardTreeOverlay?.graph;
      if (g != null) {
        forwardTreeVisibleEdgesForTest = [
          for (final e in g.edges)
            if (visible.any((sid) => sid.contains('ft_${e.id}'))) e,
        ];
      }
      if (visible.isNotEmpty) {
        final last = visible.last;
        for (final k in _scene.forwardTreeEdgePulseBySemanticId.keys.toList()) {
          if (k == last) continue;
          final v = (_scene.forwardTreeEdgePulseBySemanticId[k] ?? 0) * 0.82;
          if (v < 0.04) {
            _scene.forwardTreeEdgePulseBySemanticId.remove(k);
          } else {
            _scene.forwardTreeEdgePulseBySemanticId[k] = v;
          }
        }
        _scene.forwardTreeEdgePulseBySemanticId[last] = 1;
        if (!_forwardTreePulseTickerDisposed) {
          forwardTreeEdgePulseTick.value++;
        }
      }
      if (next >= target) {
        t.cancel();
        _forwardTreeReplayTimer = null;
        _forwardTreeReplayTargetCount = null;
        emit(
          state.copyWith(
            forwardTreeOverlay: current.copyWith(
              replayVisibleCount: target,
              replaying: false,
            ),
          ),
        );
        _reconcileLayout(immediateHandoff: true);
        final fg = state.forwardTreeOverlay?.graph;
        if (fg != null) {
          forwardTreeVisibleEdgesForTest = fg.edges;
        }
        _scheduleForwardTreeCameraFit();
      }
    });
  }

  void _scheduleForwardTreeCameraFit() {
    final graph = state.forwardTreeOverlay?.graph;
    if (graph == null) return;
    runAfterNextFrame(() {
      if (isClosed || !identical(state.forwardTreeOverlay?.graph, graph)) {
        return;
      }
      if (state.placementPhase != ConstellationPlacementPhase.idle) return;
      _scene.fitNodes(
        _fieldCameraViewportSnapshot,
        minScale: kConstellationDistrictDetailScale,
        focus: 'fp:${graph.authorId}',
      );
    });
  }

  void replayForwardTree() {
    final tree = state.forwardTreeOverlay;
    if (tree == null || tree.graph == null || tree.reduceMotion) return;
    _cancelForwardTreeReplay();
    emit(
      state.copyWith(
        forwardTreeOverlay: tree.copyWith(
          replayGeneration: tree.replayGeneration + 1,
        ),
      ),
    );
    _startForwardTreeReplay(edgeCount: tree.graph!.edges.length);
  }

  void _clearForwardTreeScene() {
    forwardTreeVisibleEdgesForTest = const [];
    _cancelForwardTreeReplay();
    _scene.forwardTreeAlgorithm = null;
    _scene.forwardTreeLayoutRestore = null;
  }

  void exitForwardTreeMode() {
    final caller = _forwardTreeCaller;
    if (isClosed || caller == null) return;
    _forwardTreeCaller = null;
    _clearForwardTreeScene();
    _showViewerTrustEdges = caller.showViewerTrustEdges;
    emit(
      state.copyWith(
        forwardTreeOverlay: null,
        viewMode: caller.viewMode,
        selectedPersonId: caller.personId,
        selectedRequestId: caller.requestId,
        selectedPhantomId: caller.phantomId,
      ),
    );
    if (state.composition case final composition?) {
      _reconcileSelection(composition);
    }
    _reconcileLayout(immediateHandoff: true);
    // The preview changes the viewport height. Restore the transform at its
    // origin so the caller's centre is exact when its sheet returns.
    final viewport = graphController.viewportSize;
    if (viewport != null) {
      graphController
        ..zoomBy(caller.scale / graphController.cameraScale)
        ..jumpToPosition(
          caller.origin + viewport.center(Offset.zero) / caller.scale,
        );
      _recordProgrammaticFieldCamera();
    }
  }

  void toggleForwardTreeArrange() {
    final tree = state.forwardTreeOverlay;
    if (tree == null || tree.graph == null) return;
    final next = !tree.arrangeAsTree;
    emit(
      state.copyWith(
        forwardTreeOverlay: tree.copyWith(arrangeAsTree: next),
      ),
    );
    _applyForwardTreeLayoutMode();
    _reconcileLayout(immediateHandoff: true);
    _scheduleForwardTreeCameraFit();
  }

  bool isDimmedByForwardTree(NodeDetails node) {
    final o = state.forwardTreeOverlay;
    final g = o?.graph;
    if (o == null || g == null || g.edges.isEmpty) {
      return false;
    }
    String domain(ForwardGraphEdge e, {required bool sender}) {
      final anon = sender ? e.senderAnonymousCount : e.recipientAnonymousCount;
      if (anon > 0) {
        return sender ? 'ftghost:${e.id}:s' : 'ftghost:${e.id}:r';
      }
      return sender ? e.senderId : e.recipientId;
    }

    bool inTreeGraph(String pid) {
      if (pid.startsWith('ftghost:')) return true;
      return g.edges.any(
        (e) =>
            domain(e, sender: true) == pid || domain(e, sender: false) == pid,
      );
    }

    return switch (node) {
      FieldPersonNode(:final person) => !inTreeGraph(person.id),
      FieldBeaconNode(:final request?) =>
        request.id != o.beaconId && !inTreeGraph(request.authorId),
      FieldBeaconNode(post: _) => true,
      _ => false,
    };
  }

  GraphController<NodeDetails, EdgeDetails> get graphController =>
      _scene.graphController;

  Map<GraphEdgeId, ConstellationEdgeKind> get edgeKinds => _scene.edgeKinds;

  Map<String, ConstellationEdgeKind> get edgeKindByPair =>
      _scene.edgeKindByPair;

  Map<String, double> get postFadeById => _scene.postFadeById;

  Map<String, double> get edgeFadeBySemanticId => _scene.edgeFadeBySemanticId;

  Map<String, double> get forwardTreeEdgePulseBySemanticId =>
      _scene.forwardTreeEdgePulseBySemanticId;

  /// Forward-tree glyph per person id; empty when the overlay is off (#774).
  Map<String, ConstellationForwardTreeRecipientMarker>
  get forwardTreeRecipientMarkerByPersonId =>
      _scene.forwardTreeRecipientMarkerByPersonId;

  Set<String> get forwardTreeTemporaryOutlinePersonIds =>
      _scene.forwardTreeTemporaryOutlinePersonIds;

  Map<String, int> get forwardTreeAnonymousCountByPersonId =>
      _scene.forwardTreeAnonymousCountByPersonId;

  /// Widget tests: whether «Arrange as tree» installed the radial algorithm.
  @visibleForTesting
  SceneLayoutAlgorithm? get forwardTreeLayoutAlgorithmForTest =>
      _scene.forwardTreeAlgorithm;

  Map<String, int> get postOverflowCountByPostId =>
      _scene.postOverflowCountByPostId;

  String get layoutEgoId => _scene.layoutEgoId;

  Map<String, List<String>> get layoutVisibleRequestsByAuthor =>
      _scene.layoutVisibleRequestsByAuthor;

  Set<String> get layoutEgoOwnRequestIds => _scene.layoutEgoOwnRequestIds;

  Set<String> get displayedRequestIds => _scene.displayedRequestIds;

  Map<String, int> get overflowHiddenCountByAuthor =>
      _scene.overflowHiddenCountByAuthor;

  Map<String, int> get expandedExtraCountByAuthor =>
      _scene.expandedExtraCountByAuthor;

  Map<String, ConstellationFootprint> get layoutFootprints =>
      _scene.layoutFootprints;

  Set<String> droppedHolderIds = const {};
  final Set<String> expandedSatelliteAuthorIds = {};
  final _searchRevealedBeaconIds = <String>{};
  final _searchRevealedPersonIds = <String>{};
  final _searchRevealedHiddenBeaconIds = <String>{};
  final _searchTemporaryOutlineBeaconIds = <String>{};
  final _searchInjectedRequests = <ConstellationRequest>[];
  final _searchInjectedPosts = <ConstellationPost>[];
  String? _searchPickBeaconId;

  Size _labelBudgetViewport = const Size(1200, 900);
  double _labelBudgetTextScale = 1;
  ConstellationLabelBudget? _appliedLabelBudget;
  bool _labelBudgetRecomposePending = false;
  ConstellationFootprintMetrics? _footprintMetrics;
  bool _footprintMetricsPending = false;

  @visibleForTesting
  double get labelBudgetTextScaleForTest => _labelBudgetTextScale;

  @visibleForTesting
  int get layoutReconciliationCount => _layoutReconciliationCount;

  /// How many times the pin layout input was built (one per composition,
  /// shared by every Pin button).
  int get pinLayoutInputBuildCount => _pinLayoutInputBuildCount;

  int _pinLayoutInputBuildCount = 0;
  Object? _pinLayoutInputComposition;
  ConstellationPlacedLayoutInput? _pinLayoutInput;
  ConstellationLayout? _pinBaseLayout;
  final _pinAvailability = <ConstellationAnchorTarget, bool>{};

  @visibleForTesting
  Set<String> get forgetPriorHintNodeIdsForTest => _forgetPriorHintNodeIds;

  @visibleForTesting
  int get writeCount => _writeCount;

  SceneLayoutAlgorithm get graphSceneLayoutAlgorithm {
    final restored = _restoredLayout;
    if (restored != null) return restored;
    final normal =
        _layoutPreviewAlgorithm ??
        _withTidyOffsets(
          _scene.layoutAlgorithm(
            graphRevision: state.graphRevision,
            viewerId: _viewer.id,
            statePaths: state.paths,
            stateKeptPeerIds: state.keptPeerIds,
            forgetPriorHintNodeIds: _forgetPriorHintNodeIds,
          ),
        );
    final next = _withMagnets(normal);
    // The graph view repeats a layout unless it is handed the very instance
    // the cubit requested; an equal wrapper rebuilt on every read would
    // restart that layout and strand the initial framing queued behind it.
    final last = _lastGraphSceneLayoutAlgorithm;
    if (last != null && last == next) return last;
    return _lastGraphSceneLayoutAlgorithm = next;
  }

  SceneLayoutAlgorithm? _lastGraphSceneLayoutAlgorithm;

  final _tagMagnets = <String, Offset>{};
  Map<String, ScenePoint> _magnetBasePositions = const {};
  Set<String> Function(String) _magnetTagsOf;

  /// When non-null, restores Field tag membership after account change.
  final Set<String> Function(String)? _ownTagIdsOfInjected;

  /// Own tags from the injected tag index on the Field (`ownTagIdsOf` at construction).
  /// Kept separate from [_magnetTagsOf], which tag-view drag can temporarily retarget.
  Set<String> Function(String) _fieldOwnTagIdsOf;

  /// Tag membership index from `PeopleTagsCase` (`tagId → person ids`); null when unset.
  final Set<String> Function(String tagId)? _peopleInTagForLayout;

  Map<String, Offset> get tagMagnets => Map.unmodifiable(_tagMagnets);

  Listenable get fieldFitChanges => _lastFieldFit;

  /// A zoom round trip changes the camera revision but can return to the
  /// same whole-field view, up to floating-point roundoff.
  bool get isAtWholeFieldFit {
    final fit = _lastFieldFit.value;
    return fit != null &&
        graphController.viewportSize == fit.viewport &&
        (graphController.cameraScale - fit.scale).abs() <
            precisionErrorTolerance &&
        (graphController.sceneToViewportLocal(Offset.zero) - fit.translation)
                .distance <
            precisionErrorTolerance;
  }

  /// Use the same safe bounds at the same camera, even after a zoom. The
  /// revision of the last fit tracks camera ownership, not visible space.
  Rect? fieldControlViewport(Iterable<Offset> centres) {
    final viewport = graphController.viewportSize;
    if (viewport == null) return null;
    final safe = _fieldCameraViewportSnapshot.deflateRect(
      Offset.zero & viewport,
    );
    // When zoomed into part of the Field, let controls follow their
    // anchors off-screen rather than stacking them on the viewport edge.
    return !safe.isEmpty && centres.every(safe.contains) ? safe : null;
  }

  /// [fieldControlViewport] for a tag the last fit-all framed at [position].
  /// It outlives a zoom, but a tag dropped since then stays where it was put.
  Rect? fittedTagViewport(
    String id,
    Offset position,
    Iterable<Offset> centres,
  ) => _lastFieldFit.value?.fittedTags[id] == position
      ? fieldControlViewport(centres)
      : null;

  Map<String, Size> Function()? _readTagMagnetControlSizes;

  /// The mounted tag layer supplies the full controls' viewport sizes.
  VoidCallback attachTagMagnetControlSizes(Map<String, Size> Function() read) {
    _readTagMagnetControlSizes = read;
    return () {
      if (identical(_readTagMagnetControlSizes, read)) {
        _readTagMagnetControlSizes = null;
      }
    };
  }

  /// Bumped by every read and write of the saved magnets, so a read that
  /// started before a change never overwrites it.
  int _magnetEpoch = 0;
  int _pendingMagnetWrites = 0;

  // Let the previous request finish before refetching, or Ferry can share its
  // stale snapshot with a newer refresh. Row revisions restart on recreation.
  bool _magnetReadInFlight = false;
  bool _magnetRefreshQueued = false;

  /// The account changed: the next applied Field reads the magnets again.
  bool _magnetsStale = false;

  void _putTagMagnet(String tagId, Offset position) {
    if (_tagMagnets.isEmpty) {
      _magnetBasePositions = {
        for (final node in graphController.nodes)
          node.graphNodeId: ?graphController.renderSnapshot.resolvePosition(
            node.graphNodeId,
          ),
      };
    }
    _tagMagnets[tagId] = position;
  }

  void _dropTagMagnet(String tagId) {
    _tagMagnets.remove(tagId);
    if (_tagMagnets.isEmpty) _magnetBasePositions = const {};
  }

  void _loadTagMagnets() {
    _magnetEpoch++;
    _magnetRefreshQueued = true;
    _flushMagnetRefresh();
  }

  void _flushMagnetRefresh() {
    final magnetCase = _tagMagnetCase;
    if (magnetCase == null ||
        isClosed ||
        !_magnetRefreshQueued ||
        _magnetReadInFlight ||
        _pendingMagnetWrites > 0) {
      return;
    }
    _magnetRefreshQueued = false;
    _magnetsStale = false;
    _magnetReadInFlight = true;
    unawaited(
      _readTagMagnets(magnetCase, _magnetEpoch).whenComplete(() {
        _magnetReadInFlight = false;
        _flushMagnetRefresh();
      }),
    );
  }

  Future<void> _readTagMagnets(
    ConstellationTagMagnetCase magnetCase,
    int epoch,
  ) async {
    final List<ConstellationTagMagnet> saved;
    try {
      saved = await magnetCase.list();
    } on Object {
      // The magnets already shown stay; the next hint or load reads again.
      return;
    }
    if (isClosed || epoch != _magnetEpoch) return;
    final remaining = _tagMagnets.keys.toSet();
    var changed = false;
    for (final magnet in saved) {
      final id = magnet.tagId;
      remaining.remove(id);
      // Compare in server units to avoid moving the camera on a round-trip
      // that changes only the last bit of the decoded scene position.
      final shown = _tagMagnets[id];
      if (shown != null) {
        final units = constellationPointToV1Anchor((x: shown.dx, y: shown.dy));
        if (units.xUnits == magnet.xUnits && units.yUnits == magnet.yUnits) {
          continue;
        }
      }
      final position = constellationV1AnchorToPoint(
        ConstellationAnchorPosition(
          xUnits: magnet.xUnits,
          yUnits: magnet.yUnits,
          coordinateSpaceVersion: kConstellationCoordinateSpaceVersionV1,
        ),
      );
      _putTagMagnet(id, Offset(position.x, position.y));
      changed = true;
    }
    if (!changed && remaining.isEmpty) return;
    remaining.forEach(_dropTagMagnet);
    _fieldFitAwaitsLayout = true;
    _reconcileLayout(immediateHandoff: true);
  }

  /// Saves [position] for [tagId]; a failed save puts [previous] back.
  Future<void> _saveTagMagnet(
    String tagId,
    Offset position,
    Offset? previous,
  ) async {
    final magnetCase = _tagMagnetCase;
    if (magnetCase == null) return;
    final units = constellationPointToV1Anchor((
      x: position.dx,
      y: position.dy,
    ));
    _magnetEpoch++;
    _pendingMagnetWrites++;
    try {
      await magnetCase.save(
        tagId: tagId,
        xUnits: units.xUnits,
        yUnits: units.yUnits,
      );
    } on Object {
      if (!isClosed && _tagMagnets[tagId] == position) {
        if (previous == null) {
          _dropTagMagnet(tagId);
        } else {
          _putTagMagnet(tagId, previous);
        }
        _reconcileLayout(immediateHandoff: true);
      }
    } finally {
      _pendingMagnetWrites--;
      _flushMagnetRefresh();
    }
  }

  /// Deletes the saved magnet of [tagId]; a failed delete puts [previous] back.
  Future<void> _deleteTagMagnet(String tagId, Offset previous) async {
    final magnetCase = _tagMagnetCase;
    if (magnetCase == null) return;
    _magnetEpoch++;
    _pendingMagnetWrites++;
    try {
      await magnetCase.remove(tagId);
    } on Object {
      if (!isClosed && !_tagMagnets.containsKey(tagId)) {
        _putTagMagnet(tagId, previous);
        _reconcileLayout(immediateHandoff: true);
      }
    } finally {
      _pendingMagnetWrites--;
      _flushMagnetRefresh();
    }
  }

  void placeTagMagnet({
    required String tagId,
    required Offset position,
    required Set<String> Function(String) tagsOfPerson,
  }) {
    if (isClosed || state.tagView != null || state.isComposing) return;
    final previous = _tagMagnets[tagId];
    _magnetTagsOf = tagsOfPerson;
    _putTagMagnet(tagId, position);
    _reconcileLayout(immediateHandoff: true);
    unawaited(_saveTagMagnet(tagId, position, previous));
  }

  void removeTagMagnet(String tagId) {
    if (isClosed || state.tagView != null || !_tagMagnets.containsKey(tagId)) {
      return;
    }
    final previous = _tagMagnets[tagId]!;
    _dropTagMagnet(tagId);
    _reconcileLayout(immediateHandoff: true);
    unawaited(_deleteTagMagnet(tagId, previous));
  }

  void refreshTagMagnets(Set<String> availableTagIds) {
    if (isClosed || _tagMagnets.isEmpty) return;
    _tagMagnets.removeWhere((id, _) => !availableTagIds.contains(id));
    if (_tagMagnets.isEmpty) _magnetBasePositions = const {};
    _reconcileLayout(immediateHandoff: true);
  }

  SceneLayoutAlgorithm _withMagnets(SceneLayoutAlgorithm base) {
    final field = state.field;
    if (field == null ||
        state.tagView != null ||
        state.isComposing ||
        _scene.tagViewAlgorithm != null ||
        _layoutPreviewAlgorithm != null) {
      return base;
    }
    final useTagAreaSeating =
        kPeopleTagsEnabled && _peopleInTagForLayout != null;
    final useMagnets = _tagMagnets.isNotEmpty;
    if (!useTagAreaSeating && !useMagnets) {
      return base;
    }
    return ConstellationMagnetLayout(
      base: base,
      viewerId: _viewer.id,
      tagsOfPerson: _fieldOwnTagIdsOf,
      peopleInTag: _peopleInTagForLayout ?? (_) => const {},
      priors: _magnetBasePositions,
      magnetsByPerson: useMagnets
          ? {
              for (final person in field.peers)
                if (!isAnchored(ConstellationAnchorTarget.person(person.id)))
                  'fp:${person.id}': [
                    for (final tagId in _magnetTagsOf(person.id))
                      if (_tagMagnets[tagId] case final at?)
                        (x: at.dx, y: at.dy),
                  ],
            }
          : const {},
      tagMagnetOffsets: _tagMagnets,
      followers: {
        for (final r in field.requests)
          if (!isAnchored(ConstellationAnchorTarget.beacon(r.id)))
            'fr:${r.id}': 'fp:${r.authorId}',
        for (final p in field.posts)
          if (!isAnchored(ConstellationAnchorTarget.beacon(p.id)))
            'fr:${p.id}': 'fp:${p.authorId}',
      },
    );
  }

  @visibleForTesting
  SceneLayoutAlgorithm withMagnetsForTest(SceneLayoutAlgorithm base) =>
      _withMagnets(base);

  ConstellationSceneLayoutAlgorithm get constellationSceneLayoutAlgorithm =>
      _scene.constellationAlgorithm(
        graphRevision: state.graphRevision,
        viewerId: _viewer.id,
        statePaths: state.paths,
        stateKeptPeerIds: state.keptPeerIds,
        forgetPriorHintNodeIds: _forgetPriorHintNodeIds,
      );

  @override
  Future<void> close() async {
    if (isClosed) return;
    _scene.rearrangePreviewScheduler?.cancel();
    _cancelForwardTreeReplay(bumpPulseTicker: false);
    fieldSearch.dispose();
    _expiry?.dispose();
    _storeLease.dispose();
    // Not awaited: the store's broadcast stream has no cancel cleanup, so the
    // returned future is the shared root-zone null future. Awaiting it would
    // hop the rest of close() out of the caller's zone (fake-async widget
    // tests then never deliver the state stream's done event).
    unawaited(_storeSub?.cancel());
    _storeSub = null;
    unawaited(_placementSub?.cancel());
    _placementSub = null;
    unawaited(_magnetHintSub?.cancel());
    _magnetHintSub = null;
    unawaited(_contactNameSub?.cancel());
    _contactNameSub = null;
    unawaited(_reloadWhenOnline.close());
    _detachHistoryEffects?.call();
    _clearClusterPresentations();
    _finishDropReflowSpans(abandon: true);
    // Test hook: detach scene listener registered in the constructor.
    // ignore: invalid_use_of_visible_for_testing_member
    graphController.scene.removeListener(_onGraphSceneLayoutOutcomeChanged);
    graphController.removeListener(_onGraphControllerChanged);
    _arrangingDragMaxParentCentreSceneY = null;
    _fieldCameraBottomChromeHeight = 0;
    _fieldCameraMinimapExpanded = false;
    _fieldCameraViewportSnapshot = EdgeInsets.zero;
    _resetFieldAutomaticFramingState();
    _lastFieldFit.dispose();
    _anchorCase?.deactivate(token: _anchorLifecycleToken);
    _forwardTreePulseTickerDisposed = true;
    _scene.dispose();
    // Do not dispose [forwardTreeEdgePulseTick]: [_scene.dispose] can schedule
    // work that still bumps the notifier; dropping the cubit releases it.
    return super.close();
  }

  /// Highest allowed parent cluster centre Y in scene space while the bottom
  /// arranging toolbar is visible; cleared when arranging mode ends.
  void applyArrangingToolbarDragCentreLimit(double? value) {
    if (_arrangingDragMaxParentCentreSceneY == value) {
      return;
    }
    _arrangingDragMaxParentCentreSceneY = value;
  }

  double get fieldCameraBottomChromeHeight => _fieldCameraBottomChromeHeight;

  bool get fieldCameraMinimapExpanded => _fieldCameraMinimapExpanded;

  @visibleForTesting
  EdgeInsets get fieldCameraViewportSnapshotForTest =>
      _fieldCameraViewportSnapshot;

  void syncFieldCameraViewportFromBody({
    required EdgeInsets snapshotInsets,
    required double bottomChromeHeight,
    required bool minimapExpanded,
  }) {
    final hadViewportSnapshot = _fieldCameraViewportSnapshot != EdgeInsets.zero;
    if (_fieldFitOutdated) {
      // The viewport was resized under an untouched fit-all camera.
      _scheduleAutomaticFieldFraming();
    }
    if (_fieldCameraViewportSnapshot == snapshotInsets &&
        _fieldCameraBottomChromeHeight == bottomChromeHeight &&
        _fieldCameraMinimapExpanded == minimapExpanded) {
      return;
    }
    _fieldCameraViewportSnapshot = snapshotInsets;
    _fieldCameraBottomChromeHeight = bottomChromeHeight;
    _fieldCameraMinimapExpanded = minimapExpanded;
    if (!hadViewportSnapshot &&
        snapshotInsets != EdgeInsets.zero &&
        !_fieldInitialFrameCompleted) {
      runAfterNextFrame(_runAutomaticFieldFramingIfNeeded);
    }
  }

  /// Keep the camera tied to the window, not to the temporary space left
  /// above a keyboard or context sheet, or beside search results. The loading
  /// shell, by contrast, must still fit the actual map before its first paint.
  void prepareFieldMapLayout(
    Size viewport,
    EdgeInsets insets, {
    required Size physicalSize,
    required bool overlayVisible,
    required double windowWidth,
  }) {
    // Class follows the window being laid out now, not the label-budget
    // size that is written after the frame.
    _scene.layoutViewportClass.current = constellationViewportClassForSize(
      width: windowWidth,
    );
    if (!_screenVisible) {
      return;
    }
    final resized =
        _fieldPhysicalSize != null && _fieldPhysicalSize != physicalSize;
    if (resized) {
      _keepRestoredFieldCamera = false;
    }
    _fieldPhysicalSize = physicalSize;
    _fieldOverlayVisible = overlayVisible;
    final previous = graphController.viewportSize;
    if (previous == null ||
        previous == viewport ||
        _pendingFieldCamera != null) {
      if (previous == viewport) {
        _restoreHeldUntouchedFieldCamera(resized: resized);
      }
      return;
    }
    graphController.setViewportSizeForLayout(viewport);
    _fieldCameraViewportSnapshot = insets;
    if (_restoreHeldUntouchedFieldCamera(resized: resized)) {
      return;
    }
    if (resized && _userMovedCameraSinceProgrammaticFrame) {
      graphController.jumpToPosition(
        graphController.viewportLocalToScene(previous.center(Offset.zero)),
      );
    } else {
      _runAutomaticFieldFramingIfNeeded();
    }
  }

  /// Puts back the camera saved when the Field tab was left, unless the
  /// window itself changed size while the viewer was away.
  bool _restoreHeldUntouchedFieldCamera({required bool resized}) {
    final held = _heldUntouchedFieldCamera;
    if (held == null) {
      return false;
    }
    _heldUntouchedFieldCamera = null;
    if (resized || _userMovedCameraSinceProgrammaticFrame) {
      return false;
    }
    final scale = graphController.cameraScale;
    if (scale == 0) {
      return false;
    }
    graphController
      ..zoomBy(held.scale / scale)
      ..jumpToPosition(held.sceneCentre);
    _recordProgrammaticFieldCamera(
      fittedTags: _lastFieldFit.value?.fittedTags,
    );
    _keepRestoredFieldCamera = true;
    return true;
  }

  /// §C insets for widgets under the Field screen (may be outside ConstellationBody).
  EdgeInsets fieldCameraViewportInsets(
    BuildContext context, {
    required bool contextPanelVisible,
    double compactSheetHeight = 0,
  }) {
    if (contextPanelVisible &&
        compactSheetHeight == 0 &&
        context.windowClass == WindowClass.compact &&
        (state.selectedRequestId != null || state.selectedPersonId != null) &&
        _fieldCameraViewportSnapshot != EdgeInsets.zero) {
      return _fieldCameraViewportSnapshot;
    }
    return ConstellationCameraControls.cameraViewportInsets(
      context,
      contextPanelVisible: contextPanelVisible,
      compactSheetHeight: compactSheetHeight,
      bottomChromeHeight: _fieldCameraBottomChromeHeight,
      minimapExpanded: _fieldCameraMinimapExpanded,
    );
  }

  /// Screen visibility contributes to the shared store's lease visibility.
  void setVisible(bool visible) {
    if (isClosed) {
      return;
    }
    if (!visible && _screenVisible && !_userMovedCameraSinceProgrammaticFrame) {
      final viewport = graphController.viewportSize;
      if (viewport != null && _fieldInitialFrameCompleted) {
        _heldUntouchedFieldCamera = (
          scale: graphController.cameraScale,
          sceneCentre: graphController.viewportLocalToScene(
            viewport.center(Offset.zero),
          ),
        );
      }
    }
    _screenVisible = visible;
    _storeLease.setVisible(visible);
  }

  /// A new visit to the Field tab starts fitted, like the first one: the
  /// previous visit's camera is not kept (#1200). An untouched camera is
  /// restored when the map is laid out at its visible size again.
  void startFieldVisit() {
    if (isClosed) {
      return;
    }
    if (_heldUntouchedFieldCamera != null &&
        !_userMovedCameraSinceProgrammaticFrame) {
      return;
    }
    _heldUntouchedFieldCamera = null;
    _keepRestoredFieldCamera = false;
    _resetFieldAutomaticFramingState();
    _scheduleAutomaticFieldFraming();
  }

  /// Optimistically clears unread on a Field item the viewer opened (#256).
  void openedFieldBeacon(String beaconId) =>
      _case.applyOpenedFieldBeacon(beaconId);

  ConstellationFieldHideCase? get fieldHideCase => _fieldHideCase;

  ConstellationFieldSearchCase? get fieldSearchCase => _fieldSearchCase;

  ConstellationPersonFieldItemsCase? get personFieldItemsCase =>
      _personFieldItemsCase;

  /// Graph ids of unread Requests and Posts currently on the field map (#256).
  ///
  /// Hidden items are absent from the loaded field and therefore never glow (#255).
  @visibleForTesting
  Set<GraphNodeId> unreadGlowGraphIds({
    required bool Function(GraphNodeId id) isOnMap,
  }) {
    final field = state.field;
    if (field == null) {
      return const {};
    }
    final ids = <GraphNodeId>{};
    void consider(String beaconId, bool hasUnread) {
      if (!hasUnread) {
        return;
      }
      final graphId = 'fr:$beaconId';
      if (isOnMap(graphId)) {
        ids.add(graphId);
      }
    }

    for (final request in field.requests) {
      consider(request.id, request.hasUnread);
    }
    for (final post in field.posts) {
      consider(post.id, post.hasUnread);
    }
    for (final request in field.resolvedAnchorProjection.pinnedRequests) {
      consider(request.id, request.hasUnread);
    }
    return ids;
  }

  /// Ids of unread Requests and Posts on the loaded Field (#1156).
  Set<String> unreadFieldBeaconIds() {
    final field = state.field;
    if (field == null) {
      return const {};
    }
    return {
      for (final entry in constellationFieldUnreadBeaconEntries(field))
        entry.beaconId,
    };
  }

  // Person hides are a presentation filter, not a relationship change. Keep
  // the peer in the store so Undo also sees any intervening trust patches.
  void _setHiddenPeople(Set<String> ids) {
    if (setEquals(state.hiddenPersonIds, ids)) return;
    emit(state.copyWith(hiddenPersonIds: ids));
    if (state.field != null) _recomposeAndLayout();
  }

  /// Locally hides a Field target before the server answers (#255).
  ConstellationFieldHideSnapshot? beginHideFromField({
    required ConstellationFieldTargetKind targetKind,
    required String beaconId,
  }) {
    if (isClosed) {
      return null;
    }
    if (targetKind == ConstellationFieldTargetKind.person) {
      if (beaconId == viewerId || state.hiddenPersonIds.contains(beaconId)) {
        return null;
      }
      _setHiddenPeople({...state.hiddenPersonIds, beaconId});
      return ConstellationFieldHideSnapshot.person(beaconId);
    }
    final snapshot = _case.hideSnapshotForBeacon(beaconId);
    if (snapshot == null) {
      return null;
    }
    _case.applyFieldHide(beaconId);
    final field = _case.current.field;
    if (field != null) {
      if (state.selectedRequestId == beaconId) {
        emit(state.copyWith(selectedRequestId: null));
      }
      _applyLoadedField(field);
    } else {
      _recomposeAndLayout();
    }
    return snapshot;
  }

  /// Rolls back [beginHideFromField] after a failed mutation or for tests.
  void cancelHideFromField(
    ConstellationFieldHideSnapshot snapshot, {
    required String beaconId,
  }) {
    if (isClosed) {
      return;
    }
    if (snapshot.personId case final id?) {
      _setHiddenPeople({...state.hiddenPersonIds}..remove(id));
      return;
    }
    _case.restoreFieldHide(snapshot);
    final field = _case.current.field;
    if (field != null) {
      _applyLoadedField(field);
    } else {
      _recomposeAndLayout();
    }
  }

  /// Restores a hidden item after Undo (#255).
  void restoreHideFromField(
    ConstellationFieldHideSnapshot snapshot, {
    required String beaconId,
  }) {
    cancelHideFromField(snapshot, beaconId: beaconId);
  }

  void noteHiddenByYouCountDelta(int delta) {
    if (isClosed || delta == 0) {
      return;
    }
    final next = state.hiddenByYouCount + delta;
    if (next < 0) {
      return;
    }
    emit(state.copyWith(hiddenByYouCount: next));
  }

  @visibleForTesting
  void setHiddenByYouCountForTest(int count) {
    if (isClosed || count < 0) {
      return;
    }
    emit(state.copyWith(hiddenByYouCount: count));
  }

  void noteHiddenSharedPhantomCountDelta(int delta) {
    if (isClosed || delta == 0) {
      return;
    }
    final next = state.hiddenSharedPlaceholderCount + delta;
    if (next < 0) {
      return;
    }
    emit(state.copyWith(hiddenSharedPlaceholderCount: next));
  }

  Future<void> refreshHiddenSharedPlaceholderCount() async {
    if (isClosed || !GetIt.I.isRegistered<PhantomRepositoryPort>()) {
      return;
    }
    try {
      final items = await GetIt.I<PhantomRepositoryPort>()
          .fetchHiddenSharedEntries();
      if (isClosed) {
        return;
      }
      emit(state.copyWith(hiddenSharedPlaceholderCount: items.length));
    } on Object {
      // Optional count for the filter sheet.
    }
  }

  Future<bool> unhideSharedPlaceholder(String phantomId) async {
    if (isClosed) {
      return false;
    }
    try {
      await PhantomActions().unhideSharedEntry(phantomId);
      noteHiddenSharedPhantomCountDelta(-1);
      await refreshAfterPhantomWrite();
      return true;
    } on Object {
      return false;
    }
  }

  Future<void> refreshHiddenByYouCount() async {
    final hideCase = _fieldHideCase;
    if (hideCase == null || isClosed) {
      return;
    }
    try {
      final previous = state.hiddenPersonIds;
      final items = await hideCase.fetchHiddenItems();
      if (isClosed || !setEquals(previous, state.hiddenPersonIds)) {
        return;
      }
      _setHiddenPeople({
        for (final item in items)
          if (item.targetKind == ConstellationFieldTargetKind.person)
            item.targetId,
      });
      emit(state.copyWith(hiddenByYouCount: items.length));
    } on Object {
      // Count is optional; the filter row stays at the last known value.
    }
  }

  Future<bool> showHiddenFieldItem(ConstellationFieldHiddenItem item) async {
    final hideCase = _fieldHideCase;
    if (hideCase == null || isClosed) {
      return false;
    }
    try {
      await hideCase.showHiddenItemOnField(item);
    } on Object {
      return false;
    }
    if (isClosed) return false;
    noteHiddenByYouCountDelta(-1);
    if (item.targetKind == ConstellationFieldTargetKind.person) {
      _setHiddenPeople({...state.hiddenPersonIds}..remove(item.targetId));
      return true;
    }
    final field = _case.current.field;
    if (field != null) {
      _applyLoadedField(field);
    } else {
      _recomposeAndLayout();
    }
    return true;
  }

  Future<bool> hideBeaconFromPersonPanel({
    required ConstellationFieldTargetKind targetKind,
    required String beaconId,
  }) async {
    final hideCase = _fieldHideCase;
    final snapshot = beginHideFromField(
      targetKind: targetKind,
      beaconId: beaconId,
    );
    if (snapshot == null || hideCase == null) {
      return false;
    }
    try {
      await hideCase.hide(
        targetKind: targetKind.wireValue,
        targetId: beaconId,
      );
    } on Object {
      cancelHideFromField(snapshot, beaconId: beaconId);
      return false;
    }
    noteHiddenByYouCountDelta(1);
    return true;
  }

  Future<bool> showAgainBeaconFromPersonPanel({
    required ConstellationFieldTargetKind targetKind,
    required String beaconId,
    required String title,
    required String authorId,
  }) async {
    return showHiddenFieldItem(
      ConstellationFieldHiddenItem(
        targetKind: targetKind,
        targetId: beaconId,
        title: title,
        authorId: authorId,
        hiddenAt: DateTime.now().toUtc(),
      ),
    );
  }

  void _onStoreChanged(ConstellationFieldStoreState snapshot) {
    if (isClosed) return;
    final field = snapshot.field;
    if (field == null) {
      if (state.field != null) unawaited(onAccountChanged());
      return;
    }
    if (identical(field, _lastAppliedStoreField)) return;
    if (_scene.isFrozen) {
      // The data is current; composing and laying it out wait for the release.
      _storeInputHeld = true;
      _armExpiry(field);
      emit(state.copyWith(field: _adoptStoreField(field)));
      return;
    }
    _applyLoadedField(field);
  }

  void retryGraphLayoutAfterFailure() {
    if (isClosed || state.graphLayoutFailureMessage == null) {
      return;
    }
    _layoutRecoveryAttempted = false;
    emit(state.copyWith(graphLayoutFailureMessage: null));
    _scene.awaitingLayoutOutcome = true;
    _scene.scheduleLayoutRecoveryAfterRebuild = true;
    _reconcileLayout();
  }

  void cancelGraphLayoutFailure() {
    if (isClosed || state.graphLayoutFailureMessage == null) {
      return;
    }
    emit(state.copyWith(graphLayoutFailureMessage: null));
  }

  @visibleForTesting
  void requestConstellationLayoutForTest({
    SceneLayoutAlgorithm? algorithm,
    bool bumpGraphRevision = true,
  }) {
    _scene.ephemeralOwnedLayoutAlgorithm = algorithm;
    _scene.awaitingLayoutOutcome = true;
    _scene.scheduleLayoutRecoveryAfterRebuild = false;
    if (isClosed) {
      return;
    }
    if (bumpGraphRevision) {
      emit(state.copyWith(graphRevision: state.graphRevision + 1));
    }
    runAfterNextFrame(() {
      if (isClosed ||
          _scene.ephemeralOwnedLayoutAlgorithm == null ||
          state.graphLayoutFailureMessage != null) {
        return;
      }
      _scene.awaitingLayoutOutcome = true;
      _scene.requestLayout(
        releaseOnTerminal: _scene.activePresentationReleaseTokens(),
        algorithm: graphSceneLayoutAlgorithm,
      );
    });
  }

  void _onGraphSceneLayoutOutcomeChanged() {
    if (isClosed || _dispatchingLayoutRecovery) {
      return;
    }
    // Test hook: read layout outcome from the package-visible scene handle.
    // ignore: invalid_use_of_visible_for_testing_member
    final outcome = graphController.scene.layoutOutcome;
    if (outcome is GraphLayoutOutcomeRunning) {
      return;
    }
    if (!_scene.awaitingLayoutOutcome) {
      return;
    }
    _scene.awaitingLayoutOutcome = false;
    if (outcome is! GraphLayoutOutcomeSucceeded) {
      if (outcome is! GraphLayoutOutcomeCancelled || !_hasPendingSearchFrame) {
        _pendingFieldCamera = null;
      }
      _pendingOverflowRefit = null;
    }

    if (!kReleaseMode &&
        (outcome is GraphLayoutOutcomeSucceeded ||
            outcome is GraphLayoutOutcomeFailed)) {
      _finishDropReflowSpans();
    }
    if (outcome is GraphLayoutOutcomeSucceeded) {
      _scene.layoutViewportClass.computed = _scene.layoutViewportClass.current;
      // Fitting a compact Field can move overlapping nodes. Wait for the
      // scene notification to finish before changing their positions.
      scheduleMicrotask(() {
        if (isClosed) return;
        _runPendingFieldCamera();
        _runPendingOverflowRefit();
      });
      if (graphController.viewportSize != null) {
        // Frame the accepted layout before its next paint, after the scene has
        // finished notifying its listeners.
        WidgetsBinding.instance.scheduleFrameCallback((_) {
          if (!isClosed && _pendingFieldCamera == null) {
            _runAutomaticFieldFramingIfNeeded();
          }
        });
      }
      if (_footprintMetricsPending) {
        // Scene notifications cannot rebuild topology reentrantly.
        scheduleMicrotask(() {
          if (isClosed ||
              !_footprintMetricsPending ||
              _scene.awaitingLayoutOutcome) {
            return;
          }
          // Let the view reuse this request when it adopts the new algorithm.
          _reconcileLayout(
            deferAutomaticReflow: true,
            immediateHandoff: true,
          );
        });
      }
      _layoutRecoveryAttempted = false;
      if (_forgetPriorHintNodeIds.isNotEmpty) {
        _forgetPriorHintNodeIds = {};
      }
      if (state.graphLayoutFailureMessage != null) {
        emit(state.copyWith(graphLayoutFailureMessage: null));
      }
      return;
    }
    if (outcome is! GraphLayoutOutcomeFailed) {
      return;
    }
    if (state.graphLayoutFailureMessage != null) {
      return;
    }
    final presentation = graphController.renderSnapshot.presentation;
    if (presentation.holds.isNotEmpty || presentation.overrides.isNotEmpty) {
      _scene.ephemeralOwnedLayoutAlgorithm = null;
      return;
    }

    if (_layoutRecoveryAttempted) {
      _scene.layoutHandoffGeneration++;
      _scene.scheduleLayoutRecoveryAfterRebuild = false;
      emit(
        state.copyWith(
          graphLayoutFailureMessage: kConstellationGraphLayoutFailureMessage,
        ),
      );
      return;
    }

    _layoutRecoveryAttempted = true;
    _scene.ephemeralOwnedLayoutAlgorithm = null;
    unawaited(_recoverGraphLayoutFromConfirmedProjection());
  }

  Future<void> _recoverGraphLayoutFromConfirmedProjection() async {
    if (isClosed) {
      return;
    }
    _dispatchingLayoutRecovery = true;
    try {
      await _mergeConfirmedProjection(_anchorCase?.confirmedProjection);
    } finally {
      _dispatchingLayoutRecovery = false;
    }
    if (isClosed) {
      return;
    }
    _scene.scheduleLayoutRecoveryAfterRebuild = true;
    _scene.awaitingLayoutOutcome = true;
    _reconcileLayout();
  }

  Future<void> load() async {
    if (isClosed) return;
    final generation = state.loadGeneration + 1;
    emit(
      state.copyWith(
        status: const StateIsLoading(),
        loadError: null,
        loadGeneration: generation,
      ),
    );
    _case.setMembershipFilters(state.membershipFilters);
    try {
      await _case.requestRefresh(ConstellationRefreshReason.load);
      if (isClosed || generation != state.loadGeneration) return;
      final field = _case.current.field;
      if (field != null && !identical(field, _lastAppliedStoreField)) {
        _applyLoadedField(field);
      } else {
        emit(state.copyWith(status: const StateIsSuccess()));
      }
    } on Object catch (error) {
      if (!isClosed && generation == state.loadGeneration) {
        emit(state.copyWith(status: const StateIsSuccess(), loadError: error));
      }
    }
    _loadTagMagnets();
    final fieldAfterLoad = state.field;
    final needsSharedHiddenCount =
        state.hiddenSharedPlaceholderCount > 0 ||
        (fieldAfterLoad?.foreignPhantoms.isNotEmpty ?? false);
    await Future.wait([
      refreshHiddenByYouCount(),
      if (needsSharedHiddenCount) refreshHiddenSharedPlaceholderCount(),
    ]);
  }

  void _armExpiry(ConstellationField field) {
    final deadlines = {
      for (final post in field.posts)
        if (post.expiresAt != null) post.expiresAt!,
    };
    // Created with the first deadline: a Field with no expiring Post has no
    // use for the clock or its app lifecycle listener.
    final expiry = deadlines.isEmpty
        ? _expiry
        : _expiry ??= PostExpiryClock(
            onTick: _onExpiryTick,
            clock: _case.nowUtc,
          );
    expiry?.setDeadlines(deadlines);
  }

  void _onExpiryTick() {
    if (isClosed || state.field == null) return;
    if (_scene.isFrozen) {
      _expiryTickHeld = true;
      return;
    }
    _recomposeForExpiry();
  }

  /// Moves the time the shown field's holders are judged at, then composes.
  void _recomposeForExpiry() {
    _shownAsOfUtc = _case.nowUtc();
    _recomposeAndLayout();
  }

  void _applyLoadedField(ConstellationField field) {
    _ensureContactNameSubscription();
    final previous = _lastAppliedStoreField;
    final reload = previous == null || previous.loadedAt != field.loadedAt;
    _lastAppliedStoreField = field;
    // A refresh within a visit never overrides a camera the user moved; only
    // an untouched camera re-fits (a new visit resets in [startFieldVisit]).
    if (reload && !_userMovedCameraSinceProgrammaticFrame) {
      _resetFieldAutomaticFramingState();
    }
    _armExpiry(field);
    _shownAsOfUtc = _case.nowUtc();
    if (_magnetsStale) _loadTagMagnets();
    _placementAwaitingStore = false;
    final labelBudget = _currentLabelBudget();
    final loadedField = _adoptStoreField(field);
    final confirmedProjection = loadedField.resolvedAnchorProjection;
    final deferTargets = _shouldDeferPlacementRefresh()
        ? _draggedTargetsForPresentation()
        : const <ConstellationAnchorTarget>{};
    if (deferTargets.isEmpty) _noteDisappearedAnchors(confirmedProjection);
    final presentationField = _fieldForPresentation(
      deferTargets.isEmpty
          ? loadedField
          : loadedField.copyWith(
              anchorProjection: _presentationProjection(
                confirmedProjection,
                deferTargets: deferTargets,
              ),
            ),
    );
    final unchangedLayout = _sameLayoutInputs(
      _lastPresentationField,
      presentationField,
    );
    _lastPresentationField = presentationField;
    final composition = kReleaseMode
        ? _composePresentation(
            viewerId: _viewer.id,
            field: _composerField(presentationField),
            localFilters: state.filters,
            asOfUtc: _case.nowUtc(),
            labelBudget: labelBudget,
            expandedSatelliteAuthorIds: expandedSatelliteAuthorIds,
            selectedRequestWebs: _holderWebs,
            extraKeptPeerIds: _extraKeptPeerIds,
            searchRevealedBeaconIds: _searchRevealedBeaconIds,
            searchRevealedPersonIds: _searchRevealedPersonIds,
          )
        : ConstellationPerf.timeSync(
            'compose',
            () => _composePresentation(
              viewerId: _viewer.id,
              field: _composerField(presentationField),
              localFilters: state.filters,
              asOfUtc: _case.nowUtc(),
              labelBudget: labelBudget,
              expandedSatelliteAuthorIds: expandedSatelliteAuthorIds,
              selectedRequestWebs: _holderWebs,
              extraKeptPeerIds: _extraKeptPeerIds,
              searchRevealedBeaconIds: _searchRevealedBeaconIds,
              searchRevealedPersonIds: _searchRevealedPersonIds,
            ),
          );
    emit(
      state.copyWith(
        status: const StateIsSuccess(),
        loadedAt: loadedField.loadedAt,
        field: loadedField,
        composition: composition,
        paths: composition.paths,
        keptPeerIds: composition.keptPeerIds,
        capped: composition.renderBudgetCapped,
        loadError: null,
        syncPending: _anchorCase?.syncPending ?? false,
      ),
    );
    droppedHolderIds = composition.droppedHolderIds;
    final tree = state.forwardTreeOverlay;
    if (tree != null &&
        previous?.requests.any((r) => r.id == tree.beaconId) == true &&
        requestById(tree.beaconId) == null) {
      exitForwardTreeMode();
      return;
    }
    _reconcileSelection(composition);
    if (state.tagView case final view?) {
      _applyTagView(view.filter, view.others);
    } else if (deferTargets.isEmpty && !unchangedLayout) {
      _reconcileLayout(immediateHandoff: true);
    } else if (deferTargets.isEmpty) {
      _scene.syncLabelDisplayPlan(composition.labelPlan);
      // The acknowledgement can confirm the optimistic layout as-is.
      _finishDropReflowSpans();
    }
  }

  /// [field] with the anchors the anchor case holds as confirmed.
  ConstellationField _adoptStoreField(ConstellationField field) {
    final adopted =
        _anchorCase?.adoptConfirmedProjection(
          field.resolvedAnchorProjection,
        ) ??
        true;
    final confirmedProjection =
        _anchorCase?.confirmedProjection ?? field.resolvedAnchorProjection;
    return adopted
        ? field
        : field.copyWith(anchorProjection: confirmedProjection);
  }

  /// The field with unresolved placement intent laid over its confirmed anchors.
  ConstellationField _desiredField(ConstellationField field) {
    final placement = _placementCase;
    if (placement == null) return field;
    return field.copyWith(
      anchorProjection: desiredAnchorProjection(
        field.resolvedAnchorProjection,
        placement.current,
        now: DateTime.now(),
      ).projection,
    );
  }

  ConstellationField _fieldForPresentation(ConstellationField field) {
    final desired = _desiredField(field);
    if (_searchInjectedRequests.isEmpty && _searchInjectedPosts.isEmpty) {
      return desired;
    }
    return desired.copyWith(
      requests: [...desired.requests, ..._searchInjectedRequests],
      posts: [...desired.posts, ..._searchInjectedPosts],
    );
  }

  /// Whether laying out [next] would give the scene nothing new over [previous].
  bool _sameLayoutInputs(
    ConstellationField? previous,
    ConstellationField next,
  ) {
    if (previous == null || state.composition == null) return false;
    final before = previous.resolvedAnchorProjection;
    final after = next.resolvedAnchorProjection;
    return previous.copyWith(anchorProjection: null) ==
            next.copyWith(anchorProjection: null) &&
        listEquals(before.pinnedPeers, after.pinnedPeers) &&
        listEquals(before.pinnedRequests, after.pinnedRequests) &&
        listEquals(before.supportPeers, after.supportPeers) &&
        listEquals(before.supportEdges, after.supportEdges) &&
        listEquals(
          before.serverFilteredBeaconIds,
          after.serverFilteredBeaconIds,
        ) &&
        before.serverFilteredBeaconCount == after.serverFilteredBeaconCount &&
        before.anchors.length == after.anchors.length &&
        {for (final a in before.anchors) a.target: a.position}.entries.every(
          (entry) => after.anchors.any(
            (a) => a.target == entry.key && a.position == entry.value,
          ),
        );
  }

  /// Unresolved placement intent is composed before the server answers.
  void _onPlacementChanged(PlacementOutboxState _) {
    if (isClosed || state.field == null) return;
    if (_scene.isFrozen) {
      _outboxInputHeld = true;
      return;
    }
    _composeOutboxChange();
  }

  void _composeOutboxChange() {
    final field = state.field;
    if (isClosed || field == null) return;
    // A store publication still queued reads the outbox itself when it lands.
    if (!identical(_case.current.field, _lastAppliedStoreField)) return;
    final presentationField = _fieldForPresentation(field);
    if (_sameLayoutInputs(_lastPresentationField, presentationField)) {
      _finishDropReflowSpans();
      return;
    }
    _lastPresentationField = presentationField;
    _noteDisappearedAnchors(presentationField.resolvedAnchorProjection);
    final composition = _composePresentation(
      viewerId: _viewer.id,
      field: _composerField(presentationField),
      localFilters: state.filters,
      asOfUtc: _case.nowUtc(),
      labelBudget: _currentLabelBudget(),
      expandedSatelliteAuthorIds: expandedSatelliteAuthorIds,
      selectedRequestWebs: _holderWebs,
      extraKeptPeerIds: _extraKeptPeerIds,
      searchRevealedBeaconIds: _searchRevealedBeaconIds,
      searchRevealedPersonIds: _searchRevealedPersonIds,
    );
    emit(
      state.copyWith(
        composition: composition,
        paths: composition.paths,
        keptPeerIds: composition.keptPeerIds,
        capped: composition.renderBudgetCapped,
      ),
    );
    droppedHolderIds = composition.droppedHolderIds;
    _reconcileSelection(composition);
    _reconcileLayout(deferAutomaticReflow: true, immediateHandoff: true);
  }

  String get viewerId => _viewer.id;

  Profile get viewer => _viewer;

  Future<void> onAccountChanged() async {
    if (isClosed) {
      return;
    }
    _tagMagnets.clear();
    _magnetRefreshQueued = false;
    _magnetBasePositions = const {};
    _magnetTagsOf = _noTagViewOwnTags;
    _fieldOwnTagIdsOf = _ownTagIdsOfInjected ?? _noTagViewOwnTags;
    _magnetEpoch++;
    _magnetsStale = _tagMagnetCase != null;
    if (state.isComposing) exitComposing();
    _storeInputHeld = false;
    _outboxInputHeld = false;
    _cancelUnsentPlacement(write: false, force: true);
    _finishDropReflowSpans(abandon: true);
    final generation =
        _anchorCase?.onAccountChanged() ?? state.loadGeneration + 1;
    _anchorLifecycleToken =
        _anchorCase?.activate(viewerAccountId: _viewer.id) ?? generation;
    emit(
      state.copyWith(
        loadGeneration: generation,
        isComposing: false,
        field: null,
        composition: null,
        paths: null,
        placementPhase: ConstellationPlacementPhase.idle,
        activePlacementTarget: null,
        placementFailureMessage: null,
        syncPending: false,
      ),
    );
    _clearClusterPresentations();
  }

  /// Starts dragging [target]. The [group] nodes (the rest of a selection
  /// the grabbed node is part of) move with it as one rigid group and are
  /// written with it on the drop; those that cannot be dragged stay put.
  void beginDragExisting({
    required ConstellationAnchorTarget target,
    Iterable<ConstellationAnchorTarget> group = const [],
    Map<ConstellationAnchorTarget, double> groupWeights = const {},
  }) {
    if (isClosed) {
      return;
    }
    _interaction.beginDragging(target.graphNodeId);
    _beginClusterDragPresentation(
      target,
      group: group,
      groupWeights: groupWeights,
    );
    graphController.setCameraInteractionGated(true);
    emit(
      state.copyWith(
        placementPhase: ConstellationPlacementPhase.draggingExisting,
        activePlacementTarget: target,
        placementFailureMessage: null,
      ),
    );
  }

  /// Starts dragging [target], which has no stored position yet; [group]
  /// as in [beginDragExisting].
  void beginDragNew({
    required ConstellationAnchorTarget target,
    Iterable<ConstellationAnchorTarget> group = const [],
    Map<ConstellationAnchorTarget, double> groupWeights = const {},
  }) {
    if (isClosed) {
      return;
    }
    _interaction.beginDragging(target.graphNodeId);
    _beginClusterDragPresentation(
      target,
      group: group,
      groupWeights: groupWeights,
    );
    graphController.setCameraInteractionGated(true);
    emit(
      state.copyWith(
        placementPhase: ConstellationPlacementPhase.draggingNew,
        activePlacementTarget: target,
        placementFailureMessage: null,
      ),
    );
  }

  /// Drags everyone on the Field who is in the viewer's own tag [tagId],
  /// weighted by how many of the viewer's tags (that still have someone on
  /// the map) each person shares; the tag's magnet moves at full weight when
  /// placed. [peopleOfTag] and [tagsOfPerson] come from `PeopleTagsCase`.
  /// Returns the member the pointer drags (the others follow it), or null
  /// when nobody can be dragged.
  ConstellationAnchorTarget? beginDragTagArea({
    required String tagId,
    required Set<String> Function(String tagId) peopleOfTag,
    required Set<String> Function(String personId) tagsOfPerson,
  }) {
    if (isClosed ||
        state.tagView != null ||
        state.isComposing ||
        _placementCase == null) {
      return null;
    }
    final field = state.field;
    if (field == null) {
      return null;
    }
    final fieldPersonIds = <String>{
      for (final p in field.peers) p.id,
      for (final p in field.resolvedAnchorProjection.pinnedPeers) p.id,
      for (final p in field.phantoms) p.id,
    };
    final candidates = peopleOfTag(
      tagId,
    ).intersection(fieldPersonIds).difference({viewerId}).toList()..sort();
    if (candidates.isEmpty) {
      return null;
    }
    int tagCountWithPeopleOnField(String personId) {
      var n = 0;
      for (final tid in tagsOfPerson(personId)) {
        if (peopleOfTag(tid).any(fieldPersonIds.contains)) {
          n++;
        }
      }
      return n;
    }

    ConstellationAnchorTarget anchorFor(String id) =>
        constellationFieldPersonIdIsPhantom(id)
        ? ConstellationAnchorPhantomTarget(id)
        : ConstellationAnchorTarget.person(id);

    final weights = <ConstellationAnchorTarget, double>{};
    for (final id in candidates) {
      final k = tagCountWithPeopleOnField(id);
      if (k <= 0) {
        continue;
      }
      weights[anchorFor(id)] = 1.0 / k;
    }
    if (weights.isEmpty) {
      return null;
    }
    final memberIds = [
      for (final t in weights.keys)
        if (t.kind == ConstellationAnchorTargetKind.person ||
            t.kind == ConstellationAnchorTargetKind.phantom)
          t.id,
    ]..sort();
    // Grab handle: a person who is only in this tag on the Field moves at full
    // pointer speed; shared members have lower weight (#1021).
    final rep = memberIds.firstWhere(
      (id) => (weights[anchorFor(id)]! - 1.0).abs() < 1e-9,
      orElse: () => memberIds.first,
    );
    final target = anchorFor(rep);
    final group = <ConstellationAnchorTarget>[
      for (final id in memberIds)
        if (id != rep) anchorFor(id),
    ];
    Offset? magnetStart;
    var virtualMembers = const <(Offset, double)>[];
    final magnetAt = _tagMagnets[tagId];
    if (magnetAt != null) {
      magnetStart = magnetAt;
      virtualMembers = [(magnetAt, 1.0)];
    }
    _interaction.beginDragging(target.graphNodeId);
    _interaction.beginClusterDragPresentation(
      target,
      field: state.field,
      composition: state.composition,
      fallbackAnchors: [
        ...?state.composition?.anchorOverlay.anchors,
        ...?state.confirmedProjection?.anchors,
      ],
      group: _draggableGroup(target, group),
      groupWeights: weights,
      parentWeight: weights[target]!,
      virtualMembers: virtualMembers,
      tagAreaMagnetTagId: magnetStart == null ? null : tagId,
      tagAreaMagnetStartScene: magnetStart,
    );
    graphController.setCameraInteractionGated(true);
    emit(
      state.copyWith(
        placementPhase: ConstellationPlacementPhase.draggingExisting,
        activePlacementTarget: target,
        placementFailureMessage: null,
      ),
    );
    return target;
  }

  /// People the composer may address (the verified forward candidates,
  /// except the viewer) and their current scene positions; people the graph
  /// does not show have none. A Field position alone authorises no one.
  /// Throws when the candidates cannot be read. Only the newest read updates
  /// the candidates' names.
  Future<({Map<String, Offset> positions, Set<String> eligible})>
  composerPeople() async {
    final load = ++_composerPeopleLoad;
    final profiles = (await _forwardCase.fetchForwardCandidates(
      context: state.field?.context ?? '',
    )).toList();
    if (load == _composerPeopleLoad) {
      _composerPeople = {
        for (final p in profiles)
          p.id: ConstellationPerson(
            id: p.id,
            displayName: p.displayName,
            handle: p.handle,
            image: p.image,
          ),
      };
    }
    final eligible = {
      for (final p in profiles)
        if (p.id != _viewer.id) p.id,
    };
    final snapshot = graphController.renderSnapshot;
    final positions = <String, Offset>{};
    for (final id in eligible) {
      final point = snapshot.resolvePosition('fp:$id');
      if (point != null) positions[id] = Offset(point.x, point.y);
    }
    return (positions: positions, eligible: eligible);
  }

  String composerPersonName(String id) {
    final fromField = profileForPersonId(id);
    if (fromField != null) {
      final name = fromField.shownName.trim();
      if (name.isNotEmpty) {
        return name;
      }
    }
    final candidate = _composerPeople[id];
    if (candidate != null) {
      final name = profileWithContactOverlay(
        Profile(id: candidate.id, displayName: candidate.displayName ?? ''),
      ).shownName.trim();
      if (name.isNotEmpty) {
        return name;
      }
    }
    return id;
  }

  /// Enters the composing phase: adds the draft node at [draftCentre], widens
  /// the composition to [candidateIds] (all addressable people) and draws a draft
  /// edge to every id in [selectedIds]. Existing nodes keep their positions.
  void enterComposing({
    required Offset draftCentre,
    required Set<String> candidateIds,
    required Set<String> selectedIds,
    required void Function(String personId) onToggle,
  }) {
    if (isClosed || state.field == null) {
      return;
    }
    _showViewerTrustEdges = false;
    _composingCandidateIds = candidateIds;
    _composingSelectedIds = selectedIds;
    _composingDraftCentre = draftCentre;
    _onComposingToggle = onToggle;
    emit(
      state.copyWith(
        isComposing: true,
        placementPhase: state.hasPendingPlacementWrite
            ? state.placementPhase
            : ConstellationPlacementPhase.composing,
        viewMode: ConstellationViewMode.map,
        selectedPersonId: null,
        selectedRequestId: null,
        selectedPhantomId: null,
      ),
    );
    _recomposeAndLayout();
  }

  /// Follows the composer: moves the draft node and redraws the
  /// selection through the interaction layer only — no recomposition, no
  /// layout.
  void followComposer({
    required Offset draftCentre,
    required Set<String> selectedIds,
  }) {
    if (isClosed || !state.isComposing) {
      return;
    }
    _composingDraftCentre = draftCentre;
    _scene.placeDraftNode(draftCentre);
    if (!setEquals(_composingSelectedIds, selectedIds)) {
      _composingSelectedIds = selectedIds;
      _rebuildGraphWithoutLayout();
    }
  }

  /// Leaves the composing phase: removes the draft node and its edges and
  /// restores the regular composition.
  ///
  /// Person drags are temporary, whether the draft was published or cancelled.
  void exitComposing() {
    if (isClosed || !state.isComposing) {
      return;
    }
    if (_composerDragGraphId != null) _cancelComposerDrag();
    final token = graphController.activePresentationTokenForNode(
      const FieldDraftNode().graphNodeId,
    );
    if (token != null) {
      graphController.cancelNodePresentationDrag(token);
    }
    _composerPlacedPersonIds.forEach(
      graphController.clearPresentationForNodeId,
    );
    _composerPlacedPersonIds.clear();
    _composerPersonPositions.clear();
    _composerMovedPersonIds.clear();
    _composingCandidateIds = const {};
    _composingSelectedIds = const {};
    _onComposingToggle = null;
    emit(
      state.copyWith(
        isComposing: false,
        placementPhase: state.hasPendingPlacementWrite
            ? state.placementPhase
            : ConstellationPlacementPhase.idle,
      ),
    );
    _recomposeAndLayout();
  }

  /// Places the draft node, which is not in the anchor set, at a fixed centre.
  void updateDragPresentation({
    required String nodeId,
    required Offset sceneCentre,
  }) {
    if (isClosed) {
      return;
    }
    final target = state.activePlacementTarget;
    if (target == null) {
      return;
    }
    // The held node is named by its domain id (gesture layer) or graph id.
    final dragging = _interaction.draggingNodeId;
    if (dragging == null ||
        (dragging != nodeId &&
            nodeId != constellationGraphNodeIdForTarget(target))) {
      return;
    }
    _interaction.updateDragPresentation(target, sceneCentre);
  }

  Offset clampClusterDragPosition(NodeDetails node, Offset proposed) {
    final composerStart = _composerDragStart;
    if (composerStart != null &&
        tenturaGraphNodeId(node) == _composerDragGraphId) {
      return _clampComposerDrop(composerStart, proposed);
    }
    final base = _interaction.clampClusterDragPosition(
      state.activePlacementTarget,
      node,
      proposed,
    );
    return _clampArrangingToolbarClusterDrag(node, base);
  }

  Offset _clampArrangingToolbarClusterDrag(NodeDetails node, Offset base) {
    final limit = _arrangingDragMaxParentCentreSceneY;
    if (limit == null || _interaction.placementClusterGraphIds.isEmpty) {
      return base;
    }
    final target = state.activePlacementTarget;
    if (target == null) {
      return base;
    }
    final parentGraphId = constellationGraphNodeIdForTarget(target);
    if (tenturaGraphNodeId(node) != parentGraphId) {
      return base;
    }
    final parentStart = _interaction.clusterStartCentres[parentGraphId];
    final limited = _interaction.limitedClusterDelta(parentGraphId, base);
    if (parentStart == null || limited == null) {
      return base;
    }
    final parentCentre = Offset(
      parentStart.dx + limited.x,
      parentStart.dy + limited.y,
    );
    if (parentCentre.dy <= limit) {
      return base;
    }
    final corrected = Offset(parentCentre.dx, limit);
    final correctedDelta = (
      x: corrected.dx - parentStart.dx,
      y: corrected.dy - parentStart.dy,
    );
    return Offset(
      parentStart.dx + correctedDelta.x,
      parentStart.dy + correctedDelta.y,
    );
  }

  Rect? _egoBodyRectScene() {
    final id = 'fp:$viewerId';
    final point = graphController.renderSnapshot.resolvePosition(id);
    final node = graphController.nodePayloadForId(id);
    if (point == null || node is! NodeDetails) {
      return null;
    }
    final s = node.size;
    return Rect.fromCenter(
      center: Offset(point.x, point.y),
      width: s,
      height: s,
    );
  }

  /// After [clampClusterDragPosition], nudges the drop so no dragged cluster
  /// member's centre lies on the viewer's body.
  Offset _clampClusterDropAwayFromEgo({
    required ConstellationAnchorTarget target,
    required Offset sceneCentre,
  }) {
    final ego = _egoBodyRectScene();
    if (ego == null) {
      return sceneCentre;
    }
    final parentGraphId = constellationGraphNodeIdForTarget(target);
    final parentStart = _interaction.clusterStartCentres[parentGraphId];
    if (parentStart == null) {
      return sceneCentre;
    }
    final limited = _interaction.limitedClusterDelta(
      parentGraphId,
      sceneCentre,
    );
    if (limited == null) {
      return sceneCentre;
    }
    bool overlapsEgo(ConstellationPoint lim) {
      for (final graphId in _interaction.placementClusterGraphIds) {
        final start = _interaction.clusterStartCentres[graphId];
        if (start == null) {
          continue;
        }
        final c = _interaction.clusterCentreFor(graphId, parentGraphId, lim);
        if (ego.contains(c)) {
          return true;
        }
      }
      return false;
    }

    if (!overlapsEgo(limited)) {
      return Offset(parentStart.dx + limited.x, parentStart.dy + limited.y);
    }
    var lo = 0.0;
    var hi = 1.0;
    for (var i = 0; i < 30; i++) {
      final mid = (lo + hi) / 2;
      final lim = (
        x: limited.x * mid,
        y: limited.y * mid,
      );
      if (overlapsEgo(lim)) {
        hi = mid;
      } else {
        lo = mid;
      }
    }
    return Offset(
      parentStart.dx + limited.x * lo,
      parentStart.dy + limited.y * lo,
    );
  }

  /// Whether dragging [node] only moves it for the composer session: while
  /// composing, people are arranged by hand and nothing is written.
  bool isComposerDrag(NodeDetails node) =>
      state.isComposing && node is FieldPersonNode && node.id != viewerId;

  /// Whether a composer drag holds a node.
  bool get isComposerDragActive => _composerDragGraphId != null;

  void beginComposerDrag(FieldPersonNode node) {
    if (isClosed || !state.isComposing) {
      return;
    }
    final graphId = node.graphNodeId;
    final point = graphController.renderSnapshot.resolvePosition(graphId);
    _composerDragGraphId = graphId;
    _composerDragStart =
        _composerPersonPositions[graphId] ??
        (point == null ? null : Offset(point.x, point.y));
    _interaction.beginDragging(node.id);
  }

  /// Keeps the person where it was dropped for the rest of the session.
  void endComposerDrag(FieldPersonNode node, Offset sceneCentre) {
    final graphId = node.graphNodeId;
    if (isClosed || _composerDragGraphId != graphId) {
      return;
    }
    final start = _composerDragStart;
    final drop = start == null
        ? sceneCentre
        : _clampComposerDrop(start, sceneCentre);
    _composerDragGraphId = null;
    _composerDragStart = null;
    _interaction.draggingNodeId = null;
    _composerMovedPersonIds.add(graphId);
    _composerPlacedPersonIds.add(graphId);
    _composerPersonPositions[graphId] = drop;
    _scene.updateSingleNodePresentation(graphId, drop);
    graphController.setCameraInteractionGated(false);
    _releaseFreeze();
  }

  /// A lost pointer puts the person back where the drag started.
  void _cancelComposerDrag() {
    final graphId = _composerDragGraphId;
    final start = _composerDragStart;
    _composerDragGraphId = null;
    _composerDragStart = null;
    _interaction.draggingNodeId = null;
    if (graphId != null && start != null) {
      _scene.updateSingleNodePresentation(graphId, start);
    }
    graphController.setCameraInteractionGated(false);
    _releaseFreeze();
  }

  Offset _clampComposerDrop(Offset start, Offset proposed) {
    final limited = constellationLimitClusterDelta(
      parentStart: (x: start.dx, y: start.dy),
      proposedParent: (x: proposed.dx, y: proposed.dy),
      companionStarts: const [],
    );
    return Offset(start.dx + limited.x, start.dy + limited.y);
  }

  void _beginClusterDragPresentation(
    ConstellationAnchorTarget target, {
    Iterable<ConstellationAnchorTarget> group = const [],
    Map<ConstellationAnchorTarget, double> groupWeights = const {},
    List<(Offset sceneStart, double weight)> virtualMembers = const [],
    String? tagAreaMagnetTagId,
    Offset? tagAreaMagnetStartScene,
  }) => _interaction.beginClusterDragPresentation(
    target,
    field: state.field,
    composition: state.composition,
    fallbackAnchors: [
      ...?state.composition?.anchorOverlay.anchors,
      ...?state.confirmedProjection?.anchors,
    ],
    group: state.isComposing ? const [] : _draggableGroup(target, group),
    groupWeights: groupWeights,
    virtualMembers: virtualMembers,
    tagAreaMagnetTagId: tagAreaMagnetTagId,
    tagAreaMagnetStartScene: tagAreaMagnetStartScene,
  );

  /// The [group] nodes that a drag of their own could move: on the graph now,
  /// draggable, and not [grabbed] itself.
  List<ConstellationAnchorTarget> _draggableGroup(
    ConstellationAnchorTarget grabbed,
    Iterable<ConstellationAnchorTarget> group,
  ) => [
    for (final member in group)
      if (member != grabbed)
        if (graphController.nodePayloadForId(
              constellationGraphNodeIdForTarget(member),
            )
            case final NodeDetails node
            when canDragNode(node) && anchorTargetForNode(node) == member)
          member,
  ];

  void _finishDropReflowSpans({bool abandon = false}) {
    if (kReleaseMode) return;
    final spans = _dropReflowSpans;
    if (spans == null) return;
    if (!abandon &&
        (_scene.isFrozen ||
            _scene.awaitingLayoutOutcome ||
            !identical(_case.current.field, _lastAppliedStoreField))) {
      return;
    }
    final outbox = _placementCase?.current;
    spans.removeWhere((span, targets) {
      if (!abandon && outbox != null && !_dropTargetsSettled(outbox, targets)) {
        return false;
      }
      ConstellationPerf.finishSpan(span);
      return true;
    });
    if (spans.isEmpty) _dropReflowSpans = null;
  }

  /// Commits the cluster and returns the number of unplaceable group members.
  Future<int> onExistingNodeDrop({
    required ConstellationAnchorTarget target,
    required Offset sceneCentre,
  }) async {
    if (isClosed || _interaction.suppressLateGestureEnd) return 0;
    if (_isRevokedWhileHeld(target)) {
      // The viewer can no longer see the node, so the drop is not written.
      _cancelUnsentPlacement(write: false, suppressLateGestureEnd: false);
      return 0;
    }
    final draggable = ConstellationPerf.startSpan(
      'constellation.drop→draggable',
    );
    final ack = ConstellationPerf.startSpan('drop→acked');
    final reflow = ConstellationPerf.startSpan('drop→reflowed');
    _holdDropPresentation(target: target, sceneCentre: sceneCentre);
    final parentGraphId = constellationGraphNodeIdForTarget(target);
    final parentStart = _interaction.clusterStartCentres[parentGraphId];
    final parentNode = graphController.nodePayloadForId(parentGraphId);
    // The held node rests at its weighted share of the pointer's travel;
    // the cluster is moved by the pointer's own travel.
    final pointerCentre = _interaction.pointerCentreFor(
      parentGraphId,
      sceneCentre,
    );
    var dropCentre = parentStart == null || parentNode is! NodeDetails
        ? pointerCentre
        : clampClusterDragPosition(parentNode, pointerCentre);
    dropCentre = _clampClusterDropAwayFromEgo(
      target: target,
      sceneCentre: dropCentre,
    );
    final parentDelta = parentStart == null
        ? Offset.zero
        : dropCentre - parentStart;
    final heldCentre = parentStart == null
        ? dropCentre
        : _interaction.clusterCentreFor(parentGraphId, parentGraphId, (
            x: parentDelta.dx,
            y: parentDelta.dy,
          ));
    final position = constellationPointToV1Anchor(
      (x: heldCentre.dx, y: heldCentre.dy),
    );
    final projectionAnchors =
        _anchorCase?.confirmedProjection.anchors ??
        state.confirmedProjection?.anchors ??
        const <ConstellationAnchor>[];
    final remotePinnedBeaconIds = constellationPinnedBeaconIds(
      projectionAnchors,
    );
    final tagMagnetId = _interaction.tagAreaMagnetTagId;
    final tagMagnetStart = _interaction.tagAreaMagnetStartScene;
    Map<String, LPoint>? tagMagnetsBefore;
    Map<String, LPoint>? tagMagnetsAfter;
    if (tagMagnetId != null && tagMagnetStart != null) {
      tagMagnetsBefore = {
        tagMagnetId: (x: tagMagnetStart.dx, y: tagMagnetStart.dy),
      };
      final nextMagnet = tagMagnetStart + parentDelta;
      tagMagnetsAfter = {tagMagnetId: (x: nextMagnet.dx, y: nextMagnet.dy)};
      _putTagMagnet(tagMagnetId, nextMagnet);
    }
    final companions =
        <
          ({
            ConstellationAnchorTarget target,
            ConstellationAnchorPosition position,
          })
        >[];
    var skipped = 0;
    final droppedCompanionGraphIds = <GraphNodeId>[];
    for (final entry in _interaction.placementClusterTargets.entries) {
      if (entry.key == parentGraphId) {
        continue;
      }
      // A group member is written wherever it was, pinned before or not,
      // as a drag of its own would; a person's Request only when pinned.
      final isGroupMember = _interaction.groupMemberGraphIds.contains(
        entry.key,
      );
      if (isGroupMember
          ? _isRevokedWhileHeld(entry.value)
          : !remotePinnedBeaconIds.contains(entry.value.id)) {
        droppedCompanionGraphIds.add(entry.key);
        continue;
      }
      final start = _interaction.clusterStartCentres[entry.key];
      if (start == null) {
        continue;
      }
      final centre = _interaction.clusterCentreFor(
        entry.key,
        parentGraphId,
        (x: parentDelta.dx, y: parentDelta.dy),
      );
      // A member that started outside the stored-position envelope and could
      // not get back in is not written (it would fail the whole batch); it
      // returns to where it was.
      if (isGroupMember &&
          !constellationPointWithinEnvelope((x: centre.dx, y: centre.dy))) {
        skipped++;
        droppedCompanionGraphIds.add(entry.key);
        continue;
      }
      final companionTarget = entry.value;
      companions.add((
        target: companionTarget,
        position: constellationPointToV1Anchor((x: centre.dx, y: centre.dy)),
      ));
    }
    for (final graphId in droppedCompanionGraphIds) {
      graphController.clearPresentationForNodeId(graphId);
      _interaction.removeFromCluster(graphId);
    }
    _interaction.placementClusterGraphIds.add(parentGraphId);
    _interaction.placementClusterTargets.putIfAbsent(
      parentGraphId,
      () => target,
    );
    // Keep holds of an earlier drop whose write has not settled yet.
    _scene.addPlacementHandoffGraphIds(_interaction.placementClusterGraphIds);
    _interaction.draggingNodeId = null;
    // The pointer drag has ended; the outbox owns the write from here, so
    // dragging re-enables at once.
    graphController.setCameraInteractionGated(false);
    emit(
      state.copyWith(
        placementPhase: ConstellationPlacementPhase.idle,
        activePlacementTarget: target,
      ),
    );
    ConstellationPerf.finishSpan(draggable);
    _submitUpsert(
      ackSpan: ack,
      reflowSpan: reflow,
      target: target,
      position: position,
      companions: companions,
      tagMagnetsBefore: tagMagnetsBefore,
      tagMagnetsAfter: tagMagnetsAfter,
      persistTagMagnet: tagMagnetId != null && tagMagnetStart != null
          ? (tagId: tagMagnetId, previous: tagMagnetStart)
          : null,
    );
    // The placement is with the outbox first; the release then composes it
    // together with whatever was held during the drag.
    if (_releaseFreeze() && _placementCase != null) {
      _placementAwaitingStore = true;
    }
    return skipped;
  }

  /// Check the current Field, not the frozen scene: a local hide or explicit
  /// reload can remove a member without a deferred store publication.
  bool _isRevokedWhileHeld(ConstellationAnchorTarget target) {
    final field = _case.current.field;
    if (field == null) return false;
    final projection = field.resolvedAnchorProjection;
    return switch (target.kind) {
      ConstellationAnchorTargetKind.person =>
        state.hiddenPersonIds.contains(target.id) ||
            (!field.peers.any((p) => p.id == target.id) &&
                !projection.pinnedPeers.any((p) => p.id == target.id)),
      ConstellationAnchorTargetKind.beacon =>
        !field.requests.any((r) => r.id == target.id) &&
            !field.posts.any((p) => p.id == target.id) &&
            !projection.pinnedRequests.any((r) => r.id == target.id),
      ConstellationAnchorTargetKind.phantom => !projection.anchors.any(
        (anchor) => anchor.target == target,
      ),
    };
  }

  /// Leaves the freeze and applies the inputs held during it in one compose
  /// and layout; returns whether there were any.
  bool _releaseFreeze() {
    _scene.releaseFreeze();
    if (_mutualTrustRedrawPending) {
      scheduleMicrotask(_drainMutualTrustRedraw);
    }
    final storeHeld = _storeInputHeld;
    final outboxHeld = _outboxInputHeld;
    _storeInputHeld = false;
    _outboxInputHeld = false;
    final expiryHeld = _expiryTickHeld;
    _expiryTickHeld = false;
    if (isClosed) return false;
    final field = _case.current.field;
    if (storeHeld &&
        field != null &&
        !identical(field, _lastAppliedStoreField)) {
      _applyLoadedField(field);
    } else if (outboxHeld || storeHeld) {
      _composeOutboxChange();
    } else if (expiryHeld) {
      _recomposeForExpiry();
    } else {
      return false;
    }
    _labelBudgetRecomposePending = false;
    return true;
  }

  Future<void> onNewNodeDrop({
    required ConstellationAnchorTarget target,
    required Offset sceneCentre,
  }) async {
    await onExistingNodeDrop(target: target, sceneCentre: sceneCentre);
  }

  void _holdDropPresentation({
    required ConstellationAnchorTarget target,
    required Offset sceneCentre,
  }) {
    final parentGraphId = constellationGraphNodeIdForTarget(target);
    if (graphController.nodePayloadForId(parentGraphId) == null) {
      return;
    }
    if (_interaction.placementClusterGraphIds.isEmpty) {
      _scene.updateSingleNodePresentation(parentGraphId, sceneCentre);
      return;
    }
    final node = graphController.nodePayloadForId(parentGraphId)!;
    var dropCentre = clampClusterDragPosition(
      node,
      _interaction.pointerCentreFor(parentGraphId, sceneCentre),
    );
    dropCentre = _clampClusterDropAwayFromEgo(
      target: target,
      sceneCentre: dropCentre,
    );
    final limited = _interaction.limitedClusterDelta(
      parentGraphId,
      dropCentre,
    );
    if (limited == null) {
      return;
    }
    final updates = <GraphPresentationToken, Offset>{};
    for (final graphId in _interaction.placementClusterGraphIds) {
      final start = _interaction.clusterStartCentres[graphId];
      if (start == null) {
        continue;
      }
      final centre = _interaction.clusterCentreFor(
        graphId,
        parentGraphId,
        limited,
      );
      final token = graphController.activePresentationTokenForNode(graphId);
      if (token != null) {
        updates[token] = centre;
      } else {
        graphController.beginNodePresentationDragForId(graphId, centre);
      }
    }
    if (updates.isNotEmpty) {
      graphController.updateNodePresentationDrags(updates);
    }
  }

  Future<void> pinFromText({required ConstellationAnchorTarget target}) async {
    if (isClosed) {
      return;
    }
    final composition = state.composition;
    if (composition == null) {
      return;
    }
    final layoutInput = layoutInputFromComposition(
      viewerId: _viewer.id,
      composition: composition,
      labelPlan: composition.labelPlan,
      nodeSizes: const {},
      spacing: 16,
      priorHints: _layoutPriorHints,
      footprints: layoutFootprints,
    );
    final position = computeConstellationPinPosition(
      target: target,
      layoutInput: layoutInput,
    );
    if (position == null) {
      return;
    }
    emit(
      state.copyWith(
        activePlacementTarget: target,
      ),
    );
    _submitUpsert(target: target, position: position);
  }

  Future<void> unpinAnchor({required ConstellationAnchorTarget target}) async {
    if (isClosed || _placementCase == null) {
      return;
    }
    _writeCount++;
    _placementCase.unpin(target);
  }

  /// Unpins the pinned ones of [targets] as one batch and one undo step;
  /// false when none of them was pinned.
  bool unpinAnchors(Iterable<ConstellationAnchorTarget> targets) {
    final pinned = targets.where(isAnchored).toList();
    if (isClosed || _placementCase == null || pinned.isEmpty) return false;
    _writeCount++;
    _placementCase.unpinAll(pinned);
    return true;
  }

  /// Fires whenever a placement write changes state; empty without a case.
  Stream<PlacementOutboxState> get placementChanges =>
      _placementCase?.changes ?? const Stream.empty();

  /// One event per overdue placement acknowledgement; empty without a case.
  Stream<LazyWriteNotice> get lazyWriteNotices =>
      _placementCase?.lazyWriteNotices ?? const Stream.empty();

  /// Nodes whose placement write the user should be told about.
  ({Map<ConstellationAnchorTarget, PlacementCue> cues, Duration? nextChange})
  get placementCues =>
      _placementCase?.cues ??
      (
        cues: const <ConstellationAnchorTarget, PlacementCue>{},
        nextChange: null,
      );

  void retryPlacement(ConstellationAnchorTarget target) {
    if (!isClosed) _placementCase?.retry(target);
  }

  void discardPlacement(ConstellationAnchorTarget target) {
    if (!isClosed) _placementCase?.discard(target);
  }

  void cancelPlacement({bool suppressLateGestureEnd = true}) {
    if (isClosed) {
      return;
    }
    _cancelUnsentPlacement(
      write: false,
      suppressLateGestureEnd: suppressLateGestureEnd,
    );
  }

  void onRouteLeave() => cancelPlacement();

  void onPointerCancelDuringDrag() {
    if (isClosed || _interaction.draggingNodeId == null) {
      return;
    }
    if (_composerDragGraphId != null) {
      _cancelComposerDrag();
      return;
    }
    _cancelUnsentPlacement(write: false);
  }

  /// The browser tab or app as the store sees it. Null means the engine has
  /// reported nothing yet, which counts as visible.
  void onAppLifecycle(AppLifecycleState? state) =>
      _case.setVisible(switch (state) {
        null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
        AppLifecycleState.hidden ||
        AppLifecycleState.paused ||
        AppLifecycleState.detached => false,
      });

  /// A hidden tab loses its pointer: a drag in progress ends as a cancel.
  void onTabHidden() => onPointerCancelDuringDrag();

  /// Hands the placement to the outbox; the store publishes its settlement.
  void _submitUpsert({
    required ConstellationAnchorTarget target,
    required ConstellationAnchorPosition position,
    TimelineTask? ackSpan,
    TimelineTask? reflowSpan,
    bool saveManualHistory = true,
    bool rollbackOnRejection = false,
    String? preparedOpId,
    List<
          ({
            ConstellationAnchorTarget target,
            ConstellationAnchorPosition position,
          })
        >
        companions =
        const [],
    Map<String, LPoint>? tagMagnetsBefore,
    Map<String, LPoint>? tagMagnetsAfter,
    ({String tagId, Offset previous})? persistTagMagnet,
  }) {
    if (_placementCase == null) {
      ConstellationPerf.finishSpan(ackSpan);
      ConstellationPerf.finishSpan(reflowSpan);
      return;
    }
    _writeCount++;
    _placementAwaitingStore = true;
    final hasMagnets =
        saveManualHistory &&
        tagMagnetsBefore != null &&
        tagMagnetsAfter != null;
    _placementCase.place(
      parent: target,
      position: position,
      companions: companions,
      saveManualHistory: saveManualHistory,
      rollbackOnRejection: rollbackOnRejection,
      preparedOpId: preparedOpId,
      tagMagnetsBefore: hasMagnets ? tagMagnetsBefore : null,
      tagMagnetsAfter: hasMagnets ? tagMagnetsAfter : null,
    );
    final persist = persistTagMagnet;
    if (persist != null) {
      final after = _tagMagnets[persist.tagId];
      if (after != null) {
        unawaited(_saveTagMagnet(persist.tagId, after, persist.previous));
      }
    }
    if (!kReleaseMode) {
      final targets = {
        target,
        for (final companion in companions) companion.target,
      };
      _finishAckSpanOnSettlement(ackSpan, targets);
      if (reflowSpan != null && !state.isComposing) {
        (_dropReflowSpans ??= {})[reflowSpan] = targets;
      } else {
        ConstellationPerf.finishSpan(reflowSpan);
      }
    }
    if (isClosed) {
      return;
    }
    emit(
      state.copyWith(
        placementPhase: ConstellationPlacementPhase.idle,
        activePlacementTarget: null,
        placementFailureMessage: null,
      ),
    );
  }

  /// Ends the drop-to-ack span once the outbox has settled these targets.
  void _finishAckSpanOnSettlement(
    TimelineTask? ackSpan,
    Set<ConstellationAnchorTarget> targets,
  ) {
    if (ackSpan == null) {
      return;
    }
    unawaited(
      _placementCase!.changes
          .firstWhere((outbox) => _dropTargetsSettled(outbox, targets))
          .then<void>(
            (_) => ConstellationPerf.finishSpan(ackSpan),
            onError: (Object _) => ConstellationPerf.finishSpan(ackSpan),
          ),
    );
  }

  bool _dropTargetsSettled(
    PlacementOutboxState outbox,
    Set<ConstellationAnchorTarget> targets,
  ) => targets.every((target) {
    final slots = outbox.targets[target];
    final pending = slots?.latestPending;
    return slots?.inFlight == null &&
        (pending == null || pending.status == PlacementSlotStatus.rejected);
  });

  void _noteDisappearedAnchors(ConstellationAnchorProjection? incoming) {
    final previousAnchors =
        state.composition?.anchorOverlay.anchors ??
        state.confirmedProjection?.anchors ??
        const <ConstellationAnchor>[];
    if (previousAnchors.isEmpty) {
      return;
    }
    final incomingIds = {
      for (final anchor in incoming?.anchors ?? const <ConstellationAnchor>[])
        anchor.target.id,
    };
    final forgotten = <String>{
      for (final anchor in previousAnchors)
        if (!incomingIds.contains(anchor.target.id)) anchor.target.id,
    };
    if (forgotten.isEmpty) {
      return;
    }
    _forgetPriorHintNodeIds = {..._forgetPriorHintNodeIds, ...forgotten};
  }

  bool _shouldDeferPlacementRefresh() {
    final target = state.activePlacementTarget;
    if (target == null) {
      return false;
    }
    return state.hasPendingPlacementWrite;
  }

  Set<ConstellationAnchorTarget> _draggedTargetsForPresentation() {
    if (_interaction.placementClusterTargets.isNotEmpty) {
      return _interaction.placementClusterTargets.values.toSet();
    }
    final active = state.activePlacementTarget;
    if (active != null) {
      return {active};
    }
    return const {};
  }

  ConstellationAnchorProjection _presentationProjection(
    ConstellationAnchorProjection incoming, {
    Set<ConstellationAnchorTarget> deferTargets = const {},
  }) {
    if (deferTargets.isEmpty) {
      return incoming;
    }
    final baseline = state.field?.resolvedAnchorProjection;
    if (baseline == null) {
      return incoming;
    }
    final baselineByTarget = {
      for (final anchor in baseline.anchors) anchor.target: anchor,
    };
    final anchors = [
      for (final anchor in incoming.anchors)
        if (deferTargets.contains(anchor.target))
          baselineByTarget[anchor.target] ?? anchor
        else
          anchor,
    ];
    return ConstellationAnchorProjection(
      revision: incoming.revision,
      anchors: anchors,
      pinnedPeers: incoming.pinnedPeers,
      pinnedRequests: incoming.pinnedRequests,
      supportPeers: incoming.supportPeers,
      supportEdges: incoming.supportEdges,
      serverFilteredBeaconIds: incoming.serverFilteredBeaconIds,
      serverFilteredBeaconCount: incoming.serverFilteredBeaconCount,
    );
  }

  Future<void> _mergeConfirmedProjection(
    ConstellationAnchorProjection? projection, {
    Set<ConstellationAnchorTarget> deferTargets = const {},
  }) async {
    final confirmed = projection ?? _anchorCase?.confirmedProjection;
    final field = state.field;
    if (confirmed == null || field == null) {
      return;
    }
    if (deferTargets.isEmpty) {
      _noteDisappearedAnchors(confirmed);
    }
    final presentation = _presentationProjection(
      confirmed,
      deferTargets: deferTargets,
    );
    final mergedField = field.copyWith(anchorProjection: presentation);
    final presentationField = _fieldForPresentation(mergedField);
    final composition = kReleaseMode
        ? _composePresentation(
            viewerId: _viewer.id,
            field: _composerField(presentationField),
            localFilters: state.filters,
            asOfUtc: _case.nowUtc(),
            labelBudget: _currentLabelBudget(),
            expandedSatelliteAuthorIds: expandedSatelliteAuthorIds,
            selectedRequestWebs: _holderWebs,
            extraKeptPeerIds: _extraKeptPeerIds,
            searchRevealedBeaconIds: _searchRevealedBeaconIds,
            searchRevealedPersonIds: _searchRevealedPersonIds,
          )
        : ConstellationPerf.timeSync(
            'compose',
            () => _composePresentation(
              viewerId: _viewer.id,
              field: _composerField(presentationField),
              localFilters: state.filters,
              asOfUtc: _case.nowUtc(),
              labelBudget: _currentLabelBudget(),
              expandedSatelliteAuthorIds: expandedSatelliteAuthorIds,
              selectedRequestWebs: _holderWebs,
              extraKeptPeerIds: _extraKeptPeerIds,
              searchRevealedBeaconIds: _searchRevealedBeaconIds,
              searchRevealedPersonIds: _searchRevealedPersonIds,
            ),
          );
    emit(
      state.copyWith(
        field: mergedField,
        composition: composition,
        paths: composition.paths,
        keptPeerIds: composition.keptPeerIds,
        capped: composition.renderBudgetCapped,
      ),
    );
    droppedHolderIds = composition.droppedHolderIds;
    _reconcileSelection(composition);
    _labelBudgetRecomposePending = false;
  }

  void _reconcileSelection(ConstellationComposedPresentation composition) {
    final selectedPersonId = state.selectedPersonId;
    final selectedRequestId = state.selectedRequestId;
    final clearPerson =
        selectedPersonId != null &&
        !composition.eligiblePersonIds.contains(selectedPersonId);
    final clearRequest =
        selectedRequestId != null &&
        selectedRequestId != _searchPickBeaconId &&
        !_searchRevealedBeaconIds.contains(selectedRequestId) &&
        !composition.eligibleRequestIds.contains(selectedRequestId);
    final selectedPhantomId = state.selectedPhantomId;
    final clearPhantom =
        selectedPhantomId != null &&
        !(shownField?.mapPlaceholders.any(
              (phantom) => phantom.id == selectedPhantomId,
            ) ??
            false);
    if (!clearPerson && !clearRequest && !clearPhantom) {
      return;
    }
    emit(
      state.copyWith(
        selectedPersonId: clearPerson ? null : selectedPersonId,
        selectedRequestId: clearRequest ? null : selectedRequestId,
        selectedPhantomId: clearPhantom ? null : selectedPhantomId,
      ),
    );
  }

  void _cancelUnsentPlacement({
    required bool write,
    bool suppressLateGestureEnd = true,
    bool force = false,
  }) {
    if (!force && _placementAwaitingStore && !state.hasPendingPlacementWrite) {
      return;
    }
    if (suppressLateGestureEnd) {
      _interaction.suppressLateGestureEnd = true;
    }
    final target = state.activePlacementTarget;
    if (target != null) {
      _clearDragPresentation(target.graphNodeId);
    } else {
      _clearClusterPresentations();
    }
    graphController.setCameraInteractionGated(false);
    final wasFrozen = _scene.isFrozen;
    emit(
      state.copyWith(
        placementPhase: ConstellationPlacementPhase.idle,
        activePlacementTarget: null,
        placementFailureMessage: null,
      ),
    );
    if (_releaseFreeze() || write) return;
    if (_labelBudgetRecomposePending) {
      _labelBudgetRecomposePending = false;
      _recomposeAndLayout();
    } else if (!wasFrozen || state.isComposing) {
      // A composer drag has no layout run to wait for, but its nodes are
      // placed again by the rebuild.
      _reconcileLayout();
    }
  }

  void _clearDragPresentation(String nodeId) {
    if (_interaction.placementClusterGraphIds.isNotEmpty) {
      _clearClusterPresentations();
      return;
    }
    final target = state.activePlacementTarget;
    final graphId = target != null && target.graphNodeId == nodeId
        ? constellationGraphNodeIdForTarget(target)
        : constellationGraphNodeIdForDomain(nodeId);
    graphController.clearPresentationForNodeId(graphId);
    _interaction.draggingNodeId = null;
    _scene.clearPlacementHandoffGraphIds();
  }

  void _clearClusterPresentations() {
    _interaction
      ..clearClusterPresentations()
      ..draggingNodeId = null;
  }

  void selectRequest(String? requestId) {
    if (isClosed) {
      return;
    }
    if (requestId == null || requestId != _searchPickBeaconId) {
      _clearSearchPickSession();
    }
    final previousId = state.selectedRequestId;
    final previousMemberId = _selectedRequestMemberId;
    if (requestId != null) {
      _showViewerTrustEdges = false;
      _selectedRequestMemberId = null;
    }
    emit(
      state.copyWith(
        selectedRequestId: requestId,
        selectedPersonId: requestId != null ? null : state.selectedPersonId,
        selectedPhantomId: requestId != null ? null : state.selectedPhantomId,
      ),
    );
    if (requestId != null && requestById(requestId)?.isPlaceholder != true) {
      unawaited(_fetchRequestWebs(requestId));
    }
    if (previousMemberId != _selectedRequestMemberId ||
        _selectionAddsMembers(previousId) ||
        _selectionAddsMembers(requestId)) {
      _recomposeAndLayout();
    } else {
      _scene.rebuild(_rebuildGraphWithoutLayout);
    }
  }

  /// Whether selecting [beaconId] brings its members onto the field.
  bool _selectionAddsMembers(String? beaconId) =>
      beaconId != null &&
      (_requestWebsById.containsKey(beaconId) || _isPostId(beaconId));

  bool _isPostId(String beaconId) => isPostId(beaconId);

  /// Members of the selected Request or Post; only these become field holders,
  /// so a Post with many recipients shows them only while it is selected.
  List<ConstellationMemberWeb> get _selectedRequestWebs {
    final selectedId = state.selectedRequestId;
    if (selectedId == null || requestById(selectedId)?.isPlaceholder == true) {
      return const [];
    }
    return memberWebsForBeacon(selectedId);
  }

  /// Member webs for a Request or Post preview (Field payload and Request cache).
  List<ConstellationMemberWeb> memberWebsForBeacon(String beaconId) {
    if (_isPostId(beaconId)) {
      return [
        for (final web
            in state.field?.memberWebs ?? const <ConstellationMemberWeb>[])
          if (web.beaconId == beaconId) web,
      ];
    }
    final cached = _requestWebsById[beaconId];
    if (cached != null) {
      return cached;
    }
    return [
      for (final web
          in state.field?.memberWebs ?? const <ConstellationMemberWeb>[])
        if (web.beaconId == beaconId) web,
    ];
  }

  /// [_selectedRequestWebs] plus the people whose Requests or Posts a
  /// show/hide switch hides while their degree stays shown (#645): composed
  /// as holders, so hiding content never takes a shown person off the field.
  /// Composition reads only `personId` from these.
  List<ConstellationMemberWeb> get _holderWebs {
    final field = state.field;
    if (field == null || state.isComposing || !hasHiddenLayers) {
      return _selectedRequestWebs;
    }
    _shownField(field);
    final hiddenHolders = _shownMemo.hiddenItemHolderIds;
    if (hiddenHolders.isEmpty) return _selectedRequestWebs;
    return [
      ..._selectedRequestWebs,
      for (final id in hiddenHolders)
        ConstellationMemberWeb(
          beaconId: '',
          personId: id,
          state: ConstellationMemberWebState.inside,
        ),
    ];
  }

  Future<void> _fetchRequestWebs(String requestId) async {
    final case_ = _memberWebsCase;
    if (case_ == null ||
        isPostId(requestId) ||
        _requestWebsById.containsKey(requestId) ||
        !_requestWebsInFlight.add(requestId)) {
      return;
    }
    try {
      final webs = await case_.fetch(requestId);
      if (isClosed) {
        return;
      }
      _requestWebsById[requestId] = webs;
      if (state.selectedRequestId == requestId) {
        _recomposeAndLayout();
      }
    } on Object catch (e, st) {
      addError(e, st);
    } finally {
      _requestWebsInFlight.remove(requestId);
    }
  }

  /// Asks who the selected person trusts both ways, unless the answer held
  /// for them was read for the field's current trust edges. Once those
  /// change (a refresh, a patch to the viewer's own trust) the held answer is
  /// still drawn until the new one replaces it. An answer redraws the field only
  /// while that person is still the selected one, so a late answer for
  /// someone deselected (or replaced) changes nothing on screen.
  void _ensureMutualTrust() {
    final personId = _selectedPeerId;
    final field = state.field;
    final case_ = _mutualTrustCase;
    if (case_ == null ||
        personId == null ||
        field == null ||
        state.isComposing) {
      return;
    }
    final generation = _trustGeneration;
    if (_mutualTrustById[personId]?.generation == generation ||
        !_mutualTrustInFlight.add(personId)) {
      return;
    }
    unawaited(_fetchMutualTrust(case_, personId, generation));
  }

  Future<void> _fetchMutualTrust(
    ConstellationMutualTrustCase case_,
    String personId,
    int generation,
  ) async {
    try {
      final ids = await case_.fetch(personId);
      if (isClosed) {
        return;
      }
      _mutualTrustById[personId] = (
        generation: generation,
        ids: Set.unmodifiable(ids),
      );
    } on Object catch (e, st) {
      if (isClosed) {
        return;
      }
      // Keep what was known; ask again only once the trust edges change.
      _mutualTrustById[personId] = (
        generation: generation,
        ids: _mutualTrustById[personId]?.ids ?? const {},
      );
      addError(e, st);
      return;
    } finally {
      _mutualTrustInFlight.remove(personId);
    }
    if (state.selectedPersonId == personId) {
      // An answer for older trust edges asks again at once.
      _ensureMutualTrust();
      _mutualTrustRedrawPending = true;
      _drainMutualTrustRedraw();
    }
  }

  /// Asks the server for the selected person's chain when the field shows
  /// none, once per person. An answer for someone deselected is only kept; the
  /// scene is redrawn only while that person is still the selected one.
  void _ensureServerTrustChain() {
    final personId = _trustChainFocusPersonId;
    final case_ = _trustChainCase;
    if (case_ == null ||
        personId == null ||
        _serverTrustChains.containsKey(personId) ||
        _localTrustChain is! ConstellationTrustChainNone ||
        !_serverTrustChainInFlight.add(personId)) {
      return;
    }
    unawaited(_fetchServerTrustChain(case_, personId));
  }

  Future<void> _fetchServerTrustChain(
    ConstellationTrustChainCase case_,
    String personId,
  ) async {
    try {
      final chain = await case_.fetch(personId);
      if (isClosed) {
        return;
      }
      _serverTrustChains[personId] = List.unmodifiable(
        chain.length >= 2 &&
                chain.first.id == _viewer.id &&
                chain.last.id == personId
            ? chain
            : const <ConstellationTrustChainPerson>[],
      );
    } on Object catch (e, st) {
      if (isClosed) {
        return;
      }
      // Keep what the field shows; never ask again for this person.
      _serverTrustChains[personId] = const [];
      addError(e, st);
      return;
    } finally {
      _serverTrustChainInFlight.remove(personId);
    }
    if (_trustChainFocusPersonId == personId &&
        _serverTrustChains[personId]!.isNotEmpty) {
      _mutualTrustRedrawPending = true;
      _drainMutualTrustRedraw();
    }
  }

  /// Draws an answer that arrived after its selection was drawn. Adding
  /// edges changes the scene topology, which would cancel a layout in flight
  /// or stop its transition, so the redraw waits for the scene to settle
  /// (and for a drag to end); [_onGraphControllerChanged] and
  /// [_releaseFreeze] retry it.
  void _drainMutualTrustRedraw() {
    if (!_mutualTrustRedrawPending ||
        isClosed ||
        _scene.isFrozen ||
        graphController.isLayoutSettling) {
      return;
    }
    _mutualTrustRedrawPending = false;
    _scene.rebuild(_rebuildGraphWithoutLayout);
  }

  void _onGraphControllerChanged() {
    // A Field camera queued before the viewport had a size runs once it has
    // one (the viewport can be laid out several frames after entry).
    if (_pendingFieldCamera != null && !_shouldDeferProgrammaticFieldCamera()) {
      runAfterNextFrame(() {
        if (!isClosed) _runPendingFieldCamera();
      });
    }
    if (_mutualTrustRedrawPending) {
      // Never change the topology from inside the controller's notification.
      scheduleMicrotask(_drainMutualTrustRedraw);
    }
  }

  /// Who the selected person trusts both ways (explicit trust marks only):
  /// what the field's own edges show at once, plus what the server answered
  /// for them. Empty with nobody selected, or while composing.
  Set<String> get selectedMutualTrustIds {
    final personId = state.selectedPersonId;
    final field = state.field;
    if (personId == null || field == null || state.isComposing) {
      return const {};
    }
    final local = constellationFieldMutualTrustIds(
      field: field,
      personId: personId,
    );
    final fetched = _mutualTrustById[personId]?.ids;
    if (fetched == null || fetched.isEmpty) {
      return local;
    }
    final memo = _mutualTrustMemo;
    if (memo != null &&
        identical(memo.local, local) &&
        identical(memo.fetched, fetched)) {
      return memo.ids;
    }
    final ids = Set<String>.unmodifiable({...local, ...fetched});
    _mutualTrustMemo = (local: local, fetched: fetched, ids: ids);
    return ids;
  }

  void setViewMode(ConstellationViewMode viewMode) {
    if (isClosed || state.viewMode == viewMode) {
      return;
    }
    _cancelUnsentPlacement(write: false);
    // A node sheet belongs to the graph, not to the dashboard underneath.
    // Search can still open a fresh preview directly on Overview.
    if (viewMode == ConstellationViewMode.overview && state.hasContextPanel) {
      clearInspection();
    }
    // Overview reads the shared Field snapshot, so restore the default
    // membership before loading it rather than inheriting the map's scope.
    final membershipFilters = viewMode == ConstellationViewMode.overview
        ? ConstellationFieldMembershipFilters.defaults
        : state.membershipFilters;
    final membershipChanged = membershipFilters != state.membershipFilters;
    emit(
      state.copyWith(viewMode: viewMode, membershipFilters: membershipFilters),
    );
    if (membershipChanged) {
      unawaited(load());
    }
    // A visit that started in Overview is framed on its first switch to map.
    if (viewMode == ConstellationViewMode.map) {
      _scheduleAutomaticFieldFraming();
    }
  }

  /// Programmatic field framing entry point (FCP §F). With [floor] the
  /// camera stays at or above it and frames toward the viewer; without it
  /// every node is framed (fit-all).
  void frameField({required EdgeInsets insets, double? floor}) {
    if (isClosed || state.placementPhase != ConstellationPlacementPhase.idle) {
      return;
    }
    if (_shouldDeferProgrammaticFieldCamera()) {
      _pendingFieldCamera = (
        insets: insets,
        frameFloor: floor,
        centerOnEgo: false,
        centerOnBeaconId: null,
      );
      return;
    }
    _runFieldFrame(insets: insets, floor: floor);
  }

  void fitWholeField({required EdgeInsets insets}) {
    frameField(insets: insets);
  }

  bool _shouldDeferProgrammaticFieldCamera() =>
      !graphController.canLayout ||
      graphController.isRelayoutInFlight ||
      (graphController.viewportSize?.isEmpty ?? true);

  void _runFieldFrame({required EdgeInsets insets, double? floor}) {
    if (floor == null) {
      final sizes = _readTagMagnetControlSizes?.call() ?? const {};
      final fittedTags = <String, Offset>{};
      final fixedControls = <({Offset centre, Size size})>[];
      for (final MapEntry(key: id, value: centre) in _tagMagnets.entries) {
        if (sizes[id] case final size?) {
          fittedTags[id] = centre;
          fixedControls.add((centre: centre, size: size));
        }
      }
      _scene.fitWholeField(
        insets,
        fixedControls: fixedControls,
      );
      _recordProgrammaticFieldCamera(fittedTags: fittedTags);
    } else {
      _scene.fitNodes(insets, minScale: floor, focus: 'fp:${_viewer.id}');
      _recordProgrammaticFieldCamera();
    }
  }

  /// [fittedTags] is set, possibly empty, only for a fit-all.
  void _recordProgrammaticFieldCamera({Map<String, Offset>? fittedTags}) {
    _fieldInitialFrameCompleted = true;
    _cameraHeldByLayoutRestore = false;
    _userInputRevisionAtLastProgrammaticFrame =
        graphController.userCameraInputRevision.value;
    _fieldPeerIdsAtLastProgrammaticFrame = _fieldPeerIdsExceptViewer();
    _lastFieldFit.value = fittedTags != null
        ? (
            cameraRevision: graphController.cameraRevision.value,
            scale: graphController.cameraScale,
            translation: graphController.sceneToViewportLocal(Offset.zero),
            viewport: graphController.viewportSize,
            fittedTags: fittedTags,
          )
        : null;
    _fieldFitAwaitsLayout = false;
  }

  /// The last fit-all is still the camera, and the viewport has changed size
  /// or late Field data re-seated people since.
  bool get _fieldFitOutdated {
    final fit = _lastFieldFit.value;
    return fit != null &&
        graphController.cameraRevision.value == fit.cameraRevision &&
        !_userMovedCameraSinceProgrammaticFrame &&
        (_fieldFitAwaitsLayout ||
            (!_fieldOverlayVisible &&
                graphController.viewportSize != fit.viewport));
  }

  Set<String> _fieldPeerIdsExceptViewer() {
    final field = state.field;
    if (field == null) {
      return const {};
    }
    return {
      for (final peer in field.peers)
        if (peer.id != _viewer.id) peer.id,
    };
  }

  /// A layout restore leaves the camera to the viewer, as a camera move does,
  /// so the reloads it causes never re-fit it.
  bool _cameraHeldByLayoutRestore = false;

  bool get _userMovedCameraSinceProgrammaticFrame {
    if (_cameraHeldByLayoutRestore) return true;
    final atFrame = _userInputRevisionAtLastProgrammaticFrame;
    return atFrame != null &&
        graphController.userCameraInputRevision.value != atFrame;
  }

  void _resetFieldAutomaticFramingState() {
    _fieldInitialFrameCompleted = false;
    _cameraHeldByLayoutRestore = false;
    _userInputRevisionAtLastProgrammaticFrame = null;
    _fieldPeerIdsAtLastProgrammaticFrame = null;
    _lastFieldFit.value = null;
  }

  void _scheduleAutomaticFieldFraming() {
    if (state.viewMode != ConstellationViewMode.map) {
      return;
    }
    if (state.tagView != null ||
        state.isComposing ||
        state.forwardTreeOverlay != null) {
      return;
    }
    runAfterNextFrame(() {
      if (isClosed ||
          state.placementPhase != ConstellationPlacementPhase.idle) {
        return;
      }
      _runAutomaticFieldFramingIfNeeded();
    });
  }

  void _runAutomaticFieldFramingIfNeeded() {
    // Hidden, the graph still reports the crushed map size. A compact fit
    // then re-separates nodes for that size and the seats stay after return.
    if (!_screenVisible) return;
    if (_keepRestoredFieldCamera) {
      final previous = _fieldPeerIdsAtLastProgrammaticFrame;
      if (previous == null ||
          _fieldPeerIdsExceptViewer().difference(previous).isEmpty) {
        return;
      }
      _keepRestoredFieldCamera = false;
    }
    // The preview bar temporarily shrinks the viewport. A compact fit also
    // moves nodes, so keep the original frame until the bar is gone.
    if (state.rearrangePreview != null) return;
    if (state.field == null ||
        state.viewMode != ConstellationViewMode.map ||
        state.placementPhase != ConstellationPlacementPhase.idle) {
      return;
    }
    // Re-checked here: the forward tree or a tag view may have opened between
    // scheduling and this frame, and each frames its own camera.
    if (state.tagView != null ||
        state.isComposing ||
        state.forwardTreeOverlay != null) {
      return;
    }
    if (_fieldCameraViewportSnapshot == EdgeInsets.zero) {
      runAfterNextFrame(() {
        if (!isClosed &&
            _fieldCameraViewportSnapshot != EdgeInsets.zero &&
            state.placementPhase == ConstellationPlacementPhase.idle) {
          _runAutomaticFieldFramingIfNeeded();
        }
      });
      return;
    }
    final insets = _fieldCameraViewportSnapshot;
    if (!_fieldInitialFrameCompleted) {
      fitWholeField(insets: insets);
      return;
    }
    if (_fieldFitOutdated) {
      fitWholeField(insets: insets);
      return;
    }
    final previous = _fieldPeerIdsAtLastProgrammaticFrame;
    if (previous == null) {
      return;
    }
    final currentPeers = _fieldPeerIdsExceptViewer();
    if (currentPeers.difference(previous).isEmpty) {
      return;
    }
    if (_userMovedCameraSinceProgrammaticFrame) {
      return;
    }
    fitWholeField(insets: insets);
  }

  /// Whether the camera has been framed on the Field; before that its scale
  /// says nothing about what the viewer will see.
  bool get hasFramedField => _fieldInitialFrameCompleted;

  @visibleForTesting
  bool get fieldInitialFrameCompletedForTest => hasFramedField;

  @visibleForTesting
  int get fieldPeerCountAtLastProgrammaticFrameForTest =>
      _fieldPeerIdsAtLastProgrammaticFrame?.length ?? 0;

  void _runPendingFieldCamera() {
    final pending = _pendingFieldCamera;
    if (pending == null ||
        state.placementPhase != ConstellationPlacementPhase.idle) {
      return;
    }
    _pendingFieldCamera = null;
    if (_shouldDeferProgrammaticFieldCamera()) {
      _pendingFieldCamera = pending;
      return;
    }
    if (pending.centerOnBeaconId case final beaconId?) {
      if (_scene.centreOnBeacon(beaconId, pending.insets)) {
        _recordProgrammaticFieldCamera();
        return;
      }
      _pendingFieldCamera = pending;
      return;
    }
    if (pending.centerOnEgo) {
      _scene.centreOnEgo(_viewer.id, pending.insets);
      _recordProgrammaticFieldCamera();
      return;
    }
    _runFieldFrame(insets: pending.insets, floor: pending.frameFloor);
  }

  /// Latest queued fit-all, centre-on-me, or centre-on-beacon while layout
  /// cannot run (FCP §F.1).
  ({
    EdgeInsets insets,
    double? frameFloor,
    bool centerOnEgo,
    String? centerOnBeaconId,
  })?
  _pendingFieldCamera;

  // A search pick owns its camera request through any replacement layout,
  // such as the recompose when the selected Request's members arrive.
  bool get _hasPendingSearchFrame =>
      _searchPickBeaconId != null &&
      _pendingFieldCamera?.centerOnBeaconId == _searchPickBeaconId;

  @visibleForTesting
  bool get fieldCameraPendingForTest => _pendingFieldCamera != null;

  /// Selects [beaconId] (a Request or a Post) and centres the camera on its
  /// node when it is on the field. A beacon not on the field gets the usual
  /// «not available» notice from the selection listener.
  void focusBeacon(String beaconId, {required EdgeInsets insets}) {
    if (isClosed) {
      return;
    }
    selectRequest(beaconId);
    frameFieldBeacon(beaconId, insets: insets);
  }

  /// Centres the camera without changing the selection or its layout.
  void frameFieldBeacon(String beaconId, {required EdgeInsets insets}) {
    if (isClosed || state.placementPhase != ConstellationPlacementPhase.idle) {
      return;
    }
    if (!_shouldDeferProgrammaticFieldCamera() &&
        _scene.centreOnBeacon(beaconId, insets)) {
      // The targeted camera is this visit's frame; the automatic fit-all of a
      // new visit («Show on Field» from another tab) must not replace it.
      _pendingFieldCamera = null;
      _recordProgrammaticFieldCamera();
      return;
    }
    _pendingFieldCamera = (
      insets: insets,
      frameFloor: null,
      centerOnEgo: false,
      centerOnBeaconId: beaconId,
    );
    if (!_shouldDeferProgrammaticFieldCamera()) {
      runAfterNextFrame(() {
        if (!isClosed) {
          _runPendingFieldCamera();
        }
      });
    }
  }

  /// The camera pan (no zoom) that keeps [node] clear of [insets], e.g.
  /// beside the preview sheet or person panel (#458); null when no pan is
  /// needed. The caller animates it through [panCameraTo].
  ///
  /// Null while the Field is hidden: another tab lays it out at a different
  /// height, and panning for that height would lose the viewer's camera.
  ({Offset from, Offset to})? revealPanFor(
    NodeDetails node, {
    required EdgeInsets insets,
    bool centreVertically = false,
  }) {
    if (isClosed ||
        !_screenVisible ||
        state.placementPhase != ConstellationPlacementPhase.idle) {
      return null;
    }
    return _scene.revealPan(
      tenturaGraphNodeId(node),
      insets,
      centreVertically: centreVertically,
    );
  }

  /// Nearest Field node to reveal after settle-back (#1054) when the safe
  /// viewport is empty; null when settle-back must not run.
  NodeDetails? fieldSettleBackRevealTarget({required EdgeInsets insets}) {
    if (isClosed || state.viewMode != ConstellationViewMode.map) {
      return null;
    }
    // A selected item owns the framing. Do not pan to an unrelated nearest
    // node when a programmatic camera move returns to its preview.
    if (state.isComposing ||
        state.forwardTreeOverlay != null ||
        (state.hasContextPanel && !_userMovedCameraSinceProgrammaticFrame)) {
      return null;
    }
    if (state.placementPhase != ConstellationPlacementPhase.idle) {
      return null;
    }
    if (!graphController.canLayout) {
      return null;
    }
    if (_scene.anyFieldNodeBodyIntersectsSafeRect(insets)) {
      return null;
    }
    final graphId = _scene.nearestFieldNodeGraphIdToSafeRectCenter(insets);
    if (graphId == null) {
      return null;
    }
    return graphController.renderSnapshot.topology.nodesById[graphId]?.payload;
  }

  @visibleForTesting
  bool fieldAnyNodeBodyInSafeRectForTest({required EdgeInsets insets}) =>
      _scene.anyFieldNodeBodyIntersectsSafeRect(insets);

  void compensateViewportHeightDelta(double viewportDeltaY) {
    if (isClosed) {
      return;
    }
    _scene.compensateViewportHeightDelta(viewportDeltaY);
  }

  /// Centres the viewport on [sceneCentre] at the current zoom.
  void panCameraTo(Offset sceneCentre) {
    if (isClosed) {
      return;
    }
    _scene.panCameraTo(sceneCentre);
  }

  void centerOnEgo({required EdgeInsets insets}) {
    if (isClosed || state.placementPhase != ConstellationPlacementPhase.idle) {
      return;
    }
    if (_shouldDeferProgrammaticFieldCamera()) {
      _pendingFieldCamera = (
        insets: insets,
        frameFloor: null,
        centerOnEgo: true,
        centerOnBeaconId: null,
      );
      return;
    }
    _scene.centreOnEgo(_viewer.id, insets);
    _recordProgrammaticFieldCamera();
  }

  void updateLabelBudgetContext({
    required Size viewport,
    required double textScaleFactor,
  }) {
    assert(
      textScaleFactor > 0 && textScaleFactor <= 4,
      'textScaleFactor is a dimensionless ratio, not a font size',
    );
    if (isClosed || viewport.isEmpty || !viewport.isFinite) {
      return;
    }
    // A keyboard or sheet temporarily reduces the usable height, not the
    // Field's density tier. Keep the existing satellites and their layout.
    if (_fieldOverlayVisible) return;
    _labelBudgetViewport = viewport;
    _labelBudgetTextScale = textScaleFactor;
    final next = constellationLabelBudget(
      viewport: viewport.lSize,
      textScaleFactor: textScaleFactor,
    );
    if (next == _appliedLabelBudget || state.field == null) {
      return;
    }
    if (state.hasPendingPlacementWrite || _interaction.draggingNodeId != null) {
      _labelBudgetRecomposePending = true;
      return;
    }
    // A density tier change can replace grouped satellites after the first
    // viewport fit. Refit the accepted layout if we still own the camera.
    final fit = _lastFieldFit.value;
    if (fit != null &&
        fit.cameraRevision == graphController.cameraRevision.value &&
        fit.viewport == graphController.viewportSize) {
      _fieldFitAwaitsLayout = true;
    }
    _recomposeAndLayout();
  }

  void updateFootprintMetrics(ConstellationFootprintMetrics metrics) {
    if (isClosed || _footprintMetrics == metrics) {
      return;
    }
    _footprintMetrics = metrics;
    if (_scene.ephemeralOwnedLayoutAlgorithm != null ||
        _dispatchingLayoutRecovery) {
      return;
    }
    if (_scene.awaitingLayoutOutcome) {
      _footprintMetricsPending = true;
      return;
    }
    _reconcileLayout(deferAutomaticReflow: true);
  }

  @visibleForTesting
  ConstellationFootprintMetrics? get footprintMetricsForTest =>
      _footprintMetrics;

  ConstellationLabelBudget _currentLabelBudget() {
    final budget = constellationLabelBudget(
      viewport: _labelBudgetViewport.lSize,
      textScaleFactor: _labelBudgetTextScale,
    );
    _appliedLabelBudget = budget;
    return budget;
  }

  bool get hasActiveFilters =>
      state.filterLocation != LocationFilter.any ||
      state.filterTiming is! TimingFilterAny ||
      state.filterActivityRecency is! ActivityRecencyFilterAny ||
      !state.filterIncludeUnspecified ||
      state.membershipFilters.showClosed ||
      state.membershipFilters.participatedOnly;

  bool get canClearFilters => hasActiveFilters;

  ConstellationPoint newPersonPositionNear(ConstellationPoint preferred) {
    final anchors =
        state.composition?.anchorOverlay.anchors ??
        state.confirmedProjection?.anchors ??
        const <ConstellationAnchor>[];
    final metrics = _footprintMetrics;
    const body = kConstellationDragPersonBodySize;
    return constellationFindFreePin(
      preferred: preferred,
      bodySize: body,
      footprint: metrics == null
          ? null
          : constellationNodeFootprint(
              kind: ConstellationFootprintKind.person,
              bodySize: body.width,
              hasAuthorChip: false,
              metrics: metrics,
            ),
      occupiedPositions: [
        for (final node in graphController.nodes)
          if (node is FieldPersonNode || node is FieldPhantomNode)
            if (graphController.getPositionOrNullForId(node.graphNodeId)
                case final point?)
              (x: point.dx, y: point.dy),
        for (final anchor in anchors)
          if (anchor.target.kind != ConstellationAnchorTargetKind.beacon)
            constellationV1AnchorToPoint(anchor.position),
      ],
    );
  }

  int get hiddenPinnedBeaconCount {
    final composition = state.composition;
    final projection = state.confirmedProjection;
    if (composition == null || projection == null) {
      return 0;
    }
    return {
      ...projection.serverFilteredBeaconIds,
      ...composition.locallyFilteredPinnedBeaconIds,
    }.length;
  }

  bool isAnchored(ConstellationAnchorTarget target) {
    final anchors =
        state.composition?.anchorOverlay.anchors ??
        state.confirmedProjection?.anchors ??
        const <ConstellationAnchor>[];
    if (anchors.any((anchor) => anchor.target == target)) return true;
    // The people-only composing scene strips Request anchors from the
    // composition, but a pinned Request stays pinned (and unpinnable).
    return state.isComposing &&
        target.kind == ConstellationAnchorTargetKind.beacon &&
        (state.confirmedProjection?.anchors ?? const <ConstellationAnchor>[])
            .any((anchor) => anchor.target == target);
  }

  final _tidyOffsets = ConstellationTidyOffsetLayer();
  final _tidyPriors = <String, ScenePoint>{};
  // History (even before a snapshot is selected), sector and rearrangement
  // share one layer above Arrange. Only the current owner can finish it.
  bool Function()? sectorActive;
  bool _layoutHistoryOpen = false;

  bool get canStartLayoutPreview =>
      !isClosed &&
      !_layoutHistoryOpen &&
      !_rearrangePreviewInFlight &&
      state.rearrangePreview == null &&
      sectorActive?.call() != true;

  bool beginLayoutHistory() {
    if (!canStartLayoutPreview) return false;
    return _layoutHistoryOpen = true;
  }

  SceneLayoutAlgorithm? _layoutPreviewAlgorithm;
  ConstellationFixedLayout? _restoredLayout;
  Map<String, ScenePoint>? _positionsBeforeLayoutPreview;

  SceneLayoutAlgorithm _withTidyOffsets(SceneLayoutAlgorithm base) {
    final pinned = {
      for (final a
          in state.composition?.anchorOverlay.anchors ??
              <ConstellationAnchor>[])
        a.target.id,
    };
    _tidyOffsets.clear(pinned);
    if (_tidyOffsets.isEmpty || state.tagView != null) return base;
    return ConstellationOffsetLayout(
      base,
      {
        for (final e in _tidyOffsets.offsets.entries)
          'fp:${e.key}': ScenePoint(x: e.value.x, y: e.value.y),
      },
      {
        for (final id in _tidyOffsets.offsets.keys)
          'fp:$id': ?_tidyPriors['fp:$id'],
      },
    );
  }

  void _clearArrangementPriors() {
    _tidyOffsets.clearAll();
    _tidyPriors.clear();
    _layoutPriorHints = null;
    _scene.ephemeralOwnedLayoutAlgorithm = null;
    _forgetPriorHintNodeIds = {
      for (final node in graphController.nodes)
        tenturaLayoutDomainId(tenturaGraphNodeId(node)),
    };
  }

  Future<bool> _saveBulkHistory(String reason) async {
    final placement = _placementCase;
    if (placement == null) return false;
    if (!placement.recordAutomaticHistory) return true;
    try {
      final id = await placement.history.saveSnapshotBeforeBulkAction(reason);
      return id != null && !isClosed;
    } on Object catch (error, stackTrace) {
      if (!isClosed) addError(error, stackTrace);
      return false;
    }
  }

  Future<List<ConstellationLayoutSnapshot>> listLayoutSnapshots() =>
      _placementCase?.listLayoutSnapshots() ?? Future.value(const []);

  /// See [ConstellationPlacementCase.saveFavourite]; null when there is
  /// nothing to report.
  Future<FavouriteSaveOutcome?> saveFavouriteLayout({
    String expectedId = '',
  }) async {
    try {
      return await _placementCase?.saveFavourite(expectedId: expectedId);
    } on Object catch (error, stackTrace) {
      if (!isClosed) addError(error, stackTrace);
      return const FavouriteSaveFailed();
    }
  }

  Future<bool> restoreFavouriteLayout() async {
    final favourite = (await listLayoutSnapshots())
        .where((s) => s.kind == 0)
        .firstOrNull;
    return favourite != null && await restoreLayout(favourite);
  }

  /// Previews use a separate layout algorithm; neither the store nor the
  /// confirmed anchor projection is changed.
  void previewLayout(ConstellationLayoutSnapshot snapshot) {
    final field = state.field;
    if (isClosed || field == null) return;
    _rememberPositionsBeforeLayoutPreview();
    final old = field.resolvedAnchorProjection;
    final projection = ConstellationAnchorProjection(
      revision: old.revision,
      anchors: [
        for (final e in snapshot.anchors.entries)
          ConstellationAnchor(
            target: e.key,
            position: e.value,
            revision: old.revision,
            placedAt: snapshot.createdAt,
          ),
      ],
      pinnedPeers: old.pinnedPeers,
      pinnedRequests: old.pinnedRequests,
      supportPeers: old.supportPeers,
      supportEdges: old.supportEdges,
      serverFilteredBeaconIds: old.serverFilteredBeaconIds,
      serverFilteredBeaconCount: old.serverFilteredBeaconCount,
    );
    final composed = _composePresentation(
      viewerId: viewerId,
      field: field.copyWith(anchorProjection: projection),
      localFilters: state.filters,
      asOfUtc: _case.nowUtc(),
      labelBudget: _currentLabelBudget(),
      expandedSatelliteAuthorIds: expandedSatelliteAuthorIds,
      selectedRequestWebs: _holderWebs,
      extraKeptPeerIds: _extraKeptPeerIds,
      searchRevealedBeaconIds: _searchRevealedBeaconIds,
      searchRevealedPersonIds: _searchRevealedPersonIds,
    );
    emit(
      state.copyWith(
        composition: composed,
        paths: composed.paths,
        keptPeerIds: composed.keptPeerIds,
        capped: composed.renderBudgetCapped,
      ),
    );
    droppedHolderIds = composed.droppedHolderIds;
    _reconcileSelection(composed);
    _tidyOffsets.clearAll();
    _tidyPriors.clear();
    _layoutPriorHints = null;
    final input = layoutInputFromComposition(
      viewerId: viewerId,
      composition: composed,
      labelPlan: composed.labelPlan,
      nodeSizes: const {},
      spacing: 16,
      footprints: layoutFootprints,
    );
    _layoutPreviewAlgorithm = ConstellationSceneLayoutAlgorithm(
      egoId: viewerId,
      paths: composed.paths,
      keptPeerIds: composed.keptPeerIds,
      maxHops: input.maxHops,
      visibleRequestsByAuthor: input.satelliteRequestIdsByAuthor,
      egoOwnRequestIds: input.egoOwnRequestIds,
      pinnedPersonIds: {
        for (final target in snapshot.anchors.keys)
          if (target.kind == ConstellationAnchorTargetKind.person) target.id,
      },
      pinnedRequestIds: {
        for (final target in snapshot.anchors.keys)
          if (target.kind == ConstellationAnchorTargetKind.beacon) target.id,
      },
      supportPersonIds: input.supportPersonIds,
      anchorByNodeId: input.anchorByNodeId,
      footprints: input.footprints,
      forgetPriorHintNodeIds: {
        for (final node in graphController.nodes)
          tenturaLayoutDomainId(tenturaGraphNodeId(node)),
      },
    );
    _reconcileLayout(immediateHandoff: true);
  }

  void _rememberPositionsBeforeLayoutPreview() {
    _positionsBeforeLayoutPreview ??= {
      for (final id in graphController.renderSnapshot.topology.nodesById.keys)
        id: ?graphController.renderSnapshot.resolvePosition(id),
    };
  }

  /// Puts every node back where it stood before a layout preview began.
  void _restorePositionsBeforeLayoutPreview(
    Map<String, ScenePoint> positions,
  ) {
    // Give GraphView the same instance until the next real layout request.
    // Otherwise rebuilding without the preview restarts the automatic layout.
    final restored = _restoredLayout = ConstellationFixedLayout(positions);
    _scene.requestLayout(
      releaseOnTerminal: _scene.activePresentationReleaseTokens(),
      algorithm: restored,
    );
  }

  void cancelLayoutPreview() {
    _layoutHistoryOpen = false;
    final positions = _positionsBeforeLayoutPreview;
    _layoutPreviewAlgorithm = null;
    _positionsBeforeLayoutPreview = null;
    if (isClosed || positions == null) return;
    final field = state.field;
    if (field != null) {
      final presentationField = _fieldForPresentation(field);
      _lastPresentationField = presentationField;
      final composition = _composePresentation(
        viewerId: viewerId,
        field: _composerField(presentationField),
        localFilters: state.filters,
        asOfUtc: _case.nowUtc(),
        labelBudget: _currentLabelBudget(),
        expandedSatelliteAuthorIds: expandedSatelliteAuthorIds,
        selectedRequestWebs: _holderWebs,
        extraKeptPeerIds: _extraKeptPeerIds,
        searchRevealedBeaconIds: _searchRevealedBeaconIds,
        searchRevealedPersonIds: _searchRevealedPersonIds,
      );
      emit(
        state.copyWith(
          composition: composition,
          paths: composition.paths,
          keptPeerIds: composition.keptPeerIds,
          capped: composition.renderBudgetCapped,
        ),
      );
      droppedHolderIds = composition.droppedHolderIds;
      _reconcileSelection(composition);
    }
    _restorePositionsBeforeLayoutPreview(positions);
  }

  Future<bool> restoreLayout(ConstellationLayoutSnapshot snapshot) async {
    final placement = _placementCase;
    if (placement == null) return false;
    final restored = await placement.restoreLayoutSnapshot(snapshot.id);
    if (!restored || isClosed) return false;
    _positionsBeforeLayoutPreview = null;
    _layoutPreviewAlgorithm = null;
    _clearArrangementPriors();
    // A restore moves anchors only; the camera stays where the viewer has it.
    _cameraHeldByLayoutRestore = true;
    await _case.requestRefresh(ConstellationRefreshReason.catchUp);
    if (isClosed) return false;
    _reconcileLayout(immediateHandoff: true);
    return true;
  }

  Future<int> tidyUp({Set<String>? selection}) async {
    final placement = _placementCase;
    if (placement == null || !await _saveBulkHistory('rebuild')) return 0;
    final snap = graphController.renderSnapshot;
    final ego = snap.resolvePosition('fp:$viewerId');
    if (ego == null) return 0;
    final nodes = [
      for (final e in snap.topology.nodesById.entries)
        if (graphController.nodePayloadForId(e.key)
            case final FieldPersonNode node)
          if (snap.resolvePosition(e.key) case final p?)
            (
              id: node.id,
              position: (x: p.x, y: p.y),
              radius: node.size / 2,
              labelSize: (w: e.value.size.width, h: e.value.size.height),
              pinned:
                  node.id == viewerId ||
                  isAnchored(ConstellationAnchorTarget.person(node.id)),
            ),
    ];
    for (final n in nodes) {
      _tidyPriors.putIfAbsent(
        'fp:${n.id}',
        () => ScenePoint(x: n.position.x, y: n.position.y),
      );
    }
    final result = ConstellationTidyAction(
      layer: _tidyOffsets,
      history: placement.history,
    ).tidy(ego: (x: ego.x, y: ego.y), nodes: nodes, selection: selection);
    if (result == null) return 0;
    _reconcileLayout(immediateHandoff: true);
    return result.movedCount;
  }

  bool gather(Set<ConstellationAnchorTarget> targets) {
    final positioned = {
      for (final t in targets)
        t: ?graphController.getPositionOrNullForId(
          constellationGraphNodeIdForTarget(t),
        ),
    };
    if (positioned.length < 2) return false;
    final spacing =
        graphController.renderSnapshot.topology.nodesById.values.fold<double>(
          0,
          (v, n) => math.max(v, n.size.width),
        ) +
        16;
    final byKey = {for (final t in positioned.keys) t.mapKey: t};
    final gathered = arrangeConstellationGather(
      members: [
        for (final MapEntry(key: target, value: at) in positioned.entries)
          (id: target.mapKey, position: at.lPoint),
      ],
      spacing: spacing,
    );
    return placeArrangement({
      for (final MapEntry(key: id, value: point) in gathered.entries)
        byKey[id]!: point.offset,
    });
  }

  /// Re-lays out the nodes the user has not placed as a fresh plan, with no
  /// session inertia to stay close to. Anchored nodes keep their stored
  /// positions (the anchors, not prior hints, fix them); nothing is written.
  Future<void> rearrangeFreeNodes() async {
    if (isClosed || state.composition == null) return;
    if (!await _saveBulkHistory('rebuild')) return;
    _clearArrangementPriors();
    _forgetPriorHintNodeIds = {
      for (final node in graphController.nodes)
        tenturaLayoutDomainId(tenturaGraphNodeId(node)),
    };
    _reconcileLayout(immediateHandoff: true);
  }

  /// «Rearrange everyone, including pinned»: works out a full re-layout that
  /// ignores pins, shows it on the Field and says how many people it would
  /// move. Nothing is written until [applyRearrangePreview], which lands
  /// everyone where the preview showed them; [cancelRearrangePreview] puts
  /// the Field back as it was.
  void previewRearrangeAll() {
    final composition = state.composition;
    if (!canStartLayoutPreview ||
        composition == null ||
        state.isComposing ||
        state.placementPhase != ConstellationPlacementPhase.idle) {
      return;
    }
    _rearrangePreviewToken++;
    final token = _rearrangePreviewToken;
    _scene.rearrangePreviewScheduler?.cancel();
    _rearrangePreviewInFlight = true;
    emit(state.copyWith(rearrangePreview: null));
    final snapshot = graphController.renderSnapshot;
    final rearrangeOwnTagPeopleByTagId = kPeopleTagsEnabled
        ? rearrangeOwnTagPeopleFromComposition(
            viewerId: _viewer.id,
            composition: composition,
            ownTagIdsOf: (id) => {
              ..._fieldOwnTagIdsOf(id),
              ..._magnetTagsOf(id),
            },
          )
        : const <String, Set<String>>{};
    final rearrangeTagMagnetsByTagId =
        kPeopleTagsEnabled && _tagMagnets.isNotEmpty
        ? {
            for (final MapEntry(:key, :value) in _tagMagnets.entries)
              key: (x: value.dx, y: value.dy),
          }
        : const <String, ConstellationPoint>{};
    final input = layoutInputFromComposition(
      viewerId: _viewer.id,
      composition: composition,
      labelPlan: composition.labelPlan,
      nodeSizes: {
        for (final MapEntry(:key, :value)
            in snapshot.topology.nodesById.entries)
          tenturaLayoutDomainId(key): (
            width: value.size.width,
            height: value.size.height,
          ),
      },
      spacing: 16,
      footprints: layoutFootprints,
      rearrangeOwnTagPeopleByTagId: rearrangeOwnTagPeopleByTagId,
      rearrangeTagMagnetsByTagId: rearrangeTagMagnetsByTagId,
    );
    final job = ConstellationRearrangeAllLayoutJob(input)..start();

    void publishPreview() {
      if (token != _rearrangePreviewToken) {
        return;
      }
      if (isClosed) {
        _rearrangePreviewInFlight = false;
        return;
      }
      _rearrangePreviewInFlight = false;
      final rearranged = job.completeOutcome();
      var moving = 0;
      for (final id in {
        ...input.automaticKeptPeerIds,
        ...input.pinnedPersonIds,
        ...input.supportPersonIds,
      }) {
        final from = snapshot.resolvePosition(
          constellationGraphNodeIdForTarget(
            ConstellationAnchorTarget.person(id),
          ),
        );
        final to = rearranged.layout.positions[id];
        if (id != _viewer.id &&
            from != null &&
            to != null &&
            math.sqrt(
                  math.pow(to.x - from.x, 2) + math.pow(to.y - from.y, 2),
                ) >
                0.5) {
          moving++;
        }
      }
      // The Field shows the planned arrangement while the preview is open;
      // a node the plan does not place stays where it is.
      _rememberPositionsBeforeLayoutPreview();
      _layoutPreviewAlgorithm = ConstellationFixedLayout({
        for (final id in snapshot.topology.nodesById.keys)
          id: ?switch (rearranged.layout.positions[tenturaLayoutDomainId(id)]) {
            final point? => ScenePoint(x: point.x, y: point.y),
            null => snapshot.resolvePosition(id),
          },
      });
      _reconcileLayout(immediateHandoff: true);
      emit(
        state.copyWith(
          rearrangePreview: ConstellationRearrangePreview(
            movingCount: moving,
            pinnedWrites: {
              for (final anchor in composition.anchorOverlay.anchors)
                if (rearranged.pinned[anchor.target.id] case final point?)
                  anchor.target: constellationPointToV1Anchor(point),
              for (final MapEntry(:key, :value) in rearranged.pinned.entries)
                if (!input.anchorByNodeId.containsKey(key))
                  ConstellationAnchorTarget.person(key):
                      constellationPointToV1Anchor(value),
            },
          ),
        ),
      );
    }

    bool stepSlice(int units) => job.step(units);

    final sched = _scene.rearrangePreviewScheduler;
    if (sched == null) {
      while (!job.step(1000000)) {}
      publishPreview();
      return;
    }
    sched.start(step: stepSlice, onComplete: publishPreview);
  }

  /// Stops showing the previewed arrangement; with [restore] every node goes
  /// back where it stood before the preview.
  void _endRearrangeLayoutPreview({required bool restore}) {
    final positions = _positionsBeforeLayoutPreview;
    _layoutPreviewAlgorithm = null;
    _positionsBeforeLayoutPreview = null;
    if (restore && positions != null) {
      _restorePositionsBeforeLayoutPreview(positions);
    }
  }

  bool cancelRearrangePreview() {
    if (isClosed ||
        (state.rearrangePreview == null && !_rearrangePreviewInFlight)) {
      return false;
    }
    _rearrangePreviewToken++;
    _rearrangePreviewInFlight = false;
    _scene.rearrangePreviewScheduler?.cancel();
    _endRearrangeLayoutPreview(restore: true);
    if (state.rearrangePreview != null) {
      emit(state.copyWith(rearrangePreview: null));
    }
    return true;
  }

  /// Applies the previewed arrangement: saves the layout it replaces as a
  /// history snapshot, writes every pinned node's new place as one batch (one
  /// entry [undoArrangement] takes back) and lays the unpinned people out
  /// afresh. False when nothing was applied.
  Future<bool> applyRearrangePreview() async {
    final preview = state.rearrangePreview;
    final placement = _placementCase;
    if (isClosed || preview == null || placement == null) {
      return false;
    }
    if (_rearrangePreviewInFlight) {
      return false;
    }
    emit(state.copyWith(rearrangePreview: null));
    final writes = [
      for (final MapEntry(key: target, value: position)
          in preview.pinnedWrites.entries)
        (target: target, position: position),
    ];

    _writeCount++;
    try {
      final id = await placement.history.saveSnapshotBeforeBulkAction(
        'rebuild',
      );
      if (id == null) return false;
    } on Object catch (error, stackTrace) {
      if (!isClosed) {
        _endRearrangeLayoutPreview(restore: true);
        addError(error, stackTrace);
      }
      return false;
    }
    if (isClosed) return false;
    // The pins land everyone where the preview showed them; the Field lays
    // itself out from those pins again.
    _endRearrangeLayoutPreview(restore: false);
    _clearArrangementPriors();
    if (writes.isEmpty) {
      _reconcileLayout(immediateHandoff: true);
    } else {
      _submitUpsert(
        target: writes.first.target,
        position: writes.first.position,
        companions: writes.sublist(1),
        saveManualHistory: false,
        rollbackOnRejection: true,
      );
    }
    // Everyone has a new place, so the old camera may frame empty canvas:
    // show the whole rearranged Field once its layout lands.
    fitWholeField(insets: _fieldCameraViewportSnapshot);
    return true;
  }

  /// «Сбросить позиции» (#251): removes every user-placed position of the
  /// account, hidden and off-screen ones included; the moved nodes return to
  /// the automatic layout here and, through the anchor hint, on the account's
  /// other devices. False when the reset could not be confirmed.
  /// With [saveHistory] the server saves the cleared layout, so the reset is
  /// one entry [undoArrangement] takes back.
  Future<bool> resetAllPositions({bool saveHistory = false}) async {
    final placement = _placementCase;
    if (isClosed || placement == null) {
      return false;
    }
    _writeCount++;
    try {
      if (saveHistory) await placement.flushPendingPlacements();
      _clearArrangementPriors();
      await placement.resetAll(saveHistory: saveHistory);
      return true;
    } on Object catch (error, stackTrace) {
      if (!isClosed) addError(error, stackTrace);
      return false;
    }
  }

  Stream<void> get arrangementHistoryChanges =>
      _placementCase?.history.changes ?? const Stream.empty();

  bool get canUndoArrangement => _placementCase?.history.canUndo ?? false;

  bool get canRedoArrangement => _placementCase?.history.canRedo ?? false;

  /// Takes back the last drag, unpin or reset. False when there is nothing to
  /// undo or the server refused.
  Future<bool> undoArrangement() => _runHistory(redo: false);

  /// Applies the last undone arrangement action again.
  Future<bool> redoArrangement() => _runHistory(redo: true);

  Future<bool> _runHistory({required bool redo}) async {
    final placement = _placementCase;
    if (isClosed || placement == null) {
      return false;
    }
    _writeCount++;
    try {
      final entry = redo
          ? placement.history.nextRedo
          : placement.history.nextUndo;
      final result = await (redo ? placement.redo() : placement.undo());
      if (result && entry is SnapshotRestoreEntry && !isClosed) {
        _clearArrangementPriors();
        await load();
        _reconcileLayout(immediateHandoff: true);
      }
      return result;
    } on Object catch (error, stackTrace) {
      if (!isClosed) addError(error, stackTrace);
      return false;
    }
  }

  /// Gather and direct placements still use the same resolver as the editor.
  bool placeArrangement(Map<ConstellationAnchorTarget, Offset> targets) {
    if (!_canPlaceArrangement) return false;
    final resolved = resolveArrangement(targets);
    if (resolved.isEmpty) return false;
    unawaited(submitArrangement(resolved));
    return true;
  }

  /// Explicit destinations win over satellites. Resolve once per draft, so a
  /// later map update cannot change the deltas or add an unseen companion.
  Map<ConstellationAnchorTarget, Offset> resolveArrangement(
    Map<ConstellationAnchorTarget, Offset> targets,
  ) {
    final snapshot = graphController.renderSnapshot;
    Offset? drawnAt(ConstellationAnchorTarget target) {
      final point = snapshot.resolvePosition(
        constellationGraphNodeIdForTarget(target),
      );
      return point == null ? null : Offset(point.x, point.y);
    }

    bool draggable(ConstellationAnchorTarget target) {
      final node = graphController.nodePayloadForId(
        constellationGraphNodeIdForTarget(target),
      );
      return node is NodeDetails &&
          canDragNode(node) &&
          anchorTargetForNode(node) == target;
    }

    final arranged = {
      for (final MapEntry(key: target, value: centre) in targets.entries)
        if (draggable(target))
          target: constellationClampToDragBounds(centre.lPoint).offset,
    };
    if (arranged.isEmpty || arranged.length > kConstellationSectorMaxItems) {
      return const {};
    }
    final companions = <ConstellationAnchorTarget, Offset>{};
    for (final MapEntry(key: target, value: centre) in arranged.entries) {
      if (target.kind != ConstellationAnchorTargetKind.person) continue;
      final from = drawnAt(target);
      if (from == null) continue;
      final delta = centre - from;
      for (final beaconId in _interaction.pinnedCompanionBeaconIds(
        authorId: target.id,
        field: state.field,
        composition: state.composition,
      )) {
        final companion = ConstellationAnchorTarget.beacon(beaconId);
        final start = drawnAt(companion);
        if (arranged.containsKey(companion) ||
            start == null ||
            !draggable(companion))
          continue;
        final rest = constellationCompanionPosition(
          companionStart: start.lPoint,
          parentDelta: delta.lPoint,
        );
        // One that started outside the envelope and could not get back in
        // would fail the whole batch: it stays where it is.
        if (!constellationPointWithinEnvelope(rest)) continue;
        companions[companion] = rest.offset;
      }
    }
    if (!arranged.values.every(
      (p) => constellationPointWithinEnvelope(p.lPoint),
    ))
      return const {};
    return Map.unmodifiable({...arranged, ...companions});
  }

  bool _preparingArrangement = false;
  bool get _canPlaceArrangement =>
      !isClosed &&
      _placementCase != null &&
      !state.isComposing &&
      state.placementPhase == ConstellationPlacementPhase.idle;

  /// Queue exactly the previewed map, after checking the same account,
  /// projection and proposal still own the pre-action snapshot.
  Future<bool> submitArrangement(
    Map<ConstellationAnchorTarget, Offset> resolved, {
    bool Function()? isCurrent,
  }) async {
    if (!_canPlaceArrangement || _preparingArrangement || resolved.isEmpty)
      return false;
    _preparingArrangement = true;
    final generation = _case.current.generation;
    final revision = _case.current.field?.resolvedAnchorProjection.revision;
    try {
      final String? preparedOpId;
      try {
        preparedOpId = await _placementCase?.prepareArrangement();
      } on Object catch (error, stackTrace) {
        if (!isClosed) addError(error, stackTrace);
        return false;
      }
      if (preparedOpId == null ||
          !_canPlaceArrangement ||
          _case.current.generation != generation ||
          _case.current.field?.resolvedAnchorProjection.revision != revision ||
          isCurrent?.call() == false) {
        return false;
      }
      final writes = [
        for (final MapEntry(key: target, value: centre) in resolved.entries)
          (
            target: target,
            position: constellationPointToV1Anchor(centre.lPoint),
          ),
      ];
      _submitUpsert(
        target: writes.first.target,
        position: writes.first.position,
        companions: writes.sublist(1),
        saveManualHistory: false,
        preparedOpId: preparedOpId,
        rollbackOnRejection: isCurrent == null,
      );
      return true;
    } finally {
      _preparingArrangement = false;
    }
  }

  bool canPinTarget(ConstellationAnchorTarget target) {
    if (isAnchored(target)) {
      return true;
    }
    final composition = state.composition;
    if (composition == null) {
      return false;
    }
    if (_pinLayoutInput == null ||
        !identical(_pinLayoutInputComposition, composition)) {
      _pinLayoutInputBuildCount++;
      _pinLayoutInputComposition = composition;
      _pinBaseLayout = null;
      _pinAvailability.clear();
      _pinLayoutInput = layoutInputFromComposition(
        viewerId: _viewer.id,
        composition: composition,
        labelPlan: composition.labelPlan,
        nodeSizes: const {},
        spacing: 16,
        priorHints: _layoutPriorHints,
        footprints: layoutFootprints,
      );
    }
    final layoutInput = _pinLayoutInput!;
    return _pinAvailability[target] ??=
        computeConstellationPinPosition(
          target: target,
          layoutInput: layoutInput,
          placedLayout: _pinBaseLayout ??= computeConstellationPinBaseLayout(
            layoutInput,
          ),
        ) !=
        null;
  }

  ConstellationAnchorTarget? anchorTargetForNode(NodeDetails node) =>
      switch (node) {
        FieldPersonNode(:final person) =>
          person.id == viewerId
              ? null
              : ConstellationAnchorTarget.person(person.id),
        FieldPhantomNode(:final id) => ConstellationAnchorPhantomTarget(id),
        FieldBeaconNode(request: final request?) =>
          ConstellationAnchorTarget.beacon(
            request.id,
          ),
        FieldBeaconNode(post: final post?) => ConstellationAnchorTarget.beacon(
          post.id,
        ),
        _ => null,
      };

  bool canDragNode(NodeDetails node) {
    if (node is FieldBeaconNode && node.request?.isPlaceholder == true) {
      return false;
    }
    return anchorTargetForNode(node) != null;
  }

  /// Whether Arranging may be offered: at least one draggable node besides
  /// the viewer (#1048). Uses the composed eligibility sets so the gate does
  /// not flicker before layout paints nodes.
  bool get canArrange {
    final composition = state.composition;
    if (composition == null) {
      return false;
    }
    if (composition.keptPeerIds.isNotEmpty) {
      return true;
    }
    return composition.eligibleRequestIds.isNotEmpty ||
        (shownField?.mapPlaceholders.isNotEmpty ?? false);
  }

  List<GraphNodeId> orderedNodeIdsForPaint() {
    return orderedNodesForPaint().map(tenturaGraphNodeId).toList();
  }

  List<NodeDetails> orderedNodesForPaint() => _scene.orderedNodesForPaint(
    anchors: [
      ...?state.composition?.anchorOverlay.anchors,
      ...?state.confirmedProjection?.anchors,
    ],
    activeTarget: state.activePlacementTarget,
    dragging:
        state.placementPhase == ConstellationPlacementPhase.draggingExisting ||
        state.placementPhase == ConstellationPlacementPhase.draggingNew,
  );

  bool get isFilteredResultEmpty {
    final field = state.field;
    if (field == null) {
      return false;
    }
    return hasActiveFilters && _filteredRequestIds(field).isEmpty;
  }

  bool get peersCapped => state.field?.peersCapped ?? false;

  bool get requestsCapped => state.field?.requestsCapped ?? false;

  bool get renderBudgetCapped => state.capped;

  void setFilterLocation(LocationFilter location) {
    if (isClosed || state.filterLocation == location) {
      return;
    }
    _cancelUnsentPlacement(write: false);
    emit(state.copyWith(filterLocation: location));
    _recomposeAndLayout();
  }

  void setFilterTiming(TimingFilter timing) {
    if (isClosed || state.filterTiming == timing) {
      return;
    }
    _cancelUnsentPlacement(write: false);
    emit(state.copyWith(filterTiming: timing));
    _recomposeAndLayout();
  }

  void setFilterActivityRecency(ActivityRecencyFilter activityRecency) {
    if (isClosed || state.filterActivityRecency == activityRecency) {
      return;
    }
    _cancelUnsentPlacement(write: false);
    emit(state.copyWith(filterActivityRecency: activityRecency));
    _recomposeAndLayout();
  }

  void setFilterIncludeUnspecified(bool include) {
    if (isClosed || state.filterIncludeUnspecified == include) {
      return;
    }
    _cancelUnsentPlacement(write: false);
    emit(state.copyWith(filterIncludeUnspecified: include));
    _recomposeAndLayout();
  }

  Future<void> setShowClosed(bool showClosed) async {
    if (isClosed || state.membershipFilters.showClosed == showClosed) {
      return;
    }
    _cancelUnsentPlacement(write: false);
    final filters = ConstellationFieldMembershipFilters(
      showClosed: showClosed,
      participatedOnly: state.membershipFilters.participatedOnly,
    );
    emit(state.copyWith(membershipFilters: filters));
    _case.setMembershipFilters(filters);
    await load();
  }

  Future<void> setParticipatedOnly(bool participatedOnly) async {
    if (isClosed ||
        state.membershipFilters.participatedOnly == participatedOnly) {
      return;
    }
    _cancelUnsentPlacement(write: false);
    final filters = ConstellationFieldMembershipFilters(
      showClosed: state.membershipFilters.showClosed,
      participatedOnly: participatedOnly,
    );
    emit(state.copyWith(membershipFilters: filters));
    _case.setMembershipFilters(filters);
    await load();
  }

  Future<void> clearFilters() async {
    if (isClosed || !canClearFilters) {
      return;
    }
    _cancelUnsentPlacement(write: false);
    final hadMembershipFilters =
        state.membershipFilters.showClosed ||
        state.membershipFilters.participatedOnly;
    const defaultMembership = ConstellationFieldMembershipFilters.defaults;
    emit(
      state.copyWith(
        filterLocation: LocationFilter.any,
        filterTiming: const TimingFilterAny(),
        filterActivityRecency: const ActivityRecencyFilterAny(),
        filterIncludeUnspecified: true,
        membershipFilters: defaultMembership,
      ),
    );
    _case.setMembershipFilters(defaultMembership);
    if (hadMembershipFilters) {
      await load();
    } else {
      _recomposeAndLayout();
    }
  }

  // What the field shows (#645) and the selected person's chain (#641).

  final _shownMemo = ConstellationShownFieldMemo();

  /// When the shown field's hidden-type holders were last judged for expiry:
  /// the latest field apply or expiry tick.
  DateTime? _shownAsOfUtc;

  ConstellationField _shownField(ConstellationField field) => _shownMemo.shown(
    field,
    viewerId: _viewer.id,
    visibility: state.visibility,
    hiddenPersonIds: state.hiddenPersonIds,
    asOfUtc: _shownAsOfUtc,
  );

  /// The loaded field as the show/hide toggles leave it (#645): what the map
  /// and the list are composed from.
  ConstellationField? get shownField {
    final field = state.field;
    return field == null ? null : _shownField(field);
  }

  /// Whether a show/hide toggle hides anything (#645).
  bool get hasHiddenLayers => !state.visibility.showsEverything;

  /// Shows or hides Requests, Posts, or people of a trust degree (#645), and
  /// keeps the choice for this viewer on this device.
  void setVisibility(ConstellationVisibility visibility) {
    if (isClosed || state.visibility == visibility) {
      return;
    }
    _cancelUnsentPlacement(write: false);
    emit(state.copyWith(visibility: visibility));
    _keepVisibility();
    _recomposeAndLayout();
  }

  /// Persists dismissal of the one-time touch hold hint (#938).
  void dismissFieldHoldHint() {
    if (isClosed || state.visibility.fieldHoldHintDismissed) {
      return;
    }
    final next = state.visibility.copyWith(fieldHoldHintDismissed: true);
    emit(state.copyWith(visibility: next));
    _visibilityTouched = true;
    _keepVisibility();
  }

  Future<void> _restoreVisibility() async {
    final visibilityCase = _visibilityCase;
    if (visibilityCase == null) {
      if (!isClosed && !state.visibilityRestored) {
        emit(state.copyWith(visibilityRestored: true));
      }
      return;
    }
    final stored = await visibilityCase.read(viewerId: _viewer.id);
    if (isClosed) return;
    // A choice made while the store was read wins over the stored one.
    if (!_visibilityTouched && stored != state.visibility) {
      emit(state.copyWith(visibility: stored, visibilityRestored: true));
      if (state.field != null) _recomposeAndLayout();
      return;
    }
    if (!state.visibilityRestored) {
      emit(state.copyWith(visibilityRestored: true));
    }
  }

  bool _visibilityTouched = false;

  void _keepVisibility() {
    _visibilityTouched = true;
    unawaited(
      _visibilityCase?.write(
        viewerId: _viewer.id,
        visibility: state.visibility,
      ),
    );
  }

  Object? _countsFor;
  ConstellationVisibilityCounts? _counts;

  /// How many Requests, Posts and people of each degree the field holds with
  /// everything shown (#645): the counts on the show/hide chips, so a hidden
  /// type still says how much it hides.
  ConstellationVisibilityCounts? get visibilityCounts {
    final field = _lastPresentationField ?? state.field;
    final composition = state.composition;
    if (field == null || composition == null) {
      return null;
    }
    // With something hidden, the counts depend on the field and the Request
    // filters (a filtered-out pinned Request drops its support path).
    final source = hasHiddenLayers ? (field, state.filters) : composition;
    if (_counts != null && _sameCountsSource(source)) {
      return _counts;
    }
    // With something hidden, the population is that of the field composed
    // with everything shown (once per field).
    final people = hasHiddenLayers
        ? _composePresentation(
            viewerId: _viewer.id,
            field: field,
            localFilters: state.filters,
            asOfUtc: _case.nowUtc(),
            labelBudget: _currentLabelBudget(),
          ).eligiblePersonIds
        : composition.eligiblePersonIds;
    _countsFor = source;
    return _counts = constellationVisibilityCounts(
      field: field,
      viewerId: _viewer.id,
      peopleOnField: people,
      asOfUtc: _case.nowUtc(),
    );
  }

  bool _sameCountsSource(Object source) {
    final previous = _countsFor;
    return switch ((previous, source)) {
      (
        (final ConstellationField f0, final ConstellationFilters c0),
        (final ConstellationField f1, final ConstellationFilters c1),
      ) =>
        identical(f0, f1) && c0 == c1,
      _ => identical(previous, source),
    };
  }

  String? get _selectedPeerId =>
      state.selectedPersonId == viewerId ? null : state.selectedPersonId;

  /// Person whose trust chain the field highlights: the selected peer, or the
  /// author of the selected Request/Post when only that is selected (#964).
  String? get _trustChainFocusPersonId {
    final personId = _selectedPeerId;
    if (personId != null) {
      return personId;
    }
    final requestId = state.selectedRequestId;
    if (requestId == null) {
      return null;
    }
    return requestById(requestId)?.authorId ?? postById(requestId)?.authorId;
  }

  /// How the selected person is reached from the viewer (#641), or null when
  /// no person is selected (or the field is not composed yet).
  ///
  /// When the field shows no chain, the one the server named (if any) stands
  /// in for it, unless it passes through people the switches hide.
  ConstellationTrustChain? get selectedTrustChain {
    if (state.forwardTreeOverlay != null) {
      return null;
    }
    final local = _localTrustChain;
    if (local is! ConstellationTrustChainNone) {
      return local;
    }
    final personId = _trustChainFocusPersonId;
    if (personId == null) {
      return local;
    }
    final served = _serverTrustChains[personId];
    if (served == null || served.length < 2) {
      return local;
    }
    // A chain through people the switches hide is not shown (#641): the
    // panel says some people are hidden instead, and nothing is drawn.
    if (state.visibility.hidesPeople &&
        !constellationServedChainShown(
          path: [for (final p in served) p.id],
          visibility: state.visibility,
          degrees: _shownMemo.degrees,
        )) {
      return local;
    }
    return served.length == 2
        ? const ConstellationTrustChainDirect()
        : ConstellationTrustChainFound([for (final p in served) p.id]);
  }

  /// The name the server gave [personId] on the selected person's chain, for
  /// people the field does not hold.
  String? serverTrustChainName(String personId) {
    final served = _serverTrustChains[state.selectedPersonId];
    if (served == null) {
      return null;
    }
    for (final person in served) {
      if (person.id == personId && person.displayName.trim().isNotEmpty) {
        return person.displayName.trim();
      }
    }
    return null;
  }

  /// The chain of visible trust edges the field itself shows.
  ConstellationTrustChain? get _localTrustChain {
    final personId = _trustChainFocusPersonId;
    final field = shownField;
    final composition = state.composition;
    if (personId == null ||
        field == null ||
        composition == null ||
        state.isComposing) {
      return null;
    }
    return _shownMemo.chain(
      viewerId: _viewer.id,
      personId: personId,
      field: field,
      composition: composition,
    );
  }

  /// Whether [node] is off the selected person's highlighted trust chain
  /// (#641): everything is, except the chain's people, the people the
  /// selected person trusts both ways (their edges are drawn to them) and the
  /// selected person's own Requests and Posts. A chain the field cannot show
  /// whole dims nothing, as the scene draws none of it (#1192).
  bool isDimmedByTrustChain(NodeDetails node) {
    if (state.forwardTreeOverlay != null) {
      return false;
    }
    final placed = graphController.renderSnapshot.topology.nodesById;
    final chain = constellationShownTrustChain(
      selectedTrustChain,
      isPlaced: (personId) =>
          placed.containsKey(constellationFieldPersonGraphId(personId)),
    );
    if (chain == null) {
      return false;
    }
    return switch (node) {
      FieldPersonNode(:final person) =>
        !chain.path.contains(person.id) &&
            !selectedMutualTrustIds.contains(person.id),
      FieldBeaconNode(:final userId) => userId != chain.path.last,
      FieldPhantomNode() => false,
      _ => true,
    };
  }

  /// Expands or collapses [authorId]'s hidden request satellites. Expanding
  /// with [refitInsets] refits the camera once, after the new layout lands, to
  /// the author and the satellites it revealed (#459). Collapsing refits to
  /// the author at full scale, as Center view does.
  void toggleSatelliteOverflow(String authorId, {EdgeInsets? refitInsets}) {
    if (isClosed) {
      return;
    }
    final expanding = !expandedSatelliteAuthorIds.contains(authorId);
    if (expanding) {
      expandedSatelliteAuthorIds.add(authorId);
    } else {
      expandedSatelliteAuthorIds.remove(authorId);
    }
    if (state.hasPendingPlacementWrite) {
      return;
    }
    final idsBefore = graphController.renderSnapshot.topology.nodesById.keys
        .toSet();
    _recomposeAndLayout();
    if (refitInsets != null) {
      _pendingOverflowRefit = (
        authorId: authorId,
        idsBefore: idsBefore,
        insets: refitInsets,
        expanding: expanding,
      );
    }
  }

  /// Camera refit owed to the next successful layout after an overflow
  /// toggle; any other recompose drops it.
  ({
    String authorId,
    Set<GraphNodeId> idsBefore,
    EdgeInsets insets,
    bool expanding,
  })?
  _pendingOverflowRefit;

  void _runPendingOverflowRefit() {
    final refit = _pendingOverflowRefit;
    _pendingOverflowRefit = null;
    if (refit == null ||
        state.placementPhase != ConstellationPlacementPhase.idle) {
      return;
    }
    final authorGraphId = constellationGraphNodeIdForDomain(refit.authorId);
    if (refit.expanding) {
      _scene.fitNodes(
        refit.insets,
        include: (graphId) =>
            graphId == authorGraphId || !refit.idsBefore.contains(graphId),
        // The overview shows no chips: never strand the expanded chip there.
        minScale: kConstellationDistrictDetailScale,
        // Content too large for that scale stays framed on the author, so its
        // chip lands mid-screen, clear of the corner controls.
        focus: authorGraphId,
      );
      return;
    }
    // A collapsed «+N more» chip is sure of a spot only at close detail:
    // centre on the author at full scale, as Center view does.
    _scene.centreOnPerson(refit.authorId, refit.insets, resetScale: true);
  }

  bool isSatelliteOverflowExpanded(String authorId) =>
      expandedSatelliteAuthorIds.contains(authorId);

  ConstellationNodeAbsence absenceForPerson(String personId) {
    if (personId == _viewer.id) {
      return ConstellationNodeAbsence.none;
    }
    final paths = state.paths;
    if (paths == null) {
      return ConstellationNodeAbsence.none;
    }
    if (droppedHolderIds.contains(personId)) {
      return ConstellationNodeAbsence.capDisplaced;
    }
    if (paths.ring.contains(personId)) {
      if (!state.keptPeerIds.contains(personId)) {
        return ConstellationNodeAbsence.ringBudgetOmitted;
      }
      return ConstellationNodeAbsence.ring;
    }
    return ConstellationNodeAbsence.none;
  }

  ConstellationNodeAbsence absenceForRequest(String requestId) {
    if (_searchRevealedBeaconIds.contains(requestId)) {
      return ConstellationNodeAbsence.none;
    }
    final field = state.field;
    if (field == null) {
      return ConstellationNodeAbsence.none;
    }
    final filtered = _filteredRequestIds(field);
    if (!filtered.contains(requestId)) {
      return ConstellationNodeAbsence.filterHidden;
    }
    if (displayedRequestIds.contains(requestId)) {
      return ConstellationNodeAbsence.none;
    }
    return ConstellationNodeAbsence.spaceCollapsed;
  }

  /// Checks the current content-wall-gated store snapshot. The server validates
  /// authorization when the action is submitted.
  Future<ConstellationRequestPreflight> preflightRequestAction(
    String beaconId,
  ) async {
    try {
      final field = _case.current.field;
      ConstellationRequest? refreshed;
      for (final request in field?.requests ?? const <ConstellationRequest>[]) {
        if (request.id == beaconId) {
          refreshed = request;
          break;
        }
      }
      if (refreshed == null) {
        return const ConstellationRequestPreflight.requestUnavailable(
          message: 'This request is no longer in the field snapshot.',
        );
      }
      final status = BeaconStatus.fromSmallint(refreshed.status);
      if (!status.isOpenFamily) {
        return ConstellationRequestPreflight.authorizationDenied(
          message: _authorizationDeniedMessage(status),
        );
      }
      return ConstellationRequestPreflight.ready(
        request: refreshed,
        viewerHasActiveHelpOffer: refreshed.viewerHasActiveHelpOffer,
      );
    } on Object catch (error) {
      if (_isAuthorizationFailure(error)) {
        return const ConstellationRequestPreflight.authorizationDenied(
          message: 'You can no longer act on this request.',
        );
      }
      return ConstellationRequestPreflight.requestUnavailable(
        message: error.toString(),
      );
    }
  }

  Future<ConstellationOfferSubmitOutcome> submitValidatedOfferHelp({
    required String beaconId,
    required int expectedOfferKind,
    required String message,
  }) async {
    try {
      final ok = await _forwardCase.offerHelp(
        beaconId: beaconId,
        message: message,
        expectedOfferKind: expectedOfferKind,
      );
      if (!ok) {
        return ConstellationOfferSubmitOutcome.validationFailed;
      }
      reportNotificationMoment(NotificationOfferTrigger.helpOffered);
      await preflightRequestAction(beaconId);
      return ConstellationOfferSubmitOutcome.success;
    } on Object catch (error) {
      if (_isOfferKindChanged(error)) {
        return ConstellationOfferSubmitOutcome.offerKindChanged;
      }
      // Transport and server failures belong to the shared error path.
      rethrow;
    }
  }

  int expectedOfferKindForRequest(ConstellationRequest request) {
    return BeaconStatus.fromSmallint(request.status) == BeaconStatus.enoughHelp
        ? 1
        : 0;
  }

  bool coverageRequiresExplicitBackupChoice({
    required ConstellationRequest snapshotRequest,
    required ConstellationRequest freshRequest,
  }) {
    final snapshotOpen =
        BeaconStatus.fromSmallint(snapshotRequest.status) !=
        BeaconStatus.enoughHelp;
    final freshCovered =
        BeaconStatus.fromSmallint(freshRequest.status) ==
        BeaconStatus.enoughHelp;
    return snapshotOpen && freshCovered;
  }

  /// Body-only hit test for widget tests; production taps use
  /// `GraphView.nodeTapHitTester` and `resolveConstellationTap`.
  NodeDetails? mapNodeAtSceneCentre(
    Offset sceneCentre, {
    bool peopleOnly = false,
  }) {
    final controller = graphController;
    if (!controller.canLayout) {
      return null;
    }
    final snapshot = controller.renderSnapshot;
    for (final graphId in orderedNodeIdsForPaint().reversed) {
      final point = snapshot.resolvePosition(graphId);
      final sceneNode = snapshot.topology.nodesById[graphId];
      if (point == null || sceneNode == null) {
        continue;
      }
      final rect = Rect.fromCenter(
        center: Offset(point.x, point.y),
        width: sceneNode.size.width,
        height: sceneNode.size.height,
      );
      if (rect.contains(sceneCentre)) {
        final payload = controller.nodePayloadForId(graphId);
        if (payload is NodeDetails &&
            (!peopleOnly || payload is FieldPersonNode)) {
          return payload;
        }
      }
    }
    return null;
  }

  // Ego shows the viewer's direct trust edges without inspecting a person.
  bool _showViewerTrustEdges = false;

  void clearInspection({bool showViewerTrustEdges = false}) {
    final redraw = _showViewerTrustEdges != showViewerTrustEdges;
    _showViewerTrustEdges = showViewerTrustEdges;
    if (state.selectedPersonId != null) {
      selectPerson(null);
    } else if (state.selectedRequestId != null) {
      selectRequest(null);
    } else {
      if (state.selectedPhantomId != null) selectPhantom(null);
      if (redraw) _scene.rebuild(_rebuildGraphWithoutLayout);
    }
  }

  void selectMapNode(NodeDetails node) {
    if (isClosed) {
      return;
    }
    switch (node) {
      case FieldPersonNode(:final person) when state.isComposing:
        if (person.id == viewerId) {
          return;
        }
        _toggleComposingPerson(person.id);
      case FieldPersonNode(:final person):
        if (person.id == viewerId) {
          clearInspection(showViewerTrustEdges: true);
        } else {
          selectPerson(person.id);
        }
      case FieldBeaconNode(request: final request?):
        selectRequest(request.id);
      case FieldBeaconNode(post: final post?):
        selectRequest(post.id);
      case FieldPhantomNode(:final id):
        selectPhantom(id);
      default:
        break;
    }
  }

  void _toggleComposingPerson(String personId) {
    _onComposingToggle?.call(personId);
  }

  /// Addressable people are a session-only overlay, never persisted in the field.
  ConstellationField _composerField(ConstellationField field) {
    if (!state.isComposing) return _shownField(field);
    final projection = field.resolvedAnchorProjection;
    final peers = {
      for (final peer in field.peers)
        if (_composingCandidateIds.contains(peer.id)) peer.id: peer,
      for (final entry in _composerPeople.entries)
        if (_composingCandidateIds.contains(entry.key)) entry.key: entry.value,
    };
    return field.copyWith(
      peers: peers.values.toList(),
      requests: const [],
      posts: const [],
      memberWebs: const [],
      anchorProjection: ConstellationAnchorProjection(
        revision: projection.revision,
        anchors: [
          for (final anchor in projection.anchors)
            if (anchor.target.kind == ConstellationAnchorTargetKind.person &&
                _composingCandidateIds.contains(anchor.target.id))
              anchor,
        ],
        pinnedPeers: [
          for (final peer in projection.pinnedPeers)
            if (_composingCandidateIds.contains(peer.id)) peer,
        ],
        pinnedRequests: const [],
        supportPeers: const [],
        supportEdges: const [],
        serverFilteredBeaconIds: const [],
        serverFilteredBeaconCount: 0,
      ),
    );
  }

  void selectMapNodeAtSceneCentre(Offset sceneCentre) {
    final node = mapNodeAtSceneCentre(sceneCentre);
    if (node != null) {
      selectMapNode(node);
    }
  }

  void selectPerson(String? personId) {
    if (isClosed) {
      return;
    }
    if (personId != null) {
      _showViewerTrustEdges = false;
      _clearSearchPickSession();
    }
    final sessionNewCleared = personId == null
        ? state.sessionNewOnFieldIds
        : _sessionNewOnFieldIdsWithout([personId]);
    final shouldAcknowledgeNew =
        personId != null &&
        personId != viewerId &&
        (fieldPersonById(personId)?.isNew ?? false);
    if (shouldAcknowledgeNew) {
      unawaited(_newPeopleCase?.acknowledgeOpened([personId]));
    }
    final previousRequestId = state.selectedRequestId;
    final previousMemberId = _selectedRequestMemberId;
    // Keep a selected member after clearing the Request that brought them in.
    _selectedRequestMemberId =
        personId != null &&
            (personId == previousMemberId ||
                _selectedRequestWebs.any((web) => web.personId == personId))
        ? personId
        : null;
    emit(
      state.copyWith(
        selectedPersonId: personId,
        selectedRequestId: personId != null ? null : state.selectedRequestId,
        selectedPhantomId: personId != null ? null : state.selectedPhantomId,
        sessionNewOnFieldIds: sessionNewCleared,
      ),
    );
    _ensureMutualTrust();
    _ensureServerTrustChain();
    if (previousMemberId != _selectedRequestMemberId ||
        (state.selectedRequestId != previousRequestId &&
            _selectionAddsMembers(previousRequestId))) {
      _recomposeAndLayout();
    } else {
      _scene.rebuild(_rebuildGraphWithoutLayout);
    }
  }

  void selectPhantom(String? id) {
    if (isClosed || state.selectedPhantomId == id) return;
    if (id != null) {
      if (state.selectedPhantomId == null) clearInspection();
      _clearSearchPickSession();
    }
    final sessionNewCleared = id == null
        ? state.sessionNewOnFieldIds
        : _sessionNewOnFieldIdsWithout([id]);
    emit(
      state.copyWith(
        selectedPhantomId: id,
        sessionNewOnFieldIds: sessionNewCleared,
      ),
    );
  }

  void focusPhantom(String id, {required EdgeInsets insets}) {
    final position = graphController.getPositionOrNullForId(
      FieldPhantomNode.graphIdFor(id),
    );
    if (position == null) return;
    selectPhantom(id);
    graphController.jumpToPosition(position, viewportInsets: insets);
  }

  void togglePersonRequestsExpanded(String personId) {
    if (isClosed) {
      return;
    }
    final expanded = Set<String>.from(state.expandedPersonIds);
    if (expanded.contains(personId)) {
      expanded.remove(personId);
    } else {
      expanded.add(personId);
    }
    emit(state.copyWith(expandedPersonIds: expanded));
  }

  bool isPostId(String id) => postById(id) != null;

  ConstellationPost? postById(String id) {
    for (final post in state.field?.posts ?? const <ConstellationPost>[]) {
      if (post.id == id) return post;
    }
    for (final post in _searchInjectedPosts) {
      if (post.id == id) return post;
    }
    return null;
  }

  ConstellationRequest? requestById(String requestId) {
    final field = state.field;
    if (field == null) {
      return null;
    }
    final overlay = state.composition?.anchorOverlay;
    if (overlay != null) {
      for (final request in overlay.pinnedRequests) {
        if (request.id == requestId) {
          return request;
        }
      }
    }
    final projection = field.anchorProjection;
    if (projection != null) {
      for (final request in projection.pinnedRequests) {
        if (request.id == requestId) {
          return request;
        }
      }
    }
    for (final request in field.requests) {
      if (request.id == requestId) {
        return request;
      }
    }
    for (final request in _searchInjectedRequests) {
      if (request.id == requestId) {
        return request;
      }
    }
    return null;
  }

  /// The field's own record of [personId] (membership, temporary Request,
  /// bond contexts), or null when they are not on the field.
  ConstellationPerson? fieldPersonById(String personId) {
    final field = state.field;
    if (field == null) {
      return null;
    }
    final projection = field.resolvedAnchorProjection;
    for (final peers in [
      projection.pinnedPeers,
      field.peers,
      projection.supportPeers,
    ]) {
      for (final peer in peers) {
        if (peer.id == personId) {
          return peer;
        }
      }
    }
    return null;
  }

  String? privateAvatarObjectKeyForPerson(String personId) {
    for (final peer in state.field?.peers ?? const <ConstellationPerson>[]) {
      if (peer.id == personId) return peer.privateAvatarObjectKey;
    }
    return null;
  }

  Profile? profileForPersonId(String personId) {
    if (personId == _viewer.id) {
      return _viewer;
    }
    final field = state.field;
    if (field == null) {
      return null;
    }
    final projection = field.resolvedAnchorProjection;
    for (final peers in [
      projection.pinnedPeers,
      field.peers,
      projection.supportPeers,
    ]) {
      for (final peer in peers) {
        if (peer.id == personId) {
          return _profileFromPeer(peer);
        }
      }
    }
    return null;
  }

  ConstellationComposedPresentation? _peopleFor;
  ConstellationField? _peopleFieldFor;
  List<ConstellationFieldPerson> _people = const [];

  /// The field's people, the same population the map draws (#253): the
  /// viewer first, then everyone else by name.
  List<ConstellationFieldPerson> get fieldPeople {
    final field = state.field;
    final composition = state.composition;
    if (field == null || composition == null) {
      return const [];
    }
    if (!identical(composition, _peopleFor) ||
        !identical(field, _peopleFieldFor)) {
      _peopleFor = composition;
      _peopleFieldFor = field;
      _people = constellationFieldPeople(
        field: field,
        composition: composition,
        viewerId: _viewer.id,
        viewerName: _viewer.shownName,
      );
    }
    return _people;
  }

  void _ensureContactNameSubscription() {
    if (_contactNameSub != null || !GetIt.I.isRegistered<ContactNameStore>()) {
      return;
    }
    _contactNameSub = GetIt.I<ContactNameStore>().changes.listen((_) {
      _onContactNamesChanged();
    });
  }

  void _onContactNamesChanged() {
    if (isClosed || state.field == null) {
      return;
    }
    _peopleFor = null;
    _peopleFieldFor = null;
    if (_refreshFieldPersonNodeProfiles()) {
      emit(state.copyWith(graphRevision: state.graphRevision + 1));
    }
  }

  /// Keeps map node payloads aligned with [ContactNameStore] without relayout.
  bool _refreshFieldPersonNodeProfiles() {
    final currentNodes = graphController.nodes;
    if (currentNodes.isEmpty) {
      _rebuildGraphWithoutLayout();
      return true;
    }
    var changed = false;
    final next = <NodeDetails>{
      for (final node in currentNodes)
        switch (node) {
          FieldPersonNode() when node.id == _viewer.id => () {
            final live = profileWithContactOverlay(_viewer);
            if (live == node.person) {
              return node;
            }
            changed = true;
            return FieldPersonNode(
              person: live,
              ring: node.ring,
              isKept: node.isKept,
              pinned: node.pinned,
              size: node.size,
            );
          }(),
          FieldPersonNode(:final person, :final privateAvatarObjectKey) => () {
            final live = profileForPersonId(person.id);
            if (live == null || live == person) {
              return node;
            }
            changed = true;
            return FieldPersonNode(
              person: live,
              privateAvatarObjectKey: privateAvatarObjectKey,
              ring: node.ring,
              isKept: node.isKept,
              pinned: node.pinned,
              size: node.size,
            );
          }(),
          _ => node,
        },
    };
    if (!changed) {
      return false;
    }
    graphController.reconcileTopology(
      next,
      graphController.edges,
      requestLayout: false,
      layoutOnTopologyChange: false,
    );
    return true;
  }

  /// [personId]'s Posts that are on the field, latest activity first.
  List<ConstellationPost> postsForPerson(String personId) {
    final eligible = state.composition?.eligibleRequestIds ?? const {};
    return [
      for (final post in state.field?.posts ?? const <ConstellationPost>[])
        if (post.authorId == personId && eligible.contains(post.id)) post,
    ]..sort((a, b) {
      final byActivity = b.lastActivityAt.compareTo(a.lastActivityAt);
      return byActivity != 0 ? byActivity : a.id.compareTo(b.id);
    });
  }

  /// The search that the map and the list share.
  late final fieldSearch = ConstellationFieldSearchSession(this);

  Future<ConstellationFieldSearchResult> searchField(
    String query, {
    String? cursor,
  }) async {
    final searchCase = _fieldSearchCase;
    final trimmed = query.trim();
    if (searchCase == null || trimmed.length < 2) {
      return emptyConstellationFieldSearchResult;
    }
    return searchCase.search(
      viewerId: viewerId,
      query: trimmed,
      context: state.field?.context ?? '',
      cursor: cursor,
    );
  }

  /// Fires when results found earlier may show what this account can no longer
  /// see: the Field was read again, a relationship on it changed, or what is
  /// published about a person did.
  Stream<void> get fieldSearchInvalidations {
    var seen = state.field;
    final fieldChanges = stream
        .where((state) {
          final previous = seen;
          final field = seen = state.field;
          return field != null &&
              !identical(field, previous) &&
              (previous == null || !_sameRelationships(previous, field));
        })
        .map((_) {});
    return Rx.merge([fieldChanges, ?_fieldSearchCase?.profileChanges]);
  }

  static bool _sameRelationships(ConstellationField a, ConstellationField b) =>
      a.loadedAt == b.loadedAt &&
      listEquals(a.edges, b.edges) &&
      listEquals(
        [for (final peer in a.peers) peer.id],
        [for (final peer in b.peers) peer.id],
      );

  bool isFieldSearchPick(String beaconId) => _searchPickBeaconId == beaconId;

  bool isSearchTemporaryOutlineBeacon(String beaconId) =>
      _searchTemporaryOutlineBeaconIds.contains(beaconId);

  bool isSearchRevealedHiddenBeacon(String beaconId) =>
      _searchRevealedHiddenBeaconIds.contains(beaconId);

  void clearFieldSearchBeaconPick() {
    if (_searchPickBeaconId != null) {
      selectRequest(null);
    }
  }

  /// The search is over: what it added to the map goes, unless it is open.
  void endFieldSearch() {
    if (isClosed ||
        _searchPickBeaconId != null &&
            state.selectedRequestId == _searchPickBeaconId ||
        _searchRevealedPersonIds.contains(state.selectedPersonId)) {
      return;
    }
    _clearSearchPickSession();
  }

  bool searchHitOnField({required String beaconId, required bool hidden}) {
    if (hidden) {
      return false;
    }
    final field = state.field;
    if (field == null) {
      return false;
    }
    final known =
        field.requests.any((request) => request.id == beaconId) ||
        field.posts.any((post) => post.id == beaconId) ||
        _searchInjectedRequests.any((request) => request.id == beaconId) ||
        _searchInjectedPosts.any((post) => post.id == beaconId);
    if (!known) {
      return false;
    }
    return _filteredRequestIds(field).contains(beaconId);
  }

  void _clearSearchPickSession() {
    if (_searchRevealedBeaconIds.isEmpty &&
        _searchRevealedPersonIds.isEmpty &&
        _searchRevealedHiddenBeaconIds.isEmpty &&
        _searchTemporaryOutlineBeaconIds.isEmpty &&
        _searchInjectedRequests.isEmpty &&
        _searchInjectedPosts.isEmpty &&
        _searchPickBeaconId == null) {
      return;
    }
    _searchRevealedBeaconIds.clear();
    _searchRevealedPersonIds.clear();
    _searchRevealedHiddenBeaconIds.clear();
    _searchTemporaryOutlineBeaconIds.clear();
    _searchInjectedRequests.clear();
    _searchInjectedPosts.clear();
    _searchPickBeaconId = null;
    _recomposeAndLayout();
  }

  void _ensureSearchInjection({
    required ConstellationFieldSearchRequestHit hit,
    required bool isPost,
  }) {
    final field = state.field;
    if (field == null) {
      return;
    }
    if (isPost) {
      if (field.posts.any((post) => post.id == hit.id) ||
          _searchInjectedPosts.any((post) => post.id == hit.id)) {
        return;
      }
      _searchInjectedPosts.add(
        ConstellationPost(
          id: hit.id,
          authorId: hit.authorId,
          rootExcerpt: hit.title,
          lastActivityAt: hit.lastActivityAt,
          status: hit.status,
        ),
      );
      return;
    }
    if (field.requests.any((request) => request.id == hit.id) ||
        _searchInjectedRequests.any((request) => request.id == hit.id)) {
      return;
    }
    _searchInjectedRequests.add(
      ConstellationRequest(
        id: hit.id,
        authorId: hit.authorId,
        title: hit.title,
        status: hit.status,
        lastActivityAt: hit.lastActivityAt,
      ),
    );
  }

  Future<void> unhideSearchHiddenBeacon(String beaconId) async {
    final hideCase = _fieldHideCase;
    final field = state.field;
    if (hideCase == null || field == null) {
      return;
    }
    final presentation = _fieldForPresentation(field);
    final kind = ConstellationFieldTargetKind.forBeaconId(
      presentation,
      beaconId,
    );
    await hideCase.unhide(
      targetKind: kind.wireValue,
      targetId: beaconId,
    );
    _clearSearchPickSession();
    await load();
  }

  void _revealSearchBeacon({
    required String beaconId,
    required String authorId,
    required bool hidden,
  }) {
    _searchRevealedBeaconIds.add(beaconId);
    if (hidden) {
      _searchRevealedHiddenBeaconIds.add(beaconId);
    } else {
      _searchRevealedHiddenBeaconIds.remove(beaconId);
    }
    expandedSatelliteAuthorIds.add(authorId);
    _recomposeAndLayout();
  }

  void _revealSearchPerson(String personId) {
    _searchRevealedPersonIds.add(personId);
    _recomposeAndLayout();
  }

  void pickFieldSearchPerson(
    String personId, {
    required EdgeInsets insets,
  }) {
    _revealSearchPerson(personId);
    focusPerson(personId, insets: insets);
  }

  void pickFieldSearchBeacon({
    required ConstellationFieldSearchRequestHit hit,
    required EdgeInsets insets,
    required bool isPost,
  }) {
    final onField = searchHitOnField(beaconId: hit.id, hidden: hit.hidden);
    _searchPickBeaconId = hit.id;
    if (!onField) {
      _searchTemporaryOutlineBeaconIds.add(hit.id);
      _ensureSearchInjection(hit: hit, isPost: isPost);
    } else {
      _searchTemporaryOutlineBeaconIds.remove(hit.id);
    }
    _revealSearchBeacon(
      beaconId: hit.id,
      authorId: hit.authorId,
      hidden: hit.hidden,
    );
    focusBeacon(hit.id, insets: insets);
  }

  void focusFieldSearchPerson(
    String personId, {
    required EdgeInsets insets,
  }) => pickFieldSearchPerson(personId, insets: insets);

  void focusFieldSearchBeacon({
    required String beaconId,
    required String authorId,
    required EdgeInsets insets,
    required bool hidden,
    String title = '',
    int status = 0,
    DateTime? lastActivityAt,
    bool isPost = false,
  }) {
    pickFieldSearchBeacon(
      hit: ConstellationFieldSearchRequestHit(
        id: beaconId,
        authorId: authorId,
        title: title,
        status: status,
        hidden: hidden,
        lastActivityAt:
            lastActivityAt ?? state.loadedAt ?? DateTime.now().toUtc(),
      ),
      insets: insets,
      isPost: isPost,
    );
  }

  /// Selects the person, opening their panel, and centres the camera, keeping
  /// the zoom (#253).
  void focusPerson(String personId, {required EdgeInsets insets}) {
    if (isClosed || personId == _viewer.id) {
      return;
    }
    selectPerson(personId);
    if (state.placementPhase != ConstellationPlacementPhase.idle) {
      return;
    }
    _scene.centreOnPerson(personId, insets);
  }

  /// [personId]'s Requests on the field, pinned ones included (#673): a FULL
  /// read carries a pinned Request only in the anchor projection, so reading
  /// `requests` alone loses it after a reload.
  List<ConstellationRequest> discoverableRequestsForPerson(String personId) {
    final field = shownField;
    if (field == null) {
      return const [];
    }
    final byId =
        <String, ConstellationRequest>{
          for (final request in [
            ...field.requests,
            ...field.resolvedAnchorProjection.pinnedRequests,
          ])
            request.id: request,
        }..removeWhere(
          (_, request) => request.isPlaceholder || request.authorId != personId,
        );
    final filteredRequestIds = _filteredRequestIds(
      field,
      byId.values,
      {
        for (final request in field.resolvedAnchorProjection.pinnedRequests)
          if (request.authorId == personId) request.id,
      },
    );
    final lastActivityAtById = {
      for (final request in byId.values) request.id: request.lastActivityAt,
    };
    return [
      for (final request in byId.values)
        if (filteredRequestIds.contains(request.id)) request,
    ]..sort(
      (a, b) => compareConstellationBeaconRecency(
        aId: a.id,
        bId: b.id,
        lastActivityAtById: lastActivityAtById,
      ),
    );
  }

  Set<String> _filteredRequestIds(
    ConstellationField field, [
    Iterable<ConstellationRequest>? requests,
    Set<String> activityRecencyExemptIds = const {},
  ]) {
    final asOf = state.loadedAt ?? field.loadedAt;
    final pinnedIds = {
      for (final request in field.resolvedAnchorProjection.pinnedRequests)
        request.id,
      ...activityRecencyExemptIds,
    };
    return filterRequestIds(
      requests: (requests ?? field.requests).map(
        constellationRequestRef,
      ),
      filters: state.filters,
      asOfUtc: asOf.toUtc(),
      activityRecencyExemptIds: pinnedIds,
    );
  }

  Map<String, List<String>> _allRequestsByAuthor(ConstellationField field) {
    final byAuthor = <String, List<String>>{};
    final lastActivityAtById = <String, DateTime?>{};
    for (final request in field.requests) {
      byAuthor.putIfAbsent(request.authorId, () => <String>[]).add(request.id);
      lastActivityAtById[request.id] = request.lastActivityAt;
    }
    for (final entry in byAuthor.entries) {
      sortConstellationBeaconIdsByRecency(entry.value, lastActivityAtById);
    }
    return byAuthor;
  }

  ({
    Set<String> drawnRequestIds,
    Map<String, List<String>> layoutByAuthor,
    Set<String> egoOwnRequestIds,
    Map<String, int> overflowByAuthor,
  })
  _displayPlan(ConstellationField field) {
    final allByAuthor = _allRequestsByAuthor(field);
    final filteredIds = _filteredRequestIds(field);

    final filteredByAuthor = <String, List<String>>{};
    for (final entry in allByAuthor.entries) {
      final ids = [
        for (final id in entry.value)
          if (filteredIds.contains(id)) id,
      ];
      if (ids.isNotEmpty) {
        filteredByAuthor[entry.key] = ids;
      }
    }

    final budget = _currentLabelBudget();
    final allocated = allocateVisibleRequests(
      requestIdsByAuthor: filteredByAuthor,
      budget: budget,
    );

    final drawn = <String>{};
    final overflow = <String, int>{};

    for (final entry in filteredByAuthor.entries) {
      final authorId = entry.key;
      final allIds = entry.value;
      final visibleIds = List<String>.from(allocated[authorId] ?? const []);
      if (expandedSatelliteAuthorIds.contains(authorId)) {
        visibleIds
          ..clear()
          ..addAll(allIds);
      }
      final hidden = allIds.length - visibleIds.length;
      if (hidden > 0) {
        overflow[authorId] = hidden;
      }
      drawn.addAll(visibleIds);
    }

    return (
      drawnRequestIds: drawn,
      layoutByAuthor: allByAuthor,
      egoOwnRequestIds: {
        for (final id in allByAuthor[_viewer.id] ?? const <String>[]) id,
      },
      overflowByAuthor: overflow,
    );
  }

  void _recomposeAndLayout() {
    if (!_hasPendingSearchFrame) {
      _pendingFieldCamera = null;
    }
    _pendingOverflowRefit = null;
    final field = state.field;
    if (field == null) {
      return;
    }
    final presentationField = _fieldForPresentation(field);
    final composition = kReleaseMode
        ? _composePresentation(
            viewerId: _viewer.id,
            field: _composerField(presentationField),
            localFilters: state.filters,
            asOfUtc: _case.nowUtc(),
            labelBudget: _currentLabelBudget(),
            expandedSatelliteAuthorIds: expandedSatelliteAuthorIds,
            selectedRequestWebs: _holderWebs,
            extraKeptPeerIds: _extraKeptPeerIds,
            searchRevealedBeaconIds: _searchRevealedBeaconIds,
            searchRevealedPersonIds: _searchRevealedPersonIds,
          )
        : ConstellationPerf.timeSync(
            'compose',
            () => _composePresentation(
              viewerId: _viewer.id,
              field: _composerField(presentationField),
              localFilters: state.filters,
              asOfUtc: _case.nowUtc(),
              labelBudget: _currentLabelBudget(),
              expandedSatelliteAuthorIds: expandedSatelliteAuthorIds,
              selectedRequestWebs: _holderWebs,
              extraKeptPeerIds: _extraKeptPeerIds,
              searchRevealedBeaconIds: _searchRevealedBeaconIds,
              searchRevealedPersonIds: _searchRevealedPersonIds,
            ),
          );
    emit(
      state.copyWith(
        composition: composition,
        paths: composition.paths,
        keptPeerIds: composition.keptPeerIds,
        capped: composition.renderBudgetCapped,
      ),
    );
    droppedHolderIds = composition.droppedHolderIds;
    _reconcileSelection(composition);
    if (state.tagView case final view?) {
      _applyTagView(view.filter, view.others);
      return;
    }
    _reconcileLayout(
      deferAutomaticReflow: state.hasPendingPlacementWrite,
    );
  }

  Set<String> Function(String personId) _tagViewOwnTagIdsOf = _noTagViewOwnTags;
  static Set<String> _noTagViewOwnTags(String personId) => const {};

  /// Where the Field had every node when the tag view opened.
  Map<GraphNodeId, Offset> _tagViewFieldPositions = const {};

  /// The scene is being rebuilt for the tag view (not by anything else).
  bool _tagViewBuilding = false;

  /// The tag view was just left and the Field has not been laid out since.
  bool _tagViewLeaving = false;

  /// The tag view is open, or the Field is still moving back from it.
  bool get tagViewMotionActive => state.tagView != null || _tagViewLeaving;

  /// Where the dots of the people the tag view shows as dots are drawn.
  Map<String, Offset> get tagViewDotPositions => {
    for (final id in state.tagView?.scope.dotIds ?? const <String>{})
      id: ?_tagViewFieldPositions['fp:$id'],
  };

  /// Opens the tag view of [filter]: a separate look at the people it matches.
  /// The Field's composition and anchors are left alone; nothing is written.
  void enterTagView({
    required ConstellationTagFilter filter,
    required Set<String> Function(String personId) ownTagIdsOf,
  }) {
    final field = state.field;
    if (isClosed || field == null || state.isComposing || filter.isEmpty) {
      return;
    }
    _tagViewOwnTagIdsOf = ownTagIdsOf;
    if (state.tagView == null) {
      _tagViewFieldPositions = {
        for (final id in graphController.renderSnapshot.topology.nodesById.keys)
          id: ?graphController.getPositionOrNullForId(id),
      };
    }
    _applyTagView(
      filter,
      state.tagView?.others ?? ConstellationTagViewOthers.dots,
    );
  }

  void setTagViewOthers(ConstellationTagViewOthers others) {
    final view = state.tagView;
    if (isClosed || view == null || view.others == others) return;
    _applyTagView(view.filter, others);
  }

  void exitTagView() {
    if (isClosed || state.tagView == null) return;
    // Back to exactly the places the Field had: the Field is not laid out
    // again, so nothing in it moves.
    _scene.tagViewAlgorithm = ConstellationTagViewFieldLayoutAlgorithm(
      egoGraphId: 'fp:${_viewer.id}',
      tagIds: const [],
      members: const [],
      fieldPositions: _tagViewFieldPositions,
      followers: const {},
    );
    _tagViewFieldPositions = const {};
    _tagViewLeaving = true;
    emit(state.copyWith(tagView: null));
    _reconcileTagView();
  }

  /// A person dragged in the tag view only follows the pointer; on release
  /// they return to their place and nothing is written.
  void endTagViewDrag(NodeDetails node) =>
      graphController.clearPresentationForNodeId(node.graphNodeId);

  void _applyTagView(
    ConstellationTagFilter filter,
    ConstellationTagViewOthers others,
  ) {
    final field = shownField;
    if (field == null) return;
    final scope = resolveConstellationTagViewScope(
      filter: filter,
      people: field.peers,
      phantoms: field.phantoms,
      ownTagIdsOf: _tagViewOwnTagIdsOf,
      others: others,
    );
    final egoId = 'fp:${_viewer.id}';
    final ego = _tagViewFieldPositions[egoId];
    final tagIds = [
      ...filter.selectedOwn.toList()..sort(),
      ...[for (final kind in filter.selectedAuto) 'auto:${kind.name}']..sort(),
    ];
    final members = <TagViewPerson>[];
    for (final person in field.peers) {
      final base = _magnetBasePositions['fp:${person.id}'];
      final at = base == null
          ? _tagViewFieldPositions['fp:${person.id}']
          : Offset(base.x, base.y);
      if (at == null || !scope.memberIds.contains(person.id)) continue;
      final from = ego ?? at;
      final paths = state.paths;
      members.add((
        id: 'fp:${person.id}',
        angle: math.atan2(at.dy - from.dy, at.dx - from.dx),
        depth: paths == null || paths.ring.contains(person.id)
            ? kConstellationLayoutMaxHops + 1
            : paths.depth[person.id] ?? kConstellationLayoutMaxHops,
        tagIds: {
          for (final tagId in filter.selectedOwn)
            if (_tagViewOwnTagIdsOf(person.id).contains(tagId)) tagId,
          for (final kind in filter.selectedAuto)
            if (person.autoTagKinds.contains(kind)) 'auto:${kind.name}',
        },
      ));
    }
    for (final person in field.phantoms) {
      if (!scope.phantomMemberIds.contains(person.id)) continue;
      final id = FieldPhantomNode.graphIdFor(person.id);
      final at = _tagViewFieldPositions[id];
      final from = ego ?? at;
      members.add((
        id: id,
        angle: at == null || from == null
            ? 0
            : math.atan2(at.dy - from.dy, at.dx - from.dx),
        depth: kConstellationLayoutMaxHops + 1,
        tagIds: person.ownTagIds.where(filter.selectedOwn.contains).toSet(),
      ));
    }
    final followers = <GraphNodeId, GraphNodeId>{};
    for (final id in _tagViewFieldPositions.keys) {
      final node = graphController.nodePayloadForId(id);
      if (node is FieldBeaconNode) followers[id] = 'fp:${node.userId}';
    }
    _scene.tagViewAlgorithm = ConstellationTagViewFieldLayoutAlgorithm(
      egoGraphId: egoId,
      tagIds: tagIds,
      members: members,
      fieldPositions: _tagViewFieldPositions,
      followers: followers,
    );
    emit(
      state.copyWith(
        tagView: ConstellationTagView(
          filter: filter,
          others: others,
          scope: scope,
        ),
      ),
    );
    _reconcileTagView();
  }

  void _reconcileTagView() {
    _tagViewBuilding = true;
    try {
      _reconcileLayout(immediateHandoff: true);
    } finally {
      _tagViewBuilding = false;
    }
  }

  void _reconcileLayout({
    bool deferAutomaticReflow = false,
    bool immediateHandoff = false,
  }) {
    if (deferAutomaticReflow &&
        (state.hasPendingPlacementWrite ||
            _interaction.draggingNodeId != null)) {
      return;
    }
    _restoredLayout = null;
    _layoutReconciliationCount++;
    _immediateHandoff = immediateHandoff;
    _scene.rebuild(_buildGraphScene);
    _immediateHandoff = false;
  }

  bool _immediateHandoff = false;

  /// Selection only changes which edges are drawn; it never moves nodes.
  void _rebuildGraphWithoutLayout() => _buildGraphScene(layout: false);

  void _buildGraphScene({bool layout = true}) {
    // The Field lays itself out again after anything but the tag view.
    if (!_tagViewBuilding && state.tagView == null) {
      _scene.tagViewAlgorithm = null;
      _tagViewLeaving = false;
    }
    // Every build draws the latest mutual trust answer, and asks for one when
    // the selected person has none for this field.
    _mutualTrustRedrawPending = false;
    _ensureMutualTrust();
    _ensureServerTrustChain();
    final field = state.field == null ? null : _composerField(state.field!);
    final paths = state.paths;
    final composition = state.composition;
    if (field == null || paths == null) {
      _scene.clear();
      return;
    }
    final ConstellationLabelDisplayPlan plan;
    if (composition != null) {
      plan = composition.labelPlan;
    } else {
      final legacy = _displayPlan(field);
      plan = ConstellationLabelDisplayPlan(
        drawnRequestIds: legacy.drawnRequestIds,
        layoutRequestsByAuthor: legacy.layoutByAuthor,
        egoOwnRequestIds: legacy.egoOwnRequestIds,
        overflowHiddenCountByAuthor: legacy.overflowByAuthor,
        pinnedRequestIds: const {},
      );
    }
    if (layout) _footprintMetricsPending = false;
    final built = _scene.buildGraphScene(
      viewer: _viewer,
      field: field,
      paths: paths,
      composition: composition,
      plan: plan,
      keptPeerIds: state.keptPeerIds,
      selectedPersonId: _showViewerTrustEdges
          ? viewerId
          : state.selectedPersonId,
      selectedRequestId: state.selectedRequestId,
      forwardTree: state.forwardTreeOverlay,
      trustChain: selectedTrustChain,
      mutualTrustIds: selectedMutualTrustIds,
      asOfUtc: _case.nowUtc(),
      isComposing: state.isComposing,
      composingSelectedIds: _composingSelectedIds,
      requestWebsById: _requestWebsById,
      footprintMetrics: _footprintMetrics,
      profileFromPeer: _profileFromPeer,
      fieldMembershipV2Enabled: fieldMembershipV2Enabled,
      tagViewPhantomIds: switch (state.tagView) {
        final view? when view.others != ConstellationTagViewOthers.asIs =>
          view.scope.phantomMemberIds,
        _ => null,
      },
      hiddenPersonIds: {
        ...?state.tagView?.scope.hiddenIds,
        ...?state.tagView?.scope.dotIds,
      },
    );
    final nodes = built.nodes;
    final previousNodeIds = built.previousNodeIds;
    if (!layout) {
      _scene.retainLayoutAlgorithmForNextRevision(state.graphRevision);
    }
    emit(state.copyWith(graphRevision: state.graphRevision + 1));
    if (state.isComposing) {
      _scene.placeComposerNodes(
        nodes: nodes,
        previousNodeIds: previousNodeIds,
        viewerId: viewerId,
        placedPersonIds: _composerPlacedPersonIds,
        personPositions: _composerPersonPositions,
        movedPersonIds: _composerMovedPersonIds,
        heldPersonId: _composerDragGraphId,
        confirmedAnchors: state.hasPendingPlacementWrite
            ? null
            : composition?.anchorOverlay.anchors ??
                  state.confirmedProjection?.anchors ??
                  const <ConstellationAnchor>[],
        draftCentre: _composingDraftCentre,
      );
      return;
    }
    if (!layout) {
      return;
    }
    _scene.scheduleLayoutHandoff(
      isClosed: () => isClosed,
      algorithm: () => graphSceneLayoutAlgorithm,
      immediate: _immediateHandoff,
    );
  }

  // Explicit-trust ids touching the viewer, indexed once per loaded field.
  ConstellationField? _viewerEdgesSource;
  final _viewerTrustsIds = <String>{};
  final _trustsViewerIds = <String>{};

  /// Keep direct trust available for the panel's trust toggle before its
  /// authoritative profile arrives. Field edges do not supply a profile's
  /// MeritRank scores or active Request bond.
  Profile _profileFromPeer(ConstellationPerson peer) {
    final field = state.field;
    if (!identical(field, _viewerEdgesSource)) {
      _viewerEdgesSource = field;
      _viewerTrustsIds.clear();
      _trustsViewerIds.clear();
      for (final e in field?.edges ?? const <ConstellationTrustEdgeEntity>[]) {
        if (e.tier != 1) continue;
        if (e.src == _viewer.id) _viewerTrustsIds.add(e.dst);
        if (e.dst == _viewer.id) _trustsViewerIds.add(e.src);
      }
    }
    final viewerTrustsSubject = _viewerTrustsIds.contains(peer.id);
    final subjectTrustsViewer = _trustsViewerIds.contains(peer.id);
    return profileWithContactOverlay(
      Profile(
        id: peer.id,
        displayName: peer.displayName ?? '',
        handle: peer.handle ?? '',
        image: peer.image,
        myVote: viewerTrustsSubject ? 1 : 0,
        subjectExplicitlyTrustsViewer: subjectTrustsViewer,
      ),
    );
  }

  String _authorizationDeniedMessage(BeaconStatus status) => switch (status) {
    BeaconStatus.cancelled || BeaconStatus.closed || BeaconStatus.reviewOpen =>
      'This request is closed and no longer accepts help.',
    BeaconStatus.deleted => 'This request is no longer available.',
    BeaconStatus.draft => 'This request is not open yet.',
    _ => 'You can no longer act on this request.',
  };

  bool _isOfferKindChanged(Object error) {
    final code = _coordinationCodeFromError(error);
    return code == kOfferKindChangedCoordinationCode;
  }

  bool _isAuthorizationFailure(Object error) {
    final message = error.toString().toLowerCase();
    return message.contains('unauthorized') ||
        message.contains('cannot read request content');
  }

  int? _coordinationCodeFromError(Object error) {
    final text = error.toString();
    final match = RegExp(r'code\D*(\d{4})').firstMatch(text);
    return match == null ? null : int.tryParse(match.group(1)!);
  }
}
