import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/auto_leading_with_fallback.dart';
import 'package:tentura/ui/widget/tentura_info_hint_button.dart';

import 'package:tentura/consts.dart';

import 'package:tentura/features/context/ui/bloc/context_cubit.dart';

import '../bloc/rating_cubit.dart';
import '../widget/rating_list_tile.dart';
import '../widget/rating_scatter_view.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';

@RoutePage()
class RatingScreen extends StatefulWidget implements AutoRouteWrapper {
  const RatingScreen({super.key});

  /// Plain-tap explanation of the two rank columns (#261).
  static const columnsInfoKey = Key('RatingScreen.columnsInfo');

  @override
  State<RatingScreen> createState() => _RatingScreenState();

  @override
  Widget wrappedRoute(BuildContext context) => MultiBlocProvider(
    providers: [
      BlocProvider(
        create: (_) => RatingCubit(),
      ),
      BlocProvider(
        create: (_) => ContextCubit(),
      ),
    ],
    child: MultiBlocListener(
      listeners: [
        BlocListener<ContextCubit, ContextState>(
          listenWhen: (p, c) => p.selected != c.selected,
          listener: (context, state) =>
              context.read<RatingCubit>().setContext(state.selected),
        ),
      ],
      child: this,
    ),
  );
}

class _RatingScreenState extends State<RatingScreen> {
  bool _isScatterView = false;

  /// Controlled by the cubit's search filter, so a clear empties the field
  /// (an `initialValue` kept the stale text, #603).
  late final _searchController = TextEditingController(
    text: context.read<RatingCubit>().state.searchFilter,
  );

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final cubit = context.read<RatingCubit>();
    return BlocListener<RatingCubit, RatingState>(
      listenWhen: (p, c) => p.searchFilter != c.searchFilter,
      listener: (_, state) {
        if (_searchController.text != state.searchFilter) {
          _searchController.text = state.searchFilter;
        }
      },
      child: _buildBody(l10n, cubit),
    );
  }

  Widget _buildBody(L10n l10n, RatingCubit cubit) {
    return BlocBuilder<RatingCubit, RatingState>(
      buildWhen: (p, c) =>
          c.isSuccess ||
          c.isLoading ||
          p.isSortedByAsc != c.isSortedByAsc ||
          p.isSortedByReverse != c.isSortedByReverse ||
          p.isSortedByAlter != c.isSortedByAlter ||
          p.isSortedByClass != c.isSortedByClass ||
          p.searchFilter != c.searchFilter,
      builder: (context, state) {
        final tt = context.tt;
        final compact = context.windowClass == WindowClass.compact;
        final filter = state.searchFilter;
        final items = filter.isEmpty
            ? state.items
            : state.items
                  .where(
                    (e) =>
                        e.shownName.toLowerCase().contains(
                          filter.toLowerCase(),
                        ) ||
                        e.displayName.toLowerCase().contains(
                          filter.toLowerCase(),
                        ),
                  )
                  .toList();
        final isInitialLoading = state.isLoading && state.items.isEmpty;

        late final Widget body;
        if (isInitialLoading) {
          body = const Center(child: TenturaCircularProgress(adaptive: true));
        } else if (_isScatterView) {
          body = RatingScatterView(profiles: items);
        } else {
          final rankFromLabel = compact
              ? l10n.rankFromYouCompact
              : l10n.rankFromYou;
          final rankToLabel = compact ? l10n.rankToYouCompact : l10n.rankToYou;
          body = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (compact)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    tt.screenHPadding,
                    tt.rowGap,
                    tt.screenHPadding,
                    tt.tightGap,
                  ),
                  child: TenturaSearchField(
                    controller: _searchController,
                    hintText: l10n.searchBy,
                    onChanged: cubit.setSearchFilter,
                  ),
                ),
              _RatingHeatmapHeader(
                l10n: l10n,
                cubit: cubit,
                rankFromYouLabel: rankFromLabel,
                rankToYouLabel: rankToLabel,
                isSortedByReverse: state.isSortedByReverse,
                isSortedByAsc: state.isSortedByAsc,
                isSortedByAlter: state.isSortedByAlter,
                isSortedByClass: state.isSortedByClass,
              ),
              Expanded(
                child: items.isEmpty && filter.isNotEmpty
                    ? Center(
                        child: Padding(
                          padding: tt.cardPadding,
                          child: Text(
                            l10n.labelNothingHere,
                            textAlign: TextAlign.center,
                            style: TenturaText.bodyMedium(
                              Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      )
                    : RefreshIndicator.adaptive(
                        onRefresh: cubit.fetch,
                        child: ListView.separated(
                          physics: const AlwaysScrollableScrollPhysics(),
                          itemCount: items.length,
                          itemBuilder: (_, i) {
                            final profile = items[i];
                            return RatingListTile(
                              key: ValueKey(profile.id),
                              profile: profile,
                            );
                          },
                          padding: kPaddingH + kPaddingT,
                          separatorBuilder: separatorBuilder,
                        ),
                      ),
              ),
            ],
          );
        }

        return HomeRailFrame(
          selectedTab: HomeTab.network,
          child: Scaffold(
            appBar: TenturaTopBar.of(
              context,
              alignment: TenturaTopBarAlignment.fullWidth,
              leading: const AutoLeadingWithFallback(fallbackPath: kPathHome),
              actions: [
                // The column headers' tooltips need a long-press on touch;
                // this explains both numbers with a plain tap (#261).
                TenturaInfoHintButton(
                  key: RatingScreen.columnsInfoKey,
                  fullText:
                      '${l10n.rankFromYou}: ${l10n.rankFromYouHint}\n\n'
                      '${l10n.rankToYou}: ${l10n.rankToYouHint}',
                  semanticsLabel: l10n.ratingColumnsInfoLabel,
                ),
                // Toggle list / scatter view
                IconButton(
                  tooltip: _isScatterView ? l10n.rating : l10n.scatterView,
                  onPressed: () =>
                      setState(() => _isScatterView = !_isScatterView),
                  icon: Icon(
                    _isScatterView ? Icons.list_rounded : Icons.scatter_plot,
                  ),
                ),
              ],
              title: _isScatterView || compact
                  ? Text(l10n.rating)
                  : Row(
                      children: [
                        Padding(
                          padding: EdgeInsets.only(right: tt.sectionGap),
                          child: Text(l10n.rating),
                        ),
                        Expanded(
                          child: Semantics(
                            label: l10n.searchBy,
                            child: TextFormField(
                              decoration: InputDecoration(
                                contentPadding: EdgeInsets.zero,
                                hintText: l10n.searchBy,
                                isCollapsed: true,
                                isDense: true,
                                // Inside the field, so a click on ✕ is no tap
                                // outside it, and no other action slides
                                // under the pointer when ✕ goes (#603).
                                suffixIcon: filter.isEmpty
                                    ? null
                                    : IconButton(
                                        tooltip: l10n.buttonClose,
                                        icon: const Icon(Icons.clear_rounded),
                                        onPressed: cubit.clearSearchFilter,
                                      ),
                              ),
                              controller: _searchController,
                              onChanged: cubit.setSearchFilter,
                              textInputAction: TextInputAction.go,
                            ),
                          ),
                        ),
                      ],
                    ),
              progress: TenturaTopBar.loadingBar(
                context,
                state.isLoading && state.items.isNotEmpty,
              ),
            ),
            body: SafeArea(
              child: _isScatterView ? body : TenturaContentColumn(child: body),
            ),
          ),
        );
      },
    );
  }
}

class _RatingHeatmapHeader extends StatelessWidget {
  const _RatingHeatmapHeader({
    required this.l10n,
    required this.cubit,
    required this.rankFromYouLabel,
    required this.rankToYouLabel,
    required this.isSortedByReverse,
    required this.isSortedByAsc,
    required this.isSortedByAlter,
    required this.isSortedByClass,
  });

  final L10n l10n;
  final RatingCubit cubit;
  final String rankFromYouLabel;
  final String rankToYouLabel;
  final bool isSortedByReverse;
  final bool isSortedByAsc;
  final bool isSortedByAlter;
  final bool isSortedByClass;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final colorScheme = Theme.of(context).colorScheme;
    // Column labels on the label scale: at titleSmall (15) the two rank
    // labels were cut to "I tr…" / "They t…" on a phone.
    final headerLabelStyle = TenturaText.labelMedium(
      colorScheme.onSurfaceVariant,
    );
    return SizedBox(
      height: tt.buttonHeight,
      child: Container(
        padding: EdgeInsets.fromLTRB(
          tt.screenHPadding,
          tt.tightGap,
          tt.screenHPadding,
          tt.tightGap,
        ),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainer,
          border: Border(
            bottom: BorderSide(color: tt.divider),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              flex: 4,
              child: _RatingSortHeader(
                label: l10n.alter,
                isActive: isSortedByAlter,
                isAscending: isSortedByAsc,
                labelStyle: headerLabelStyle,
                onTap: cubit.sortByAlterColumn,
              ),
            ),
            const SizedBox(width: kRatingColumnGap),
            Expanded(
              flex: 2,
              child: _RatingSortHeader(
                label: rankFromYouLabel,
                tooltip: l10n.rankFromYouHint,
                isActive:
                    !isSortedByReverse && !isSortedByAlter && !isSortedByClass,
                isAscending: isSortedByAsc,
                labelStyle: headerLabelStyle,
                alignment: Alignment.center,
                onTap: cubit.sortByDirectColumn,
              ),
            ),
            const SizedBox(width: kRatingColumnGap),
            Expanded(
              flex: 2,
              child: _RatingSortHeader(
                label: rankToYouLabel,
                tooltip: l10n.rankToYouHint,
                isActive:
                    isSortedByReverse && !isSortedByAlter && !isSortedByClass,
                isAscending: isSortedByAsc,
                labelStyle: headerLabelStyle,
                alignment: Alignment.center,
                onTap: cubit.sortByReverseColumn,
              ),
            ),
            const SizedBox(width: kRatingColumnGap),
            Expanded(
              flex: 2,
              child: _RatingSortHeader(
                label: l10n.classLabel,
                isActive: isSortedByClass,
                isAscending: isSortedByAsc,
                labelStyle: headerLabelStyle,
                alignment: Alignment.center,
                onTap: cubit.sortByClassColumn,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RatingSortHeader extends StatelessWidget {
  const _RatingSortHeader({
    required this.label,
    required this.isActive,
    required this.isAscending,
    required this.labelStyle,
    required this.onTap,
    this.alignment = Alignment.centerLeft,
    this.tooltip,
  });

  final String label;

  /// Explains what the column's number is; defaults to [label].
  final String? tooltip;
  final bool isActive;
  final bool isAscending;
  final TextStyle labelStyle;
  final VoidCallback onTap;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final colorScheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip ?? label,
      child: Semantics(
        button: true,
        label: label,
        child: InkWell(
          onTap: onTap,
          child: Align(
            alignment: alignment,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label,
                    style: labelStyle,
                    textAlign: alignment == Alignment.center
                        ? TextAlign.center
                        : TextAlign.start,
                    // Two lines before an ellipsis: a phone column is ~70 dp.
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (isActive)
                  Icon(
                    isAscending
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: tt.iconSize,
                    color: colorScheme.onSurfaceVariant,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
