import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_group.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';

import '../../domain/constellation_filters.dart';
import '../bloc/constellation_cubit.dart';
import 'constellation_field_hidden_sheet.dart';
import 'package:tentura/features/phantoms/ui/widget/shared_phantom_hidden_sheet.dart';

Future<void> showConstellationFilterSheet(
  BuildContext context, {
  required ConstellationCubit cubit,
}) {
  if (cubit.phantomsEnabled) {
    unawaited(cubit.refreshHiddenSharedPlaceholderCount());
  }
  return showTenturaAdaptiveSheet<void>(
    context: context,
    builder: (_) => BlocProvider.value(
      value: cubit,
      child: const _ConstellationFilterSheet(),
    ),
  );
}

class _ConstellationFilterSheet extends StatelessWidget {
  const _ConstellationFilterSheet();

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final media = MediaQuery.of(context);
    final maxHeight = media.size.height * 0.85;

    return BlocBuilder<ConstellationCubit, ConstellationState>(
      buildWhen: (previous, current) =>
          previous.filterCapabilitySlugs != current.filterCapabilitySlugs ||
          previous.filterLocation != current.filterLocation ||
          previous.filterTiming != current.filterTiming ||
          previous.filterActivityRecency != current.filterActivityRecency ||
          previous.filterIncludeUnspecified !=
              current.filterIncludeUnspecified ||
          previous.membershipFilters != current.membershipFilters ||
          previous.field != current.field ||
          previous.composition != current.composition ||
          previous.hiddenByYouCount != current.hiddenByYouCount ||
          previous.hiddenSharedPlaceholderCount !=
              current.hiddenSharedPlaceholderCount,
      builder: (context, state) {
        final cubit = context.read<ConstellationCubit>();
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.symmetric(horizontal: tt.screenHPadding),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      l10n.constellationFiltersTitle,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    TextButton(
                      key: const Key('constellation.filter.sheet_clear'),
                      onPressed: cubit.canClearFilters
                          ? cubit.clearFilters
                          : null,
                      child: Text(l10n.constellationClearFilters),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    tt.screenHPadding,
                    tt.tightGap,
                    tt.screenHPadding,
                    media.padding.bottom + tt.rowGap,
                  ),
                  child: const ConstellationFilterBar(),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Cap / budget notices shown above the constellation canvas (not in the
/// filter sheet).
class ConstellationFieldNotices extends StatelessWidget {
  const ConstellationFieldNotices({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ConstellationCubit, ConstellationState>(
      buildWhen: (previous, current) =>
          previous.field != current.field ||
          previous.capped != current.capped ||
          previous.keptPeerIds != current.keptPeerIds ||
          previous.paths != current.paths,
      builder: (context, _) {
        final cubit = context.read<ConstellationCubit>();
        return _FieldLevelNotices(cubit: cubit);
      },
    );
  }
}

/// Compact empty-filter banner for the map surface.
class ConstellationEmptyFilterBanner extends StatelessWidget {
  const ConstellationEmptyFilterBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ConstellationCubit, ConstellationState>(
      buildWhen: (previous, current) =>
          previous.filterCapabilitySlugs != current.filterCapabilitySlugs ||
          previous.filterLocation != current.filterLocation ||
          previous.filterTiming != current.filterTiming ||
          previous.filterActivityRecency != current.filterActivityRecency ||
          previous.filterIncludeUnspecified !=
              current.filterIncludeUnspecified ||
          previous.field != current.field ||
          previous.viewMode != current.viewMode,
      builder: (context, state) {
        final cubit = context.read<ConstellationCubit>();
        if (!cubit.isFilteredResultEmpty ||
            state.viewMode != ConstellationViewMode.map) {
          return const SizedBox.shrink();
        }
        final l10n = L10n.of(context)!;
        final tt = context.tt;
        final theme = Theme.of(context);
        return Material(
          color: theme.colorScheme.surfaceContainerHighest,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: tt.screenHPadding,
              vertical: tt.tightGap,
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  l10n.constellationEmptyFiltered,
                  key: const Key('constellation.filter.empty'),
                  style: theme.textTheme.bodyMedium,
                ),
                FilledButton.tonal(
                  key: const Key('constellation.filter.clear'),
                  onPressed: cubit.canClearFilters ? cubit.clearFilters : null,
                  child: Text(l10n.constellationClearFilters),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class ConstellationFilterBar extends StatelessWidget {
  const ConstellationFilterBar({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ConstellationCubit, ConstellationState>(
      buildWhen: (previous, current) =>
          previous.filterCapabilitySlugs != current.filterCapabilitySlugs ||
          previous.filterLocation != current.filterLocation ||
          previous.filterTiming != current.filterTiming ||
          previous.filterActivityRecency != current.filterActivityRecency ||
          previous.filterIncludeUnspecified !=
              current.filterIncludeUnspecified ||
          previous.membershipFilters != current.membershipFilters ||
          previous.field != current.field ||
          previous.composition != current.composition ||
          previous.hiddenByYouCount != current.hiddenByYouCount ||
          previous.hiddenSharedPlaceholderCount !=
              current.hiddenSharedPlaceholderCount,
      builder: (context, state) {
        final cubit = context.read<ConstellationCubit>();
        final l10n = L10n.of(context)!;
        final tt = context.tt;
        final theme = Theme.of(context);
        final hiddenCount = cubit.hiddenPinnedBeaconCount;

        return Material(
          color: Theme.of(context).colorScheme.surface,
          child: Column(
            key: const Key('constellation.filter_bar'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _MembershipFilters(cubit: cubit),
              if (hiddenCount > 0) ...[
                SizedBox(height: tt.tightGap),
                Text(
                  l10n.constellationHiddenPinsCount(hiddenCount),
                  key: TestIds.key(TestIds.constellationHiddenPinsCount),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              SizedBox(height: tt.sectionGap),
              _CapabilityFilters(cubit: cubit),
              SizedBox(height: tt.tightGap),
              _LocationFilters(cubit: cubit),
              SizedBox(height: tt.tightGap),
              _TimingFilters(cubit: cubit),
              SizedBox(height: tt.tightGap),
              _ActivityRecencyFilters(cubit: cubit),
              SizedBox(height: tt.tightGap),
              SwitchListTile.adaptive(
                key: const Key('constellation.filter.include_unspecified'),
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.constellationIncludeUnspecified),
                value: state.filterIncludeUnspecified,
                onChanged: cubit.setFilterIncludeUnspecified,
              ),
              if (state.hiddenByYouCount > 0 ||
                  state.hiddenSharedPlaceholderCount > 0) ...[
                SizedBox(height: tt.sectionGap),
                TenturaMenuGroup(
                  children: [
                    if (state.hiddenByYouCount > 0)
                      TenturaMenuTile(
                        key: TestIds.key(TestIds.constellationHiddenByYouRow),
                        icon: Icons.visibility_off_outlined,
                        title: l10n.constellationHiddenByYouRow(
                          state.hiddenByYouCount,
                        ),
                        onTap: () => unawaited(
                          showConstellationFieldHiddenSheet(
                            context,
                            cubit: cubit,
                          ),
                        ),
                      ),
                    if (state.hiddenSharedPlaceholderCount > 0)
                      TenturaMenuTile(
                        key: const Key(
                          'constellation.filter.hidden_shared_placeholders',
                        ),
                        icon: Icons.person_off_outlined,
                        title: l10n.sharedPlaceholderHiddenRow(
                          state.hiddenSharedPlaceholderCount,
                        ),
                        onTap: () => unawaited(
                          showSharedPhantomHiddenSheet(
                            context,
                            cubit: cubit,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _FieldLevelNotices extends StatelessWidget {
  const _FieldLevelNotices({required this.cubit});

  final ConstellationCubit cubit;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final notices = <Widget>[];

    if (cubit.peersCapped) {
      notices.add(
        _NoticeCard(
          key: const Key('constellation.notice.peers_capped'),
          message: l10n.constellationPathOmittedByCap,
          actionLabel: l10n.constellationFallbackListLink,
          onAction: () => cubit.setViewMode(ConstellationViewMode.text),
        ),
      );
    }
    if (cubit.requestsCapped) {
      notices.add(
        _NoticeCard(
          key: const Key('constellation.notice.requests_capped'),
          message: l10n.constellationRequestsCapped,
        ),
      );
    }
    if (cubit.renderBudgetCapped) {
      notices.add(
        _NoticeCard(
          key: const Key('constellation.notice.render_budget_capped'),
          message: l10n.constellationRenderBudgetCapped,
        ),
      );
    }

    if (notices.isEmpty) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: tt.screenHPadding,
        vertical: tt.tightGap,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < notices.length; i++) ...[
            if (i > 0) SizedBox(height: tt.tightGap),
            notices[i],
          ],
        ],
      ),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({
    required this.message,
    this.actionLabel,
    this.onAction,
    super.key,
  });

  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(tt.cardRadius),
      ),
      child: Padding(
        padding: tt.cardPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              SizedBox(height: tt.tightGap),
              TextButton(
                key: const Key('constellation.notice.fallback_list'),
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MembershipFilters extends StatelessWidget {
  const _MembershipFilters({required this.cubit});

  final ConstellationCubit cubit;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final state = cubit.state;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile.adaptive(
          key: TestIds.key(TestIds.constellationFilterShowClosed),
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.constellationFilterShowClosed),
          value: state.membershipFilters.showClosed,
          onChanged: (value) => unawaited(cubit.setShowClosed(value)),
        ),
        SwitchListTile.adaptive(
          key: TestIds.key(TestIds.constellationFilterParticipatedOnly),
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.constellationFilterParticipatedOnly),
          value: state.membershipFilters.participatedOnly,
          onChanged: (value) => unawaited(cubit.setParticipatedOnly(value)),
        ),
      ],
    );
  }
}

class _CapabilityFilters extends StatelessWidget {
  const _CapabilityFilters({required this.cubit});

  final ConstellationCubit cubit;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final slugs = cubit.availableCapabilitySlugs().toList()..sort();
    if (slugs.isEmpty) {
      return const SizedBox.shrink();
    }

    final selected = cubit.state.filterCapabilitySlugs;
    final available = slugs.toSet();
    // Same taxonomy and grouping as the Requirements picker (#457): only the
    // groups present in this field, chips in catalog order.
    final groups = <CapabilityGroup, List<String>>{
      for (final group in CapabilityGroup.values)
        group: [
          for (final tag in CapabilityTag.values)
            if (tag.group == group && available.contains(tag.slug)) tag.slug,
        ],
    }..removeWhere((_, groupSlugs) => groupSlugs.isEmpty);
    final ungrouped = [
      for (final slug in slugs)
        if (CapabilityTag.fromSlug(slug) == null) slug,
    ];

    Widget chip(String slug) => FilterChip(
      key: Key('constellation.filter.capability.$slug'),
      label: Text(CapabilityTag.fromSlug(slug)?.labelOf(l10n) ?? slug),
      selected: selected.contains(slug),
      onSelected: (value) {
        final next = Set<String>.from(selected);
        value ? next.add(slug) : next.remove(slug);
        cubit.setFilterCapabilitySlugs(next);
      },
    );

    Widget chipWrap(List<Widget> children) => Wrap(
      spacing: tt.tightGap,
      runSpacing: tt.tightGap,
      children: children,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.constellationFilterCapability,
          style: Theme.of(context).textTheme.labelLarge,
        ),
        SizedBox(height: tt.rowGap),
        chipWrap([
          // No capability picked means every capability, like Location's
          // "Any"; it was labelled "Unspecified" (#457).
          FilterChip(
            key: const Key('constellation.filter.capability.any'),
            label: Text(l10n.constellationFilterCapabilityAny),
            selected: selected.isEmpty,
            onSelected: (_) => cubit.setFilterCapabilitySlugs(const {}),
          ),
        ]),
        for (final entry in groups.entries) ...[
          SizedBox(height: tt.rowGap),
          Text(
            _capabilityGroupLabel(l10n, entry.key),
            style: Theme.of(context).textTheme.labelMedium,
          ),
          SizedBox(height: tt.tightGap),
          chipWrap([for (final slug in entry.value) chip(slug)]),
        ],
        if (ungrouped.isNotEmpty) ...[
          SizedBox(height: tt.rowGap),
          chipWrap([for (final slug in ungrouped) chip(slug)]),
        ],
      ],
    );
  }

  static String _capabilityGroupLabel(L10n l10n, CapabilityGroup group) =>
      switch (group) {
        CapabilityGroup.logistics => l10n.capabilityGroupLogistics,
        CapabilityGroup.communication => l10n.capabilityGroupCommunication,
        CapabilityGroup.knowledge => l10n.capabilityGroupKnowledge,
        CapabilityGroup.care => l10n.capabilityGroupCare,
        CapabilityGroup.resources => l10n.capabilityGroupResources,
        CapabilityGroup.technical => l10n.capabilityGroupTechnical,
        CapabilityGroup.rpg => l10n.capabilityGroupRpg,
        CapabilityGroup.special => l10n.capabilityGroupSpecial,
      };
}

class _LocationFilters extends StatelessWidget {
  const _LocationFilters({required this.cubit});

  final ConstellationCubit cubit;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final current = cubit.state.filterLocation;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.constellationFilterLocation,
          style: Theme.of(context).textTheme.labelLarge,
        ),
        SizedBox(height: tt.rowGap),
        Wrap(
          spacing: tt.tightGap,
          runSpacing: tt.tightGap,
          children: [
            for (final option in LocationFilter.values)
              FilterChip(
                key: Key('constellation.filter.location.${option.name}'),
                label: Text(_locationLabel(l10n, option)),
                selected: current == option,
                onSelected: (selected) {
                  if (selected) {
                    cubit.setFilterLocation(option);
                  }
                },
              ),
          ],
        ),
      ],
    );
  }

  String _locationLabel(L10n l10n, LocationFilter filter) => switch (filter) {
    LocationFilter.any => l10n.constellationFilterLocationAny,
    LocationFilter.hasLocation => l10n.constellationFilterLocationHas,
    LocationFilter.unspecified => l10n.constellationUnspecifiedGroup,
  };
}

class _TimingFilters extends StatelessWidget {
  const _TimingFilters({required this.cubit});

  final ConstellationCubit cubit;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final timing = cubit.state.filterTiming;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.constellationFilterTiming,
          style: Theme.of(context).textTheme.labelLarge,
        ),
        SizedBox(height: tt.rowGap),
        Wrap(
          spacing: tt.tightGap,
          runSpacing: tt.tightGap,
          children: [
            FilterChip(
              key: const Key('constellation.filter.timing.any'),
              label: Text(l10n.constellationFilterTimingAny),
              selected: timing is TimingFilterAny,
              onSelected: (selected) {
                if (selected) {
                  cubit.setFilterTiming(const TimingFilterAny());
                }
              },
            ),
            FilterChip(
              key: const Key('constellation.filter.timing.undated'),
              label: Text(l10n.constellationUnspecifiedGroup),
              selected: timing is TimingFilterUndated,
              onSelected: (selected) {
                if (selected) {
                  cubit.setFilterTiming(const TimingFilterUndated());
                }
              },
            ),
            FilterChip(
              key: const Key('constellation.filter.timing.within_7'),
              label: Text(l10n.constellationFilterTimingWithinDays(7)),
              selected: timing is TimingFilterWithinDays && timing.days == 7,
              onSelected: (selected) {
                if (selected) {
                  cubit.setFilterTiming(timingFilterWithinDays(7));
                }
              },
            ),
          ],
        ),
      ],
    );
  }
}

class _ActivityRecencyFilters extends StatelessWidget {
  const _ActivityRecencyFilters({required this.cubit});

  final ConstellationCubit cubit;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final activityRecency = cubit.state.filterActivityRecency;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.constellationFilterActivityRecency,
          style: Theme.of(context).textTheme.labelLarge,
        ),
        SizedBox(height: tt.rowGap),
        Wrap(
          spacing: tt.tightGap,
          runSpacing: tt.tightGap,
          children: [
            FilterChip(
              key: const Key('constellation.filter.activity.any'),
              label: Text(l10n.constellationFilterActivityRecencyAny),
              selected: activityRecency is ActivityRecencyFilterAny,
              onSelected: (selected) {
                if (selected) {
                  cubit.setFilterActivityRecency(
                    const ActivityRecencyFilterAny(),
                  );
                }
              },
            ),
            for (final days in [7, 30, 90])
              FilterChip(
                key: Key('constellation.filter.activity.within_$days'),
                label: Text(
                  l10n.constellationFilterActivityRecencyWithinDays(days),
                ),
                selected:
                    activityRecency is ActivityRecencyFilterWithinDays &&
                    activityRecency.days == days,
                onSelected: (selected) {
                  if (selected) {
                    cubit.setFilterActivityRecency(
                      activityRecencyFilterWithinDays(days),
                    );
                  }
                },
              ),
          ],
        ),
      ],
    );
  }
}
