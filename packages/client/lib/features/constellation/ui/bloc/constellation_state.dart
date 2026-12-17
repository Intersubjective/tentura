import 'package:collection/collection.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';
import 'package:tentura/ui/bloc/state_base.dart';

import '../../domain/constellation_anchor_composition.dart';
import '../../domain/constellation_forward_tree_overlay.dart';
import '../../domain/constellation_filters.dart';
import '../../domain/constellation_tag_view_scope.dart';
import '../../domain/constellation_visibility.dart';
import 'package:tentura_root/domain/constellation/constellation_path_resolution.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import '../../domain/entity/constellation_anchor_projection.dart';
import '../../domain/entity/constellation_field.dart';

export 'package:tentura/ui/bloc/state_base.dart';

part 'constellation_state.freezed.dart';

enum ConstellationViewMode {
  map,
  text,
}

enum ConstellationPlacementPhase {
  idle,
  draggingExisting,
  draggingNew,
  composing,
}

/// What «Rearrange everyone» would do, computed without moving or writing
/// anything: how many people end up elsewhere and where each pinned node goes.
@immutable
final class ConstellationRearrangePreview {
  const ConstellationRearrangePreview({
    required this.movingCount,
    required this.pinnedWrites,
  });

  final int movingCount;

  /// The new stored position of every pinned node Apply writes.
  final Map<ConstellationAnchorTarget, ConstellationAnchorPosition>
  pinnedWrites;
}

@freezed
abstract class ConstellationState extends StateBase with _$ConstellationState {
  const factory ConstellationState({
    @Default(StateIsLoading()) StateStatus status,
    DateTime? loadedAt,
    ConstellationField? field,
    ConstellationComposedPresentation? composition,
    ConstellationPathResolution? paths,
    @Default(<String>{}) Set<String> keptPeerIds,
    @Default(false) bool capped,
    @Default(<String>{}) Set<String> filterCapabilitySlugs,
    @Default(LocationFilter.any) LocationFilter filterLocation,
    @Default(TimingFilterAny()) TimingFilter filterTiming,
    @Default(ActivityRecencyFilterAny())
    ActivityRecencyFilter filterActivityRecency,
    @Default(true) bool filterIncludeUnspecified,
    @Default(ConstellationFieldMembershipFilters.defaults)
    ConstellationFieldMembershipFilters membershipFilters,
    @Default(<String>{}) Set<String> expandedPersonIds,
    String? selectedPersonId,
    String? selectedRequestId,
    String? selectedPhantomId,
    @Default(ConstellationViewMode.map) ConstellationViewMode viewMode,
    @Default(0) int graphRevision,
    Object? loadError,
    @Default(0) int loadGeneration,
    @Default(ConstellationPlacementPhase.idle)
    ConstellationPlacementPhase placementPhase,
    @Default(false) bool isComposing,
    ConstellationAnchorTarget? activePlacementTarget,
    String? placementFailureMessage,
    String? graphLayoutFailureMessage,
    @Default(false) bool syncPending,

    /// What the field shows (#645); kept per viewer on this device.
    @Default(ConstellationVisibility.all) ConstellationVisibility visibility,

    /// The tag view over the Field, null on the Field itself; it never
    /// touches the composition.
    ConstellationTagView? tagView,

    /// A previewed «Rearrange everyone»; the Field is not touched until Apply.
    ConstellationRearrangePreview? rearrangePreview,

    /// Full forward tree overlay (#774 31ve.6): session-local, not persisted.
    ConstellationForwardTreeOverlay? forwardTreeOverlay,

    /// Effective personal Field hides (`fieldHiddenItems`), #255 l9k5.7.
    @Default(0) int hiddenByYouCount,
    @Default(<String>{}) Set<String> hiddenPersonIds,

    /// Shared «Not on Tentura yet» entries hidden from this viewer's Field.
    @Default(0) int hiddenSharedPlaceholderCount,

    /// Stored show/hide chips have been read for this session (#1047).
    @Default(false) bool visibilityRestored,

    /// «Not on Tentura yet» people created this session until the viewer opens
    /// them (#1369); survives field reloads, cleared on select.
    @Default(<String>{}) Set<String> sessionNewOnFieldIds,
  }) = _ConstellationState;

  const ConstellationState._();

  bool get hasContextPanel =>
      forwardTreeOverlay == null &&
      (selectedPersonId != null ||
          selectedRequestId != null ||
          selectedPhantomId != null);

  MapPlaceholder? get selectedMapPlaceholder {
    final id = selectedPhantomId;
    if (id == null) return null;
    return field?.mapPlaceholders.firstWhereOrNull((person) => person.id == id);
  }

  ConstellationFilters get filters => (
    capabilitySlugs: filterCapabilitySlugs,
    location: filterLocation,
    timing: filterTiming,
    activityRecency: filterActivityRecency,
    includeUnspecified: filterIncludeUnspecified,
  );

  ConstellationAnchorProjection? get confirmedProjection =>
      field?.resolvedAnchorProjection;

  /// Whether the user has placed any node in this field, confirmed or pending.
  bool get hasUserPlacements =>
      composition?.anchorOverlay.anchors.isNotEmpty ?? false;

  bool get hasPendingPlacementWrite =>
      placementPhase == ConstellationPlacementPhase.draggingExisting ||
      placementPhase == ConstellationPlacementPhase.draggingNew;

  ConstellationFieldResolved? get resolvedField {
    final loadedField = field;
    final loadedPaths = paths;
    final loadedComposition = composition;
    if (loadedField == null ||
        loadedPaths == null ||
        loadedComposition == null) {
      return null;
    }
    return (
      field: loadedField,
      composition: loadedComposition,
      paths: loadedPaths,
      keptPeerIds: keptPeerIds,
      droppedHolderIds: loadedComposition.droppedHolderIds,
      capped: capped,
    );
  }
}
