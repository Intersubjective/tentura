import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/attention_dismissible_membership.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/contacts/contact_name_overlay.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/updates/updates_receipt_display_copy.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

class UpdatesFeedGlyph {
  const UpdatesFeedGlyph({required this.icon, required this.color});

  final IconData icon;
  final Color color;
}

UpdatesFeedGlyph updatesFeedGlyphFor(
  AttentionReceipt receipt,
  TenturaTokens tt,
) {
  final key = receipt.presentationKey ?? '';
  if (isTrustChangePresentationKey(key)) {
    return switch (trustChangeDirectionFromPresentationKey(key)) {
      TrustChangeDirection.up => UpdatesFeedGlyph(
        icon: TenturaIcons.arrowUp,
        color: tt.good,
      ),
      TrustChangeDirection.down => UpdatesFeedGlyph(
        icon: TenturaIcons.arrowDown,
        color: tt.danger,
      ),
      TrustChangeDirection.neutral => UpdatesFeedGlyph(
        icon: TenturaIcons.updates,
        color: tt.textMuted,
      ),
    };
  }
  if (isInviteAcceptedPresentationKey(key) ||
      key == 'mutual_connection_formed') {
    return UpdatesFeedGlyph(icon: TenturaIcons.profile, color: tt.good);
  }
  return switch (key) {
    'request_status_changed' => UpdatesFeedGlyph(
      icon: TenturaIcons.switcher,
      color: tt.info,
    ),
    'offer_accepted' => UpdatesFeedGlyph(
      icon: TenturaIcons.favorites,
      color: tt.good,
    ),
    'needs_me' ||
    'blocker_opened' ||
    'blocker_resolved' ||
    'promise_made' ||
    'promise_withdrawn' ||
    'commitment_accepted' ||
    'commitment_resolved' ||
    'commitment_cancelled' ||
    'commitment_redirected' ||
    'help_offer_submitted' ||
    'offer_declined' ||
    'help_withdrawn' ||
    'forward_declined' ||
    'forward_helped' ||
    'relay_received' => UpdatesFeedGlyph(
      icon: TenturaIcons.send,
      color: tt.warn,
    ),
    'room_message_posted' || 'roomMention' => UpdatesFeedGlyph(
      icon: TenturaIcons.comments,
      color: tt.info,
    ),
    _ => UpdatesFeedGlyph(icon: TenturaIcons.updates, color: tt.textMuted),
  };
}

/// Lines for a second line that carries the author's reason (#601): the
/// Request title, then the reason (server cap 80 characters), on a phone.
const _reasonBodyMaxLines = 4;

/// Rows whose second line is one fixed sentence of advice («No activity for
/// 5 days. Close it, extend it or post an update»): read whole, not cut after
/// two lines on a 375 px phone in Russian.
const _wholeSentenceBodyKeys = {
  'request_stale',
  'closure_opened',
  'closure_draft_reminder',
  'post_expiring_soon',
};

/// Dense Updates feed row.
class UpdatesFeedTile extends StatefulWidget {
  const UpdatesFeedTile({
    required this.receipt,
    required this.onTap,
    required this.onMarkSeen,
    required this.onMarkUnseen,
    this.onSettle,
    this.bodyOverride,
    this.action,
    this.actor,
    this.activityRow = false,
    this.onDismiss,
    this.unreadView = false,
    this.viewerUserId,
    this.partnerName,
    super.key,
  });

  final AttentionReceipt receipt;
  final VoidCallback onTap;
  final VoidCallback onMarkSeen;
  final VoidCallback onMarkUnseen;
  final VoidCallback? onSettle;
  final String? bodyOverride;
  final Widget? action;

  /// When non-null, leading shows a tappable [TenturaAvatar.medium] instead of
  /// the type glyph. Must sit outside the row [InkWell].
  final Profile? actor;

  /// Name of the partner a pair «took it» receipt names, when known.
  final String? partnerName;

  /// #476: the row sits in the Activity list, beside tombstones and Request
  /// cards. It then reads their short card age («7m», #189) and ends in their
  /// × ([onDismiss]) instead of the Updates screen's «7m ago» and ⋮. Mark
  /// seen/unseen stays on long-press, secondary tap and the hover eye.
  final bool activityRow;

  /// The trailing × in [activityRow] mode. Null: no trailing control (a live
  /// obligation, whose way out is «Mark done»).
  final VoidCallback? onDismiss;

  /// Whether the row sits on the Unread view. Dot membership is the same
  /// on both All and Unread: every counted row keeps its dot after opening.
  final bool unreadView;

  /// Replaces the viewer's name with «You» on forward-helped path rows (#774).
  final String? viewerUserId;

  static const requestTitleKey = Key('updates-feed-tile-request-title');

  /// The unread dot on the row's avatar or glyph.
  static const unreadDotKey = Key('updates-feed-tile-unread-dot');

  @override
  State<UpdatesFeedTile> createState() => _UpdatesFeedTileState();
}

class _UpdatesFeedTileState extends State<UpdatesFeedTile> {
  bool _hovering = false;

  /// The read axis: bold title, mark toggle and the overflow menu.
  bool get _isUnread => !widget.receipt.isSeen;

  /// A dot means "on Unread and counted" on both filters, even after reading.
  bool get _showDot => isInUnreadView(widget.receipt);

  /// #711: a read optional row can still be on Unread (it is not cleared), so
  /// its menu offers the clear too, not only "Mark unread".
  /// [UpdatesFeedTile.onMarkSeen] is the read-and-clear action.
  /// An Activity row ([UpdatesFeedTile.activityRow]) has its own × instead.
  bool get _canDismissRead =>
      !widget.activityRow &&
      !_isUnread &&
      widget.receipt.itemKind == AttentionItemKind.receipt &&
      isActiveOptional(widget.receipt);

  void _markSeen() => widget.onMarkSeen();

  void _markUnseen() => widget.onMarkUnseen();

  void _showMarkMenu() {
    final l10n = L10n.of(context)!;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final origin = box.localToGlobal(Offset.zero, ancestor: overlay);
    final position = RelativeRect.fromLTRB(
      origin.dx,
      origin.dy,
      overlay.size.width - origin.dx - box.size.width,
      overlay.size.height - origin.dy - box.size.height,
    );
    unawaited(
      showMenu<void>(
        context: context,
        position: position,
        items: [
          if (_isUnread)
            PopupMenuItem<void>(
              onTap: _markSeen,
              child: Text(l10n.updatesMarkSeen),
            )
          else ...[
            if (_canDismissRead)
              PopupMenuItem<void>(
                onTap: _markSeen,
                child: Text(l10n.attentionEventDismiss),
              ),
            PopupMenuItem<void>(
              onTap: _markUnseen,
              child: Text(l10n.updatesMarkUnseen),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final scheme = Theme.of(context).colorScheme;
    final isUnread = _isUnread;
    final copy = resolveUpdatesFeedRowCopy(
      title: widget.receipt.title,
      body: widget.receipt.body,
      presentationKey: widget.receipt.presentationKey,
      presentationPayloadJson: widget.receipt.presentationPayloadJson,
      l10n: l10n,
      bodyOverride: widget.bodyOverride,
      actorName: widget.actor == null
          ? null
          : profileWithContactOverlay(widget.actor!).shownName,
      // Beacon kind 1 is a Post (0 a Request).
      isPost: widget.receipt.beaconKind == 1,
      postRootExcerpt: widget.receipt.postRootExcerpt,
      collapsedCount: widget.receipt.collapsedCount,
      viewerUserId: widget.viewerUserId,
      partnerName: widget.partnerName,
      relatedBeaconTitle: widget.receipt.relatedBeaconTitle,
      postAuthorName: widget.receipt.beaconAuthorName,
    );
    final glyph = updatesFeedGlyphFor(widget.receipt, tt);
    final localCreatedAt = widget.receipt.createdAt.toLocal();
    // The age follows the shared clock, so "2m ago" keeps counting while the
    // feed stays open (#532); only the age label rebuilds on a tick.
    String ageLabel() {
      final now = RelativeTimestampTicker.now();
      return cardRelativeAge(
        when: widget.receipt.createdAt,
        now: now,
        l10n: l10n,
      );
    }

    // The abbreviations are for the eye; a screen reader hears the words.
    String? ageSpoken() => cardRelativeAgeSpoken(
      when: widget.receipt.createdAt,
      now: RelativeTimestampTicker.now(),
      l10n: l10n,
    );
    final absoluteTime =
        '${dateFormatDay(localCreatedAt, locale: l10n.localeName)} '
        '${timeFormatHm(localCreatedAt, locale: l10n.localeName)}';
    final rowAction =
        widget.action ??
        (widget.receipt.isUserSettleable && widget.onSettle != null
            ? TenturaTextAction(
                label: l10n.updatesMarkDone,
                flushStart: true,
                onPressed: widget.onSettle,
              )
            : null);

    final profile = widget.actor == null
        ? null
        : profileWithContactOverlay(widget.actor!);
    final shownName = profile?.shownName.trim() ?? '';
    final headline = copy.headline;
    // Skip the prefix when the headline already leads with the name, or the
    // row reads "Name · Name · …" (UI review #203).
    final isBaton =
        batonReceiptDisplayCopy(
          title: widget.receipt.title,
          presentationKey: widget.receipt.presentationKey,
          presentationPayloadJson: widget.receipt.presentationPayloadJson,
          l10n: l10n,
        ) !=
        null;
    final showActorNamePrefix =
        !isBaton &&
        shownName.isNotEmpty &&
        !headline.trim().startsWith(shownName);

    // Which Request the row is about — "Status: in review" alone does not
    // say. Skipped when the row's own copy already names it.
    final beaconTitle = widget.receipt.beaconTitle?.trim() ?? '';
    final requestLine =
        beaconTitle.isEmpty ||
            headline.contains(beaconTitle) ||
            copy.body.contains(beaconTitle)
        ? null
        : beaconTitle;

    final carriesReason =
        widget.bodyOverride == null &&
        (_wholeSentenceBodyKeys.contains(widget.receipt.presentationKey) ||
            updatesReceiptCarriesAuthorReason(
              presentationKey: widget.receipt.presentationKey,
              presentationPayloadJson: widget.receipt.presentationPayloadJson,
            ));

    final leading = profile != null
        ? _LeadingAvatar(profile: profile, showDot: _showDot)
        : _LeadingGlyph(glyph: glyph, unread: isUnread, showDot: _showDot);

    final bodyColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              flex: 2,
              child: Text.rich(
                TextSpan(
                  style: TenturaText.titleSmall(tt.text).copyWith(
                    fontWeight: isUnread ? FontWeight.w600 : FontWeight.w500,
                  ),
                  children: [
                    if (showActorNamePrefix) ...[
                      TextSpan(text: shownName),
                      TextSpan(
                        text: ' · ',
                        style: TenturaText.bodySmall(tt.textFaint),
                      ),
                    ],
                    TextSpan(text: headline),
                  ],
                ),
                // Never cut: a name plus a short event («предложил(а)
                // помощь») can need three lines on a 375 px phone in
                // Russian, and two cut the event after the name (#736,
                // #700). The server caps the name, so the line stays short.
                // No maxLines and no overflow: it wraps as far as it needs.
                softWrap: true,
              ),
            ),
            SizedBox(width: tt.iconTextGap),
            Flexible(
              child: Tooltip(
                message: absoluteTime,
                child: RelativeTimestampTicker(
                  builder: (_) => Text(
                    ageLabel(),
                    style: TenturaText.withTabular(
                      TenturaText.bodySmall(tt.textMuted),
                    ),
                    textAlign: TextAlign.end,
                    semanticsLabel: ageSpoken(),
                  ),
                ),
              ),
            ),
          ],
        ),
        if (requestLine != null)
          Text(
            requestLine,
            key: UpdatesFeedTile.requestTitleKey,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TenturaText.bodySmall(tt.textMuted),
          ),
        if (copy.body.isNotEmpty)
          Text(
            copy.body,
            // The author's reason (#601, #381) or a fixed sentence of advice is
            // read whole, not cut after two lines behind the Request title.
            maxLines: carriesReason ? _reasonBodyMaxLines : 2,
            overflow: TextOverflow.ellipsis,
            style: TenturaText.bodySmall(tt.textMuted),
          ),
        ?rowAction,
      ],
    );

    return Semantics(
      identifier: TestIds.updatesReceipt(widget.receipt.id),
      label: showActorNamePrefix ? '$shownName · $headline' : headline,
      button: true,
      child: Material(
        color: Colors.transparent,
        child: Padding(
          padding: tt.listRowPadding,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                key: ValueKey(
                  TestIds.updatesReceiptReadState(
                    widget.receipt.id,
                    seen: widget.receipt.isSeen,
                  ),
                ),
                container: true,
                explicitChildNodes: true,
                identifier: TestIds.updatesReceiptReadState(
                  widget.receipt.id,
                  seen: widget.receipt.isSeen,
                ),
                child: leading,
              ),
              SizedBox(width: tt.avatarTextGap),
              Expanded(
                child: _UpdatesFeedRowInteraction(
                  hovering: _hovering,
                  onHoverChanged: (hover) {
                    if (_hovering != hover) setState(() => _hovering = hover);
                  },
                  isUnread: isUnread,
                  markSeenLabel: l10n.updatesMarkSeen,
                  markUnseenLabel: l10n.updatesMarkUnseen,
                  onPrimaryTap: widget.onTap,
                  onMarkSeen: _markSeen,
                  onMarkUnseen: _markUnseen,
                  onShowMarkMenu: _showMarkMenu,
                  showHoverMore: !widget.activityRow,
                  overlayColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.pressed)) {
                      return scheme.onSurface.withValues(alpha: 0.06);
                    }
                    if (states.contains(WidgetState.hovered)) {
                      return scheme.onSurface.withValues(alpha: 0.03);
                    }
                    return null;
                  }),
                  child: bodyColumn,
                ),
              ),
              if (widget.onDismiss != null)
                _ActivityDismissControl(
                  label: l10n.attentionEventDismiss,
                  onPressed: widget.onDismiss!,
                )
              else if (!widget.activityRow)
                _UpdatesFeedRowOverflow(
                  isUnread: isUnread,
                  dismissReadLabel: _canDismissRead
                      ? l10n.attentionEventDismiss
                      : null,
                  markSeenLabel: l10n.updatesMarkSeen,
                  markUnseenLabel: l10n.updatesMarkUnseen,
                  onMarkSeen: _markSeen,
                  onMarkUnseen: _markUnseen,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Overflow + secondary-tap + hover toolbar for mark seen/unseen (never long-press alone).
class _UpdatesFeedRowInteraction extends StatelessWidget {
  const _UpdatesFeedRowInteraction({
    required this.child,
    required this.hovering,
    required this.onHoverChanged,
    required this.isUnread,
    required this.markSeenLabel,
    required this.markUnseenLabel,
    required this.onPrimaryTap,
    required this.onMarkSeen,
    required this.onMarkUnseen,
    required this.onShowMarkMenu,
    required this.overlayColor,
    this.showHoverMore = true,
  });

  final Widget child;
  final bool hovering;
  final ValueChanged<bool> onHoverChanged;
  final bool isUnread;
  final String markSeenLabel;
  final String markUnseenLabel;
  final VoidCallback onPrimaryTap;
  final VoidCallback onMarkSeen;
  final VoidCallback onMarkUnseen;
  final VoidCallback onShowMarkMenu;
  final WidgetStateProperty<Color?> overlayColor;
  final bool showHoverMore;

  static const _touchOrStylus = {
    PointerDeviceKind.touch,
    PointerDeviceKind.stylus,
  };

  void _toggleSeen() {
    if (isUnread) {
      onMarkSeen();
    } else {
      onMarkUnseen();
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget content = RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: <Type, GestureRecognizerFactory>{
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
              () =>
                  LongPressGestureRecognizer(supportedDevices: _touchOrStylus),
              (r) => r
                ..onLongPress = () {
                  unawaited(HapticFeedback.selectionClick());
                  onShowMarkMenu();
                },
            ),
      },
      child: InkWell(
        onTap: onPrimaryTap,
        overlayColor: overlayColor,
        child: child,
      ),
    );

    content = GestureDetector(
      behavior: HitTestBehavior.deferToChild,
      onSecondaryTap: _toggleSeen,
      child: content,
    );

    return MouseRegion(
      onEnter: (_) => onHoverChanged(true),
      onExit: (_) => onHoverChanged(false),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          content,
          if (hovering)
            Positioned(
              top: 0,
              right: 4,
              child: _UpdatesFeedRowHoverToolbar(
                isUnread: isUnread,
                markSeenLabel: markSeenLabel,
                markUnseenLabel: markUnseenLabel,
                onMarkSeen: onMarkSeen,
                onMarkUnseen: onMarkUnseen,
                onMore: showHoverMore ? onShowMarkMenu : null,
              ),
            ),
        ],
      ),
    );
  }
}

class _UpdatesFeedRowHoverToolbar extends StatelessWidget {
  const _UpdatesFeedRowHoverToolbar({
    required this.isUnread,
    required this.markSeenLabel,
    required this.markUnseenLabel,
    required this.onMarkSeen,
    required this.onMarkUnseen,
    required this.onMore,
  });

  final bool isUnread;
  final String markSeenLabel;
  final String markUnseenLabel;
  final VoidCallback onMarkSeen;
  final VoidCallback onMarkUnseen;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 2,
      color: scheme.surfaceContainerHigh,
      shape: const StadiumBorder(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            constraints: const BoxConstraints(
              minWidth: kMinInteractiveDimension,
              minHeight: kMinInteractiveDimension,
            ),
            tooltip: isUnread ? markSeenLabel : markUnseenLabel,
            icon: Icon(
              isUnread
                  ? Icons.mark_email_read_outlined
                  : Icons.mark_email_unread_outlined,
            ),
            onPressed: isUnread ? onMarkSeen : onMarkUnseen,
          ),
          if (onMore != null)
            IconButton(
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              constraints: const BoxConstraints(
                minWidth: kMinInteractiveDimension,
                minHeight: kMinInteractiveDimension,
              ),
              tooltip: markUnseenLabel,
              icon: const Icon(Icons.more_horiz),
              onPressed: onMore,
            ),
        ],
      ),
    );
  }
}

class _UpdatesFeedRowOverflow extends StatelessWidget {
  const _UpdatesFeedRowOverflow({
    required this.isUnread,
    required this.markSeenLabel,
    required this.markUnseenLabel,
    required this.onMarkSeen,
    required this.onMarkUnseen,
    this.dismissReadLabel,
  });

  final bool isUnread;

  /// #711: set on a read row that is still on Unread; it then offers the
  /// clear ([onMarkSeen]) beside "Mark unread".
  final String? dismissReadLabel;
  final String markSeenLabel;
  final String markUnseenLabel;
  final VoidCallback onMarkSeen;
  final VoidCallback onMarkUnseen;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<void>(
      // #416: a specific name, not the generic "Show menu" the Activity
      // screen's own top-right menu also wears.
      tooltip: L10n.of(context)!.updatesRowMenuTooltip,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(
        minWidth: kMinInteractiveDimension,
        minHeight: kMinInteractiveDimension,
      ),
      icon: const Icon(Icons.more_vert),
      itemBuilder: (context) => [
        if (isUnread)
          PopupMenuItem<void>(
            onTap: onMarkSeen,
            child: Text(markSeenLabel),
          )
        else ...[
          if (dismissReadLabel != null)
            PopupMenuItem<void>(
              onTap: onMarkSeen,
              child: Text(dismissReadLabel!),
            ),
          PopupMenuItem<void>(
            onTap: onMarkUnseen,
            child: Text(markUnseenLabel),
          ),
        ],
      ],
    );
  }
}

/// #476: the same × the Activity tombstones and cards wear (48 dp target).
class _ActivityDismissControl extends StatelessWidget {
  const _ActivityDismissControl({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return SizedBox(
      width: kMinInteractiveDimension,
      height: kMinInteractiveDimension,
      // #416: the icon label is the one announcement; the tooltip is for
      // the mouse only.
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: IconButton(
          onPressed: onPressed,
          iconSize: tt.iconSize,
          padding: EdgeInsets.zero,
          color: tt.textFaint,
          icon: Icon(Icons.close, semanticLabel: label),
        ),
      ),
    );
  }
}

class _LeadingGlyph extends StatelessWidget {
  const _LeadingGlyph({
    required this.glyph,
    required this.unread,
    required this.showDot,
  });

  final UpdatesFeedGlyph glyph;
  final bool unread;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return SizedBox.square(
      dimension: tt.avatarSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: unread ? tt.surface : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Icon(glyph.icon, size: tt.iconSize, color: glyph.color),
            ),
          ),
          if (showDot)
            Positioned(
              right: 0,
              top: 0,
              child: DecoratedBox(
                key: UpdatesFeedTile.unreadDotKey,
                decoration: BoxDecoration(
                  color: tt.onNeutralCounter,
                  shape: BoxShape.circle,
                  border: Border.all(color: tt.bg, width: tt.tightGap),
                ),
                child: SizedBox.square(dimension: tt.unreadDotSize),
              ),
            ),
        ],
      ),
    );
  }
}

class _LeadingAvatar extends StatelessWidget {
  const _LeadingAvatar({required this.profile, required this.showDot});

  final Profile profile;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return SizedBox.square(
      dimension: tt.avatarSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          TenturaAvatar.medium(
            profile: profile,
            onTap: () => context.read<ScreenCubit>().showProfile(profile.id),
          ),
          if (showDot)
            Positioned(
              right: 0,
              top: 0,
              child: DecoratedBox(
                key: UpdatesFeedTile.unreadDotKey,
                decoration: BoxDecoration(
                  color: tt.onNeutralCounter,
                  shape: BoxShape.circle,
                  border: Border.all(color: tt.bg, width: tt.tightGap),
                ),
                child: SizedBox.square(dimension: tt.unreadDotSize),
              ),
            ),
        ],
      ),
    );
  }
}
