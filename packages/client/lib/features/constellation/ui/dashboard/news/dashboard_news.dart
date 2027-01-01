import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/undo_snack_bar.dart';

import '../../bloc/field_dashboard_cubit.dart';
import '../dashboard_actions.dart';
import 'dashboard_news_row.dart';

/// TenturaSectionHeader with a three-request preview or the same queue on
/// its own Field page. Both read directly from the shared dashboard.
class DashboardNews extends StatefulWidget {
  const DashboardNews({
    required this.state,
    required this.actions,
    this.fullPage = false,
    super.key,
  });

  final FieldDashboard state;
  final DashboardActions actions;
  final bool fullPage;

  @override
  State<DashboardNews> createState() => _DashboardNewsState();
}

class _DashboardNewsState extends State<DashboardNews>
    with SingleTickerProviderStateMixin {
  late final _fill = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: 1,
  );
  late final _slide = Tween(
    begin: const Offset(0, 1),
    end: Offset.zero,
  ).chain(CurveTween(curve: Curves.easeOutCubic)).animate(_fill);
  int _gap = 0;

  @override
  void didUpdateWidget(DashboardNews oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = oldWidget.state.news;
    final after = widget.state.news;
    if (after.length != before.length - 1) return;
    // Only animate the suffix that actually moved, including the fourth
    // request entering the preview. Don't replay on unrelated rebuilds.
    _gap = 0;
    while (_gap < after.length && after[_gap].id == before[_gap].id) {
      _gap++;
    }
    if (_gap == after.length ||
        !widget.fullPage && _gap >= FieldDashboard.previewLength) {
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) return;
    _fill.forward(from: 0);
  }

  @override
  void dispose() {
    _fill.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.fullPage) {
      // A pop must also remove the page's undo bar.
      return PaneScaffoldMessenger(child: Builder(builder: _page));
    }
    final state = widget.state;
    final news = state.news;
    if (news.isEmpty) return const SizedBox.shrink();
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TenturaSectionHeader(
          spacing: SectionSpacing.flushTop,
          label: l10n.dashboardNews,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _markAll(context),
              _count(),
              TextButton(
                onPressed: () => widget.actions.show(DashboardPage.news),
                style: TextButton.styleFrom(
                  padding: EdgeInsetsDirectional.only(start: tt.iconTextGap),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(l10n.dashboardAll),
                    Icon(Icons.chevron_right, size: tt.iconSize),
                  ],
                ),
              ),
            ],
          ),
        ),
        ClipRRect(
          borderRadius: BorderRadius.circular(tt.cardRadius),
          child: TenturaTechCardStatic(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final (i, entry)
                    in news.take(FieldDashboard.previewLength).indexed)
                  _row(context, i, entry),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _count() => TenturaCountBadge.unread(
    count: widget.state.totalUnread,
    text: widget.state.eventCount,
  );

  Widget _markAll(BuildContext context) => IconButton(
    tooltip: L10n.of(context)!.dashboardMarkAll,
    icon: Icon(
      Icons.done_all,
      size: context.tt.iconSize,
      color: context.tt.icon,
    ),
    onPressed: () => _mark(context, widget.actions.cubit),
  );

  Widget _page(BuildContext context) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final news = widget.state.news;
    final indices = {for (final (i, entry) in news.indexed) entry.id: i};
    return Scaffold(
      appBar: TenturaTopBar.of(
        context,
        title: Text(l10n.dashboardNews),
        leading: const BackButton(),
        actions: [
          if (news.isNotEmpty) ...[_count(), _markAll(context)],
        ],
      ),
      body: SafeArea(
        child: TenturaContentColumn(
          maxWidth: TenturaSpacing.readingMaxWidth,
          child: news.isEmpty
              ? TenturaEmptyState(
                  icon: Icons.done_all,
                  title: l10n.dashboardNoNews,
                  actionLabel: l10n.dashboardBack,
                  onAction: () => Navigator.of(context).maybePop(),
                )
              : ListView.builder(
                  padding: EdgeInsets.symmetric(
                    horizontal: tt.screenHPadding,
                    vertical: tt.tightGap,
                  ),
                  itemCount: news.length,
                  findChildIndexCallback: (key) =>
                      indices[(key as ValueKey<String>).value],
                  itemBuilder: (context, i) {
                    if (i == news.length - 1) {
                      unawaited(widget.actions.cubit.loadMore());
                    }
                    return _row(context, i, news[i]);
                  },
                ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, int index, DashboardEvent entry) {
    final tt = context.tt;
    final radius = Radius.circular(tt.cardRadius);
    final row = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (index != 0) const TenturaHairlineDivider(),
        DashboardNewsRow(
          entry: entry,
          fullPage: widget.fullPage,
          hasNext:
              index + 1 < widget.state.news.length &&
              (widget.fullPage || index + 1 < FieldDashboard.previewLength),
          open: () => widget.actions.openEvent(entry),
          dismiss: () => _mark(context, widget.actions.cubit, entry.id),
        ),
      ],
    );
    return SlideTransition(
      key: ValueKey(entry.id),
      position: index >= _gap
          ? _slide
          : const AlwaysStoppedAnimation(Offset.zero),
      child: widget.fullPage
          ? Material(
              color: tt.card,
              clipBehavior: Clip.antiAlias,
              borderRadius: BorderRadius.vertical(
                top: index == 0 ? radius : Radius.zero,
                bottom: index == widget.state.news.length - 1
                    ? radius
                    : Radius.zero,
              ),
              child: row,
            )
          : row,
    );
  }
}

// The last mark unmounts the preview immediately. Neither Undo nor a late
// storage failure can depend on that element still being mounted.
void _mark(BuildContext context, FieldDashboardCubit cubit, [String? id]) {
  final messenger = ScaffoldMessenger.of(context);
  final route = ModalRoute.of(context);
  final l10n = L10n.of(context)!;
  final batch = id == null ? cubit.state.news : null;
  bool active() =>
      !cubit.isClosed &&
      messenger.mounted &&
      (route == null || route.isCurrent);

  // The messenger outlives the signed-in Field. Retire only this action
  // when its session ends, or when a failed dismissal is no longer relevant.
  void bind(
    ScaffoldFeatureController<SnackBar, SnackBarClosedReason> bar, {
    String? retryKey,
  }) {
    void remove() {
      if (messenger.mounted) messenger.removeCurrentSnackBar();
    }

    final subscription = cubit.stream.listen((state) {
      if (retryKey != null && !state.news.any((e) => e.id == retryKey)) {
        remove();
      }
    }, onDone: remove);
    unawaited(bar.closed.then((_) => subscription.cancel()));
  }

  void retry(VoidCallback action, {String? retryKey}) {
    if (!active()) return;
    messenger.removeCurrentSnackBar();
    final bar = showChoicesSnackBar(
      messenger,
      text: l10n.dashboardReadError,
      choices: [
        (
          label: l10n.dashboardRetry,
          onPressed: () => scheduleMicrotask(action),
        ),
      ],
    );
    bind(bar, retryKey: retryKey);
  }

  Future<void> undo() async {
    if (!active() || !cubit.state.canUndo) return;
    if (!await cubit.undo()) retry(undo);
  }

  Future<void> mark() async {
    if (!active()) return;
    // Retire Retry before the optimistic removal emits. Its listener must
    // never mistake this new dismissal for a revocation and remove Undo.
    messenger.removeCurrentSnackBar();
    final saved = id == null ? cubit.markAll(batch: batch) : cubit.markRead(id);
    final bar = showUndoSnackBar(
      null,
      messenger: messenger,
      text: l10n.dashboardRead,
      undoLabel: l10n.dashboardUndo,
      onUndo: undo,
      duration: const Duration(milliseconds: 6500),
    );
    if (bar != null) bind(bar);
    var current = true;
    unawaited(bar?.closed.then((_) => current = false));
    if (!await saved && current) retry(mark, retryKey: id);
  }

  unawaited(mark());
}
