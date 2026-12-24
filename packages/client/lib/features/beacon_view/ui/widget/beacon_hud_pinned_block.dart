import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/coordination_participant_profile.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_readers_sheet.dart';
import 'package:tentura/domain/util/beacon_pinned_facts.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_request_modes.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/date_format.dart';
import 'package:tentura/ui/util/schedule_date_format.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_hud_metadata_entries.dart';
import 'package:tentura/ui/widget/beacon_hud_metadata_table.dart';
import 'package:tentura/ui/widget/beacon_hud_row_lead.dart';
import 'package:tentura/ui/widget/hud_labeled_multiline.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';
import 'package:tentura/ui/widget/tentura_focus_semantics.dart';

import 'beacon_hud_plan_rows.dart';

/// Personal cues and the Request status card, above the rest of Overview.
class BeaconHudPinnedBlock extends StatelessWidget {
  const BeaconHudPinnedBlock({
    required this.state,
    this.onEditStep,
    this.onReviewAuthorOffers,
    this.offerReviewInOverview = false,
    this.onOpenTeam,
    this.onOpenSubrequests,
    this.onOpenFacts,
    this.onForward,
    this.onRetryFinalCheck,
    this.batonAsks = 0,
    this.subrequestCount = 0,
    this.now,
    this.plan,
    super.key,
  });

  final BeaconViewState state;

  /// Edit the shared next step; null hides the pencil.
  final VoidCallback? onEditStep;
  final VoidCallback? onReviewAuthorOffers;
  final bool offerReviewInOverview;
  final VoidCallback? onOpenTeam;
  final VoidCallback? onOpenSubrequests;
  final VoidCallback? onOpenFacts;
  final VoidCallback? onForward;
  final VoidCallback? onRetryFinalCheck;
  final int batonAsks;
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
                buildEntries: (rowWidth) => buildBeaconViewHudMetadataEntries(
                  context,
                  rowWidth: rowWidth,
                  state: state,
                  includeNow: false,
                  onReviewAuthorOffers: onReviewAuthorOffers,
                  offerReviewInOverview: offerReviewInOverview,
                  personalHint: [
                    if (state.pendingBackupOfferCount > 0)
                      l10n.requestYouBackupOffers(
                        state.pendingBackupOfferCount,
                      ),
                    if (batonAsks > 0) l10n.requestYouBatonAsks(batonAsks),
                  ].join(' · '),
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
              ),
            _statusCard(context, l10n),
            _HudCounters(
              state: state,
              plan: _plan,
              subrequestCount: subrequestCount,
              onOpenSubrequests: onOpenSubrequests,
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusCard(BuildContext context, L10n l10n) {
    final tt = context.tt;
    final beacon = state.beacon;
    final status = beacon.status;
    final facts = activePinnedFacts(state.factCards);
    final newFacts = pinnedFactsNewCount(
      facts: state.factCards,
      seenAt: state.pinnedFactsSeenAt,
      viewerUserId: state.myProfile.id,
    );
    final roster = state.admittedHelpersLoaded
        ? state.admittedHelperRoster
        : beacon.admittedHelperUsers;
    final helpers = beacon.admittedHelperCount;
    final helperSummary = helpers == 0
        ? l10n.requestHelpersNoneYet
        : l10n.beaconHudCounterHelpersShort(helpers);
    final forwards = state.overviewForwardCount;
    final liveInField = beacon.isDiscoverable && status == BeaconStatus.open;
    Widget icon(IconData glyph) =>
        Icon(glyph, color: tt.icon, size: tt.iconSize);
    final reach = <Widget>[
      if (forwards != null && forwards > 0)
        TenturaMetaText(l10n.requestReachForwardedTo(forwards))
      else if (forwards == 0 && state.isBeaconMine && status.isOpenFamily)
        TenturaMetaText(l10n.requestReachNotSent),
      if (state.viewerTrail.isNotEmpty)
        TenturaAvatarStack(
          profiles: [for (final edge in state.viewerTrail) edge.recipient],
          sizeBucket: TenturaAvatarSize.tiny,
        ),
      if (liveInField) TenturaMetaText(l10n.requestReachLiveInField),
    ];
    final rows = <Widget>[
      ..._step(context, l10n),
      if (status.isOpenFamily)
        beaconHudStatusRow(
          label: l10n.requestHelpersLabel,
          semanticsLabel: helperSummary,
          leading: icon(BeaconHudRowIcons.people),
          head: helpers == 0
              ? TenturaMetaText(l10n.beaconHudCounterHelpersShort(0))
              : Text(helperSummary),
          supporting: helpers == 0
              ? TenturaMetaText(helperSummary)
              : roster.isEmpty
              ? null
              : TenturaAvatarStack(
                  profiles: roster,
                  sizeBucket: TenturaAvatarSize.tiny,
                ),
          onTap: onOpenTeam,
        ),
      if (status.isOpenFamily || reach.isNotEmpty || onForward != null)
        beaconHudStatusRow(
          label: l10n.requestReachLabel,
          leading: icon(Icons.send_outlined),
          head: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: reach,
          ),
          trailing: onForward == null
              ? null
              : state.hasUnansweredOrdinaryOffers
              ? FilledButton.tonal(
                  onPressed: onForward,
                  child: Text(l10n.labelForward),
                )
              : FilledButton(
                  onPressed: onForward,
                  child: Text(l10n.labelForward),
                ),
        ),
      if (facts.isNotEmpty)
        beaconHudStatusRow(
          key: TestIds.key(TestIds.beaconFactsOpen),
          label: l10n.requestPinnedFacts(facts.length),
          leading: icon(Icons.push_pin_outlined),
          head: newFacts > 0
              ? TenturaMetaText(l10n.beaconYouNewCount(newFacts))
              : const SizedBox.shrink(),
          onTap: onOpenFacts,
        ),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return TenturaTechCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, row) in rows.indexed) ...[
            if (index > 0) Divider(color: tt.divider),
            row,
          ],
        ],
      ),
    );
  }

  List<Widget> _step(BuildContext context, L10n l10n) {
    final tt = context.tt;
    final beacon = state.beacon;
    final status = beacon.status;
    if (status == BeaconStatus.reviewOpen) {
      if (state.needsFinalCheckRetry && onRetryFinalCheck != null) {
        return [
          TenturaNotice(
            message: l10n.requestFinalCheckLoadFailed,
            actionLabel: l10n.myWorkRetry,
            onAction: onRetryFinalCheck,
          ),
        ];
      }
      if (state.closureState case final closure?) {
        final date = formatShortDateTime(
          closure.closesAt,
          locale: l10n.localeName,
        );
        return [
          beaconHudStatusRow(
            leading: Icon(
              BeaconHudRowIcons.schedule,
              color: tt.icon,
              size: tt.iconSize,
            ),
            head: Text('${l10n.beaconHudFinalCheckEndsLabel}  $date'),
          ),
        ];
      }
      return const [];
    }
    if (!status.isOpenFamily) return const [];
    final cue = state.beaconRoomCue;
    final plan = _plan;
    final planNow = plan == null
        ? null
        : beaconHudPlanNowLine(
            data: plan,
            manualText: cue?.currentLine ?? '',
            manualSetAt: cue?.updatedAt,
            openFamily: true,
            l10n: l10n,
          );
    final edit = onEditStep;
    final editButton = edit == null
        ? null
        : hudNowRowEditButton(
            context: context,
            onEdit: edit,
            editSemanticLabel: l10n.beaconHudEditNowLine,
          );
    final step = cue?.currentLine.trim() ?? '';
    final editor = step.isEmpty ? null : beaconStepEditorName(state);
    final leaver = beaconStepLeaverName(state);
    final blocker = cue?.openBlockerTitle;
    final deadline = state.isBeaconMine && beacon.endAt != null
        ? formatScheduleSummary(
            null,
            beacon.endAt,
            deadlineDate: beacon.deadlineDate,
            l10n: l10n,
            now: clock.now(),
          )
        : null;
    Widget stepRow(DateTime at) => beaconHudStatusRow(
      label: plan == null
          ? l10n.beaconHudEditCurrentLineTitle
          : l10n.beaconHudNowLabel,
      head: Text(
        step.isNotEmpty ? step : l10n.requestStepNotSet,
        style: TenturaText.bodyMedium(step.isNotEmpty ? tt.text : tt.textMuted),
      ),
      leading: Icon(BeaconHudRowIcons.now, color: tt.icon, size: tt.iconSize),
      trailing: editButton,
      supporting: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (editor != null && cue != null)
            TenturaMetaText(
              l10n.beaconHudStepAttribution(
                editor,
                compactRelativeTimeAgo(
                  when: cue.updatedAt,
                  now: at,
                  l10n: l10n,
                ),
              ),
            ),
          if (leaver != null)
            TenturaStatusText(
              l10n.beaconHudStepLeaverFlag(leaver),
              key: beaconHudStepLeaverFlagKey,
              tone: TenturaTone.warn,
              maxLines: 2,
            ),
        ],
      ),
    );
    return [
      if (planNow != null)
        beaconHudStatusRow(
          key: beaconHudPlanNowKey,
          head: Text('${l10n.beaconHudNowLabel}  ${planNow.text}'),
          subline: planNow.subline,
          leading: Icon(
            BeaconHudRowIcons.now,
            color: tt.icon,
            size: tt.iconSize,
          ),
          trailing: editButton,
        )
      else if (now == null && editor != null)
        RelativeTimestampTicker(
          builder: (_) => stepRow(RelativeTimestampTicker.now()),
        )
      else
        stepRow(now ?? RelativeTimestampTicker.now()),
      if (blocker != null && blocker.isNotEmpty)
        beaconHudStatusRow(
          label: l10n.coordinationBlockerCardLabel,
          head: Text(blocker),
          leading: Icon(
            Icons.report_problem_outlined,
            color: tt.icon,
            size: tt.iconSize,
          ),
        ),
      if (deadline != null) beaconHudStatusRow(head: TenturaMetaText(deadline)),
    ];
  }
}

/// The NOW row body when the plan set it (tests).
const beaconHudPlanNowKey = Key('hud-plan-now');

/// The next-step row's "they left" flag (#516, tests).
const beaconHudStepLeaverFlagKey = Key('hud-step-leaver-flag');

class _HudCounters extends StatelessWidget {
  const _HudCounters({
    required this.state,
    required this.subrequestCount,
    this.plan,
    this.onOpenSubrequests,
  });

  final BeaconViewState state;
  final BeaconHudPlanData? plan;
  final int subrequestCount;
  final VoidCallback? onOpenSubrequests;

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
    final participants = {
      for (final participant in state.roomParticipants)
        participant.userId: participant,
    };
    final readers = [
      for (final reader in state.latestUpdateReaders)
        RoomReaderEntry(
          profile: profileForRoomReader(reader, participants),
          readAt: reader.lastSeenAt,
        ),
    ];

    final counters = <Widget>[
      // #766: only the people the server names this update's readers to.
      if (readers.isNotEmpty)
        _HudCounter(
          leading: TenturaAvatarStack(
            profiles: [for (final reader in readers) reader.profile],
            sizeBucket: TenturaAvatarSize.tiny,
          ),
          label: l10n.beaconHudCounterSeenBy(readers.length),
          semanticsLabel: l10n.beaconHudCounterSeenBy(readers.length),
          onTap: () => unawaited(
            showRoomReadersSheet(
              context,
              title: l10n.beaconHudUpdateSeenByTitle,
              readers: readers,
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
    this.leading,
    this.onTap,
    this.attention = false,
    this.attentionTone = TenturaTone.warn,
    super.key,
  });

  /// Null when the label carries its own glyph (e.g. «⏰ 1»).
  final IconData? icon;
  final Widget? leading;
  final String label;
  final String semanticsLabel;
  final VoidCallback? onTap;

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
                  if (leading case final facepile?) ...[
                    facepile,
                    SizedBox(width: tt.tightGap),
                  ] else if (icon != null) ...[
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
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
