import 'dart:async';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:flutter/material.dart';

import 'package:tentura/features/constellation/ui/widget/constellation_field_item_actions.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/features/attention/ui/widget/request_attention_timeline_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/features/beacon_view/ui/dialog/help_offer_message_dialog.dart';
import 'package:tentura/features/inbox/ui/widget/request_attention_indicators.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_card_metadata_row.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_status_line.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';
import 'package:tentura/ui/widget/beacon_request_preview_identity.dart';
import 'package:tentura/ui/presenter/beacon_phase_cta.dart';
import 'package:tentura/ui/presenter/beacon_phase_presenter.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/attention/entity/my_work_beacon_attention.dart';
import 'package:tentura/features/my_work/domain/my_work_offer_accepted.dart';
import 'package:tentura/ui/widget/offer_accepted_event_subcard.dart';
import 'package:tentura/ui/widget/undo_snack_bar.dart';
import 'package:tentura/domain/entity/beacon_activity_event_consts.dart';
import 'package:tentura/domain/entity/beacon_coordination_phase.dart';
import 'package:tentura/features/beacon/ui/util/beacon_lifecycle_ui.dart';
import 'package:tentura/features/beacon_view/ui/sheet/help_offer_tile_sheet.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_author_confirm_sheets.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/domain/group_my_work_obligations.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_obligation_block.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_plan_step_rows.dart';
import 'package:tentura/features/beacon_plan/ui/util/plan_presenter.dart'
    show planErrorText;
import 'package:tentura/features/my_work/domain/derive_my_work_card_attention.dart';
import 'package:tentura/domain/attention/request_card_room_attention.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_card_attention_indicators.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_last_event_row.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_latest_message_line.dart';
import 'package:tentura/features/beacon/ui/sheet/beacon_close_confirm_sheet.dart'
    show BeaconCloseChoice;
import 'package:tentura/features/beacon/ui/util/beacon_delete_ui.dart';
import 'package:tentura/features/beacon/ui/util/beacon_lineage_overflow_actions.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';

bool myWorkCloseBeaconEnabled(MyWorkCardViewModel vm) =>
    vm.beacon.status == BeaconStatus.open && vm.displayStatus != null;

/// Forward affordance on My Work cards (gated by
/// `Beacon.viewerCanForward`).
bool myWorkNeedsForwardCta(MyWorkCardViewModel vm) =>
    vm.beacon.viewerCanForward;

Future<void> _confirmAndDeleteMyWorkBeacon(
  BuildContext context, {
  required MyWorkCardViewModel vm,
}) async {
  final b = vm.beacon;
  final repo = GetIt.I<BeaconRepository>();
  await Future<void>.delayed(Duration.zero);
  if (!context.mounted) return;
  if (await confirmBeaconDelete(
        context,
        status: b.status,
        hasEverHadCommitter: beaconDeleteBlockedByCommitters(
          b,
          serverCanDelete: vm.displayStatus?.canDelete,
        ),
        onArchive: () => _archiveMyWorkCard(context, b.id),
      ) ??
      false) {
    if (!context.mounted) return;
    await runBeaconDeleteWithRetry(
      context,
      delete: () => repo.delete(b.id),
    );
  }
}

class MyWorkCardRouter extends StatefulWidget {
  const MyWorkCardRouter({
    required this.vm,
    this.attentionMarked = false,
    super.key,
  });

  final MyWorkCardViewModel vm;
  final bool attentionMarked;

  @override
  State<MyWorkCardRouter> createState() => _MyWorkCardRouterState();
}

class _MyWorkCardRouterState extends State<MyWorkCardRouter> {
  bool _retrySuccess = false;
  bool _closing = false;

  @override
  void didUpdateWidget(MyWorkCardRouter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.vm.beaconId != oldWidget.vm.beaconId) _retrySuccess = false;
  }

  Future<void> _confirmAndCloseMyWorkBeacon() async {
    if (_closing) return;
    _closing = true;
    final beaconId = widget.vm.beaconId;
    final choice = BeaconCloseChoice(successConfirmed: _retrySuccess);
    _retrySuccess = false;
    try {
      await Future<void>.delayed(Duration.zero);
      if (!mounted || widget.vm.beaconId != beaconId) return;
      final l10n = L10n.of(context)!;
      final confirmed = await TenturaConfirmDialog.show(
        context: context,
        title: l10n.confirmBeaconClose,
        extraContent: choice.content(l10n.beaconCloseSuccessAfterClose),
        useRootNavigator: true,
        confirmLabel: l10n.closeBeacon,
        cancelLabel: l10n.buttonCancel,
        confirmKey: TestIds.key(TestIds.beaconCloseConfirm),
      );
      if (confirmed != true || !mounted || widget.vm.beaconId != beaconId) {
        return;
      }
      await GetIt.I<ClosureRepository>().beaconClose(
        beaconId: beaconId,
        successConfirmed: choice.successConfirmed,
      );
    } catch (e) {
      if (mounted && widget.vm.beaconId == beaconId) {
        _retrySuccess = choice.successConfirmed;
        showSnackBar(context, isError: true, text: e.toString(), error: e);
      }
    } finally {
      _closing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    final attentionMarked = widget.attentionMarked;
    final currentUserId = context.read<ProfileCubit>().state.profile.id;
    return switch (vm.kind) {
      MyWorkCardKind.authoredDraft => _DraftAuthoredCard(
        vm: vm,
        currentUserId: currentUserId,
        attentionMarked: attentionMarked,
      ),
      MyWorkCardKind.authoredActive => _AuthoredActiveCard(
        onClose: _confirmAndCloseMyWorkBeacon,
        vm: vm,
        currentUserId: currentUserId,
        attentionMarked: attentionMarked,
      ),
      MyWorkCardKind.helpOfferedActive => _HelpOfferedActiveCard(
        vm: vm,
        currentUserId: currentUserId,
        attentionMarked: attentionMarked,
      ),
      MyWorkCardKind.authoredFinished => _FinishedAuthoredCard(
        onClose: _confirmAndCloseMyWorkBeacon,
        vm: vm,
        currentUserId: currentUserId,
        attentionMarked: attentionMarked,
      ),
      MyWorkCardKind.helpOfferedFinished => _FinishedHelpOfferedCard(
        vm: vm,
        currentUserId: currentUserId,
        attentionMarked: attentionMarked,
      ),
      MyWorkCardKind.authoredArchived => _FinishedAuthoredCard(
        onClose: _confirmAndCloseMyWorkBeacon,
        vm: vm,
        currentUserId: currentUserId,
        attentionMarked: attentionMarked,
      ),
      MyWorkCardKind.helpOfferedArchived => _FinishedHelpOfferedCard(
        vm: vm,
        currentUserId: currentUserId,
        attentionMarked: attentionMarked,
      ),
      MyWorkCardKind.obligationActive => _AuthoredActiveCard(
        onClose: _confirmAndCloseMyWorkBeacon,
        vm: vm,
        currentUserId: currentUserId,
        attentionMarked: attentionMarked,
      ),
      MyWorkCardKind.obligationArchived => _FinishedAuthoredCard(
        onClose: _confirmAndCloseMyWorkBeacon,
        vm: vm,
        currentUserId: currentUserId,
        attentionMarked: attentionMarked,
      ),
    };
  }
}

void _openBeacon(BuildContext context, String id) {
  unawaited(context.read<MyWorkCubit>().openedBeacon(id));
  unawaited(
    GetIt.I<AppNavigator>().openBeacon(id, entry: kBeaconEntryMyWork),
  );
}

void _openBeaconOrSelect(
  BuildContext context,
  MyWorkCardViewModel vm, {
  String? viewTab,
  String? peopleTabAttention,
}) {
  if (viewTab != null || peopleTabAttention != null) {
    unawaited(context.read<MyWorkCubit>().openedBeacon(vm.beaconId));
    unawaited(
      GetIt.I<AppNavigator>().openBeacon(
        vm.beaconId,
        viewTab: viewTab,
        peopleTabAttention: peopleTabAttention,
        entry: kBeaconEntryMyWork,
      ),
    );
    return;
  }
  if (requestCardUnreadOpensQuestions(vm.unreadRoom)) {
    unawaited(
      GetIt.I<AppNavigator>().openBeaconLobby(vm.beaconId),
    );
    return;
  }
  _openBeacon(context, vm.beaconId);
}

Widget? _myWorkAttentionMarker({required bool attentionMarked}) => null;

/// #487 — a child Request says which Request it is part of, so it does not
/// read as an unrelated sibling of its parent on the list. Nothing for a
/// top-level Request or a parent the viewer cannot read. Tapping the line
/// opens the parent Request (not the child the rest of the card opens).
Widget _myWorkPartOfParentLine(BuildContext context, MyWorkCardViewModel vm) {
  final title = vm.parentTitle.trim();
  if (title.isEmpty) return const SizedBox.shrink();
  final tt = context.tt;
  final theme = Theme.of(context);
  final parentId = vm.parentBeaconId;
  final text = Text(
    L10n.of(context)!.myWorkPartOfParent(title),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: theme.textTheme.bodySmall!.copyWith(color: tt.textMuted),
  );
  return Padding(
    // On the title keyline. The link's own
    // 48 dp band supplies the gap above it.
    padding: EdgeInsetsDirectional.only(
      start: tt.compactMediaSlotSize + tt.avatarTextGap,
      top: parentId.isEmpty ? tt.tightGap : 0,
    ),
    child: parentId.isEmpty
        ? text
        : Align(
            alignment: AlignmentDirectional.centerStart,
            child: Semantics(
              link: true,
              child: InkWell(
                key: ValueKey('myWorkPartOfParent:$parentId'),
                onTap: () => _openBeacon(context, parentId),
                // A full-height target (review r1 #6), so a slightly high or
                // low tap opens the parent rather than the card's child.
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: kMinInteractiveDimension,
                  ),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    widthFactor: 1,
                    child: text,
                  ),
                ),
              ),
            ),
          ),
  );
}

/// Content under the card's identity that belongs to the title's text.
Widget _onTitleKeyline(BuildContext context, Widget child) => Padding(
  padding: EdgeInsetsDirectional.only(
    start: beaconRequestPreviewTextStart(context.tt),
  ),
  child: child,
);

/// Live obligations render as rows with their own CTA; a YOU line saying
/// «ответьте на предложения» above them would be the same thing twice.
bool _myWorkHasObligationRows(BuildContext context, MyWorkCardViewModel vm) =>
    myWorkCardAttentionView(
      beaconId: vm.beaconId,
      attention: context.select<MyWorkCubit, MyWorkBeaconAttention?>(
        (c) => c.state.attentionByBeacon[vm.beaconId],
      ),
      viewerArchived: vm.viewerArchived,
    ).obligations.isNotEmpty;

/// Whether the card carries a last-event line at all.
///
/// Publication repeats the author byline, and lifecycle changes repeat status.
/// Keep only substantive events here, without the generic updated fallback.
/// The latest-message line already shows the event when it is the same one
/// (same actor, same instant): its age is not repeated under it.
bool myWorkWhatsNewLineVisible(MyWorkCardViewModel vm) {
  final last = vm.lastActivityEvent;
  final messageAt = vm.roomLatestMessageAt;
  final isLatestMessage =
      last != null &&
      messageAt != null &&
      vm.hasRoomLatestMessage &&
      last.event.actorId == vm.roomLatestMessageAuthorId &&
      last.event.createdAt.isAtSameMomentAs(messageAt);
  return last != null &&
      !isLatestMessage &&
      last.event.type != BeaconActivityEventTypeBits.beaconLifecycleChanged &&
      last.event.type != BeaconActivityEventTypeBits.beaconPublished;
}

Widget _myWorkLatestMessage(
  MyWorkCardViewModel vm,
  String currentUserId, {
  bool muted = false,
  bool tight = false,
}) => Semantics(
  identifier: TestIds.myWorkLatestMessage(vm.beaconId),
  child: MyWorkLatestMessageLine(
    vm: vm,
    currentUserId: currentUserId,
    muted: muted,
    // A media label and a previous-year date can wrap to three lines on
    // a phone at large text. Keep the compact and free-text limits.
    maxLines: tight ? 1 : (vm.roomLatestMessageText.trim().isEmpty ? 3 : 2),
  ),
);

/// Active cards show the latest message in the identity block. Keep a
/// distinct activity preview next to the information it describes.
Widget _myWorkActiveMetadata(
  BuildContext context,
  MyWorkCardViewModel vm,
  String currentUserId, {
  bool showPreview = true,
  bool oneLineStep = false,
}) => MyWorkCardMetadataRow(
  beacon: vm.beacon,
  viewModel: vm,
  currentUserId: currentUserId,
  hidePeople: true,
  hideYou: _myWorkHasObligationRows(context, vm),
  oneLineStep: oneLineStep,
  preview: showPreview
      ? ({required inFlag}) => _myWorkWhatsNewSection(
          context,
          vm: vm,
          currentUserId: currentUserId,
          includeLatestMessage: false,
          inFlag: inFlag,
        )
      : null,
);

/// Last-event preview — stays inside the card [InkWell] child.
///
/// The what's-new emphasis line is gone: uncleared optional events are rows in
/// the shared active-event block now, each with its own × (U15). What stays
/// here is the preview D08 allows an optional update to change.
Widget _myWorkWhatsNewSection(
  BuildContext context, {
  required MyWorkCardViewModel vm,
  required String currentUserId,
  bool includeLatestMessage = true,
  bool inFlag = false,
}) {
  final tt = context.tt;
  final visible = myWorkWhatsNewLineVisible(vm);
  final gap = switch ((includeLatestMessage, visible, inFlag)) {
    (true, _, _) => tt.tightGap,
    (_, false, _) => 0.0,
    (_, _, true) => TenturaSpacing.cardStatusToTitle,
    _ => tt.rowGap,
  };
  final row = Padding(
    padding: EdgeInsets.only(top: gap),
    child: visible
        ? Semantics(
            identifier: TestIds.myWorkWhatsNew(vm.beaconId),
            child: MyWorkLastEventBody(
              beacon: vm.beacon,
              viewModel: vm,
              currentUserId: currentUserId,
              muted: true,
              // The flag already supplies its icon column.
              alignToCardKeyline: !inFlag,
            ),
          )
        : const SizedBox.shrink(),
  );
  if (!includeLatestMessage || !vm.hasRoomLatestMessage) return row;
  // U087 — the latest message and the unread count, above the event line.
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _onTitleKeyline(context, _myWorkLatestMessage(vm, currentUserId)),
      row,
    ],
  );
}

/// Composes shell footer: obligations first, then the card's [actions].
/// Returns null only when every section is absent (D-SC8).
///
/// [actions] always sit on the card's end edge, including a lone «Open
/// discussion», «Forward», and «Archive».
Widget? _composeMyWorkFooter(
  BuildContext context, {
  required MyWorkCardViewModel vm,
  List<Widget> actions = const [],
  bool suppressReviewHelpOffersFallback = false,
  bool decisionsInPane = false,
  String? currentUserId,
}) {
  final now = DateTime.now();
  // B077: the helper's «your offer was accepted» event leads the footer as
  // its own sub-card until dismissed; the matching receipt is not repeated in
  // the generic rows under it.
  final offerAcceptedAt = currentUserId == null
      ? null
      : myWorkOfferAcceptedAt(vm);
  final view = myWorkCardAttentionView(
    beaconId: vm.beaconId,
    attention: context.select<MyWorkCubit, MyWorkBeaconAttention?>(
      (c) => c.state.attentionByBeacon[vm.beaconId],
    ),
    viewerArchived: vm.viewerArchived,
    planSlice: vm.planSlice,
    now: now,
  );
  final planRows = view.hasPlanRows && !decisionsInPane
      ? _myWorkPlanRows(context, vm, now)
      : null;
  final obligations = decisionsInPane
      ? const <AttentionReceipt>[]
      : view.obligations;
  final acceptedReceipts = offerAcceptedAt == null
      ? const <AttentionReceipt>[]
      : [
          for (final r in view.optionalEvents)
            if (r.presentationKey == OfferAcceptedEventSubcard.presentationKey)
              r,
        ];
  final optionalEvents = [
    for (final r in view.optionalEvents)
      if (!acceptedReceipts.contains(r)) r,
  ];
  final optionalTotal = view.optionalTotal - acceptedReceipts.length;
  final acceptedEvent = offerAcceptedAt == null
      ? null
      : OfferAcceptedEventSubcard(
          key: ValueKey('offer-accepted-${vm.beaconId}'),
          beaconId: vm.beaconId,
          viewerId: currentUserId!,
          author: vm.beacon.author,
          // #507: a steward's accept names the steward.
          acceptorId: vm.coordinationAuthor?.id,
          acceptor: vm.coordinationAuthor,
          acceptedAt: offerAcceptedAt,
          requestTitle: vm.beacon.title,
          // One gesture: the receipt behind it is cleared too, so the
          // Updates feed and the card's count agree with what was dismissed.
          onDismissed: () {
            for (final r in acceptedReceipts) {
              unawaited(
                context.read<MyWorkCubit>().clearOptionalEvent(
                  vm.beaconId,
                  r.id,
                ),
              );
            }
          },
        );
  final showObligations = myWorkObligationBlockVisible(
    vm: vm,
    obligations: obligations,
    optionalEvents: optionalEvents,
    suppressReviewHelpOffersFallback: suppressReviewHelpOffersFallback,
    hasPlanRows: planRows != null,
  );
  if (!showObligations && actions.isEmpty && acceptedEvent == null) {
    return null;
  }
  final tt = context.tt;
  final actionRow = actions.isEmpty
      ? null
      : Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: tt.rowGap,
          runSpacing: tt.tightGap,
          children: actions,
        );
  // Sections one row gap apart, the action last.
  final sections = [
    ?acceptedEvent,
    if (showObligations)
      MyWorkObligationBlock(
        vm: vm,
        obligations: obligations,
        optionalEvents: optionalEvents,
        planRows: planRows,
        // The server's total, not the rows in hand (U14b addition 4).
        optionalTotal: optionalTotal,
        onClearEvent: (receiptId) => unawaited(
          context.read<MyWorkCubit>().clearOptionalEvent(
            vm.beaconId,
            receiptId,
          ),
        ),
        onOpenTimeline: () => unawaited(
          showRequestAttentionTimelineSheet(context, beaconId: vm.beaconId),
        ),
        suppressReviewHelpOffersFallback: suppressReviewHelpOffersFallback,
        onReviewHelpOffers: () => _openBeaconReviewHelpOffers(context, vm),
        onRespondHelpOffer: (offererId) => _respondToDeskOffer(
          context,
          vm,
          groupMyWorkObligations(obligations),
          offererId,
        ),
      ),
    ?actionRow,
  ];
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, section) in sections.indexed) ...[
        if (i > 0) SizedBox(height: tt.rowGap),
        section,
      ],
    ],
  );
}

void _respondToDeskOffer(
  BuildContext context,
  MyWorkCardViewModel vm,
  List<MyWorkObligationGroup> groups,
  String offererId,
) {
  final receiptIds = [
    for (final group in groups)
      if (group.offererId == offererId) ...group.receiptIds,
  ];
  unawaited(
    showHelpOfferTileSheetFromDesk(
      context: context,
      beaconId: vm.beaconId,
      offerUserId: offererId,
      beacon: vm.beacon,
      onCloseCard: receiptIds.isEmpty
          ? null
          : () => closeOfferObligationCard(
              context,
              beaconId: vm.beaconId,
              receiptIds: receiptIds,
            ),
    ),
  );
}

/// The Request plan rows of [vm] (#220 §5.8), for a card whose attention
/// view has them (`MyWorkCardAttentionView.hasPlanRows`).
MyWorkPlanStepRows _myWorkPlanRows(
  BuildContext context,
  MyWorkCardViewModel vm,
  DateTime now, {
  bool singleDecision = false,
}) {
  final slice = vm.planSlice!;
  final l10n = L10n.of(context)!;
  final people = {
    for (final p in [
      vm.beacon.author,
      ...vm.beacon.admittedHelperUsers,
      ...vm.beacon.helpOfferUsers,
    ])
      p.id: p,
  };
  final cubit = context.read<MyWorkCubit>();
  Future<void> run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (context.mounted) {
        showSnackBar(context, isError: true, text: planErrorText(e, l10n));
      }
    }
  }

  return MyWorkPlanStepRows(
    slice: slice,
    now: now,
    singleDecision: singleDecision,
    viewerId: context.read<ProfileCubit>().state.profile.id,
    nameOf: (id) {
      final name = people[id]?.shownName.trim() ?? '';
      return name.isEmpty ? l10n.myWorkPlanSomeone : name;
    },
    onDone: (stepId) =>
        unawaited(run(() => cubit.planStepDone(vm.beaconId, stepId))),
    onAck: (uptoSeq) =>
        unawaited(run(() => cubit.planAck(vm.beaconId, uptoSeq))),
    onOpenStep: (_) =>
        _openBeaconOrSelect(context, vm, viewTab: kBeaconViewTabPlan),
  );
}

void _openBeaconReviewHelpOffers(
  BuildContext context,
  MyWorkCardViewModel vm,
) {
  _openBeaconOrSelect(
    context,
    vm,
    viewTab: kBeaconViewTabHelpOffers,
    peopleTabAttention: '1',
  );
}

void _openEditDraft(BuildContext context, String id) {
  unawaited(GetIt.I<AppNavigator>().createBeacon(draftId: id));
}

void _openSendDraft(BuildContext context, String id) {
  unawaited(
    GetIt.I<AppNavigator>().createBeacon(
      draftId: id,
      initialTab: kBeaconCreateTabRecipients,
    ),
  );
}

Widget _myWorkSharedPreviewHeader(
  BuildContext context, {
  required MyWorkCardViewModel vm,
  required String currentUserId,
  required Widget menu,
  String? statusSemanticsIdentifier,
  Widget? titleFooter,
  BeaconPhaseStatusPresentation? status,
  bool showPeople = true,
  bool showAuthorName = true,
}) {
  final l10n = L10n.of(context)!;
  final header = status != null
      ? (lifecycle: status, context: '')
      : myWorkHeaderStatus(
          l10n,
          myWorkStatusLine(l10n: l10n, vm: vm, showActiveToday: false),
          roomSubtitle: vm.roomInboxSubtitle,
          hasPreview: vm.hasRoomLatestMessage || myWorkWhatsNewLineVisible(vm),
        );
  final phaseStatus = header.lifecycle;
  final data = BeaconRequestPreviewData.fromBeacon(
    l10n,
    vm.beacon,
    now: DateTime.now(),
    phaseStatus: phaseStatus.statusLine.trim().isEmpty ? null : phaseStatus,
  );
  return BeaconRequestPreviewIdentity(
    data: data,
    currentUserId: currentUserId,
    statusAsEyebrow: true,
    trailing: menu,
    counter: vm.roomUnreadCount > 0 ? MyWorkCardUnreadCount(vm: vm) : null,
    unread: myWorkCardHasDot(context, vm),
    unreadDotKey: RequestAttentionIndicators.dotKey,
    showPeople: showPeople,
    showAuthorName: showAuthorName,
    titleFooter: titleFooter,
    titleContext: header.context.isEmpty
        ? null
        : Text(
            header.context,
            style: TenturaText.bodySmall(context.tt.textMuted),
          ),
    // Two lines: at one, "Teen Garden Food Drive Fundra…" ×3 hid the part
    // that told the Requests apart.
    statusSemanticsIdentifier: statusSemanticsIdentifier,
  );
}

Future<void> _archiveMyWorkCard(BuildContext context, String beaconId) async {
  final cubit = context.read<MyWorkCubit>();
  final host = Scaffold.of(context).context;
  final l10n = L10n.of(context)!;
  try {
    await cubit.archiveBeacon(beaconId);
    if (!host.mounted) return;
    showUndoSnackBar(
      host,
      text: l10n.myWorkArchivedMessage,
      onUndo: () async {
        if (cubit.isClosed) return;
        try {
          await cubit.unarchiveBeacon(beaconId);
        } catch (error) {
          if (host.mounted) {
            showSnackBar(
              host,
              text: error.toString(),
              isError: true,
              error: error,
            );
          }
        }
      },
    );
  } catch (error) {
    if (host.mounted) {
      showSnackBar(host, text: error.toString(), isError: true, error: error);
    }
  }
}

Widget? _myWorkArchiveAction(BuildContext context, MyWorkCardViewModel vm) {
  if (!vm.showArchiveAffordance) return null;
  // A phone keeps finished cards short: archiving is in the menu there.
  if (!vm.viewerArchived && context.windowClass == WindowClass.compact) {
    return null;
  }
  final l10n = L10n.of(context)!;
  final b = vm.beacon;
  return TenturaTextAction(
    label: vm.viewerArchived ? l10n.myWorkUnarchive : l10n.myWorkArchive,
    icon: vm.viewerArchived ? null : const Icon(Icons.archive_outlined),
    onPressed: () => vm.viewerArchived
        ? unawaited(context.read<MyWorkCubit>().unarchiveBeacon(b.id))
        : unawaited(_archiveMyWorkCard(context, b.id)),
  );
}

Widget _myWorkFinishedHeader(
  BuildContext context, {
  required MyWorkCardViewModel vm,
  required String currentUserId,
  required Widget menu,
}) {
  final l10n = L10n.of(context)!;
  final b = vm.beacon;
  final outcome = phaseStatusForHierarchyStatus(
    l10n,
    b.status,
    statusChangedAt: b.statusChangedAt,
    now: DateTime.now(),
  );
  final role = b.author.id == currentUserId
      ? l10n.myWorkArchivedAuthoredRole
      : l10n.myWorkArchivedHelpingRole;
  final header = _myWorkSharedPreviewHeader(
    context,
    vm: vm,
    currentUserId: currentUserId,
    menu: menu,
    showPeople: false,
    statusSemanticsIdentifier: TestIds.myWorkRoomStatus(b.id),
    status: outcome,
    titleFooter: vm.viewerArchived
        ? Text(role, style: TenturaText.bodySmall(context.tt.textMuted))
        : null,
  );
  return header;
}

Future<void> _withdrawMyWorkOffer(BuildContext context, String beaconId) async {
  final cubit = context.read<MyWorkCubit>();
  final l10n = L10n.of(context)!;
  final outcome = await HelpOfferMessageDialog.show(
    context,
    title: l10n.dialogWithdrawHelpOfferTitle,
    hintText: l10n.hintWithdrawReason,
    allowEmptyMessage: true,
    requireWithdrawReason: true,
  );
  if (outcome == null || !context.mounted) return;
  final reason = outcome.withdrawReasonWire;
  if (reason == null) return;
  try {
    await cubit.withdrawOffer(
      beaconId: beaconId,
      message: outcome.message,
      reason: reason,
    );
  } catch (error) {
    if (context.mounted) {
      showSnackBar(
        context,
        text: error.toString(),
        isError: true,
        error: error,
      );
    }
  }
}

Future<void> Function()? _hideAction(
  BuildContext context,
  MyWorkCardViewModel vm,
) {
  final cubit = context.read<MyWorkCubit?>();
  if (cubit == null || !cubit.canHide(vm.beacon)) return null;
  return () =>
      hideFieldItem(context, hideCase: cubit.hides, beaconId: vm.beaconId);
}

class _AuthoredActiveCard extends StatelessWidget {
  final Future<void> Function() onClose;

  const _AuthoredActiveCard({
    required this.onClose,
    required this.vm,
    required this.currentUserId,
    required this.attentionMarked,
  });

  final MyWorkCardViewModel vm;
  final String currentUserId;
  final bool attentionMarked;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final b = vm.beacon;

    final closureRepo = GetIt.I<ClosureRepository>();

    final (
      attention,
      refreshing,
    ) = context.select<MyWorkCubit, (MyWorkBeaconAttention?, bool)>(
      (c) =>
          (c.state.attentionByBeacon[vm.beaconId], c.state.refreshingDecisions),
    );
    final obligations =
        attention?.liveObligations ?? const <AttentionReceipt>[];
    final groups = groupMyWorkObligations(obligations);
    final offers = [
      for (final group in groups)
        if (group.isHelpOffer &&
            b.author.id == currentUserId &&
            b.helpOfferUsers.any((user) => user.id == group.offererId) &&
            !b.admittedHelperUsers.any((user) => user.id == group.offererId))
          group,
    ];
    final needsYou =
        !vm.isArchived &&
        (offers.isNotEmpty || groups.any((group) => !group.isHelpOffer));
    final preview = offers.firstOrNull;
    final omitLatest =
        preview != null &&
        vm.roomLatestMessageAuthorId == preview.offererId &&
        vm.roomLatestMessageAt?.isAtSameMomentAs(preview.primary.createdAt) ==
            true &&
        vm.roomLatestMessageText.trim() == preview.primary.body.trim();
    final decisionPane = needsYou
        ? MyWorkObligationBlock.decision(
            vm: vm,
            obligations: obligations,
            decisionOfferGroups: offers,
            planRows: !refreshing && offers.isEmpty && vm.planSlice != null
                ? _myWorkPlanRows(
                    context,
                    vm,
                    DateTime.now(),
                    singleDecision: true,
                  )
                : null,
            onReviewHelpOffers: refreshing
                ? null
                : () => _openBeaconReviewHelpOffers(context, vm),
            onRespondHelpOffer: refreshing
                ? null
                : (id) => _respondToDeskOffer(context, vm, offers, id),
          )
        : null;
    final phaseAction = myWorkEffectivePrimaryAction(
      vm: vm,
      viewerUserId: currentUserId,
    );
    final phaseLabel = formatBeaconPhasePrimaryCtaLabel(
      l10n,
      phaseAction,
      isAuthor: true,
    );
    // Forward floats at the card's bottom end; every other action starts on
    // the card's text edges.
    final forwardCta =
        !vm.showCloseNowCta &&
        phaseAction == BeaconPhasePrimaryAction.forward &&
        myWorkNeedsForwardCta(vm);
    final footerAction = needsYou || refreshing
        ? null
        : vm.showCloseNowCta
        ? TenturaCommandButton(
            key: TestIds.key(TestIds.myWorkCloseNow(b.id)),
            label: l10n.beaconCloseNowCta,
            onPressed: () async {
              try {
                final confirmed = await showBeaconCloseNowConfirmSheet(
                  context: context,
                );
                if (!confirmed) return;
                await closureRepo.beaconCloseNow(b.id);
                if (context.mounted) {
                  await context.read<MyWorkCubit>().fetch(
                    showLoading: false,
                  );
                }
              } catch (e) {
                if (context.mounted) {
                  showSnackBar(
                    context,
                    isError: true,
                    text: e.toString(),
                    error: e,
                  );
                }
              }
            },
          )
        : switch (phaseAction) {
            BeaconPhasePrimaryAction.openRoom => TenturaTextAction(
              label: l10n.myWorkOpenChat,
              icon: const Icon(Icons.chat_bubble_outline),
              flushStart: true,
              inActionRow: true,
              onPressed: () => _openBeaconOrSelect(
                context,
                vm,
                viewTab: kBeaconViewTabThreads,
              ),
            ),
            BeaconPhasePrimaryAction.forward when forwardCta =>
              FilledButton.tonal(
                onPressed: () =>
                    unawaited(GetIt.I<AppNavigator>().forwardBeacon(b.id)),
                child: Text(l10n.labelForward),
              ),
            BeaconPhasePrimaryAction.reviewOffers
                when b.helpOfferDecisions == null && phaseLabel != null =>
              TenturaCommandButton(
                label: phaseLabel,
                onPressed: () => _openBeaconReviewHelpOffers(context, vm),
              ),
            BeaconPhasePrimaryAction.resolveBlocker when phaseLabel != null =>
              TenturaCommandButton(
                label: phaseLabel,
                onPressed: () => _openBeaconOrSelect(context, vm),
              ),
            _ => null,
          };

    // On a phone the button of the first decision has to be on the first
    // screen, with all the facts above it.
    final tight = needsYou && context.windowClass == WindowClass.compact;
    final previewHeader = _myWorkSharedPreviewHeader(
      context,
      vm: vm,
      currentUserId: currentUserId,
      statusSemanticsIdentifier: TestIds.myWorkRoomStatus(b.id),
      titleFooter: !omitLatest && vm.hasRoomLatestMessage
          ? _myWorkLatestMessage(
              vm,
              currentUserId,
              muted: needsYou,
              tight: tight,
            )
          : null,
      menu: BeaconOverflowMenu(
        beacon: b,
        onHideRequest: _hideAction(context, vm),
        closeActionLabel: l10n.requestCloseAction,
        onCloseBeacon: !refreshing && myWorkCloseBeaconEnabled(vm)
            ? onClose
            : null,
        onCancelBeacon:
            !refreshing &&
                beaconAllowsCancel(
                  b,
                  serverCanCancel: vm.displayStatus?.canCancel,
                )
            ? () async {
                await Future<void>.delayed(Duration.zero);
                if (!context.mounted) return;
                try {
                  await closureRepo.beaconCancel(b.id);
                } catch (e) {
                  if (context.mounted) {
                    showSnackBar(
                      context,
                      isError: true,
                      text: e.toString(),
                      error: e,
                    );
                  }
                }
              }
            : null,
        onEdit: beaconAllowsEdit(b)
            ? () => unawaited(
                GetIt.I<AppNavigator>().createBeacon(editId: b.id),
              )
            : null,
        onForward: b.viewerCanForward
            ? () => unawaited(
                GetIt.I<AppNavigator>().forwardBeacon(b.id),
              )
            : null,
        onForwardsGraph: () => context.read<ScreenCubit>().showForwardsGraphFor(
          b.id,
          kind: b.kind,
        ),
        onCreateFrom: beaconAllowsLineageOverflow(b)
            ? () async {
                await runBeaconCreateFromAction(
                  context,
                  sourceBeaconId: b.id,
                );
              }
            : null,
        onDelete: refreshing
            ? null
            : () => _confirmAndDeleteMyWorkBeacon(context, vm: vm),
      ),
    );

    return BeaconCardShell(
      bodyMinHeight: 0,
      attention: needsYou,
      decisionPane: decisionPane,
      onTap: () => _openBeaconOrSelect(context, vm),
      marker: _myWorkAttentionMarker(attentionMarked: attentionMarked),
      footer: _composeMyWorkFooter(
        context,
        vm: vm,
        actions: [?footerAction],
        decisionsInPane: needsYou || refreshing,
        suppressReviewHelpOffersFallback:
            needsYou ||
            refreshing ||
            b.helpOfferDecisions != null ||
            phaseAction == BeaconPhasePrimaryAction.reviewOffers,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          previewHeader,
          _myWorkPartOfParentLine(context, vm),
          _myWorkActiveMetadata(
            context,
            vm,
            currentUserId,
            showPreview: !needsYou,
            oneLineStep: tight,
          ),
        ],
      ),
    );
  }
}

class _HelpOfferedActiveCard extends StatelessWidget {
  const _HelpOfferedActiveCard({
    required this.vm,
    required this.currentUserId,
    required this.attentionMarked,
  });

  final MyWorkCardViewModel vm;
  final String currentUserId;
  final bool attentionMarked;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final b = vm.beacon;

    final canOpenChat =
        b.accessLevel?.isMember ??
        b.admittedHelperUsers.any((helper) => helper.id == currentUserId);
    final waiting =
        vm.authorResponseType == null && myWorkOfferAcceptedAt(vm) == null;
    final waitingText = waiting
        ? l10n.myWorkOfferSentWaiting(b.author.shownName)
        : null;

    return BeaconCardShell(
      bodyMinHeight: 0,
      onTap: () => _openBeaconOrSelect(context, vm),
      marker: _myWorkAttentionMarker(attentionMarked: attentionMarked),
      footer: _composeMyWorkFooter(
        context,
        vm: vm,
        actions: [
          TenturaTextAction(
            label: canOpenChat ? l10n.myWorkOpenChat : l10n.myWorkViewOffer,
            flushStart: true,
            inActionRow: true,
            onPressed: () => _openBeaconOrSelect(
              context,
              vm,
              viewTab: canOpenChat
                  ? kBeaconViewTabThreads
                  : kBeaconViewTabPeople,
            ),
          ),
        ],
        currentUserId: currentUserId,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _myWorkSharedPreviewHeader(
            context,
            vm: vm,
            currentUserId: currentUserId,
            statusSemanticsIdentifier: TestIds.myWorkRoomStatus(b.id),
            status: waiting
                ? const BeaconPhaseStatusPresentation(
                    slot1: '',
                    slot1Tone: TenturaTone.neutral,
                  )
                : null,
            showAuthorName: !waiting,
            titleFooter: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (waitingText != null)
                  Text(
                    waitingText,
                    style: TenturaText.bodySmall(context.tt.textMuted),
                  ),
                if (vm.hasRoomLatestMessage)
                  _myWorkLatestMessage(vm, currentUserId),
              ],
            ),
            menu: BeaconOverflowMenu(
              beacon: b,
              onHideRequest: _hideAction(context, vm),
              onArchive: vm.showArchiveAffordance
                  ? () => _archiveMyWorkCard(context, b.id)
                  : null,
              onWithdraw: b.allowsWithdrawWhileHelpOffered
                  ? () => _withdrawMyWorkOffer(context, b.id)
                  : null,
              onForward: b.viewerCanForward
                  ? () => unawaited(
                      GetIt.I<AppNavigator>().forwardBeacon(b.id),
                    )
                  : null,
              onForwardsGraph: () =>
                  context.read<ScreenCubit>().showForwardsGraphFor(
                    b.id,
                    kind: b.kind,
                  ),
              onCreateFrom: beaconAllowsLineageOverflow(b)
                  ? () async {
                      await runBeaconCreateFromAction(
                        context,
                        sourceBeaconId: b.id,
                      );
                    }
                  : null,
              onComplaint: () =>
                  context.read<ScreenCubit>().showComplaint(b.id),
            ),
          ),
          _myWorkPartOfParentLine(context, vm),
          _myWorkActiveMetadata(context, vm, currentUserId),
        ],
      ),
    );
  }
}

class _DraftAuthoredCard extends StatelessWidget {
  const _DraftAuthoredCard({
    required this.vm,
    required this.currentUserId,
    required this.attentionMarked,
  });

  final MyWorkCardViewModel vm;
  final String currentUserId;
  final bool attentionMarked;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final b = vm.beacon;

    return BeaconCardShell(
      bodyMinHeight: 0,
      onTap: () => _openEditDraft(context, b.id),
      marker: _myWorkAttentionMarker(attentionMarked: attentionMarked),
      footer: _composeMyWorkFooter(
        context,
        vm: vm,
        actions: [
          TenturaTextAction(
            label: l10n.myWorkEditDraft,
            flushStart: true,
            inActionRow: true,
            onPressed: () => _openEditDraft(context, b.id),
          ),
          FilledButton.tonalIcon(
            label: Text(l10n.myWorkSendDraft),
            icon: const Icon(Icons.send_outlined),
            onPressed: () => _openSendDraft(context, b.id),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _myWorkSharedPreviewHeader(
            context,
            vm: vm,
            currentUserId: currentUserId,
            statusSemanticsIdentifier: TestIds.myWorkRoomStatus(b.id),
            menu: BeaconOverflowMenu(
              beacon: b,
              editActionLabel: l10n.myWorkEditDraft,
              onEdit: () => _openEditDraft(context, b.id),
              onDelete: () => _confirmAndDeleteMyWorkBeacon(context, vm: vm),
            ),
          ),
          _myWorkPartOfParentLine(context, vm),
          MyWorkCardMetadataRow(
            beacon: b,
            viewModel: vm,
            currentUserId: currentUserId,
            hidePeople: true,
            hideYou: _myWorkHasObligationRows(context, vm),
          ),
          _onTitleKeyline(
            context,
            Text(
              l10n.myWorkEditedAgo(
                compactRelativeTimeAgo(
                  when: b.updatedAt,
                  now: DateTime.now(),
                  l10n: l10n,
                ),
              ),
              style: TenturaText.bodySmall(context.tt.textMuted),
            ),
          ),
          _myWorkWhatsNewSection(
            context,
            vm: vm,
            currentUserId: currentUserId,
          ),
        ],
      ),
    );
  }
}

class _FinishedAuthoredCard extends StatelessWidget {
  final Future<void> Function() onClose;

  const _FinishedAuthoredCard({
    required this.onClose,
    required this.vm,
    required this.currentUserId,
    required this.attentionMarked,
  });

  final MyWorkCardViewModel vm;
  final String currentUserId;
  final bool attentionMarked;

  @override
  Widget build(BuildContext context) {
    final b = vm.beacon;
    final closureRepo = GetIt.I<ClosureRepository>();
    return BeaconCardShell(
      bodyMinHeight: 0,
      onTap: () => _openBeaconOrSelect(context, vm),
      marker: _myWorkAttentionMarker(attentionMarked: attentionMarked),
      footer: _composeMyWorkFooter(
        context,
        vm: vm,
        actions: [?_myWorkArchiveAction(context, vm)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _myWorkFinishedHeader(
            context,
            vm: vm,
            currentUserId: currentUserId,
            menu: BeaconOverflowMenu(
              beacon: b,
              onHideRequest: _hideAction(context, vm),
              onCloseBeacon: myWorkCloseBeaconEnabled(vm) ? onClose : null,
              onCancelBeacon:
                  beaconAllowsCancel(
                    b,
                    serverCanCancel: vm.displayStatus?.canCancel,
                  )
                  ? () async {
                      await Future<void>.delayed(Duration.zero);
                      if (!context.mounted) return;
                      try {
                        await closureRepo.beaconCancel(b.id);
                      } catch (e) {
                        if (context.mounted) {
                          showSnackBar(
                            context,
                            isError: true,
                            text: e.toString(),
                            error: e,
                          );
                        }
                      }
                    }
                  : null,
              onEdit: beaconAllowsEdit(b)
                  ? () => unawaited(
                      GetIt.I<AppNavigator>().createBeacon(editId: b.id),
                    )
                  : null,
              onForward: b.viewerCanForward
                  ? () => unawaited(
                      GetIt.I<AppNavigator>().forwardBeacon(b.id),
                    )
                  : null,
              onForwardsGraph: () =>
                  context.read<ScreenCubit>().showForwardsGraphFor(
                    b.id,
                    kind: b.kind,
                  ),
              onCreateFrom: beaconAllowsLineageOverflow(b)
                  ? () async {
                      await runBeaconCreateFromAction(
                        context,
                        sourceBeaconId: b.id,
                      );
                    }
                  : null,
              onArchive: vm.showArchiveAffordance && !vm.viewerArchived
                  ? () => _archiveMyWorkCard(context, b.id)
                  : null,
              onDelete: () => _confirmAndDeleteMyWorkBeacon(context, vm: vm),
            ),
          ),
          _myWorkPartOfParentLine(context, vm),
          _myWorkWhatsNewSection(
            context,
            vm: vm,
            currentUserId: currentUserId,
          ),
        ],
      ),
    );
  }
}

class _FinishedHelpOfferedCard extends StatelessWidget {
  const _FinishedHelpOfferedCard({
    required this.vm,
    required this.currentUserId,
    required this.attentionMarked,
  });

  final MyWorkCardViewModel vm;
  final String currentUserId;
  final bool attentionMarked;

  @override
  Widget build(BuildContext context) {
    final b = vm.beacon;
    return BeaconCardShell(
      bodyMinHeight: 0,
      onTap: () => _openBeaconOrSelect(context, vm),
      marker: _myWorkAttentionMarker(attentionMarked: attentionMarked),
      footer: _composeMyWorkFooter(
        context,
        vm: vm,
        actions: [?_myWorkArchiveAction(context, vm)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _myWorkFinishedHeader(
            context,
            vm: vm,
            currentUserId: currentUserId,
            menu: BeaconOverflowMenu(
              beacon: b,
              onHideRequest: _hideAction(context, vm),
              onArchive: vm.showArchiveAffordance && !vm.viewerArchived
                  ? () => _archiveMyWorkCard(context, b.id)
                  : null,
              onForward: b.viewerCanForward
                  ? () => unawaited(
                      GetIt.I<AppNavigator>().forwardBeacon(b.id),
                    )
                  : null,
              onForwardsGraph: () =>
                  context.read<ScreenCubit>().showForwardsGraphFor(
                    b.id,
                    kind: b.kind,
                  ),
              onCreateFrom: beaconAllowsLineageOverflow(b)
                  ? () async {
                      await runBeaconCreateFromAction(
                        context,
                        sourceBeaconId: b.id,
                      );
                    }
                  : null,
              onComplaint: () =>
                  context.read<ScreenCubit>().showComplaint(b.id),
            ),
          ),
          _myWorkPartOfParentLine(context, vm),
          _myWorkWhatsNewSection(
            context,
            vm: vm,
            currentUserId: currentUserId,
          ),
        ],
      ),
    );
  }
}
