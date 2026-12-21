import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_tag_lens_cubit.dart';
import 'package:tentura/features/constellation/ui/scene/constellation_zoom_level_controller.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/ui/util/graph_scene_ids.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/features/post_view/ui/post_remaining_label.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';

import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import '../../domain/constellation_field_unread_glow.dart';
import '../../domain/constellation_post_fade.dart';
import '../../domain/constellation_trust_badge.dart';
import '../../domain/constellation_trust_chain.dart';
import '../../domain/entity/constellation_field.dart';
import '../bloc/constellation_cubit.dart';
import '../bloc/constellation_presence_cubit.dart';
import '../util/constellation_presentation_frame.dart';
import '../util/constellation_tap_resolver.dart';
import 'constellation_field_new_ring_layer.dart';
import 'constellation_field_unread_glow_layer.dart';
import 'constellation_node_ring_layer.dart';
import 'constellation_node_semantics.dart';
import 'constellation_overflow_group.dart';
import 'constellation_presence_halo_layer.dart';
import 'constellation_request_status_marker.dart';
import 'constellation_request_label.dart';

Size measureConstellationLabelPlate({
  required String text,
  required TextStyle style,
  required int maxLines,
  required double plateWidth,
  required EdgeInsets padding,
  required TextScaler textScaler,
  required TextDirection direction,
}) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    maxLines: maxLines,
    ellipsis: '…',
    textDirection: direction,
    textScaler: textScaler,
  )..layout(maxWidth: plateWidth - padding.horizontal);
  return Size(
    painter.width + padding.horizontal,
    painter.height + padding.vertical,
  );
}

/// One visual line for a map label plate; keeps a reserved second line free (#248).
String ellipsizeConstellationLabelLine(
  String text, {
  required TextStyle style,
  required double maxWidth,
  required TextScaler textScaler,
  required TextDirection direction,
}) {
  if (text.isEmpty) return text;
  final painter = TextPainter(
    textDirection: direction,
    textScaler: textScaler,
    maxLines: 1,
    ellipsis: '…',
  );
  for (var end = text.length; end >= 0; end--) {
    final candidate = end == text.length ? text : '${text.substring(0, end)}…';
    painter
      ..text = TextSpan(text: candidate, style: style)
      ..layout(maxWidth: maxWidth);
    if (!painter.didExceedMaxLines) return candidate;
  }
  return '…';
}

class ConstellationViewportOverlay extends StatefulWidget {
  const ConstellationViewportOverlay({
    required this.cubit,
    required this.frameHolder,
    this.peopleTags,
    this.collapseBottomInset = 0,
    super.key,
  });

  final ConstellationCubit cubit;
  final ConstellationPresentationFrameHolder frameHolder;
  final PeopleTagsCase? peopleTags;
  final double collapseBottomInset;

  @override
  State<ConstellationViewportOverlay> createState() =>
      _ConstellationViewportOverlayState();
}

class _ConstellationViewportOverlayState
    extends State<ConstellationViewportOverlay> {
  late final ConstellationZoomLevelController _zoom;
  ConstellationDetailLevel get _detail => _zoom.value;
  final Map<(String, int, double, double), Size> _labelMeasureCache = {};
  Locale? _cacheLocale;
  Brightness? _cacheBrightness;
  double? _cacheTextScaleKey;
  List<Object?>? _placementKey;
  ConstellationPresentationFrame? _placementFrame;
  Offset _placementOrigin = Offset.zero;
  // Label plates at `_placementOrigin`; a pan only translates this layer.
  Widget? _labelLayer;
  // Chip widgets built for the same placement; a pan only moves their rects.
  final _chipByAuthor = <String, Widget>{};
  List<Object?>? _chipKey;
  // Scale and viewport size: the camera facts a translation leaves alone.
  late final ValueNotifier<(double, Size?)> _cameraShape;
  // Bumped by every scene change except a pure drag move of the same nodes.
  final _structure = ValueNotifier<int>(0);
  // Drives the cheap per-move layer: camera pans and drag moves.
  final _frameTick = ValueNotifier<int>(0);
  late GraphSceneSnapshot<NodeDetails, EdgeDetails> _seenSnapshot;
  // Dragged nodes at placement time: their scene point and cached plate.
  final _placementScene = <GraphNodeId, Offset>{};
  // Nodes a layout transition moves, at placement time; their cached plates
  // shift in place so the layer is not rebuilt per frame.
  final _transitionScene = <GraphNodeId, Offset>{};
  // Bumped by transition frames only: shifts the plates of _transitionScene.
  final _transitionTick = ValueNotifier<int>(0);
  // Plate widgets by node: an identical widget instance is not rebuilt when
  // the label layer is re-placed, so a layout transition keeps them as built.
  final _plateCache =
      <
        GraphNodeId,
        ((String, int, double, TextStyle, EdgeInsets, TenturaTone?), Widget)
      >{};
  final _draggedPlates = <GraphNodeId, Widget>{};
  final _chipAuthorGraphId = <String, GraphNodeId>{};

  @override
  void initState() {
    super.initState();
    _zoom = context.read<ConstellationZoomLevelController>();
    final controller = widget.cubit.graphController;
    _cameraShape = ValueNotifier(_shapeOf(controller));
    _seenSnapshot = controller.renderSnapshot;
    controller.cameraRevision.addListener(_onCamera);
    controller.addListener(_onController);
    _lens = maybeConstellationTagLens(context);
    _lensSubscription = _lens?.stream.listen((_) => _structure.value++);
    _tagsSubscription = widget.peopleTags?.changes.listen(
      (_) => _structure.value++,
    );
    RelativeTimeClock.instance.addListener(_onRelativeClock);
  }

  void _onRelativeClock() {
    if (mounted) setState(() {});
  }

  StreamSubscription<void>? _tagsSubscription;
  ConstellationTagLensCubit? _lens;
  StreamSubscription<ConstellationTagFilter>? _lensSubscription;

  /// Whether the tag lens is on and holds [personId] (their own tags).
  bool _matchesSelectedTag(String personId) {
    final lens = _lens;
    final person = widget.cubit.fieldPersonById(personId);
    return lens != null &&
        person != null &&
        !lens.state.isEmpty &&
        lens.state.matches(person, ownTagIds: lens.ownTagIdsOf(personId));
  }

  @override
  void dispose() {
    final controller = widget.cubit.graphController;
    controller.cameraRevision.removeListener(_onCamera);
    controller.removeListener(_onController);
    unawaited(_lensSubscription?.cancel());
    unawaited(_tagsSubscription?.cancel());
    _cameraShape.dispose();
    _structure.dispose();
    _frameTick.dispose();
    _transitionTick.dispose();
    RelativeTimeClock.instance.removeListener(_onRelativeClock);
    super.dispose();
  }

  (double, Size?) _shapeOf(GraphController<NodeDetails, EdgeDetails> c) =>
      (c.cameraScale, c.viewportSize);

  void _onCamera() {
    _cameraShape.value = _shapeOf(widget.cubit.graphController);
    _frameTick.value++;
  }

  void _onController() {
    final next = widget.cubit.graphController.renderSnapshot;
    final previous = _seenSnapshot;
    _seenSnapshot = next;
    if (_isTransitionMoveOnly(previous, next)) {
      _transitionTick.value++;
      _frameTick.value++;
      // Labels placed against the positions a transition started from must be
      // placed again against where it ended, so the settled label set does
      // not depend on the path the nodes took.
      if (previous.transition != null && next.transition == null) {
        _structure.value++;
      }
    } else if (_isDragMoveOnly(previous, next)) {
      _frameTick.value++;
    } else {
      _structure.value++;
    }
  }

  // A layout-transition frame, the one that ends it, or a repeat notification:
  // topology, layout and presentation are unchanged, so only interpolated
  // positions may differ and cached labels and chips are translated like a
  // drag move.
  static bool _isTransitionMoveOnly(
    GraphSceneSnapshot<NodeDetails, EdgeDetails> a,
    GraphSceneSnapshot<NodeDetails, EdgeDetails> b,
  ) {
    if (!identical(a.topology, b.topology) ||
        !identical(a.layout, b.layout) ||
        !mapEquals(a.seedPositions, b.seedPositions)) {
      return false;
    }
    final pa = a.presentation;
    final pb = b.presentation;
    return mapEquals(pa.overrides, pb.overrides) &&
        listEquals(pa.paintOrder, pb.paintOrder) &&
        mapEquals(pa.holds, pb.holds);
  }

  static bool _isDragMoveOnly(
    GraphSceneSnapshot<NodeDetails, EdgeDetails> a,
    GraphSceneSnapshot<NodeDetails, EdgeDetails> b,
  ) {
    if (!identical(a.topology, b.topology) ||
        !identical(a.layout, b.layout) ||
        !identical(a.transition, b.transition) ||
        !mapEquals(a.seedPositions, b.seedPositions)) {
      return false;
    }
    final pa = a.presentation;
    final pb = b.presentation;
    if (pa.overrides.length != pb.overrides.length ||
        !listEquals(pa.paintOrder, pb.paintOrder) ||
        !mapEquals(pa.holds, pb.holds)) {
      return false;
    }
    var moved = false;
    for (final entry in pb.overrides.entries) {
      final old = pa.overrides[entry.key];
      if (old == null) {
        return false;
      }
      if (old != entry.value) {
        moved = true;
      }
    }
    return moved;
  }

  // Text, line budget, plate width, and optional lifetime tone for a node's label plate.
  (String, int, double, TenturaTone?) _labelSpec(
    NodeDetails node,
    L10n l10n,
    TenturaTokens tt,
    BuildContext context, {
    required TextStyle labelStyle,
    required EdgeInsets labelPadding,
  }) => switch (node) {
    FieldPersonNode(:final person) => (
      widget.cubit.fieldPersonById(person.id)?.pinState == 'tombstone'
          ? l10n.constellationPinAccountDeleted
          : widget.cubit.profileForPersonId(person.id)?.shownName ??
                person.shownName,
      1,
      tt.graphLabelMaxWidthPerson,
      null,
    ),
    FieldPhantomNode(:final label) => (
      constellationPlaceholderCaption(l10n, label, [
        for (final tag in constellationNodeOwnTags(widget.peopleTags, node))
          tag.name,
      ], onPlate: true),
      1,
      tt.graphLabelMaxWidthPerson,
      null,
    ),
    FieldBeaconNode(request: final request?) => _requestLabelSpec(
      request,
      l10n,
      tt,
    ),
    FieldBeaconNode(post: final post?) => _postLabelSpec(
      post,
      l10n,
      tt,
      context,
      labelStyle: labelStyle,
      labelPadding: labelPadding,
    ),
    _ => ('', 1, tt.graphLabelMaxWidthPerson, null),
  };

  (String, int, double, TenturaTone?) _postLabelSpec(
    ConstellationPost post,
    L10n l10n,
    TenturaTokens tt,
    BuildContext context, {
    required TextStyle labelStyle,
    required EdgeInsets labelPadding,
  }) {
    final now = RelativeTimestampTicker.now();
    final plateWidth = tt.graphLabelMaxWidthRequest;
    final maxLineWidth = plateWidth - labelPadding.horizontal;
    final lifetimeMetadata = post.expiresAt == null
        ? const PostLifetimePlateMetadata.empty()
        : postLifetimePlateMetadataForDeadline(
            l10n,
            now: now,
            expiresAt: post.expiresAt,
            archived: !constellationPostActive(post, now),
            visible: true,
          );
    final lifetime = lifetimeMetadata.label;
    final rawExcerpt = post.rootExcerpt;
    final excerpt = lifetime.isEmpty
        ? rawExcerpt
        : ellipsizeConstellationLabelLine(
            rawExcerpt,
            style: labelStyle,
            maxWidth: maxLineWidth,
            textScaler: MediaQuery.textScalerOf(context),
            direction: Directionality.of(context),
          );
    if (lifetime.isEmpty) {
      return (excerpt, 2, plateWidth, null);
    }
    return ('$excerpt\n$lifetime', 2, plateWidth, lifetimeMetadata.tone);
  }

  (String, int, double, TenturaTone?) _requestLabelSpec(
    ConstellationRequest request,
    L10n l10n,
    TenturaTokens tt,
  ) {
    if (request.isPlaceholder) {
      return (
        constellationPinStateLabel(l10n, request.pinState),
        2,
        tt.graphLabelMaxWidthRequest,
        null,
      );
    }
    final title = request.title.isEmpty ? l10n.beaconViewTitle : request.title;
    final annotation = request.heldState == ConstellationHeldState.forwarded
        ? constellationHeldAnnotation(l10n, request)
        : null;
    return (
      annotation == null ? title : '$title\n$annotation',
      annotation == null ? 2 : kConstellationRequestMapLabelMaxLines,
      tt.graphLabelMaxWidthRequest,
      null,
    );
  }

  void _maybeClearLabelCache(BuildContext context, int nodeCount) {
    final locale = Localizations.localeOf(context);
    final brightness = Theme.of(context).brightness;
    final textScaleKey = MediaQuery.textScalerOf(context).scale(13);
    if (_cacheLocale != locale ||
        _cacheBrightness != brightness ||
        _cacheTextScaleKey != textScaleKey ||
        _labelMeasureCache.length > 4 * nodeCount) {
      _labelMeasureCache.clear();
      _cacheLocale = locale;
      _cacheBrightness = brightness;
      _cacheTextScaleKey = textScaleKey;
    }
  }

  Size _measureLabel({
    required BuildContext context,
    required String text,
    required int maxLines,
    required double plateWidth,
    required EdgeInsets padding,
    required TextStyle style,
  }) {
    final textScaleKey = MediaQuery.textScalerOf(context).scale(13);
    final key = (text, maxLines, plateWidth, textScaleKey);
    return _labelMeasureCache.putIfAbsent(
      key,
      () => measureConstellationLabelPlate(
        text: text,
        style: style,
        maxLines: maxLines,
        plateWidth: plateWidth,
        padding: padding,
        textScaler: MediaQuery.textScalerOf(context),
        direction: Directionality.of(context),
      ),
    );
  }

  bool _nodeShowsBadge({
    required NodeDetails node,
    required ConstellationCubit cubit,
    required L10n l10n,
    required TenturaTokens tt,
  }) {
    return switch (node) {
      FieldPersonNode(:final person) =>
        cubit.fieldPersonById(person.id)?.pinState != null,
      FieldPhantomNode() => true,
      FieldBeaconNode(request: final request?) =>
        request.isPlaceholder ||
            constellationRequestStatusPresentation(
                  rawStatus: request.status,
                  l10n: l10n,
                  tt: tt,
                ) !=
                null,
      _ => false,
    };
  }

  @override
  Widget build(BuildContext context) {
    // Off the screen's presence scope (e.g. a bare widget test) no halo.
    final presence = context.read<ConstellationPresenceCubit?>();
    return BlocBuilder<ConstellationCubit, ConstellationState>(
      bloc: widget.cubit,
      buildWhen: (previous, current) =>
          previous.selectedPersonId != current.selectedPersonId ||
          previous.selectedRequestId != current.selectedRequestId ||
          previous.selectedPhantomId != current.selectedPhantomId ||
          previous.graphRevision != current.graphRevision ||
          previous.viewMode != current.viewMode,
      builder: (context, state) {
        if (state.viewMode != ConstellationViewMode.map) {
          return const SizedBox.shrink();
        }
        final controller = widget.cubit.graphController;
        return ListenableBuilder(
          listenable: Listenable.merge([
            _structure,
            _cameraShape,
            _zoom.changes,
            widget.cubit.fieldFitChanges,
          ]),
          builder: (context, _) {
            if (!controller.canLayout) {
              widget.frameHolder.frame = null;
              return const SizedBox.shrink();
            }

            final viewport = controller.viewportSize;
            if (viewport == null || viewport.isEmpty) {
              return const SizedBox.shrink();
            }

            final snapshot = controller.renderSnapshot;
            final scale = controller.cameraScale;
            final fitted = widget.cubit.fittedNodeViewport(
              snapshot.layout?.revision,
            );
            // Fitted groups keep their names and expansion controls even when
            // framing all satellites takes the camera down to overview.
            final fittedGroups =
                fitted != null &&
                widget.cubit.overflowHiddenCountByAuthor.isNotEmpty;
            final bare =
                !fittedGroups &&
                (constellationBareAtScale(scale) ||
                    _detail == ConstellationDetailLevel.overview);

            // Fit-all can land just below district zoom in a short map even
            // when nearby people have room for names. Let fitted placement
            // check that room without changing the free-zoom overview.
            final fittedPeopleLabels =
                fitted != null && scale >= kConstellationBareDetailScale;

            final configuredOrder = widget.cubit.orderedNodeIdsForPaint();
            final order = controller.orderedRenderNodeIds(
              snapshot,
              configuredPaintOrder: configuredOrder,
            );

            final nodeByGraphId = {
              for (final node in controller.nodes.whereType<NodeDetails>())
                tenturaGraphNodeId(node): node,
            };

            _maybeClearLabelCache(context, order.length);

            final tt = context.tt;
            final l10n = L10n.of(context)!;
            final labelStyle = TenturaText.labelMedium(tt.text);
            final labelPadding = EdgeInsets.symmetric(
              horizontal: tt.iconTextGap,
              vertical: tt.tightGap,
            );
            final badgeOverhangScene = constellationMarkerBadgeOverhang(tt);
            final badgeOverhangViewport = badgeOverhangScene * scale;
            final gap = tt.tightGap;
            final viewerId = widget.cubit.viewerId;
            final selectedPersonId = state.selectedPersonId;
            final selectedRequestId = state.selectedRequestId;
            final rtl = Directionality.of(context) == TextDirection.rtl;
            final field = state.field;
            final highContrast = MediaQuery.highContrastOf(context);
            final rings = constellationNodeRingInputs(
              nodeByGraphId: nodeByGraphId,
              trustByPersonId: field == null
                  ? const {}
                  : constellationTrustBadges(field: field, viewerId: viewerId),
              hasPinState: (id) =>
                  widget.cubit.fieldPersonById(id)?.pinState != null,
              selectedPersonId: selectedPersonId,
              selectedRequestId: selectedRequestId,
            );
            final unreadGlowByGraphId = field == null
                ? const <String, String>{}
                : constellationFieldUnreadGlowGraphIds(
                    field: field,
                    beaconGraphIdsOnMap: {
                      for (final id in order)
                        if (nodeByGraphId[id] is FieldBeaconNode &&
                            snapshot.resolvePosition(id) != null)
                          id,
                    },
                    personGraphIdsOnMap: {
                      for (final id in order)
                        if (nodeByGraphId[id] is FieldPersonNode &&
                            snapshot.resolvePosition(id) != null)
                          id,
                    },
                  );
            // Off the selected person's trust chain (#641) or forward-tree
            // overlay (#774) the node fades; trust marks and presence halo with it.
            final dimmedGraphIds = <GraphNodeId>{
              if (widget.cubit.selectedTrustChain
                  is ConstellationTrustChainFound)
                for (final MapEntry(:key, :value) in nodeByGraphId.entries)
                  if (widget.cubit.isDimmedByTrustChain(value)) key,
              if (state.forwardTreeOverlay != null)
                for (final MapEntry(:key, :value) in nodeByGraphId.entries)
                  if (widget.cubit.isDimmedByForwardTree(value)) key,
            };

            final inputs = <ConstellationFrameNodeInput>[];
            final labelSpecs =
                <GraphNodeId, (String, int, double, TenturaTone?)>{};
            for (final graphId in order) {
              final node = nodeByGraphId[graphId];
              if (node == null) {
                continue;
              }
              final scenePoint = snapshot.resolvePosition(graphId);
              if (scenePoint == null) {
                continue;
              }
              final centre = controller.sceneToViewportLocal(
                Offset(scenePoint.x, scenePoint.y),
              );
              final bodyDiameter =
                  _detail == ConstellationDetailLevel.overview &&
                      node is FieldPersonNode &&
                      node.ring != 0
                  ? kConstellationOverviewDotDiameter
                  : _detail == ConstellationDetailLevel.district &&
                        node is FieldPersonNode &&
                        node.ring != 0
                  ? kConstellationDistrictMarkerDiameter
                  : node.size * scale;

              final priority = switch (node) {
                FieldPersonNode(:final person)
                    when person.id == selectedPersonId =>
                  0,
                FieldBeaconNode(request: final request?)
                    when request.id == selectedRequestId =>
                  0,
                FieldPhantomNode(:final id)
                    when id == state.selectedPhantomId =>
                  0,
                FieldPersonNode(:final person) when person.id == viewerId => 1,
                FieldPersonNode() => 2,
                FieldBeaconNode() => 3,
                _ => 3,
              };

              final ring = switch (node) {
                FieldPersonNode(:final ring) => ring,
                _ => 0,
              };

              // At the district a tight budget names the pinned, then the
              // people of the selected tag, then the nearest by path.
              final labelTier =
                  _detail == ConstellationDetailLevel.district &&
                      priority == 2 &&
                      node is FieldPersonNode
                  ? widget.cubit.isAnchored(
                          ConstellationAnchorTarget.person(node.person.id),
                        )
                        ? 0
                        : _matchesSelectedTag(node.person.id)
                        ? 1
                        : 2
                  : 0;

              final labelCandidate =
                  (!bare || (fittedPeopleLabels && node is FieldPersonNode)) &&
                  constellationLabelCandidateForDetail(
                    detail: _detail,
                    priority: priority,
                    ring: ring,
                  );

              final spec = _labelSpec(
                node,
                l10n,
                tt,
                context,
                labelStyle: labelStyle,
                labelPadding: labelPadding,
              );

              labelSpecs[graphId] = spec;
              final (labelText, maxLines, plateWidth, _) = spec;
              final labelSize = labelText.isEmpty
                  ? Size.zero
                  : _measureLabel(
                      context: context,
                      text: labelText,
                      maxLines: maxLines,
                      plateWidth: plateWidth,
                      padding: labelPadding,
                      style: labelStyle,
                    );

              final badgeOverhang = constellationNodeBadgeOverhang(
                base:
                    _nodeShowsBadge(
                      node: node,
                      cubit: widget.cubit,
                      l10n: l10n,
                      tt: tt,
                    )
                    ? badgeOverhangViewport
                    : 0.0,
                bodyDiameter: bodyDiameter,
                hasTrustBadge: rings.trust.containsKey(graphId),
                trustBadge: rings.trust[graphId],
                tt: tt,
              );

              inputs.add(
                ConstellationFrameNodeInput(
                  id: graphId,
                  centre: centre,
                  bodyDiameter: bodyDiameter,
                  badgeOverhang:
                      highContrast && unreadGlowByGraphId.containsKey(graphId)
                      ? math.max(badgeOverhang, tt.unreadDotSize)
                      : badgeOverhang,
                  labelSize: labelSize,
                  priority: priority,
                  ring: ring,
                  labelCandidate: labelCandidate,
                  labelTier: labelTier,
                ),
              );
            }

            final chipAuthors = {
              ...widget.cubit.overflowHiddenCountByAuthor.keys,
              ...widget.cubit.expandedExtraCountByAuthor.keys,
            };
            final chipInputs = <ConstellationFrameChipInput>[];
            final chipContents = <(String?, int)>[];
            for (final authorId in chipAuthors) {
              GraphNodeId? authorGraphId;
              for (final graphId in order) {
                final candidate = nodeByGraphId[graphId];
                if (candidate is FieldPersonNode &&
                    candidate.person.id == authorId) {
                  authorGraphId = graphId;
                  break;
                }
              }
              if (authorGraphId == null) {
                continue;
              }
              final hidden =
                  widget.cubit.overflowHiddenCountByAuthor[authorId] ?? 0;
              final expanded = widget.cubit.isSatelliteOverflowExpanded(
                authorId,
              );
              final overflowCopy = constellationOverflowChipCopy(
                cubit: widget.cubit,
                authorId: authorId,
                hiddenCount: hidden,
                expanded: expanded,
                l10n: l10n,
              );
              final chipLabel = overflowCopy.chipLabel;
              final chipSize = constellationOverflowChipSize(
                context,
                chipLabel,
              );
              chipContents.add((
                widget.cubit.profileForPersonId(authorId)?.shownName,
                hidden,
              ));
              chipInputs.add(
                ConstellationFrameChipInput(
                  authorId: authorId,
                  authorGraphId: authorGraphId,
                  size: chipSize,
                  expanded: expanded,
                ),
              );
            }

            // Exact scale buckets preserve marker geometry during zoom.
            // Translation is excluded; placement includes offscreen nodes
            // so a pan can reveal them without another collision pass.
            final placementKey = <Object?>[
              controller,
              controller.sceneRevision,
              scale,
              viewport,
              snapshot.transition != null,
              _detail,
              bare,
              fitted,
              rtl,
              gap,
              Theme.of(context),
              _cacheLocale,
              _cacheTextScaleKey,
              ...(snapshot.presentation.overrides.keys.toList()..sort()),
              for (final input in inputs)
                (
                  input.id,
                  input.bodyDiameter,
                  input.badgeOverhang,
                  input.labelSize,
                  input.priority,
                  input.ring,
                  input.labelCandidate,
                  input.labelTier,
                ),
              for (final chip in chipInputs)
                (chip.authorId, chip.authorGraphId, chip.size),
              ...labelSpecs.values,
              ...chipContents,
            ];
            final origin = controller.sceneToViewportLocal(Offset.zero);
            if (_placementFrame == null ||
                !listEquals(_placementKey, placementKey)) {
              _placementKey = placementKey;
              _placementOrigin = origin;
              _labelLayer = null;
              // Re-placing after a transition moves rects only; the chip
              // widgets stay as built unless what they show changed.
              final chipKey = <Object?>[
                Theme.of(context),
                _cacheLocale,
                _cacheTextScaleKey,
                for (final chip in chipInputs)
                  (chip.authorId, chip.authorGraphId, chip.size),
                ...chipContents,
              ];
              if (!listEquals(_chipKey, chipKey)) {
                _chipKey = chipKey;
                _chipByAuthor.clear();
              }
              _draggedPlates.clear();
              _placementScene.clear();
              _chipAuthorGraphId.clear();
              for (final id in snapshot.presentation.overrides.keys) {
                final point = snapshot.resolvePosition(id);
                if (point != null) {
                  _placementScene[id] = Offset(point.x, point.y);
                }
              }
              _transitionScene.clear();
              for (final id
                  in snapshot.transition?.positions.keys ??
                      const <GraphNodeId>[]) {
                final point = snapshot.resolvePosition(id);
                if (point != null && !_placementScene.containsKey(id)) {
                  _transitionScene[id] = Offset(point.x, point.y);
                }
              }
              for (final chip in chipInputs) {
                _chipAuthorGraphId[chip.authorId] = chip.authorGraphId;
              }
              _placementFrame = computeConstellationPresentationFrame(
                snapshot: snapshot,
                cameraRevision: controller.cameraRevision.value,
                detail: _detail,
                bare: bare,
                viewport: viewport,
                nodesInPaintOrder: inputs,
                chips: chipInputs,
                gap: gap,
                minTarget: kMinInteractiveDimension,
                rtl: rtl,
                cullToViewport: false,
                fittedViewport: fitted,
              );
            }
            final placed = _placementFrame!;
            _labelLayer ??= () {
              final labelWidgets = <Widget>[];
              for (final graphId in placed.paintOrder) {
                final labelRect = placed.labels[graphId];
                if (labelRect == null) {
                  continue;
                }
                final spec = labelSpecs[graphId];
                final node = nodeByGraphId[graphId];
                if (spec == null || node == null) continue;
                final (text, maxLines, plateWidth, lifetimeTone) = spec;
                final plateKey = (
                  text,
                  maxLines,
                  plateWidth,
                  labelStyle,
                  labelPadding,
                  lifetimeTone,
                );
                final cached = _plateCache[graphId];
                final plate = cached != null && cached.$1 == plateKey
                    ? cached.$2
                    : IgnorePointer(
                        child: ExcludeSemantics(
                          child: _LabelPlate(
                            key: ValueKey('constellation.label.$graphId'),
                            text: text,
                            maxLines: maxLines,
                            plateWidth: plateWidth,
                            style: labelStyle,
                            padding: labelPadding,
                            lifetimeTone: lifetimeTone,
                          ),
                        ),
                      );
                _plateCache[graphId] = (plateKey, plate);
                // A dragged node's plate follows it outside the cached layer.
                if (_placementScene.containsKey(graphId)) {
                  _draggedPlates[graphId] = plate;
                  continue;
                }
                final start = _transitionScene[graphId];
                labelWidgets.add(
                  Positioned.fromRect(
                    key: ValueKey('constellation.slot.$graphId'),
                    rect: labelRect,
                    child: ValueListenableBuilder<int>(
                      valueListenable: _transitionTick,
                      // Off the selected person's trust chain (#641).
                      child: widget.cubit.isDimmedByTrustChain(node)
                          ? Opacity(
                              opacity: kConstellationTrustChainDimOpacity,
                              child: plate,
                            )
                          : plate,
                      builder: (_, _, child) {
                        final now = start == null
                            ? null
                            : controller.getPositionOrNullForId(graphId);
                        return Transform.translate(
                          offset: now == null
                              ? Offset.zero
                              : (now - start!) * scale,
                          child: child,
                        );
                      },
                    ),
                  ),
                );
              }
              _plateCache.removeWhere(
                (id, _) => !placed.labels.containsKey(id),
              );
              return Stack(
                clipBehavior: Clip.none,
                children: labelWidgets,
              );
            }();

            // A pure pan only moves the cached layers; nothing above re-runs.
            return ValueListenableBuilder<int>(
              valueListenable: _frameTick,
              builder: (context, _, _) {
                final origin = controller.sceneToViewportLocal(Offset.zero);
                final nodeDeltas = <GraphNodeId, Offset>{};
                for (final entry in [
                  ..._placementScene.entries,
                  ..._transitionScene.entries,
                ]) {
                  final now = controller.getPositionOrNullForId(entry.key);
                  if (now != null) {
                    nodeDeltas[entry.key] = (now - entry.value) * scale;
                  }
                }
                final chipDeltas = <String, Offset>{};
                for (final entry in _chipAuthorGraphId.entries) {
                  final delta = nodeDeltas[entry.value];
                  if (delta != null) {
                    chipDeltas[entry.key] = delta;
                  }
                }
                final frame = _placementFrame!
                    .translated(
                      snapshot: controller.renderSnapshot,
                      cameraRevision: controller.cameraRevision.value,
                      delta: origin - _placementOrigin,
                    )
                    .withDragShifts(
                      nodeDeltas: nodeDeltas,
                      chipDeltas: chipDeltas,
                    );
                widget.frameHolder.frame = frame;

                final chipWidgets = <Widget>[];
                for (final entry in frame.chips.entries) {
                  final authorId = entry.key;
                  var rect = entry.value;
                  // Keep the collapse target reachable when the camera moves
                  // the author behind the sheet, or past a viewport edge.
                  if (widget.cubit.isSatelliteOverflowExpanded(authorId)) {
                    rect =
                        Offset(
                          rect.left
                              .clamp(
                                0,
                                math.max(0, viewport.width - rect.width),
                              )
                              .toDouble(),
                          rect.top
                              .clamp(
                                0,
                                math.max(
                                  0,
                                  viewport.height -
                                      widget.collapseBottomInset -
                                      rect.height,
                                ),
                              )
                              .toDouble(),
                        ) &
                        rect.size;
                  }
                  chipWidgets.add(
                    Positioned.fromRect(
                      key: ValueKey('constellation.chip.$authorId'),
                      rect: rect,
                      child: _chipByAuthor.putIfAbsent(authorId, () {
                        final person = widget.cubit.profileForPersonId(
                          authorId,
                        );
                        final authorName = person?.shownName ?? authorId;
                        final hidden =
                            widget
                                .cubit
                                .overflowHiddenCountByAuthor[authorId] ??
                            0;
                        return ConstellationOverflowGroup(
                          authorId: authorId,
                          authorName: authorName,
                          hiddenCount: hidden,
                        );
                      }),
                    ),
                  );
                }

                final draggedLabels = <Widget>[
                  for (final entry in _draggedPlates.entries)
                    if (frame.labels[entry.key] case final rect?)
                      Positioned.fromRect(
                        key: ValueKey('constellation.dragged.${entry.key}'),
                        rect: rect,
                        child: entry.value,
                      ),
                ];

                final postChipWidgets = <Widget>[];
                if (selectedRequestId != null && !bare) {
                  final count =
                      widget
                          .cubit
                          .postOverflowCountByPostId[selectedRequestId] ??
                      0;
                  final postGraphId = 'fr:$selectedRequestId';
                  final scenePoint =
                      count > 0 && nodeByGraphId.containsKey(postGraphId)
                      ? controller.getPositionOrNullForId(postGraphId)
                      : null;
                  if (scenePoint != null) {
                    final centre = controller.sceneToViewportLocal(scenePoint);
                    final chipSize = constellationOverflowChipSize(
                      context,
                      '+$count',
                    );
                    final radius = nodeByGraphId[postGraphId]!.size * scale / 2;
                    postChipWidgets.add(
                      Positioned.fromRect(
                        rect: Rect.fromLTWH(
                          centre.dx + radius + gap,
                          centre.dy - chipSize.height / 2,
                          chipSize.width,
                          chipSize.height,
                        ),
                        child: ConstellationPostOverflowChip(
                          postId: selectedRequestId,
                          hiddenCount: count,
                        ),
                      ),
                    );
                  }
                }

                final tagsCase = context.read<PeopleTagsCase?>();

                return Stack(
                  children: [
                    if (unreadGlowByGraphId.isNotEmpty)
                      Positioned.fill(
                        child: ConstellationFieldUnreadGlowLayer(
                          frame: frame,
                          glowByGraphId: unreadGlowByGraphId,
                          dimmedGraphIds: dimmedGraphIds,
                          colorForAuthor: (authorId) =>
                              constellationFieldUnreadGlowColor(
                                tags: tagsCase,
                                authorId: authorId,
                                tt: tt,
                                tagColors: context.tagColors,
                              ),
                        ),
                      ),
                    // Presence halos under the trust rings; they repaint on
                    // their own, never with the rings or the labels.
                    if (presence != null)
                      Positioned.fill(
                        child:
                            BlocBuilder<
                              ConstellationPresenceCubit,
                              Set<String>
                            >(
                              bloc: presence,
                              builder: (context, online) =>
                                  ConstellationPresenceHaloLayer(
                                    frame: frame,
                                    onlineGraphIds: constellationOnlineGraphIds(
                                      onlinePersonIds: online,
                                      isOnMap: nodeByGraphId.containsKey,
                                    ),
                                    dimmedGraphIds: dimmedGraphIds,
                                    viewport: viewport,
                                  ),
                            ),
                      ),
                    Positioned.fill(
                      child: ConstellationFieldNewRingLayer(
                        frame: frame,
                        newGraphIds: constellationNewOnFieldGraphIds(
                          newPersonIds: {
                            for (final peer
                                in widget.cubit.state.field?.peers ??
                                    const <ConstellationPerson>[])
                              if (peer.isNew) peer.id,
                            for (final peer
                                in widget
                                        .cubit
                                        .state
                                        .field
                                        ?.resolvedAnchorProjection
                                        .pinnedPeers ??
                                    const <ConstellationPerson>[])
                              if (peer.isNew) peer.id,
                            for (final peer
                                in widget
                                        .cubit
                                        .state
                                        .field
                                        ?.resolvedAnchorProjection
                                        .supportPeers ??
                                    const <ConstellationPerson>[])
                              if (peer.isNew) peer.id,
                          },
                          newPhantomIds:
                              widget.cubit.state.sessionNewOnFieldIds,
                          viewerId: widget.cubit.viewerId,
                          isOnMap: nodeByGraphId.containsKey,
                        ),
                        dimmedGraphIds: dimmedGraphIds,
                        accentColor: context.fieldColors.selectionRing,
                      ),
                    ),
                    Positioned.fill(
                      child: ConstellationNodeRingLayer(
                        frame: frame,
                        trustByGraphId: rings.trust,
                        selectedGraphId: rings.selected,
                        dimmedGraphIds: dimmedGraphIds,
                        hiddenLabelOf: (id) => switch (nodeByGraphId[id]) {
                          final node? => _labelSpec(
                            node,
                            l10n,
                            tt,
                            context,
                            labelStyle: labelStyle,
                            labelPadding: labelPadding,
                          ).$1,
                          null => null,
                        },
                      ),
                    ),
                    Transform.translate(
                      offset: origin - _placementOrigin,
                      child: RepaintBoundary(child: _labelLayer),
                    ),
                    ...draggedLabels,
                    ...chipWidgets,
                    ...postChipWidgets,
                  ],
                );
              },
            );
          },
        );
      },
    );
  }
}

class _LabelPlate extends StatelessWidget {
  const _LabelPlate({
    required this.text,
    required this.maxLines,
    required this.plateWidth,
    required this.style,
    required this.padding,
    required this.lifetimeTone,
    super.key,
  });

  final String text;
  final int maxLines;
  final double plateWidth;
  final TextStyle style;
  final EdgeInsets padding;
  final TenturaTone? lifetimeTone;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final field = context.fieldColors;
    final label = _labelText(tt);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: field.labelPlate,
        borderRadius: BorderRadius.circular(TenturaRadii.tag),
        border: Border.all(color: field.labelPlateHairline),
      ),
      child: Padding(
        padding: padding,
        child: SizedBox(
          width: plateWidth - padding.horizontal,
          child: label,
        ),
      ),
    );
  }

  Widget _labelText(TenturaTokens tt) {
    const align = TextAlign.center;
    final breakAt = text.indexOf('\n');
    final tone = lifetimeTone;
    if (breakAt >= 0 && tone != null) {
      final line1 = text.substring(0, breakAt);
      final line2 = text.substring(breakAt + 1);
      return Text.rich(
        TextSpan(
          children: [
            TextSpan(text: line1, style: style),
            const TextSpan(text: '\n'),
            TextSpan(
              text: line2,
              style: style.copyWith(
                color: tenturaToneColor(tt, tone),
                fontWeight: FontWeight.w400,
              ),
            ),
          ],
        ),
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        textAlign: align,
      );
    }
    return Text(
      text,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: style,
      textAlign: align,
    );
  }
}
