import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:auto_route/auto_route.dart';
import 'package:tentura/ui/navigation/home_tab.dart';
import 'package:tentura/app/router/root_router.gr.dart';
import 'package:tentura/features/home/ui/widget/own_paused_chip.dart';
import 'package:tentura/features/home/ui/widget/home_shell_chrome_listenable.dart';
import 'package:tentura/ui/widget/lazy_write_timeout_notice.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/scene/constellation_zoom_level_controller.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_view_case.dart';
import 'package:tentura/features/graph/domain/use_case/graph_trust_write_case.dart';
import 'package:tentura/features/graph/ui/widget/graph_trust_write_notices.dart';
import 'package:tentura/domain/port/clock_port.dart';
import 'package:tentura/domain/port/wake_up_port.dart';
import 'package:tentura/domain/scheduling/adaptive_slice_controller.dart';
import 'package:tentura/ui/util/frame_slice_scheduler.dart';
import 'package:tentura/ui/util/rearrange_preview_scheduler.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../domain/use_case/constellation_member_webs_case.dart';
import '../../domain/use_case/constellation_mutual_trust_case.dart';
import '../../domain/use_case/constellation_new_people_case.dart';
import '../../domain/use_case/constellation_trust_chain_case.dart';
import '../../domain/use_case/constellation_tag_magnet_case.dart';
import '../../domain/use_case/constellation_anchor_case.dart';
import '../../domain/use_case/constellation_placement_case.dart';
import '../../domain/use_case/constellation_field_store_case.dart';
import '../../domain/use_case/constellation_field_hide_case.dart';
import '../../domain/use_case/constellation_field_search_case.dart';
import '../../domain/use_case/constellation_person_field_items_case.dart';
import '../../domain/use_case/constellation_visibility_case.dart';
import '../util/layout_geometry_adapters.dart';
import '../../domain/constellation_presence.dart';
import '../bloc/constellation_composer_cubit.dart';
import '../bloc/constellation_cubit.dart';
import '../bloc/field_dashboard_cubit.dart';
import '../../domain/use_case/field_dashboard_case.dart';
import '../bloc/constellation_presence_cubit.dart';
import '../bloc/constellation_selection_cubit.dart';
import '../bloc/constellation_tag_lens_cubit.dart';
import '../scene/constellation_scene_controller.dart';
import '../util/constellation_focus_request.dart';
import '../util/constellation_forward_tree_request.dart';
import '../util/field_arranging_browser_back.dart';
import '../widget/constellation_app_bar.dart';
import '../widget/constellation_arranging_toolbar.dart';
import '../widget/constellation_body.dart';
import '../widget/constellation_create_entry.dart';
import '../widget/constellation_no_contacts.dart';
import '../widget/constellation_field_search_layout.dart';
import '../widget/constellation_selection_layers.dart';
import '../widget/field_collapsing_app_bar.dart';

@RoutePage()
class ConstellationScreen extends StatefulWidget implements AutoRouteWrapper {
  const ConstellationScreen({super.key});

  @override
  Widget wrappedRoute(BuildContext context) =>
      context.read<ConstellationCubit?>() == null ? session(this) : this;

  /// The tab owns the session, not a particular page on its stack.
  static Widget session(Widget child) => localScreenCubitScope(
    // `ConstellationCubit`/`GraphPersonContextCubit` capture `viewer` once,
    // at construction time, not reactively — so if this screen is the very
    // first thing built after a cold load (e.g. a deep link straight into
    // this tab, before `ProfileCubit`'s own async fetch resolves), a
    // synchronous `GetIt.I<ProfileCubit>().state.profile` read would freeze
    // in an empty placeholder (empty id, empty display name) for the whole
    // Cubit's lifetime. Gate construction on the profile actually being
    // loaded instead.
    child: BlocBuilder<ProfileCubit, ProfileState>(
      bloc: GetIt.I<ProfileCubit>(),
      buildWhen: (previous, current) =>
          previous.profile.id != current.profile.id,
      builder: (context, profileState) {
        final viewer = profileState.profile;
        if (viewer.id.isEmpty) {
          return const Center(child: TenturaCircularProgress());
        }
        return BlocProvider(
          // Recreate the entire session on account change.
          key: PageStorageKey(viewer.id),
          create: (_) {
            final layoutSlicer = FrameSliceScheduler(
              clock: GetIt.I<ClockPort>(),
              wakeUpPort: GetIt.I<WakeUpPort>(),
              controller: AdaptiveSliceController(
                initialUnitCost: const Duration(microseconds: 100),
              ),
            );
            final rearrangeSlicer = FrameSliceRearrangePreviewScheduler(
              FrameSliceScheduler(
                clock: GetIt.I<ClockPort>(),
                wakeUpPort: GetIt.I<WakeUpPort>(),
                controller: AdaptiveSliceController(
                  initialUnitCost: const Duration(microseconds: 100),
                ),
              ),
            );
            return ConstellationCubit(
              initialViewMode: ConstellationViewMode.overview,
              case_: GetIt.I<ConstellationFieldStoreCase>(),
              anchorCase: GetIt.I<ConstellationAnchorCase>(),
              placementCase: GetIt.I<ConstellationPlacementCase>(),
              memberWebsCase: GetIt.I<ConstellationMemberWebsCase>(),
              visibilityCase: GetIt.I<ConstellationVisibilityCase>(),
              fieldHideCase: GetIt.I<ConstellationFieldHideCase>(),
              fieldSearchCase: GetIt.I<ConstellationFieldSearchCase>(),
              personFieldItemsCase:
                  GetIt.I<ConstellationPersonFieldItemsCase>(),
              mutualTrustCase: GetIt.I<ConstellationMutualTrustCase>(),
              trustChainCase: GetIt.I<ConstellationTrustChainCase>(),
              newPeopleCase: GetIt.I<ConstellationNewPeopleCase>(),
              tagMagnetCase: GetIt.I<ConstellationTagMagnetCase>(),
              ownTagIdsOf: GetIt.I.isRegistered<PeopleTagsCase>()
                  ? GetIt.I<PeopleTagsCase>().tagsOfPerson
                  : null,
              peopleInTag: GetIt.I.isRegistered<PeopleTagsCase>()
                  ? GetIt.I<PeopleTagsCase>().peopleInTag
                  : null,
              viewer: viewer,
              scene: ConstellationSceneController(
                slicer: layoutSlicer,
                rearrangePreviewScheduler: rearrangeSlicer,
              ),
            );
          },
          child: MultiBlocProvider(
            providers: [
              BlocProvider(
                create: (context) {
                  final field = context.read<ConstellationCubit>();
                  return FieldDashboardCubit(
                    dashboardCase: GetIt.I<FieldDashboardCase>(),
                    hideCase: field.fieldHideCase,
                    viewerId: viewer.id,
                    initial: field.state.field,
                    now: GetIt.I<ClockPort>().now,
                  );
                },
              ),
              BlocProvider(create: (_) => ConstellationSelectionCubit()),
              BlocProvider(
                create: (_) => GetIt.I.isRegistered<PeopleTagsCase>()
                    ? ConstellationTagLensCubit(
                        ownTagIdsOf: GetIt.I<PeopleTagsCase>().tagsOfPerson,
                      )
                    : ConstellationTagLensCubit(),
              ),
              // Friends' presence on the field: watched for the people on
              // it, re-diffed only when the field or its composition change.
              BlocProvider(
                lazy: false,
                create: (context) {
                  final constellation = context.read<ConstellationCubit>();
                  Set<String> watchIdsOf(ConstellationState state) =>
                      constellationPresenceWatchIds(
                        field: state.field,
                        composition: state.composition,
                        viewerId: viewer.id,
                      );
                  return ConstellationPresenceCubit(
                    initialWatchIds: watchIdsOf(constellation.state),
                    watchIds: constellation.stream
                        .distinct(
                          (a, b) =>
                              identical(a.field, b.field) &&
                              identical(a.composition, b.composition),
                        )
                        .map(watchIdsOf),
                  );
                },
              ),
              BlocProvider(
                create: (context) => GraphPersonContextCubit(
                  profileViewCase: GetIt.I<ProfileViewCase>(),
                  trustWriteCase: GetIt.I<GraphTrustWriteCase>(),
                  viewerId: viewer.id,
                ),
              ),
              BlocProvider(
                create: (context) {
                  final constellation = context.read<ConstellationCubit>();
                  return ConstellationComposerCubit(
                    positions: const {},
                    eligible: const {},
                    peopleSnapshot: constellation.composerPeople,
                    personName: constellation.composerPersonName,
                    createCubitFactory: (kind) => BeaconCreateCubit(kind: kind),
                    forwardCubitFactory: (beaconId) =>
                        ForwardCubit(beaconId: beaconId, embedded: true),
                  );
                },
              ),
            ],
            child: BlocListener<ConstellationCubit, ConstellationState>(
              listenWhen: (a, b) => !identical(a.field, b.field),
              listener: (context, state) =>
                  context.read<FieldDashboardCubit>().replaceField(state.field),
              child: child,
            ),
          ),
        );
      },
    ),
  );

  @override
  State<ConstellationScreen> createState() => _ConstellationScreenState();
}

class _ConstellationScreenState extends State<ConstellationScreen> {
  bool _legendExpanded = false;
  bool _fieldContextSheetExpanded = false;

  void _toggleLegend() => setState(() => _legendExpanded = !_legendExpanded);

  void _onFieldContextSheetExpanded(bool expanded) {
    if (_fieldContextSheetExpanded == expanded) {
      return;
    }
    setState(() => _fieldContextSheetExpanded = expanded);
  }

  final _focusRequest = ConstellationFocusRequest.instance;
  final _forwardTreeRequest = ConstellationForwardTreeRequest.instance;

  StackRouter? _rootRouter;
  TabsRouter? _homeTabs;

  /// Whether the Field tab was the active Home tab at the last sync.
  bool? _tabWasActive;
  bool _fieldVisible = false;
  HomeBottomSlot? _chrome;
  ({Widget bar, ConstellationMultiSelection state})? _actions;

  void _syncActions() {
    final chrome = _chrome;
    if (chrome == null) return;
    final field = context.read<ConstellationCubit>();
    final selection = maybeConstellationSelection(context);
    final state = selection?.state;
    if (!_fieldVisible ||
        field.state.field == null ||
        field.state.isComposing ||
        selection == null ||
        state == null ||
        state.choosing ||
        (state.arranging
            ? !ConstellationNoContactsBanner.showsNoAccounts(
                field.state,
                field.viewerId,
              )
            : state.isEmpty)) {
      _removeActions();
      return;
    }
    if (identical(_actions?.state, state)) return;
    // The compact notice and filters need the whole width of the map.
    // Home owns this slot outside the Field's selection provider.
    final actions = state.arranging
        ? BlocProvider.value(
            value: selection,
            child: ConstellationArrangingToolbar(
              cubit: field,
              topEmbedded: true,
              sharedRow: WindowClass.compact,
            ),
          )
        : ConstellationSelectionBar(
            cubit: field,
            slot: (selection: selection, state: state),
          );
    _actions = (bar: actions, state: state);
    chrome.showBottom(HomeTab.constellation, actions);
  }

  void _removeActions() {
    if (_actions case final actions?) _chrome?.removeBottom(actions.bar);
    _actions = null;
  }

  /// The root's URL history. A root route popped by its navigator (the back
  /// button, a swipe, `maybePop`) leaves through `StackRouter.onPopPage`,
  /// which rebuilds the URL but does not notify the root router itself.
  Listenable? _history;

  /// Whether the field is already in the composing phase for the composer.
  bool _composing = false;

  late final GraphController<NodeDetails, EdgeDetails> _graphController;

  late final ConstellationFieldSearchSession _fieldSearch;
  bool _searching = false;

  void _onFieldSearch() {
    if (_searching == _fieldSearch.isOpen) return;
    _searching = _fieldSearch.isOpen;
    _syncArrangingBrowserBackSentinel();
  }

  // The one zoom-level owner the map body and its overlay both read.
  final _zoomLevel = ConstellationZoomLevelController();

  @override
  void initState() {
    super.initState();
    final field = context.read<ConstellationCubit>();
    final selection = maybeConstellationSelection(context);
    if (selection != null) {
      field.sectorActive = () => selection.state.sector != null;
      selection
        ..cancelRearrangePreview = field.cancelRearrangePreview
        ..canStartLayoutPreview = () => field.canStartLayoutPreview;
    }
    // People positions reach the composer from the interaction layer, so a
    // drag or a layout move never recomposes the field.
    _fieldSearch = field.fieldSearch..addListener(_onFieldSearch);
    _graphController = field.graphController
      ..addListener(_syncComposerPersonPositions);
    FocusManager.instance.addLateKeyEventHandler(_onUnclaimedKey);
    _focusRequest.pending.addListener(_takeFocusRequest);
    _forwardTreeRequest.pending.addListener(_takeForwardTreeRequest);
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeFocusRequest());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // No router (isolated widget tests): treated as always visible.
    final root = StackRouterScope.of(context)?.controller.root;
    final tabs = root?.innerRouterOf<TabsRouter>(HomeRoute.name);
    final history = root?.navigationHistory;
    if (!identical(root, _rootRouter) ||
        !identical(tabs, _homeTabs) ||
        !identical(history, _history)) {
      _rootRouter?.removeListener(_syncVisibility);
      _homeTabs?.removeListener(_syncVisibility);
      _history?.removeListener(_syncVisibility);
      _rootRouter = root?..addListener(_syncVisibility);
      _homeTabs = tabs?..addListener(_syncVisibility);
      _history = history?..addListener(_syncVisibility);
    }
    final chrome = context.windowClass == WindowClass.compact
        ? context.read<HomeBottomSlot?>()
        : null;
    if (chrome != _chrome) {
      _removeActions();
      _chrome = chrome;
    }
    _syncVisibility();
    // ModalRoute.isCurrentOf also subscribes us to the sheet closing.
    if (_fieldVisible) _syncArrangingBrowserBackSentinel();
  }

  bool _dismissFieldMode() {
    if (!_fieldVisible || ModalRoute.isCurrentOf(context) == false) {
      return false;
    }
    final field = context.read<ConstellationCubit>();
    if (field.state.forwardTreeOverlay != null) {
      field.exitForwardTreeMode();
      return true;
    }
    if (_fieldSearch.back()) return true;
    final selection = maybeConstellationSelection(context);
    return selection != null &&
        selection.state.handlesBack &&
        selection.escape();
  }

  /// Escape with nothing focused in the map: the person or Request panel
  /// closes (#680) once there is no Field mode left to step out of.
  bool _closeContextPanel() {
    if (!_fieldVisible || ModalRoute.isCurrentOf(context) == false) {
      return false;
    }
    final field = context.read<ConstellationCubit>();
    if (!field.state.hasContextPanel ||
        field.state.isComposing ||
        field.state.placementPhase != ConstellationPlacementPhase.idle) {
      return false;
    }
    field.clearInspection();
    return true;
  }

  // On web the root scope can own focus after the sector controls replace
  // the selection row. Only handle Escape and Tab left unclaimed by focused
  // widgets: the app's own Tab traversal is below the root scope, so there
  // Tab would otherwise do nothing.
  KeyEventResult _onUnclaimedKey(KeyEvent event) {
    final focus = FocusManager.instance;
    // The preview of a result leaves the focus wherever the result had been.
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        _fieldSearch.isOpen &&
        _dismissFieldMode()) {
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent || focus.primaryFocus != focus.rootScope) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape &&
        (_dismissFieldMode() || _closeContextPanel())) {
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.tab &&
        _fieldVisible &&
        ModalRoute.isCurrentOf(context) != false) {
      // As the browser's own Tab would: onto the first (Shift: last) stop,
      // scrolled into view as the app's traversal does from there on.
      final stops = focus.rootScope.traversalDescendants.where(
        (node) => node.canRequestFocus && node.context != null,
      );
      final backwards = HardwareKeyboard.instance.isShiftPressed;
      final stop = backwards ? stops.lastOrNull : stops.firstOrNull;
      if (stop == null) return KeyEventResult.ignored;
      FocusTraversalPolicy.defaultTraversalRequestFocusCallback(
        stop,
        alignmentPolicy: backwards
            ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
            : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _syncArrangingBrowserBackSentinel() {
    if (!mounted) return;
    final selection = maybeConstellationSelection(context);
    final field = context.read<ConstellationCubit>();
    final treeOpen = field.state.forwardTreeOverlay != null;
    syncFieldArrangingBrowserBackSentinel(
      arranging:
          _fieldVisible &&
          (treeOpen ||
              _fieldSearch.isOpen ||
              (selection?.state.handlesBack ?? false)),
      onPopWhileArranging: ModalRoute.isCurrentOf(context) == false
          ? null
          : _onBrowserBack,
    );
  }

  void _onBrowserBack() {
    _dismissFieldMode();
    // A preview can close without changing the selection mode.
    _syncArrangingBrowserBackSentinel();
  }

  @override
  void dispose() {
    _removeActions();
    syncFieldArrangingBrowserBackSentinel(
      arranging: false,
      onPopWhileArranging: () {},
    );
    FocusManager.instance.removeLateKeyEventHandler(_onUnclaimedKey);
    _fieldSearch.removeListener(_onFieldSearch);
    _graphController.removeListener(_syncComposerPersonPositions);
    _rootRouter?.removeListener(_syncVisibility);
    _homeTabs?.removeListener(_syncVisibility);
    _history?.removeListener(_syncVisibility);
    _focusRequest.pending.removeListener(_takeFocusRequest);
    _forwardTreeRequest.pending.removeListener(_takeForwardTreeRequest);
    _zoomLevel.dispose();
    super.dispose();
  }

  /// The field is visible while the Constellation tab is active and no root
  /// route (a Request, a profile, …) covers Home. Hidden, it stops fetching
  /// and watching presence.
  void _syncVisibility() {
    if (!mounted) return;
    final tabs = _homeTabs;
    final root = _rootRouter;
    final tabActive =
        tabs == null ||
        tabs.activeIndex == HomeTabSpec.forTab(HomeTab.constellation).index;
    final homeOnTop = root == null || root.current.name == HomeRoute.name;
    final visible = tabActive && homeOnTop;
    // Tabs, root and history may all notify for one navigation. Cancel only
    // once: leaving Choose can reveal an Arrange session to resume on return.
    if (_fieldVisible != visible) {
      _fieldVisible = visible;
      if (visible) {
        _takeForwardTreeRequest();
      } else {
        _leaveForwardTree();
        maybeConstellationSelection(context)?.exitArrangingForNavigation();
        // The search waits for the way back; its Back entry must not undo the
        // navigation.
        if (_fieldSearch.isOpen) {
          onFieldArrangingExitForNavigation();
        }
      }
      _syncArrangingBrowserBackSentinel();
    }
    final cubit = context.read<ConstellationCubit>();
    // Back on the Field tab from another tab: a new visit starts fitted.
    if (_tabWasActive == false &&
        tabActive &&
        _forwardTreeRequest.pendingPayload == null) {
      cubit.startFieldVisit();
    }
    _tabWasActive = tabActive;
    cubit.setVisible(visible);
    _syncActions();
    // Hidden, the field asks for nobody's presence either.
    context.read<ConstellationPresenceCubit?>()?.setVisible(visible);
  }

  void _syncComposerPersonPositions() {
    if (!mounted) return;
    final composer = maybeConstellationComposer(context);
    if (composer == null || composer.isClosed || composer.createCubit == null) {
      return;
    }
    composer.updatePersonPositions(_personPositions());
  }

  Map<String, Offset> _personPositions() {
    final snapshot = _graphController.renderSnapshot;
    return {
      for (final entry in snapshot.topology.nodesById.entries)
        if (entry.value.payload case FieldPersonNode(:final id))
          if (snapshot.resolvePosition(entry.key) case final position?)
            id: Offset(position.x, position.y),
    };
  }

  /// Focuses a beacon another screen asked for, once the field is loaded.
  void _takeFocusRequest() {
    if (!mounted || _focusRequest.pending.value == null) return;
    final cubit = context.read<ConstellationCubit>();
    if (cubit.state.status is! StateIsSuccess || cubit.state.isComposing) {
      return;
    }
    final beaconId = _focusRequest.take();
    if (beaconId == null) return;
    cubit.setViewMode(ConstellationViewMode.map);
    // A frame later, so a field that has just loaded is laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final tt = context.tt;
      final compact = context.windowClass == WindowClass.compact;
      final effectiveAppBarHeight = compact && _fieldContextSheetExpanded
          ? 0.0
          : tt.appBarHeight;
      // Home already laid out this page above the actual bottom slot.
      final mapBodyHeight =
          (context.size?.height ?? MediaQuery.sizeOf(context).height) -
          effectiveAppBarHeight;
      cubit.focusBeacon(
        beaconId,
        insets: cubit.fieldCameraViewportInsets(
          context,
          contextPanelVisible: true,
          compactSheetHeight: context.windowClass == WindowClass.compact
              ? mapBodyHeight * tt.fieldSheetPeekFraction
              : 0,
        ),
      );
    });
  }

  void _takeForwardTreeRequest() {
    if (!mounted ||
        !_fieldVisible ||
        _forwardTreeRequest.pendingPayload == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_fieldVisible) return;
      final field = context.read<ConstellationCubit>();
      final state = field.state;
      if (state.status is! StateIsSuccess ||
          state.field == null ||
          state.isComposing) {
        return;
      }
      final payload = _forwardTreeRequest.take();
      if (payload == null) return;
      unawaited(
        field.enterForwardTreeMode(
          beaconId: payload.beaconId,
          helpOffererFocusId: payload.helpOffererId,
        ),
      );
    });
  }

  void _leaveForwardTree() {
    _forwardTreeRequest.take();
    final field = context.read<ConstellationCubit>();
    if (field.state.forwardTreeOverlay == null) return;
    // Deactivation can run during build. Restore the camera only after the
    // departing map and its camera listeners have detached.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_fieldVisible) field.exitForwardTreeMode();
    });
  }

  @override
  void deactivate() {
    if (_fieldVisible) _leaveForwardTree();
    maybeConstellationSelection(context)?.exitArrangingForNavigation();
    final cubit = context.read<ConstellationCubit>();
    if (!cubit.state.isComposing) {
      cubit.onRouteLeave();
    }
    super.deactivate();
  }

  @override
  Widget build(BuildContext context) {
    final composer = maybeConstellationComposer(context);
    final selection = maybeConstellationSelection(context);
    return MultiBlocListener(
      listeners: [
        BlocListener<ConstellationCubit, ConstellationState>(
          listenWhen: (previous, current) =>
              previous.isComposing != current.isComposing ||
              previous.field != current.field ||
              previous.viewMode != current.viewMode ||
              previous.tagView != current.tagView,
          listener: (_, _) => _syncActions(),
        ),
        // Only compact Home switches between map actions and bottom tabs.
        // Check the width when it fires: a listener that comes and goes with
        // the window class would change the tree depth and remount the Field
        // on every compact <-> wide resize.
        if (selection != null)
          BlocListener<ConstellationCubit, ConstellationState>(
            listenWhen: (previous, current) =>
                previous.viewMode != current.viewMode &&
                current.viewMode == ConstellationViewMode.overview,
            listener: (context, _) {
              if (context.windowClass == WindowClass.compact) {
                selection.clear();
              }
            },
          ),
        if (composer != null)
          BlocListener<ConstellationComposerCubit, ConstellationComposerState>(
            bloc: composer,
            // The scene is recomposed only when the session starts or ends or
            // who can be addressed changes; a moving draft or person is not.
            listenWhen: (prev, curr) =>
                _composing != (composer.createCubit != null) ||
                !setEquals(prev.eligible, curr.eligible),
            listener: (context, selection) {
              final constellation = context.read<ConstellationCubit>();
              _composing = composer.createCubit != null;
              if (!_composing) {
                constellation.exitComposing();
                unawaited(constellation.load());
              } else {
                context
                    .read<ConstellationSelectionCubit>()
                    .exitArrangingForNavigation();
                constellation.enterComposing(
                  draftCentre: selection.center.offset,
                  candidateIds: selection.eligible,
                  selectedIds: selection.selected,
                  onToggle: composer.toggleMapRecipient,
                );
              }
            },
          ),
        if (composer != null)
          BlocListener<ConstellationComposerCubit, ConstellationComposerState>(
            bloc: composer,
            listenWhen: (prev, curr) =>
                prev.center != curr.center ||
                !setEquals(prev.selected, curr.selected),
            listener: (context, selection) =>
                context.read<ConstellationCubit>().followComposer(
                  draftCentre: selection.center.offset,
                  selectedIds: selection.selected,
                ),
          ),
        if (composer != null)
          BlocListener<ConstellationCubit, ConstellationState>(
            listenWhen: (prev, curr) =>
                !identical(prev.field, curr.field) && curr.isComposing,
            listener: (context, _) => composer.refreshPeople(),
          ),
        BlocListener<ConstellationCubit, ConstellationState>(
          listenWhen: (prev, curr) =>
              prev.status is! StateIsSuccess && curr.status is StateIsSuccess,
          listener: (context, _) {
            _takeFocusRequest();
            _takeForwardTreeRequest();
          },
        ),
        BlocListener<ConstellationCubit, ConstellationState>(
          listenWhen: (prev, curr) =>
              (prev.forwardTreeOverlay == null) !=
              (curr.forwardTreeOverlay == null),
          listener: (_, state) {
            if (state.forwardTreeOverlay == null) {
              _syncArrangingBrowserBackSentinel();
              return;
            }
            // The router reports the new tab URL at the end of its frame.
            // Push the tree's Back entry from the mounted overlay frame,
            // otherwise the sentinel duplicates the tab we just left.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _syncArrangingBrowserBackSentinel();
            });
          },
        ),
        BlocListener<HomeTabReselectCubit, HomeTabReselectState>(
          listenWhen: (prev, curr) =>
              prev.constellationReselectCount !=
              curr.constellationReselectCount,
          listener: (context, _) {
            unawaited(context.read<ConstellationCubit>().load());
          },
        ),
      ],
      child: _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    final selectionCubit = maybeConstellationSelection(context);
    final compact = context.windowClass == WindowClass.compact;
    final topBar = TenturaTopBar.of(
      context,
      title: const SizedBox.shrink(),
      contentMaxWidth: MediaQuery.sizeOf(context).width >= 960
          ? TenturaSpacing.composerContentMaxWidth
          : null,
      row: ConstellationAppBarRow(
        legendExpanded: _legendExpanded,
        onToggleLegend: _toggleLegend,
      ),
      account: OwnPausedChip.compactToolbar(context),
    );
    final scaffold = ConstellationFieldSearchLayout(
      child: Scaffold(
        // Keep the keyboard inset visible to the compact sheet while sizing the
        // map body above it.
        resizeToAvoidBottomInset: !compact,
        appBar: FieldCollapsingAppBar(
          key: const Key('field.context_sheet.app_bar'),
          collapsed: compact && _fieldContextSheetExpanded,
          bar: topBar,
        ),
        body: GraphTrustWriteNotices(
          child: LazyWriteTimeoutNotice(
            notices: context.read<ConstellationCubit>().lazyWriteNotices,
            child: RepositoryProvider<ConstellationZoomLevelController>.value(
              value: _zoomLevel,
              child: TenturaFullBleed(
                child: Padding(
                  padding: EdgeInsets.only(
                    bottom: compact
                        ? MediaQuery.viewInsetsOf(context).bottom
                        : 0,
                  ),
                  child: ConstellationBody(
                    legendExpanded: _legendExpanded,
                    onToggleLegend: _toggleLegend,
                    onFieldContextSheetExpandedChanged: compact
                        ? _onFieldContextSheetExpanded
                        : null,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final treeOpen = context.select<ConstellationCubit, bool>(
      (field) => field.state.forwardTreeOverlay != null,
    );
    if (selectionCubit == null) return scaffold;
    return BlocConsumer<
      ConstellationSelectionCubit,
      ConstellationMultiSelection
    >(
      bloc: selectionCubit,
      // A pop consumes the sentinel even if it only closes a sector or
      // Choose. Re-arm it whenever the underlying interaction still owns Back.
      listener: (_, _) {
        _syncActions();
        _syncArrangingBrowserBackSentinel();
      },
      builder: (context, selectionState) {
        Widget child = ListenableBuilder(
          listenable: _fieldSearch,
          builder: (context, _) => PopScope(
            canPop:
                !treeOpen &&
                !_fieldSearch.isOpen &&
                !selectionState.handlesBack,
            onPopInvokedWithResult: (didPop, result) {
              if (!didPop) _dismissFieldMode();
            },
            child: scaffold,
          ),
        );
        if (Router.maybeOf(context) != null) {
          child = BackButtonListener(
            onBackButtonPressed: () async => _dismissFieldMode(),
            child: child,
          );
        }
        return child;
      },
    );
  }
}
