import 'dart:async';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';

/// Canonical overflow for beacon contexts (vertical more icon); items shown
/// when each callback is non-null (fixed order).
class BeaconOverflowMenu extends StatelessWidget {
  const BeaconOverflowMenu({
    required this.beacon,
    super.key,

    /// Overrides default edit-beacon label for the edit row (e.g. draft).
    this.editActionLabel,
    this.onOpenBeacon,
    this.onRequestStatus,
    this.onActivityLog,
    this.onPreviewAsOthers,
    this.onCloseBeacon,
    this.closeActionLabel,
    this.onSumUp,
    this.onCloseNow,
    this.onCancelBeacon,
    this.onEdit,
    this.onCreateFrom,
    this.onCreatePromise,
    this.onUpdatePlan,
    this.onAddPlan,
    this.onOfferHelp,
    this.onWithdraw,
    this.onArchive,
    this.onHideRequest,
    this.onForward,
    this.onForwardsGraph,
    this.onTagParticipants,
    this.onWatch,
    this.onStopWatching,
    this.onCantHelp,
    this.onRemoveWithNote,
    this.cantHelpActionLabel,
    this.onMoveToInbox,
    this.onDelete,
    this.onComplaint,
  });

  final Beacon beacon;

  final String? editActionLabel;

  /// Inbox / list: open detail (optional).
  final VoidCallback? onOpenBeacon;

  final Future<void> Function()? onRequestStatus;
  final VoidCallback? onActivityLog;

  /// Author: show the Request as people outside it see it (showcase).
  final VoidCallback? onPreviewAsOthers;
  final Future<void> Function()? onCloseBeacon;
  final String? closeActionLabel;

  /// Author, while the Request wraps up: open the review that ends it.
  final Future<void> Function()? onSumUp;

  /// Author, while the Request wraps up and may be closed already.
  final Future<void> Function()? onCloseNow;
  final Future<void> Function()? onCancelBeacon;
  final VoidCallback? onEdit;
  final Future<void> Function()? onCreateFrom;
  final VoidCallback? onCreatePromise;
  final VoidCallback? onUpdatePlan;

  /// Starts the Request plan (#546): opens the plan editor.
  final VoidCallback? onAddPlan;
  final Future<void> Function()? onOfferHelp;
  final Future<void> Function()? onWithdraw;
  final Future<void> Function()? onArchive;
  final Future<void> Function()? onHideRequest;
  final VoidCallback? onForward;
  final VoidCallback? onForwardsGraph;
  final Future<void> Function()? onTagParticipants;
  final VoidCallback? onWatch;
  final VoidCallback? onStopWatching;
  final Future<void> Function()? onCantHelp;

  /// Takes the Request out of the viewer's Activity with a private note.
  final Future<void> Function()? onRemoveWithNote;

  /// Overrides the «Can't help» label (#725: «Can't make it» for a viewer
  /// who answered an author invitation).
  final String? cantHelpActionLabel;
  final VoidCallback? onMoveToInbox;
  final Future<void> Function()? onDelete;
  final VoidCallback? onComplaint;

  static Future<void> _deferPopupAction(
    BuildContext context,
    Future<void> Function()? action,
  ) async {
    await Future<void>.delayed(Duration.zero);
    if (!context.mounted || action == null) return;
    await action();
  }

  static void _deferSync(BuildContext context, VoidCallback? action) {
    unawaited(
      Future<void>.delayed(Duration.zero).then((_) {
        if (context.mounted) action?.call();
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final entries = <PopupMenuEntry<String>>[];

    void add(String value, IconData icon, String label, {String? subtitle}) {
      entries.add(
        PopupMenuItem<String>(
          key: switch (value) {
            'close_beacon' => TestIds.key(TestIds.beaconOverflowClose),
            'sum_up' => TestIds.key(TestIds.beaconOverflowSumUp),
            'close_now' => TestIds.key(TestIds.beaconOverflowCloseNow),
            'request_status' => TestIds.key(
              TestIds.beaconOverflowRequestStatus,
            ),
            'activity_log' => TestIds.key(TestIds.beaconOverflowActivity),
            'add_plan' => TestIds.key(TestIds.beaconOverflowAddPlan),
            'forward' => TestIds.key(TestIds.beaconForward),
            _ => null,
          },
          value: value,
          child: TenturaMenuItemLabel(
            icon: icon,
            label: label,
            subtitle: subtitle,
            destructive: value == 'delete' || value == 'cancel_beacon',
          ),
        ),
      );
    }

    if (onOpenBeacon != null) {
      add(
        'open_beacon',
        Icons.open_in_new,
        beacon.kind == BeaconKind.post
            ? l10n.constellationOpenPost
            : l10n.openBeacon,
      );
    }
    if (onRequestStatus != null) {
      add(
        'request_status',
        Icons.tune_outlined,
        l10n.beaconStatusSheetTitle,
      );
    }
    if (onActivityLog != null) {
      add(
        'activity_log',
        Icons.history_outlined,
        l10n.labelBeaconTabLog,
      );
    }
    if (onPreviewAsOthers != null) {
      add(
        'preview_as_others',
        Icons.preview_outlined,
        l10n.beaconPreviewAsOthers,
      );
    }
    if (onCloseBeacon != null &&
        (closeActionLabel != null || beacon.status == BeaconStatus.open)) {
      add(
        'close_beacon',
        Icons.lock_outline,
        closeActionLabel ?? l10n.closeBeacon,
      );
    }
    if (onSumUp != null) {
      add(
        'sum_up',
        Icons.fact_check_outlined,
        l10n.closureAuthorTitle,
        subtitle: l10n.beaconHudActEffectSumUp,
      );
    }
    if (onCloseNow != null) {
      add(
        'close_now',
        Icons.lock_outline,
        l10n.beaconReviewCloseNowAction,
        subtitle: l10n.beaconHudActEffectCloseNow,
      );
    }
    if (onCancelBeacon != null && beacon.status == BeaconStatus.open) {
      add(
        'cancel_beacon',
        Icons.cancel_outlined,
        l10n.cancelBeacon,
      );
    }
    if (onEdit != null) {
      add('edit', Icons.edit_outlined, editActionLabel ?? l10n.editBeacon);
    }
    if (onCreateFrom != null) {
      add(
        'create_from',
        Icons.content_copy_outlined,
        l10n.beaconCreateFromAction,
      );
    }
    if (onCreatePromise != null) {
      add(
        'create_promise',
        Icons.front_hand_outlined,
        l10n.coordinationCreatePromiseAction,
      );
    }
    if (onUpdatePlan != null) {
      add(
        'update_plan',
        Icons.edit_note_outlined,
        l10n.beaconRoomActionUpdatePlan,
      );
    }
    if (onAddPlan != null) {
      add(
        'add_plan',
        Icons.checklist_outlined,
        l10n.beaconOverflowAddPlan,
      );
    }
    if (onOfferHelp != null) {
      final useOfferHelpAnyway = beacon.status == BeaconStatus.enoughHelp;
      add(
        'offerHelp',
        Icons.handshake,
        useOfferHelpAnyway ? l10n.labelOfferHelpAnyway : l10n.labelOfferHelp,
      );
    }
    if (onWithdraw != null) {
      add(
        'withdraw',
        Icons.remove_circle_outline,
        l10n.dialogWithdrawHelpOfferTitle,
      );
    }
    if (onHideRequest != null) {
      add('hide_request', Icons.visibility_off_outlined, l10n.hideRequest);
    }
    if (onArchive != null) {
      add('archive', Icons.archive_outlined, l10n.myWorkArchive);
    }
    if (onForward != null && beacon.viewerCanForward) {
      add('forward', Icons.send, l10n.labelForward);
    }
    if (onForwardsGraph != null) {
      add(
        'forwards_graph',
        TenturaIcons.graph,
        l10n.forwardsGraphMenuTitle,
      );
    }
    if (onTagParticipants != null) {
      add(
        'tag_participants',
        Icons.group_add_outlined,
        l10n.peopleTagsFromParticipants,
      );
    }
    if (onWatch != null) {
      add(
        'watch',
        Icons.visibility_outlined,
        l10n.actionWatch,
        subtitle: l10n.actionWatchExplanation,
      );
    }
    if (onStopWatching != null) {
      add(
        'stop_watch',
        Icons.visibility_off_outlined,
        l10n.actionStopWatching,
      );
    }
    if (onCantHelp != null) {
      add(
        'cant_help',
        Icons.close,
        cantHelpActionLabel ?? l10n.actionCantHelp,
      );
    }
    if (onRemoveWithNote != null) {
      add(
        'remove_with_note',
        Icons.edit_note_outlined,
        l10n.forwardRemoveWithNote,
      );
    }
    if (onMoveToInbox != null) {
      add(
        'move_inbox',
        Icons.inbox_outlined,
        l10n.actionMoveToInbox,
      );
    }

    final hasTail = onDelete != null || onComplaint != null;
    if (hasTail && entries.isNotEmpty) {
      entries.add(const PopupMenuDivider());
    }
    if (onDelete != null) {
      add('delete', Icons.delete_outline, l10n.deleteBeacon);
    }
    if (onComplaint != null) {
      add('complaint', Icons.flag_outlined, l10n.buttonComplaint);
    }

    if (entries.isEmpty) {
      return const SizedBox.shrink();
    }

    final tt = context.tt;
    final hitSize = tt.buttonHeight < kMinInteractiveDimension
        ? kMinInteractiveDimension
        : tt.buttonHeight;

    void onSelected(String? value) {
      if (value == null) return;
      switch (value) {
        case 'open_beacon':
          onOpenBeacon?.call();
        case 'request_status':
          unawaited(_deferPopupAction(context, onRequestStatus));
        case 'activity_log':
          _deferSync(context, onActivityLog);
        case 'preview_as_others':
          _deferSync(context, onPreviewAsOthers);
        case 'close_beacon':
          unawaited(_deferPopupAction(context, onCloseBeacon));
        case 'sum_up':
          unawaited(_deferPopupAction(context, onSumUp));
        case 'close_now':
          unawaited(_deferPopupAction(context, onCloseNow));
        case 'cancel_beacon':
          unawaited(_deferPopupAction(context, onCancelBeacon));
        case 'edit':
          onEdit?.call();
        case 'create_from':
          unawaited(_deferPopupAction(context, onCreateFrom));
        case 'create_promise':
          _deferSync(context, onCreatePromise);
        case 'update_plan':
          _deferSync(context, onUpdatePlan);
        case 'add_plan':
          _deferSync(context, onAddPlan);
        case 'offerHelp':
          unawaited(_deferPopupAction(context, onOfferHelp));
        case 'hide_request':
          unawaited(_deferPopupAction(context, onHideRequest));
        case 'archive':
          unawaited(_deferPopupAction(context, onArchive));
        case 'withdraw':
          unawaited(_deferPopupAction(context, onWithdraw));
        case 'forward':
          onForward?.call();
        case 'forwards_graph':
          onForwardsGraph?.call();
        case 'tag_participants':
          unawaited(_deferPopupAction(context, onTagParticipants));
        case 'watch':
          onWatch?.call();
        case 'stop_watch':
          onStopWatching?.call();
        case 'cant_help':
          unawaited(_deferPopupAction(context, onCantHelp));
        case 'remove_with_note':
          unawaited(_deferPopupAction(context, onRemoveWithNote));
        case 'move_inbox':
          onMoveToInbox?.call();
        case 'delete':
          unawaited(_deferPopupAction(context, onDelete));
        case 'complaint':
          _deferSync(context, onComplaint);
      }
    }

    return SizedBox(
      width: hitSize,
      height: hitSize,
      child: IconButton(
        key: TestIds.key(TestIds.beaconOverflowMenu),
        tooltip: l10n.beaconHudOverflowMore,
        padding: EdgeInsets.zero,
        iconSize: tt.iconSize,
        onPressed: () async {
          final value = await showAnchoredPopupMenu<String>(
            anchorContext: context,
            items: entries,
            sheetTitle: l10n.beaconHudOverflowMore,
          );
          onSelected(value);
        },
        icon: Icon(Icons.more_vert, size: tt.iconSize),
      ),
    );
  }
}
