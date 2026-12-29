part of 'dashboard_network.dart';

// A route's PageStorage is lost on pop. Tie offsets (not entries) to the
// viewer session so reopening All also restores the selected filter's list.
final _offsets = Expando<PageStorageBucket>();

Widget _networkList(
  BuildContext context,
  FieldDashboard state,
  DashboardActions actions,
) {
  final tt = context.tt;
  final l10n = L10n.of(context)!;
  final rows = state.filtered(state.filter);
  final largeText = MediaQuery.textScalerOf(context).scale(16) > 20;
  return Scaffold(
    appBar: TenturaTopBar.of(
      context,
      title: Text(l10n.dashboardNetwork),
      leading: const BackButton(),
    ),
    body: SafeArea(
      child: TenturaContentColumn(
        child: PageStorage(
          bucket: _offsets[actions.cubit] ??= PageStorageBucket(),
          child: CustomScrollView(
            key: PageStorageKey(state.filter),
            primary: false,
            slivers: [
              if (state.all.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: tt.screenHPadding,
                      vertical: tt.iconTextGap,
                    ),
                    // TenturaFilterChipRow only accepts exact integer counts;
                    // the Field can return lower bounds and must show the +.
                    child: Wrap(
                      spacing: tt.iconTextGap,
                      children: [
                        for (final filter in DashboardFilter.values)
                          ChoiceChip(
                            padding: EdgeInsets.zero,
                            labelPadding: EdgeInsets.symmetric(
                              horizontal: tt.iconTextGap,
                            ),
                            showCheckmark: false,
                            selected: state.filter == filter,
                            onSelected: (_) => actions.cubit.setFilter(filter),
                            label: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(switch (filter) {
                                    DashboardFilter.all => l10n.dashboardOpen,
                                    DashboardFilter.week => l10n.dashboardWeek,
                                    DashboardFilter.weekend =>
                                      l10n.dashboardWeekend,
                                  }),
                                ),
                                SizedBox(width: tt.tightGap),
                                Text(
                                  state.count(state.filtered(filter).length),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              if (rows.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: TenturaEmptyState(
                    icon: Icons.event_busy_outlined,
                    title: state.all.isEmpty
                        ? l10n.dashboardEmpty
                        : l10n.dashboardNoMatches,
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: tt.screenHPadding),
                  sliver: TenturaTechCard.sliver(
                    sliver: SliverList.separated(
                      itemCount: rows.length,
                      separatorBuilder: (_, _) =>
                          const TenturaHairlineDivider(),
                      itemBuilder: (context, index) {
                        final entry = rows[index];
                        final participants = entry.participants(l10n);
                        final meta = [
                          entry.when(context),
                          entry.address,
                          entry.name,
                        ].where((s) => s.isNotEmpty).join(' · ');
                        return TenturaListRow(
                          key: ValueKey(entry.id),
                          inset: TenturaListRowInset.card,
                          verticalPadding: tt.rowGap,
                          leading: entry.cover(tt.avatarSize),
                          title: Text(
                            entry.request.title,
                            style: TenturaText.titleSmall(tt.text),
                          ),
                          subtitle: meta.isEmpty
                              ? null
                              : Text(
                                  meta,
                                  style: TenturaText.meta(tt.textMuted),
                                ),
                          supporting: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (participants != null)
                                Text(
                                  participants,
                                  style: TenturaText.meta(tt.textMuted),
                                ),
                              if (largeText && entry.isNew) entry.badge(l10n)!,
                            ],
                          ),
                          trailing: largeText ? null : entry.badge(l10n),
                          onTap: () => actions.open(entry),
                        );
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
