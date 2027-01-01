import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../bloc/field_dashboard_cubit.dart';
import '../dashboard_actions.dart';
import 'calendar_agenda.dart';
import 'calendar_days.dart';

/// The Field's week and month share one date selection and agenda. Unlike
/// TenturaSectionHeader the period heading needs controls on both sides.
class DashboardCalendar extends StatelessWidget {
  const DashboardCalendar({
    required this.state,
    required this.actions,
    this.fullPage = false,
    super.key,
  });
  final FieldDashboard state;
  final DashboardActions actions;
  final bool fullPage;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final days = CalendarDays(
      state: state,
      onSelect: actions.cubit.selectDay,
      month: fullPage,
    );
    final agenda = CalendarAgenda(
      entries: state.onDay(state.selectedDay),
      onOpen: actions.open,
    );
    if (!fullPage) {
      var distance = 0.0;
      return Column(
        spacing: TenturaSpacing.headingGap,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _heading(context),
          TenturaTechCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onHorizontalDragStart: (_) => distance = 0,
                  onHorizontalDragUpdate: (details) =>
                      distance += details.delta.dx,
                  onHorizontalDragEnd: (details) {
                    // A deliberate drag can end at rest, unlike a fling.
                    final velocity = details.primaryVelocity ?? 0;
                    if (velocity == 0 && distance.abs() < 2 * kTouchSlop)
                      return;
                    final delta = velocity == 0 ? distance : velocity;
                    actions.cubit.shiftWeek(delta < 0 ? 1 : -1);
                  },
                  child: days,
                ),
                const TenturaHairlineDivider(),
                agenda,
              ],
            ),
          ),
        ],
      );
    }

    final date = DateFormat.MMMMd(l10n.localeName);
    final month = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TenturaTechCard(
          padding: EdgeInsets.zero,
          child: Column(children: [_heading(context), days]),
        ),
        TenturaTextAction(
          label: '${l10n.dashboardToday} · ${date.format(state.today)}',
          flushStart: true,
          inActionRow: true,
          onPressed: () => actions.cubit.selectDay(state.today),
        ),
      ],
    );
    final list = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TenturaSectionHeader(
          label: date.format(state.selectedDay),
          spacing: SectionSpacing.flushTop,
        ),
        TenturaTechCard(padding: EdgeInsets.zero, child: agenda),
      ],
    );
    return Scaffold(
      appBar: TenturaTopBar.of(
        context,
        leading: BackButton(onPressed: () => Navigator.of(context).maybePop()),
        title: Text(l10n.dashboardCalendar),
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 960;
            return SingleChildScrollView(
              padding: EdgeInsets.symmetric(
                horizontal: tt.screenHPadding,
                vertical: tt.rowGap,
              ),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: wide
                        ? TenturaSpacing.composerContentMaxWidth
                        : TenturaSpacing.readingMaxWidth,
                  ),
                  child: wide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: tt.sectionGap,
                          children: [
                            Expanded(child: month),
                            Expanded(child: list),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: tt.rowGap,
                          children: [month, list],
                        ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _heading(BuildContext context) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final locale = l10n.localeName;
    final selected = state.selectedDay;
    final title = fullPage
        ? toBeginningOfSentenceCase(
            DateFormat.yMMMM(locale).format(selected),
            locale,
          )
        : _weekLabel(locale);
    Widget arrow(int delta) {
      final next = delta > 0;
      return IconButton(
        tooltip: fullPage
            ? next
                  ? l10n.dashboardNextMonth
                  : l10n.dashboardPreviousMonth
            : next
            ? l10n.dashboardNextWeek
            : l10n.dashboardPreviousWeek,
        icon: Icon(next ? Icons.chevron_right : Icons.chevron_left),
        color: Theme.of(context).colorScheme.primary,
        onPressed: () {
          if (fullPage) {
            actions.cubit.selectDay(
              DateTime(selected.year, selected.month + delta),
            );
          } else {
            actions.cubit.shiftWeek(delta);
          }
        },
      );
    }

    final pager = Row(
      mainAxisSize: fullPage ? MainAxisSize.max : MainAxisSize.min,
      children: [
        arrow(-1),
        Flexible(
          fit: fullPage ? FlexFit.tight : FlexFit.loose,
          child: Text(
            title,
            textAlign: TextAlign.center,
            style: fullPage
                ? TenturaText.sectionTitle(tt.text)
                : TenturaText.titleSmall(tt.text),
          ),
        ),
        arrow(1),
      ],
    );
    if (fullPage) return pager;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        pager,
        TenturaTextAction(
          label: l10n.dashboardMonth,
          icon: Icon(TenturaIcons.calendar, size: tt.iconSize),
          flushEnd: true,
          onPressed: () => actions.show(DashboardPage.month),
        ),
      ],
    );
  }

  String _weekLabel(String locale) {
    final week = state.week;
    final first = week.first;
    final last = week.last;
    if (first.month != last.month) {
      final date = DateFormat.MMMd(locale);
      return '${date.format(first)} – ${date.format(last)}';
    }
    final date = DateFormat.MMMMd(locale);
    final day = DateFormat.d(locale);
    return date
        .format(first)
        .replaceFirst(
          day.format(first),
          '${day.format(first)}–${day.format(last)}',
        );
  }
}
