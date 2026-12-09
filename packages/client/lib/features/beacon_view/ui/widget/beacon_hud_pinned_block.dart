import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_readers_sheet.dart';
import 'package:tentura/domain/util/beacon_pinned_facts.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_request_modes.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/date_format.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_hud_metadata_entries.dart';
import 'package:tentura/ui/widget/beacon_hud_metadata_table.dart';
import 'package:tentura/ui/widget/beacon_hud_row_lead.dart';
import 'package:tentura/ui/widget/hud_labeled_multiline.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';
import 'package:tentura/ui/widget/tentura_focus_semantics.dart';

import 'beacon_hud_plan_rows.dart';

/// Pinned top of the Request HUD (#104): YOU, NEXT STEP and a counters
/// strip. Stays put while the rest of Now scrolls; empty rows drop out.
/// (Coordination items are retired, so there is no BLOCKER row or "my open
/// items" counter; participant scenarios will reuse that slot.)
class BeaconHudPinnedBlock extends StatelessWidget {
  const BeaconHudPinnedBlock({
    required this.state,
    this.onEditStep,
    this.onReviewAuthorOffers,
    this.onOpenTeam,
    this.onOpenSubrequests,
    this.onOpenFacts,
    this.subrequestCount = 0,
    this.now,
    this.plan,
    super.key,
  });

  final BeaconViewState state;

  /// Edit the shared next step; null hides the pencil.
  final VoidCallback? onEditStep;
  final VoidCallback? onReviewAuthorOffers;
  final VoidCallback? onOpenTeam;
  final VoidCallback? onOpenSubrequests;
  final VoidCallback? onOpenFacts;
  final int subrequestCount;

  /// Clock for "2 h ago"; tests pin it.
  final DateTime? now;

  /// The Request plan (#220) for insiders; null hides
  /// every plan row, the plan NOW line and the plan counters.
  final BeaconHudPlanData? plan;

  BeaconHudPlanData? get _plan {
    final p = plan;
    return p != null && p.hasSteps ? p : null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final scheme = Theme.of(context).colorScheme;
    final closed = state.beacon.status == BeaconStatus.closed;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(bottom: BorderSide(color: tt.borderSubtle)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          tt.screenHPadding,
          tt.rowGap,
          tt.screenHPadding,
          tt.tightGap,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!closed)
              BeaconHudMetadataTable(
                buildEntries: (rowWidth) => [
                  ...buildBeaconViewHudMetadataEntries(
                    context,
                    rowWidth: rowWidth,
                    state: state,
                    includeNow: false,
                    onReviewAuthorOffers: onReviewAuthorOffers,
                    planRows: _plan == null
                        ? null
                        : ({required systemOccupiesYou}) =>
                              buildBeaconHudPlanRows(
                                context,
                                _plan!,
                                systemOccupiesYou: systemOccupiesYou,
                                requestFinished:
                                    state.beacon.status.isFinished ||
                                    state.beacon.status == BeaconStatus.deleted,
                              ),
                  ),
                  ..._step(context, l10n),
                ],
              ),
            _HudCounters(
              state: state,
              plan: _plan,
              subrequestCount: subrequestCount,
              onOpenTeam: onOpenTeam,
              onOpenSubrequests: onOpenSubrequests,
              onOpenFacts: onOpenFacts,
            ),
          ],
        ),
      ),
    );
  }

  List<BeaconHudMetadataEntry> _step(
    BuildContext context,
    L10n l10n,
  ) {
    final tt = context.tt;
    final status = state.beacon.status;
    // #380: during the final check the row shows when it ends, so the new
    // end date after an extension is visible to the author and helpers.
    final closure = state.closureState;
    if (status == BeaconStatus.reviewOpen && closure != null) {
      final label = l10n.beaconHudFinalCheckEndsLabel;
      return [
        BeaconHudMetadataEntry(
          icon: BeaconHudRowIcons.schedule,
          semanticsLabel: label,
          body: _LabeledLine(
            label: label,
            text: formatShortDateTime(
              closure.closesAt,
              locale: l10n.localeName,
            ),
            color: tt.text,
          ),
        ),
      ];
    }
    // Lifecycle summaries (deleted, cancelled, in review) stay on the app
    // bar status; the step row only carries the team's own plan.
    if (status == BeaconStatus.deleted ||
        status == BeaconStatus.cancelled ||
        status == BeaconStatus.reviewOpen) {
      return const [];
    }
    final cue = state.beaconRoomCue;
    final entries = <BeaconHudMetadataEntry>[];
    final plan = _plan;

    // The plan moves the NOW line by the clock; the manual line wins when it
    // was written after the step started (last writer wins, K8).
    final planNow = plan == null
        ? null
        : beaconHudPlanNowLine(
            data: plan,
            manualText: cue?.currentLine ?? '',
            manualSetAt: cue?.updatedAt,
            openFamily: status.isOpenFamily,
            l10n: l10n,
          );
    // With a plan the row is «СЕЙЧАС» (mockup §2); without one it keeps
    // the next-step label.
    final rowLabel = plan == null
        ? l10n.beaconHudStepLabel
        : l10n.beaconHudNowLabel;
    if (planNow != null) {
      entries.add(
        BeaconHudMetadataEntry(
          icon: BeaconHudRowIcons.now,
          semanticsLabel: rowLabel,
          trailing: onEditStep == null
              ? null
              : hudNowRowEditButton(
                  context: context,
                  onEdit: onEditStep!,
                  editSemanticLabel: l10n.beaconHudEditNowLine,
                ),
          body: KeyedSubtree(
            key: beaconHudPlanNowKey,
            child: _LabeledLine(
              label: rowLabel,
              text: planNow.text,
              color: tt.text,
              subline: planNow.subline,
            ),
          ),
        ),
      );
      return entries;
    }

    final step = cue?.currentLine.trim() ?? '';
    final editor = step.isEmpty ? null : beaconStepEditorName(state);
    final leaver = beaconStepLeaverName(state);
    Widget stepLine(DateTime at) => _LabeledLine(
      warning: leaver == null ? null : l10n.beaconHudStepLeaverFlag(leaver),
      label: rowLabel,
      text: step.isNotEmpty
          ? step
          : onEditStep != null
          ? l10n.beaconHudStepEmptyEditable
          : l10n.beaconHudNoCurrentLine,
      color: step.isNotEmpty ? tt.text : tt.textMuted,
      subline: editor == null || cue == null
          ? null
          : l10n.beaconHudStepAttribution(
              editor,
              compactRelativeTimeAgo(when: cue.updatedAt, now: at, l10n: l10n),
            ),
    );
    entries.add(
      BeaconHudMetadataEntry(
        icon: BeaconHudRowIcons.now,
        semanticsLabel: rowLabel,
        trailing: onEditStep == null
            ? null
            : hudNowRowEditButton(
                context: context,
                onEdit: onEditStep!,
                editSemanticLabel: l10n.beaconHudEditNowLine,
              ),
        body: now != null || editor == null
            ? stepLine(now ?? RelativeTimestampTicker.now())
            // Only this row's "Nina · 2m ago" ticks, not the whole HUD (U092).
            : RelativeTimestampTicker(
                builder: (_) => stepLine(RelativeTimestampTicker.now()),
              ),
      ),
    );
    return entries;
  }
}

/// The NOW row body when the plan set it (tests).
const beaconHudPlanNowKey = Key('hud-plan-now');

/// `LABEL  text` on one line, with an optional muted second line.
class _LabeledLine extends StatelessWidget {
  const _LabeledLine({
    required this.label,
    required this.text,
    required this.color,
    this.subline,
    this.warning,
  });

  final String label;
  final String text;
  final Color color;
  final String? subline;

  /// #516: a person the line names has left since it was set.
  final String? warning;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '$label  ',
                style: TenturaText.eyebrow(tt.textMuted),
              ),
              TextSpan(
                text: text,
                style: TenturaText.hudBodySmall(color),
              ),
            ],
          ),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        if (subline != null)
          Text(
            subline!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TenturaText.bodySmall(tt.textMuted),
          ),
        if (warning != null)
          TenturaStatusText(
            warning!,
            key: beaconHudStepLeaverFlagKey,
            tone: TenturaTone.warn,
            maxLines: 2,
          ),
      ],
    );
  }
}

/// The next-step row's "they left" flag (#516, tests).
const beaconHudStepLeaverFlagKey = Key('hud-step-leaver-flag');

class _HudCounters extends StatelessWidget {
  const _HudCounters({
    required this.state,
    required this.subrequestCount,
    this.plan,
    this.onOpenTeam,
    this.onOpenSubrequests,
    this.onOpenFacts,
  });

  final BeaconViewState state;
  final BeaconHudPlanData? plan;
  final int subrequestCount;
  final VoidCallback? onOpenTeam;
  final VoidCallback? onOpenSubrequests;
  final VoidCallback? onOpenFacts;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final plan = this.plan;
    final planDone = plan?.plan.doneCount ?? 0;
    final planTotal = plan?.plan.steps.length ?? 0;
    final planOverdue =
        plan?.plan.viewerOverdueCount(now: plan.now, viewerId: plan.viewerId) ??
        0;
    // Helpers only: the author is not counted (#611).
    final helpers = state.beacon.admittedHelperCount;
    final facts = activePinnedFacts(state.factCards).length;
    final newFacts = pinnedFactsNewCount(
      facts: state.factCards,
      seenAt: state.pinnedFactsSeenAt,
      viewerUserId: state.myProfile.id,
    );
    // An empty board is still the way in for people who may pin facts.
    final showFacts = facts > 0 || state.canCoordinateInBeaconRoom;
    // Offers waiting on the author are the team's open door: flag it.
    final pending = state.isAuthorOrSteward
        ? state.unansweredHelpOffersCount
        : 0;

    final counters = <Widget>[
      _HudCounter(
        icon: BeaconHudRowIcons.people,
        label: l10n.beaconHudCounterHelpersShort(helpers),
        semanticsLabel: l10n.beaconHudCounterHelpers(helpers),
        onTap: onOpenTeam,
        attention: pending > 0,
      ),
      // #766: only the people the server names this update's readers to.
      if (state.latestUpdateReaders.isNotEmpty)
        _HudCounter(
          icon: Icons.done_all,
          label: l10n.beaconHudCounterSeenBy(state.latestUpdateReaders.length),
          semanticsLabel: l10n.beaconHudCounterSeenBy(
            state.latestUpdateReaders.length,
          ),
          onTap: () => unawaited(
            showRoomReadersSheet(
              context,
              title: l10n.beaconHudUpdateSeenByTitle,
              readers: [
                for (final r in state.latestUpdateReaders)
                  RoomReaderEntry(
                    profile: Profile(
                      id: r.userId,
                      displayName: r.userTitle,
                      image: r.userHasPicture && r.userImageId.isNotEmpty
                          ? ImageEntity(
                              id: r.userImageId,
                              authorId: r.userId,
                              blurHash: r.userBlurHash,
                              height: r.userPicHeight,
                              width: r.userPicWidth,
                            )
                          : null,
                    ),
                    readAt: r.lastSeenAt,
                  ),
              ],
            ),
          ),
        ),
      if (subrequestCount > 0)
        _HudCounter(
          icon: Icons.subdirectory_arrow_right,
          label: l10n.beaconHudCounterSubrequests(subrequestCount),
          semanticsLabel: l10n.beaconHudCounterSubrequests(subrequestCount),
          onTap: onOpenSubrequests,
        ),
      if (showFacts)
        _HudCounter(
          key: TestIds.key(TestIds.beaconFactsOpen),
          icon: Icons.push_pin_outlined,
          label: facts > 0
              ? l10n.beaconHudCounterFactsShort(facts)
              : l10n.beaconFactsRowLabel,
          semanticsLabel: facts > 0
              ? l10n.beaconHudCounterFacts(facts)
              : l10n.beaconFactsRowLabel,
          onTap: onOpenFacts,
          note: newFacts > 0 ? l10n.beaconYouNewCount(newFacts) : null,
          attention: newFacts > 0,
          attentionTone: TenturaTone.info,
        ),
      if (plan != null) ...[
        _HudCounter(
          key: BeaconHudPlanKeys.counter,
          icon: BeaconHudRowIcons.plan,
          label: l10n.beaconHudPlanCounter(planDone, planTotal),
          semanticsLabel: l10n.beaconHudCounterPlan(planDone, planTotal),
          onTap: plan.onOpenPlan,
        ),
        if (planOverdue > 0)
          _HudCounter(
            key: BeaconHudPlanKeys.overdue,
            label: l10n.beaconHudPlanOverdueCounter(planOverdue),
            semanticsLabel: l10n.beaconHudCounterPlanOverdue(planOverdue),
            onTap: plan.onOpenPlan,
            attention: true,
            attentionTone: TenturaTone.danger,
          ),
      ],
    ];

    return Padding(
      padding: EdgeInsets.only(top: tt.tightGap),
      child: Wrap(
        spacing: tt.rowGap,
        children: counters,
      ),
    );
  }
}

class _HudCounter extends StatelessWidget {
  const _HudCounter({
    required this.label,
    required this.semanticsLabel,
    this.icon,
    this.onTap,
    this.note,
    this.attention = false,
    this.attentionTone = TenturaTone.warn,
    super.key,
  });

  /// Null when the label carries its own glyph (e.g. «⏰ 1»).
  final IconData? icon;
  final String label;
  final String semanticsLabel;
  final VoidCallback? onTap;

  /// Short tail after the label in the attention tone (e.g. "+1 new").
  final String? note;
  final bool attention;
  final TenturaTone attentionTone;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final color = attention
        ? tenturaToneColor(tt, attentionTone)
        : tt.textMuted;
    // #415: the pill names itself, so it carries the focus state too.
    return TenturaFocusSemantics(
      builder: (_, focused) => Semantics(
        button: onTap != null,
        label: semanticsLabel,
        focused: onTap == null ? null : focused,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(tt.buttonRadius),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
              minWidth: kMinInteractiveDimension,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: tt.tightGap),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: kBeaconHudRowIconSize, color: color),
                    SizedBox(width: tt.tightGap),
                  ],
                  // A long label («Пока нет помощников» on a phone) wraps
                  // inside the pill instead of overflowing it.
                  Flexible(
                    child: Text(
                      label,
                      style: TenturaText.withTabular(
                        TenturaText.status(
                          icon == null && attention ? color : tt.text,
                        ),
                      ),
                    ),
                  ),
                  if (note != null) ...[
                    SizedBox(width: tt.tightGap),
                    Text(note!, style: TenturaText.status(color)),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
