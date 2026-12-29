import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../bloc/field_dashboard_cubit.dart';

/// Monday-first dates shared by the strip and the month. CalendarDatePicker
/// cannot show independent start, unread and today markers on each date.
class CalendarDays extends StatelessWidget {
  const CalendarDays({
    required this.state,
    required this.onSelect,
    required this.month,
    super.key,
  });

  final FieldDashboard state;
  final ValueChanged<DateTime> onSelect;
  final bool month;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final weekday = DateFormat.E(l10n.localeName);
    final fullDate = DateFormat.yMMMMEEEEd(l10n.localeName);
    final selected = state.selectedDay;
    final first = month
        ? DateTime(selected.year, selected.month)
        : state.week.first;
    final last = month
        ? DateTime(selected.year, selected.month + 1, 0)
        : state.week.last;
    final start = dashboardWeek(first).first;
    final rows = month ? (first.weekday - 1 + last.day + 6) ~/ 7 : 1;

    Widget name(DateTime date, Color color) {
      final label = weekday.format(date);
      return FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          toBeginningOfSentenceCase(label, l10n.localeName),
          style: TenturaText.labelMedium(color, fontWeight: FontWeight.w400),
        ),
      );
    }

    Widget day(DateTime date) {
      if (month && date.month != selected.month) return const SizedBox.shrink();
      final today = date == state.today;
      final active = date == selected;
      final starts = state.onDay(date).isNotEmpty;
      final unread = state.hasNews(date);
      final scheme = Theme.of(context).colorScheme;
      final color = active
          ? scheme.onPrimary
          : starts
          ? tt.onSelection
          : tt.textMuted;
      return Semantics(
        button: true,
        selected: active,
        label: [
          fullDate.format(date),
          if (today) l10n.dashboardToday,
          if (starts) l10n.dashboardStarts,
          if (unread) l10n.dashboardNewOnDay,
        ].join(', '),
        child: InkWell(
          onTap: () => onSelect(date),
          borderRadius: BorderRadius.circular(TenturaRadii.thumbnail),
          // Keep the gutters inside the target, including between month rows.
          child: Padding(
            padding: const EdgeInsets.all(TenturaSpacing.photoGap / 2),
            child: Ink(
              decoration: BoxDecoration(
                color: active
                    ? scheme.primary
                    : starts
                    ? tt.selection
                    : tt.card,
                borderRadius: BorderRadius.circular(TenturaRadii.thumbnail),
              ),
              child: ExcludeSemantics(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: tt.iconTextGap),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!month) name(date, color),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '${date.day}',
                              style:
                                  TenturaText.bodyMedium(
                                    color,
                                    fontWeight: starts
                                        ? FontWeight.w700
                                        : FontWeight.w400,
                                  ).copyWith(
                                    decoration: today
                                        ? TextDecoration.underline
                                        : null,
                                    decorationColor: color,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (unread)
                      PositionedDirectional(
                        top: tt.tightGap,
                        end: tt.tightGap,
                        child: SizedBox.square(
                          dimension: TenturaSpacing.statusPillDot,
                          child: active
                              ? DecoratedBox(
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: color,
                                  ),
                                )
                              : const TenturaUnreadDot(),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.symmetric(vertical: tt.iconTextGap),
      child: Column(
        children: [
          if (month)
            Row(
              children: [
                for (final date in state.week)
                  Expanded(child: Center(child: name(date, tt.textMuted))),
              ],
            ),
          for (var row = 0; row < rows; row++)
            ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: kMinInteractiveDimension,
              ),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < 7; i++)
                      Expanded(child: day(dashboardDay(start, row * 7 + i))),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
