import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_group.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/features/capability/ui/widget/capability_group_section.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/accordion_expansion.dart';
import 'package:tentura/ui/widget/auto_leading_with_fallback.dart';

import '../bloc/routing_mute_cubit.dart';

@RoutePage()
class RoutingMuteScreen extends StatelessWidget implements AutoRouteWrapper {
  const RoutingMuteScreen({super.key});

  @override
  Widget wrappedRoute(BuildContext context) => BlocProvider(
    create: (_) {
      final cubit = RoutingMuteCubit();
      unawaited(cubit.fetch());
      return cubit;
    },
    child: this,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return HomeRailFrame(
      selectedTab: HomeTab.me,
      child: Scaffold(
        appBar: TenturaTopBar.of(
          context,
          leading: const AutoLeadingWithFallback(fallbackPath: kPathSettings),
          title: Text(
            l10n.routingMuteScreenTitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        body: BlocBuilder<RoutingMuteCubit, RoutingMuteState>(
          builder: (context, state) {
            if (state.isLoading) {
              return const Center(child: TenturaCircularProgress());
            }
            final cubit = context.read<RoutingMuteCubit>();
            final theme = Theme.of(context);
            final tt = context.tt;
            final sections = <Widget>[];
            for (final group in CapabilityGroup.values) {
              final tags = CapabilityTag.values
                  .where((tag) => tag.group == group)
                  .toList();
              final selectedSlugs = {
                for (final tag in tags)
                  if (!state.mutedSlugs.contains(tag.slug)) tag.slug,
              };
              sections.add(
                CapabilityGroupSection(
                  group: group,
                  tags: tags,
                  selectedSlugs: selectedSlugs,
                  initiallyExpanded: selectedSlugs.length < tags.length,
                  showTotal: true,
                  fillChipWidth: false,
                  onToggle: (slug, enabled) =>
                      unawaited(cubit.toggleMute(slug: slug, muted: !enabled)),
                ),
              );
            }
            return TenturaContentColumn(
              child: ListView(
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      tt.screenHPadding,
                      tt.sectionGap,
                      tt.screenHPadding,
                      tt.tightGap,
                    ),
                    child: Text(
                      l10n.routingMuteScreenDescription,
                      style: TenturaText.bodySmall(tt.textMuted),
                    ),
                  ),
                  ExpansionTileTheme(
                    // Keeps tile headers flush with the description's left
                    // edge (issue #139).
                    data: ExpansionTileTheme.of(context).copyWith(
                      tilePadding: EdgeInsets.symmetric(
                        horizontal: tt.screenHPadding,
                      ),
                    ),
                    child: AccordionExpansionGroup(
                      child: Theme(
                        // One interaction theme for the whole set, matching
                        // CapabilityChipSet's per-chip styling.
                        data: theme.copyWith(
                          splashFactory: NoSplash.splashFactory,
                          highlightColor: Colors.transparent,
                          hoverColor: Colors.transparent,
                          focusColor: Colors.transparent,
                          splashColor: Colors.transparent,
                          colorScheme: theme.colorScheme.copyWith(
                            surfaceTint: Colors.transparent,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: sections,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
