import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/entity/beacon_plan.dart';
import '../util/plan_presenter.dart';

/// As wide as a time of day gets, in 24 and in 12 hours.
final _widestTime = DateTime(2000, 1, 1, 22);

/// One step of the Plan list: tick box, time, assignee avatar, title and the
/// status meta (overdue, «отметка: X», «ждёт подтверждения»).
class PlanStepRow extends StatelessWidget {
  const PlanStepRow({
    required this.step,
    required this.people,
    required this.now,
    required this.tickable,
    required this.showAckState,
    required this.timeSlots,
    this.dimmed = false,
    this.busy = false,
    this.onToggleDone,
    this.onTap,
    super.key,
  });

  final PlanStep step;
  final PlanPeople people;
  final DateTime now;
  final bool tickable;

  /// Editors see «ждёт подтверждения: X».
  final bool showAckState;

  /// What the time column holds at its widest, see [timeSlotsFor]. Empty when
  /// no step of the list has a time: there is no such column then.
  final List<String> timeSlots;
  final bool dimmed;
  final bool busy;
  final VoidCallback? onToggleDone;
  final VoidCallback? onTap;

  static Key keyFor(String stepId) => Key('plan-step-$stepId');

  /// The [timeSlots] shared by all rows of a list, so that every title starts
  /// at the same place, one without a time too.
  static List<String> timeSlotsFor(Iterable<PlanStep> steps, L10n l10n) {
    final widest = planTime(_widestTime, l10n.localeName);
    return [
      if (steps.any((step) => step.startAt != null)) '–$widest',
      if (steps.any((step) => step.startAt == null && step.endAt != null))
        l10n.planEndOnly(widest),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final overdue = step.overdueBy(now);
    final done = step.isDone;
    final assigneeId = step.assigneeId;
    final start = step.startAt;
    final end = step.endAt;
    final timeLabel = start != null
        ? [
            planTime(start, l10n.localeName),
            if (end != null) '–${planTime(end, l10n.localeName)}',
          ].join('\n')
        : end != null
        ? l10n.planEndOnly(planTime(end, l10n.localeName))
        : null;

    final meta = <Widget>[
      if (assigneeId == null)
        TenturaStatusText(l10n.planNoAssignee, tone: TenturaTone.warn)
      else
        TenturaStatusText(people.nameOf(assigneeId, l10n), maxLines: 2),
      if (overdue != null)
        Semantics(
          label: l10n.planStepOverdueSemantics(step.title),
          child: TenturaStatusText(
            '⏰ +${planDuration(overdue, l10n)}',
            tone: TenturaTone.danger,
          ),
        ),
      if (done && step.doneById != null && step.doneById != assigneeId)
        TenturaStatusText(l10n.planDoneBy(people.nameOf(step.doneById, l10n))),
      if (showAckState && step.assigneeAckPending && assigneeId != null)
        TenturaStatusText(
          l10n.planAwaitingAck(people.nameOf(assigneeId, l10n)),
          tone: TenturaTone.info,
          maxLines: 2,
        ),
    ];

    final textColor = done ? tt.textMuted : tt.text;
    final timeStyle = TenturaText.withTabular(
      TenturaText.status(overdue != null ? tt.danger : tt.textMuted),
    );
    // A range takes two lines, the end under the start.
    final time = timeSlots.isEmpty
        ? null
        : Semantics(
            label: step.isUntimed ? l10n.planUntimedSemantics : null,
            child: Stack(
              alignment: AlignmentDirectional.topEnd,
              children: [
                for (final slot in timeSlots)
                  ExcludeSemantics(
                    child: Visibility(
                      visible: false,
                      maintainState: true,
                      maintainAnimation: true,
                      maintainSize: true,
                      child: Text(slot, style: timeStyle),
                    ),
                  ),
                if (timeLabel != null)
                  Text(timeLabel, style: timeStyle, textAlign: TextAlign.end),
              ],
            ),
          );
    final assignee = assigneeId == null
        ? Icon(
            Icons.person_off_outlined,
            size: tt.avatarTinySize,
            color: tt.warn,
          )
        : TenturaAvatar(
            profile: people.profileOf(assigneeId, l10n),
            sizeBucket: TenturaAvatarSize.tiny,
          );
    final title = Text(step.title, style: TenturaText.body(textColor));
    final details = Wrap(
      spacing: tt.iconTextGap * 2,
      runSpacing: tt.tightGap,
      children: meta,
    );
    // On a phone the task gets the width: the time leads its first line and
    // the person stands below. A wider pane keeps the time in a column.
    final columns = context.windowClass == WindowClass.compact
        ? [
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: tt.rowGap),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        if (time != null) ...[
                          time,
                          SizedBox(width: tt.iconTextGap),
                        ],
                        Expanded(child: title),
                      ],
                    ),
                    SizedBox(height: tt.tightGap),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        assignee,
                        SizedBox(width: tt.iconTextGap),
                        Expanded(child: details),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ]
        : [
            if (time != null)
              Padding(
                padding: EdgeInsetsDirectional.only(
                  top: tt.rowGap + tt.tightGap,
                  end: tt.avatarTextGap,
                ),
                child: time,
              ),
            Padding(
              padding: EdgeInsets.only(top: tt.rowGap),
              child: assignee,
            ),
            SizedBox(width: tt.avatarTextGap),
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: tt.rowGap),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [title, details],
                ),
              ),
            ),
          ];
    final row = InkWell(
      key: keyFor(step.id),
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: tt.screenHPadding,
          vertical: tt.tightGap,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              label: done
                  ? l10n.planStepCheckboxUndone(step.title)
                  : l10n.planStepCheckboxDone(step.title),
              child: Checkbox(
                value: done,
                onChanged: tickable && !busy && onToggleDone != null
                    ? (_) => onToggleDone!()
                    : null,
              ),
            ),
            SizedBox(width: tt.tightGap),
            ...columns,
          ],
        ),
      ),
    );
    return dimmed ? Opacity(opacity: 0.5, child: row) : row;
  }
}

/// The red «now» line between past and future steps.
class PlanNowLine extends StatelessWidget {
  const PlanNowLine({required this.now, super.key});

  static const lineKey = Key('plan-now-line');

  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    return Padding(
      key: lineKey,
      padding: EdgeInsets.symmetric(
        horizontal: tt.screenHPadding,
        vertical: tt.tightGap,
      ),
      child: Row(
        children: [
          Expanded(child: Divider(color: tt.danger)),
          SizedBox(width: tt.iconTextGap),
          Text(
            l10n.planNowLineLabel(planTime(now, l10n.localeName)),
            style: TenturaText.status(tt.danger),
          ),
          SizedBox(width: tt.iconTextGap),
          Expanded(child: Divider(color: tt.danger)),
        ],
      ),
    );
  }
}
