import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/entity/dashboard_result.dart';
import 'dashboard_actions.dart';

/// DashboardNetwork uses local filters. These sections instead share a
/// server-paged list with a bounded inline preview and explicit continuation.
class DashboardPagedList<T> extends StatelessWidget {
  const DashboardPagedList({
    required this.section,
    required this.title,
    required this.empty,
    required this.fullPage,
    required this.previewSize,
    required this.actions,
    required this.page,
    required this.load,
    required this.row,
    super.key,
  });
  final DashboardSection<T> section;
  final String title;
  final String empty;
  final bool fullPage;
  final int previewSize;
  final DashboardActions actions;
  final DashboardPage page;
  final VoidCallback load;
  final Widget Function(BuildContext, T) row;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final items = section.items;
    final footer = section.loading
        ? const Center(child: TenturaCircularProgress())
        : section.failed || section.continuation != null
        ? TextButton(
            onPressed: load,
            child: Text(
              section.failed
                  ? l10n.dashboardRetry
                  : l10n.constellationPersonItemsLoadMore,
            ),
          )
        : null;
    if (!fullPage) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TenturaSectionHeader(
            spacing: SectionSpacing.flushTop,
            label: title,
            trailing: items.isEmpty
                ? null
                : TextButton(
                    onPressed: () => actions.show(page),
                    child: Text(l10n.dashboardAll),
                  ),
          ),
          TenturaTechCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final (index, item)
                    in items.take(previewSize).indexed) ...[
                  if (index > 0) const TenturaHairlineDivider(),
                  row(context, item),
                ],
                if (items.isEmpty && footer != null) footer,
              ],
            ),
          ),
        ],
      );
    }
    return Scaffold(
      appBar: TenturaTopBar.of(
        context,
        title: Text(title),
        leading: const BackButton(),
      ),
      body: SafeArea(
        child: TenturaContentColumn(
          child: !section.visible
              ? TenturaEmptyState(
                  icon: Icons.done_all,
                  title: empty,
                  actionLabel: l10n.dashboardBack,
                  onAction: () => Navigator.of(context).maybePop(),
                )
              : ListView.separated(
                  primary: false,
                  padding: EdgeInsets.symmetric(
                    horizontal: context.tt.screenHPadding,
                  ),
                  itemCount: items.length + (footer == null ? 0 : 1),
                  separatorBuilder: (_, _) => const TenturaHairlineDivider(),
                  itemBuilder: (context, index) => index == items.length
                      ? footer
                      : row(context, items[index]),
                ),
        ),
      ),
    );
  }
}
