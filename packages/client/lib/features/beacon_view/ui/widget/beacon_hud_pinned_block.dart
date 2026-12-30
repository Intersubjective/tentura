import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/coordination_participant_profile.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_readers_sheet.dart';
import 'package:tentura/domain/util/beacon_pinned_facts.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_request_modes.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/beacon_you_presentation.dart';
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
import 'beacon_pinned_fact_card.dart';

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
    this.gist,
    super.key,
  });

  final BeaconViewState state;

  /// Edit the shared next step; null hides the pencil.
  final VoidCallback? onEditStep;
  final VoidCallback? onReviewAuthorOffers;
  final bool offerReviewInOverview;
  final VoidCallback? onOpenTeam;
  final VoidCallback? onOpenSubrequests;
  final ValueChanged<BeaconFactCard>? onOpenFacts;
  final VoidCallback? onForward;
  final VoidCallback? onRetryFinalCheck;
  final int batonAsks;
  final int subrequestCount;

  /// Clock for "2 h ago"; tests pin it.
  final DateTime? now;

  /// The Request plan (#220) for insiders; null hides
  /// every plan row, the plan NOW line and the plan counters.
  final BeaconHudPlanData? plan;

  /// What the Request is about, right after the next step. It splits the
  /// status card in two: the step above it, the people below.
  final Widget? gist;

  BeaconHudPlanData? get _plan {
    final p = plan;
    return p != null && p.hasSteps ? p : null;
  }

  bool get _requestFinished =>
      state.beacon.status.isFinished ||
      state.beacon.status == BeaconStatus.deleted;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final scheme = Theme.of(context).colorScheme;
    final closed = state.beacon.status == BeaconStatus.closed;

    return ColoredBox(
      color: scheme.surface,
      child: Padding(
        padding: EdgeInsets.only(
          left: tt.screenHPadding,
          top: tt.cardGap,
          right: tt.screenHPadding,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!closed)
              BeaconHudMetadataTable(
                bottomGap: tt.cardGap,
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
                              requestFinished: _requestFinished,
                            ),
                ),
              ),
            for (final (index, block) in _statusBlocks(
              context,
              l10n,
            ).indexed) ...[
              if (index > 0) SizedBox(height: tt.cardGap),
              block,
            ],
            _HudCounters(
              state: state,
              subrequestCount: subrequestCount,
              onOpenSubrequests: onOpenSubrequests,
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _statusBlocks(BuildContext context, L10n l10n) {
    final tt = context.tt;
    final beacon = state.beacon;
    final status = beacon.status;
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
        // Large text beside Forward: wrap rather than cut the count.
        TenturaMetaText(
          l10n.requestReachForwardedTo(forwards),
          maxLines: 2,
        )
      else if (forwards == 0 && state.isBeaconMine && status.isOpenFamily)
        TenturaMetaText(l10n.requestReachNotSent),
      if (state.viewerTrail.isNotEmpty)
        TenturaAvatarStack(
          profiles: [for (final edge in state.viewerTrail) edge.recipient],
          sizeBucket: TenturaAvatarSize.tiny,
        ),
      if (liveInField) TenturaMetaText(l10n.requestReachLiveInField),
    ];
    final stepRows = <Widget>[
      ..._step(context, l10n),
      if (_plan case final plan?)
        beaconHudPlanSummary(
          context,
          plan,
          systemOccupiesYou: hasBeaconYouPersonalObligation(
            input: beaconViewYouSituation(
              state,
              offerReviewInOverview: offerReviewInOverview,
              // The width changes the wording, not whether there is a duty.
              compactSurface: true,
            ),
          ),
          requestFinished: _requestFinished,
        ),
    ];
    final peopleRows = <Widget>[
      if (status.isOpenFamily)
        beaconHudStatusRow(
          label: l10n.requestHelpersLabel,
          showVisibleLabel: false,
          semanticsLabel: '${l10n.requestHelpersLabel}. $helperSummary',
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
          showVisibleLabel: false,
          semanticsLabel: [
            l10n.requestReachLabel,
            if (forwards != null && forwards > 0)
              l10n.requestReachForwardedTo(forwards)
            else if (forwards == 0 && state.isBeaconMine && status.isOpenFamily)
              l10n.requestReachNotSent,
            if (liveInField) l10n.requestReachLiveInField,
          ].join('. '),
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
      if (onOpenFacts case final open?)
        if (activePinnedFacts(state.factCards) case final facts
            when facts.isNotEmpty)
          _factCarousel(facts, l10n, open),
    ];
    return [
      if (gist case final gist?) ...[
        if (stepRows.isNotEmpty) _card(tt, stepRows),
        gist,
        if (peopleRows.isNotEmpty) _card(tt, peopleRows),
      ] else if (stepRows.isNotEmpty || peopleRows.isNotEmpty)
        _card(tt, [...stepRows, ...peopleRows]),
    ];
  }

  Widget _factCarousel(
    List<BeaconFactCard> facts,
    L10n l10n,
    ValueChanged<BeaconFactCard> open,
  ) => LayoutBuilder(
    builder: (context, constraints) {
      final gap = context.tt.rowGap;
      final width = constraints.maxWidth;
      const preferredWidth = TenturaSpacing.factPreviewWidth;
      final widthPerFact = (width + gap) / facts.length - gap;
      final wholeCards = math.max(1, (width / (preferredWidth + gap)).floor());
      // A wide window can still host Overview in a narrow split pane. Show
      // all the facts when they fit at a readable width; otherwise leave a peek.
      final cardWidth =
          facts.length == 1 ||
              widthPerFact >= TenturaSpacing.factPreviewMinWidth
          ? math.min(widthPerFact, preferredWidth)
          : math.max<double>(
              0,
              (width - TenturaSpacing.factPreviewPeek) / wholeCards - gap,
            );
      final behavior = ScrollConfiguration.of(context);
      return FocusTraversalGroup(
        // Unlike reading order, this includes cards clipped by the viewport.
        policy: WidgetOrderTraversalPolicy(),
        child: ScrollConfiguration(
          behavior: behavior.copyWith(
            dragDevices: {...behavior.dragDevices, PointerDeviceKind.mouse},
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: gap,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (index, fact) in facts.indexed)
                  SizedBox(
                    key: ValueKey(fact.id),
                    width: cardWidth,
                    child: BeaconPinnedFactCard.compact(
                      key: index == 0
                          ? TestIds.key(TestIds.beaconFactsOpen)
                          : null,
                      fact: fact,
                      l10n: l10n,
                      isNew: pinnedFactIsNew(
                        fact: fact,
                        seenAt: state.pinnedFactsSeenAt,
                        viewerUserId: state.myProfile.id,
                      ),
                      onOpen: () => open(fact),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _card(TenturaTokens tt, List<Widget> rows) => TenturaTechCard(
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
      label: l10n.beaconHudEditCurrentLineTitle,
      showVisibleLabel: false,
      semanticsLabel:
          '${l10n.beaconHudEditCurrentLineTitle}. '
          '${step.isNotEmpty ? step : l10n.requestStepNotSet}',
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
          label: l10n.beaconHudNowLabel,
          head: Text(planNow.text),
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
    this.onOpenSubrequests,
  });

  final BeaconViewState state;
  final int subrequestCount;
  final VoidCallback? onOpenSubrequests;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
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
    ];
    if (counters.isEmpty) return const SizedBox.shrink();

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
  });

  final IconData? icon;
  final Widget? leading;
  final String label;
  final String semanticsLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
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
                    Icon(
                      icon,
                      size: kBeaconHudRowIconSize,
                      color: tt.textMuted,
                    ),
                    SizedBox(width: tt.tightGap),
                  ],
                  // A long label («Пока нет помощников» on a phone) wraps
                  // inside the pill instead of overflowing it.
                  Flexible(
                    child: Text(
                      label,
                      style: TenturaText.withTabular(
                        TenturaText.status(tt.text),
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
