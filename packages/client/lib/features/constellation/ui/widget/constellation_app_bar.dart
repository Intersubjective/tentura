import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/semantics_free_tooltip.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';

import '../bloc/constellation_composer_cubit.dart';
import '../bloc/constellation_cubit.dart';
import '../bloc/constellation_selection_cubit.dart';
import 'constellation_create_entry.dart';
import 'constellation_filter_bar.dart';
import 'constellation_layout_history_sheet.dart';
import 'constellation_no_contacts.dart';
import 'constellation_person_search.dart';
import 'constellation_selection_layers.dart';
import 'constellation_suggested_tie.dart';

/// Default limit for fitting the phone title to the available space (#659).
const double _kTitleShrinkMaxTextScale = 1.05;

/// App-bar row for the constellation field: title, optional legend, filters,
/// and Field/Overview mode switch.
class ConstellationAppBarRow extends StatelessWidget {
  const ConstellationAppBarRow({
    required this.legendExpanded,
    required this.onToggleLegend,
    this.peopleTagsEnabled = kPeopleTagsEnabled,
    super.key,
  });

  final bool legendExpanded;
  final VoidCallback onToggleLegend;
  final bool peopleTagsEnabled;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final theme = Theme.of(context);

    return BlocBuilder<ConstellationCubit, ConstellationState>(
      buildWhen: (previous, current) =>
          previous.isComposing != current.isComposing ||
          previous.field?.peers != current.field?.peers ||
          previous.field?.phantoms.isEmpty != current.field?.phantoms.isEmpty ||
          previous.tagView != current.tagView ||
          previous.placementPhase != current.placementPhase ||
          previous.viewMode != current.viewMode ||
          previous.filterLocation != current.filterLocation ||
          previous.filterTiming != current.filterTiming ||
          previous.filterIncludeUnspecified !=
              current.filterIncludeUnspecified ||
          previous.membershipFilters != current.membershipFilters,
      builder: (context, state) {
        final cubit = context.read<ConstellationCubit>();
        final showLegend = state.viewMode == ConstellationViewMode.map;
        final composer = maybeConstellationComposer(context);
        final selectionCubit = maybeConstellationSelection(context);
        Widget bar() => LayoutBuilder(
          builder: (context, constraints) => _defaultAppBarRow(
            context,
            constraints: constraints,
            l10n: l10n,
            tt: tt,
            theme: theme,
            state: state,
            cubit: cubit,
            showLegend: showLegend,
            composer: composer,
            selectionCubit: selectionCubit,
          ),
        );
        if (selectionCubit == null) return bar();
        return BlocBuilder<
          ConstellationSelectionCubit,
          ConstellationMultiSelection
        >(
          bloc: selectionCubit,
          buildWhen: (prev, curr) => prev.arranging != curr.arranging,
          builder: (_, _) => bar(),
        );
      },
    );
  }

  Widget _defaultAppBarRow(
    BuildContext context, {
    required BoxConstraints constraints,
    required L10n l10n,
    required TenturaTokens tt,
    required ThemeData theme,
    required ConstellationState state,
    required ConstellationCubit cubit,
    required bool showLegend,
    required ConstellationComposerCubit? composer,
    required ConstellationSelectionCubit? selectionCubit,
  }) {
    if (state.isComposing) {
      return Row(
        children: [
          Expanded(
            child: Text(
              composer?.kind == BeaconKind.post
                  ? l10n.postsTabNewPost
                  : l10n.postCreateMenuRequest,
              style: theme.textTheme.titleLarge,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            key: const Key('constellation.app_bar.cancel_composer'),
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            icon: const Icon(Icons.close),
            onPressed: composer == null
                ? null
                : () => unawaited(() async {
                    await composer.cancel();
                    await composer.finish();
                  }()),
          ),
        ],
      );
    }

    final arranging = selectionCubit?.state.arranging ?? false;
    // A Field pane can be narrower than the window that hosts it.
    final compact =
        context.windowClass == WindowClass.compact ||
        windowClassForWidth(constraints.maxWidth) == WindowClass.compact;
    final title = arranging
        ? l10n.constellationArrangingTitle
        : l10n.constellationTitle;
    final close = MaterialLocalizations.of(context).closeButtonTooltip;
    Widget launcher({bool iconOnly = false}) {
      if (selectionCubit != null && arranging) {
        return Semantics(
          key: const Key('constellation.arranging.done'),
          child: iconOnly
              ? IconButton(
                  key: const Key('constellation.arranging.close'),
                  tooltip: close,
                  onPressed: selectionCubit.exitArranging,
                  icon: Icon(
                    Icons.close,
                    color: tt.icon,
                    semanticLabel: close,
                  ),
                )
              : TextButton(
                  key: const Key('constellation.arranging.close'),
                  onPressed: selectionCubit.exitArranging,
                  child: Text(l10n.constellationSelectionDone),
                ),
        );
      }
      return const ConstellationPersonSearchButton();
    }

    Widget more({bool showCreate = false}) => _ConstellationOverflowMenu(
      compact: compact,
      showMapActions: showLegend,
      showCreate: showCreate,
      arranging: arranging,
      peopleTagsEnabled: peopleTagsEnabled,
      legendExpanded: legendExpanded,
      onToggleLegend: onToggleLegend,
    );

    final createButton = composer == null
        ? null
        : PopupMenuButton<ConstellationCreateAction>(
            key: const Key('constellation.app_bar.create_here'),
            tooltip: l10n.constellationCreateHere,
            icon: Icon(
              Icons.add,
              color: theme.colorScheme.primary,
              semanticLabel: l10n.constellationCreateHere,
            ),
            requestFocus: true,
            popUpAnimationStyle: AnimationStyle.noAnimation,
            itemBuilder: (_) => constellationCreateMenuItems(
              l10n,
              phantomsEnabled: cubit.phantomsEnabled,
            ),
            onSelected: (action) => unawaited(
              startConstellationCreate(
                context,
                action: action,
                cubit: cubit,
                composer: composer,
              ),
            ),
          );
    if (!showLegend && !arranging) {
      // Let the switch drop its labels before the scaled title ellipsizes.
      final titleWidth = _measureTextWidth(
        title,
        theme.textTheme.titleLarge,
        MediaQuery.textScalerOf(context),
        Directionality.of(context),
      ).ceilToDouble();
      final switchWidth =
          constraints.maxWidth -
          kMinInteractiveDimension -
          tt.iconTextGap -
          titleWidth;
      return Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    title,
                    style: theme.textTheme.titleLarge,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                SizedBox(width: tt.iconTextGap),
                SizedBox(
                  width: switchWidth.clamp(
                    2 * kMinInteractiveDimension,
                    6 * kMinInteractiveDimension,
                  ),
                  child: _ConstellationViewModeToggle(
                    viewMode: state.viewMode,
                    onChanged: cubit.setViewMode,
                  ),
                ),
              ],
            ),
          ),
          launcher(),
        ],
      );
    }
    if (compact) {
      final textScaler = MediaQuery.textScalerOf(context);
      final titleStyle = theme.textTheme.titleLarge;
      // Keep Create beside the other actions when the notice invites
      // adding people. One view switch leaves room for the Field title.
      final noAccounts = ConstellationNoContactsBanner.showsNoAccounts(
        state,
        cubit.viewerId,
      );
      final singleSwitch =
          noAccounts ||
          constraints.maxWidth <
              (createButton == null ? 5 : 6) * kMinInteractiveDimension;
      final showCreateInline =
          createButton != null &&
          (singleSwitch ||
              arranging ||
              (cubit.phantomsEnabled &&
                  constraints.maxWidth >=
                      5 * kMinInteractiveDimension +
                          _measureTextWidth(
                            title,
                            titleStyle,
                            textScaler,
                            Directionality.of(context),
                          )));
      return Row(
        children: [
          // Preserve enlarged type unless the five-action onboarding row
          // needs to fit the short Field title whole.
          Expanded(
            child:
                textScaler.scale(1) > _kTitleShrinkMaxTextScale &&
                    (!noAccounts || arranging)
                ? Text(
                    title,
                    style: titleStyle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  )
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      title,
                      style: titleStyle,
                      maxLines: 1,
                    ),
                  ),
          ),
          launcher(
            iconOnly:
                singleSwitch ||
                showCreateInline ||
                textScaler.scale(1) > _kTitleShrinkMaxTextScale,
          ),
          // A Row gives non-flex children unbounded width. Budget exactly
          // the touch targets used in the fit calculation above, rather
          // than inheriting the segmented button's intrinsic padding.
          SizedBox(
            width: (singleSwitch ? 1 : 2) * kMinInteractiveDimension,
            child: _ConstellationViewModeToggle(
              viewMode: state.viewMode,
              singleSwitch: singleSwitch,
              onChanged: cubit.setViewMode,
            ),
          ),
          more(showCreate: createButton != null && !showCreateInline),
          if (showCreateInline) createButton,
        ],
      );
    }

    final legendLabel = legendExpanded
        ? l10n.graphLegendClose
        : l10n.graphLegendOpen;
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: theme.textTheme.titleLarge,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        // Keep a fixed slot so the view-mode toggle does not shift when
        // Field→Overview hides the legend control (RenderFlex / Flexible reflow).
        Visibility(
          visible: showLegend,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          // The icon names the button; the hover tooltip adds no
          // second name (#678).
          child: SemanticsFreeTooltip(
            message: legendLabel,
            child: IconButton(
              key: const Key('constellation.app_bar.legend'),
              onPressed: onToggleLegend,
              icon: Icon(
                Icons.legend_toggle,
                color: tt.icon,
                semanticLabel: legendLabel,
              ),
              constraints: BoxConstraints(
                minWidth: tt.buttonHeight,
                minHeight: tt.buttonHeight,
              ),
            ),
          ),
        ),
        launcher(),
        // Multi-select (#642) works on the map only.
        Visibility(
          visible: showLegend,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: const ConstellationSelectionToggle(),
        ),
        // People tags lives in More, so the wide bar has one overflow menu.
        if (arranging || cubit.phantomsEnabled || peopleTagsEnabled) more(),
        ?createButton,
        SemanticsFreeTooltip(
          message: l10n.constellationFiltersOpen,
          child: IconButton(
            key: const Key('constellation.app_bar.filters'),
            onPressed: () => showConstellationFilterSheet(
              context,
              cubit: cubit,
            ),
            icon: Badge(
              isLabelVisible: cubit.hasActiveFilters,
              smallSize: tt.tightGap,
              child: Icon(
                Icons.tune,
                color: tt.icon,
                semanticLabel: l10n.constellationFiltersOpen,
              ),
            ),
            constraints: BoxConstraints(
              minWidth: tt.buttonHeight,
              minHeight: tt.buttonHeight,
            ),
          ),
        ),
        Flexible(
          flex: 3,
          child: _ConstellationViewModeToggle(
            viewMode: state.viewMode,
            onChanged: cubit.setViewMode,
          ),
        ),
      ],
    );
  }
}

class _ConstellationViewModeToggle extends StatelessWidget {
  const _ConstellationViewModeToggle({
    required this.viewMode,
    required this.onChanged,
    this.singleSwitch = false,
  });

  final ConstellationViewMode viewMode;
  final bool singleSwitch;
  final ValueChanged<ConstellationViewMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final mapLabel = l10n.constellationViewModeMap;
    final overviewLabel = l10n.constellationViewModeOverview;

    if (singleSwitch) {
      final toOverview = viewMode == ConstellationViewMode.map;
      final label = toOverview ? overviewLabel : mapLabel;
      return SemanticsFreeTooltip(
        message: label,
        child: IconButton(
          key: const Key('constellation.app_bar.view_mode'),
          icon: Icon(
            key: TestIds.key(
              toOverview
                  ? TestIds.constellationAppBarViewModeOverview
                  : TestIds.constellationAppBarViewModeMap,
            ),
            toOverview ? Icons.grid_view_outlined : TenturaIcons.graph,
            color: context.tt.icon,
            semanticLabel: label,
          ),
          onPressed: () => onChanged(
            toOverview
                ? ConstellationViewMode.overview
                : ConstellationViewMode.map,
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final showLabels = _labelsFit(
          context,
          constraints.maxWidth,
          mapLabel: mapLabel,
          overviewLabel: overviewLabel,
        );
        // A separate ButtonSegment.icon forces 28 dp of horizontal padding
        // per segment, wrapping even short RU labels on a 375 dp phone.
        // Compose one label and keep the tooltip out of semantics (#678).
        Widget label(String id, IconData icon, String name) =>
            SemanticsFreeTooltip(
              message: name,
              child: Semantics(
                key: TestIds.key(id),
                identifier: id,
                label: name,
                excludeSemantics: true,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: TenturaSpacing.photoGap,
                  children: [
                    Icon(icon, size: context.tt.controlIconSize),
                    if (showLabels) Text(name, maxLines: 1),
                  ],
                ),
              ),
            );
        return SegmentedButton<ConstellationViewMode>(
          key: const Key('constellation.app_bar.view_mode'),
          showSelectedIcon: false,
          // Full 48 dp touch targets on every platform (#659).
          style: ButtonStyle(
            padding: WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: context.tt.tightGap),
            ),
            visualDensity: VisualDensity.standard,
            tapTargetSize: MaterialTapTargetSize.padded,
          ),
          segments: [
            ButtonSegment(
              value: ConstellationViewMode.overview,
              label: label(
                TestIds.constellationAppBarViewModeOverview,
                Icons.grid_view_outlined,
                overviewLabel,
              ),
            ),
            ButtonSegment(
              value: ConstellationViewMode.map,
              label: label(
                TestIds.constellationAppBarViewModeMap,
                TenturaIcons.graph,
                mapLabel,
              ),
            ),
          ],
          selected: {viewMode},
          onSelectionChanged: (selection) {
            onChanged(selection.first);
          },
        );
      },
    );
  }

  static bool _labelsFit(
    BuildContext context,
    double maxWidth, {
    required String mapLabel,
    required String overviewLabel,
  }) {
    if (!maxWidth.isFinite || maxWidth <= 0) {
      return false;
    }
    final style =
        SegmentedButtonTheme.of(context).style?.textStyle?.resolve({}) ??
        Theme.of(context).textTheme.labelLarge;
    final tt = context.tt;
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    // Segments divide the width equally, even for different label widths.
    final available =
        maxWidth / 2 -
        tt.controlIconSize -
        TenturaSpacing.photoGap -
        2 * tt.tightGap;
    return [mapLabel, overviewLabel].every(
      (label) =>
          _measureTextWidth(label, style, textScaler, textDirection).ceil() <=
          available,
    );
  }
}

double _measureTextWidth(
  String text,
  TextStyle? style,
  TextScaler textScaler,
  TextDirection textDirection,
) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: textDirection,
    textScaler: textScaler,
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

void _openPeopleTags() => unawaited(GetIt.I<AppNavigator>().openPeopleTags());

enum _ConstellationOverflowAction {
  search,
  suggestTie,
  legend,
  select,
  arrange,
  layouts,
  createHere,
  filters,
  zoomIn,
  zoomOut,
  peopleTags,
}

/// The Field overflow menu, shared by compact and wide bars.
class _ConstellationOverflowMenu extends StatefulWidget {
  const _ConstellationOverflowMenu({
    required this.showMapActions,
    required this.compact,
    required this.arranging,
    required this.showCreate,
    required this.legendExpanded,
    required this.onToggleLegend,
    this.peopleTagsEnabled = false,
  });

  final bool showMapActions;
  final bool compact;
  final bool peopleTagsEnabled;
  final bool showCreate;
  final bool legendExpanded;
  final VoidCallback onToggleLegend;

  final bool arranging;

  @override
  State<_ConstellationOverflowMenu> createState() =>
      _ConstellationOverflowMenuState();
}

class _ConstellationOverflowMenuState
    extends State<_ConstellationOverflowMenu> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<ConstellationCubit>();
    final label = MaterialLocalizations.of(context).moreButtonTooltip;
    IconButton button(VoidCallback? search, FocusNode focus) => IconButton(
      key: const Key('constellation.app_bar.more'),
      tooltip: label,
      focusNode: focus,
      icon: Badge(
        isLabelVisible: cubit.hasActiveFilters,
        smallSize: context.tt.tightGap,
        child: Icon(
          Icons.more_vert,
          color: context.tt.icon,
          semanticLabel: label,
        ),
      ),
      onPressed: () => unawaited(_open(context, search, focus)),
    );
    return widget.arranging
        ? ConstellationPersonSearchButton(anchorBuilder: button)
        : button(null, _focus);
  }

  Future<void> _open(
    BuildContext context,
    VoidCallback? search,
    FocusNode focus,
  ) async {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final cubit = context.read<ConstellationCubit>();
    final composer = maybeConstellationComposer(context);
    final selection = widget.showMapActions
        ? maybeConstellationSelection(context)
        : null;

    PopupMenuItem<_ConstellationOverflowAction> item(
      BuildContext menuContext, {
      required _ConstellationOverflowAction action,
      required IconData icon,
      required String label,
      bool badge = false,
      bool? checked,
    }) {
      final color = action == _ConstellationOverflowAction.createHere
          ? Theme.of(menuContext).colorScheme.primary
          : tt.icon;
      return PopupMenuItem(
        key: Key('constellation.app_bar.more.${action.name}'),
        value: action,
        child: Semantics(
          toggled: checked,
          child: Row(
            children: [
              Badge(
                isLabelVisible: badge,
                smallSize: tt.tightGap,
                child: Icon(icon, size: tt.iconSize, color: color),
              ),
              SizedBox(width: tt.rowGap),
              Flexible(child: Text(label)),
              if (checked ?? false) ...[
                SizedBox(width: tt.rowGap),
                Icon(Icons.check, size: tt.iconSize, color: color),
              ],
            ],
          ),
        ),
      );
    }

    final action = await showAnchoredPopupMenu<_ConstellationOverflowAction>(
      anchorContext: context,
      items: [
        if (search != null)
          item(
            context,
            action: _ConstellationOverflowAction.search,
            icon: Icons.person_search_outlined,
            label: l10n.constellationSearchPeople,
          ),
        if (cubit.phantomsEnabled)
          item(
            context,
            action: _ConstellationOverflowAction.suggestTie,
            icon: Icons.link,
            label: l10n.suggestedTieAction,
          ),
        if (widget.compact) ...[
          item(
            context,
            action: _ConstellationOverflowAction.filters,
            icon: Icons.tune,
            label: l10n.constellationFiltersOpen,
            badge: cubit.hasActiveFilters,
          ),
          if (selection != null && cubit.canArrange)
            item(
              context,
              action: _ConstellationOverflowAction.select,
              icon: Icons.select_all,
              label: l10n.constellationSelectMany,
              checked: selection.state.selecting,
            ),
          if (widget.showCreate)
            item(
              context,
              action: _ConstellationOverflowAction.createHere,
              icon: Icons.add,
              label: l10n.constellationCreateHere,
            ),
          if (widget.showMapActions) ...[
            item(
              context,
              action: _ConstellationOverflowAction.layouts,
              icon: Icons.history,
              label: l10n.constellationLayoutHistory,
            ),
            item(
              context,
              action: _ConstellationOverflowAction.zoomIn,
              icon: Icons.zoom_in,
              label: l10n.constellationZoomIn,
            ),
            item(
              context,
              action: _ConstellationOverflowAction.zoomOut,
              icon: Icons.zoom_out,
              label: l10n.constellationZoomOut,
            ),
            item(
              context,
              action: _ConstellationOverflowAction.legend,
              icon: Icons.legend_toggle,
              label: widget.legendExpanded
                  ? l10n.graphLegendClose
                  : l10n.graphLegendOpen,
            ),
            if (selection != null && cubit.canArrange && !widget.arranging)
              item(
                context,
                action: _ConstellationOverflowAction.arrange,
                icon: Icons.open_with,
                label: l10n.constellationArrangeEntry,
              ),
          ],
        ],
        // Both graph toolbar layouts.
        if (widget.peopleTagsEnabled)
          item(
            context,
            action: _ConstellationOverflowAction.peopleTags,
            icon: Icons.label_outline,
            label: l10n.peopleTagsScreenTitle,
          ),
      ],
    );
    if (!context.mounted) return;
    switch (action) {
      case null:
        await WidgetsBinding.instance.endOfFrame;
        if (context.mounted) focus.requestFocus();
      case _ConstellationOverflowAction.search:
        search?.call();
      case _ConstellationOverflowAction.suggestTie:
        await suggestFieldTie(
          context,
          cubit,
          fromId: cubit.viewerId,
          fromName: cubit.viewer.shownName,
        );
      case _ConstellationOverflowAction.layouts:
        await showConstellationLayoutHistorySheet(context, cubit: cubit);
      case _ConstellationOverflowAction.zoomIn:
        cubit.graphController.zoomIn();
      case _ConstellationOverflowAction.zoomOut:
        cubit.graphController.zoomOut();
      case _ConstellationOverflowAction.legend:
        widget.onToggleLegend();
      case _ConstellationOverflowAction.select:
        selection?.enterArranging(selecting: true);
      case _ConstellationOverflowAction.arrange:
        selection?.enterArranging();
      case _ConstellationOverflowAction.createHere:
        await _offerCreate(context, cubit: cubit, composer: composer);
      case _ConstellationOverflowAction.filters:
        await showConstellationFilterSheet(context, cubit: cubit);
      case _ConstellationOverflowAction.peopleTags:
        _openPeopleTags();
    }
  }

  /// The kind menu, anchored at this button; the composer starts at the
  /// centre of the map, as the wide bar's create button does.
  static Future<void> _offerCreate(
    BuildContext context, {
    required ConstellationCubit cubit,
    required ConstellationComposerCubit? composer,
  }) async {
    final box = context.findRenderObject();
    if (composer == null || box is! RenderBox) return;
    await showConstellationCreateMenu(
      context,
      cubit: cubit,
      composer: composer,
      globalPosition: box.localToGlobal(box.size.bottomCenter(Offset.zero)),
    );
  }
}
