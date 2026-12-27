import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:tentura/consts.dart';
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
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';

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

  /// Activity puts the short age in the metadata and keeps its row action
  /// separate from the History overflow. Mark seen/unseen stays on long-press,
  /// secondary tap and the hover eye.
  final bool activityRow;

  /// The trailing × in Activity. A live obligation has a chevron instead.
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

  List<PopupMenuEntry<void>> _buildMarkMenu(BuildContext context) {
    final l10n = L10n.of(context)!;
    final isUnread = _isUnread;
    return [
      if (_canDismissRead)
        PopupMenuItem<void>(
          onTap: _markSeen,
          child: Text(l10n.attentionEventDismiss),
        ),
      PopupMenuItem<void>(
        onTap: isUnread ? _markSeen : _markUnseen,
        child: Text(isUnread ? l10n.updatesMarkSeen : l10n.updatesMarkUnseen),
      ),
    ];
  }

  void _showMarkMenu() {
    unawaited(
      showAnchoredPopupMenu<void>(
        anchorContext: context,
        sheetTitle: L10n.of(context)!.updatesRowMenuTooltip,
        items: _buildMarkMenu(context),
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
      return relativeOrDate(
        when: widget.receipt.createdAt,
        now: now,
        l10n: l10n,
        style: widget.activityRow
            ? RelativeTimeStyle.compact
            : RelativeTimeStyle.ago,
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
    final activityInvite =
        widget.activityRow &&
        isInviteAcceptedPresentationKey(widget.receipt.presentationKey);
    final headline = activityInvite
        ? shownName.isEmpty
              ? l10n.updatesFallbackTitleInviteAccepted
              : l10n.attentionCardInviteAccepted(shownName)
        : copy.headline;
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

    final slotSize = widget.activityRow
        ? tt.activityActorAvatarSize
        : tt.avatarSize;
    final leading = Semantics(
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
      child: profile != null
          ? _LeadingAvatar(profile: profile, showDot: _showDot, size: slotSize)
          : _LeadingGlyph(
              glyph: glyph,
              unread: isUnread,
              showDot: _showDot,
              size: slotSize,
            ),
    );
    final headlineText = Text.rich(
      TextSpan(
        style:
            (widget.activityRow
                    ? TenturaText.bodyMedium(tt.text)
                    : TenturaText.titleSmall(tt.text))
                .copyWith(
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
      // A long name and a localized event must still read in full (#700).
      softWrap: true,
    );
    final age = Tooltip(
      message: absoluteTime,
      child: RelativeTimestampTicker(
        builder: (_) {
          final label = ageLabel();
          if (widget.activityRow) {
            return TenturaMetaText(
              label,
              tabular: true,
              semanticsLabel: ageSpoken(),
            );
          }
          return Text(
            label,
            style: TenturaText.withTabular(TenturaText.bodySmall(tt.textMuted)),
            textAlign: TextAlign.end,
            semanticsLabel: ageSpoken(),
          );
        },
      ),
    );
    Widget interaction(Widget child, {double? toolbarEnd}) =>
        _UpdatesFeedRowInteraction(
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
          toolbarEnd: toolbarEnd ?? TenturaSpacing.photoGap,
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.pressed)) {
              return scheme.onSurface.withValues(alpha: 0.06);
            }
            if (states.contains(WidgetState.hovered)) {
              return scheme.onSurface.withValues(alpha: 0.03);
            }
            return null;
          }),
          child: child,
        );

    final dismiss = widget.onDismiss;
    final rowLabel = showActorNamePrefix ? '$shownName · $headline' : headline;
    final Widget row;
    if (widget.activityRow) {
      final pending = dismiss == null && widget.receipt.isLiveObligation;
      final authorId = widget.receipt.beaconAuthorId;
      final imageId = widget.receipt.beaconImageId;
      final showPhoto =
          authorId != null &&
          authorId.isNotEmpty &&
          imageId != null &&
          imageId.isNotEmpty;
      final subject = requestLine ?? copy.body;
      final decisionOrAge = pending
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    l10n.activityWaitingForYourAnswer,
                    style: TenturaText.bodySmall(tt.attention),
                  ),
                ),
                SizedBox(width: tt.tightGap),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: tt.attention,
                    shape: BoxShape.circle,
                  ),
                  child: const SizedBox.square(
                    dimension: TenturaSpacing.statusPillDot,
                  ),
                ),
              ],
            )
          : age;
      final extraMeta =
          !activityInvite && requestLine != null && copy.body.isNotEmpty;
      final meta = activityInvite || extraMeta
          ? Wrap(
              spacing: tt.tightGap,
              children: [
                if (activityInvite)
                  TenturaMetaText('${l10n.activityInviteAcceptedMeta} ·'),
                decisionOrAge,
                if (extraMeta) TenturaMetaText('· ${copy.body}', maxLines: 2),
              ],
            )
          : decisionOrAge;
      row = interaction(
        TenturaListRow(
          leading: leading,
          title: headlineText,
          verticalPadding: tt.iconTextGap,
          subtitle: !activityInvite && subject.isNotEmpty
              ? Text(
                  subject,
                  key: requestLine == null
                      ? null
                      : UpdatesFeedTile.requestTitleKey,
                  style: TenturaText.titleSmall(
                    tt.text,
                  ).copyWith(fontWeight: FontWeight.w600),
                  maxLines: carriesReason ? _reasonBodyMaxLines : 2,
                  overflow: TextOverflow.ellipsis,
                )
              : null,
          supporting: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [meta, ?rowAction],
          ),
          trailing: showPhoto || dismiss != null || pending
              ? Padding(
                  padding: EdgeInsetsDirectional.only(start: tt.tightGap),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (showPhoto)
                        SizedBox.square(
                          dimension: tt.activityRowThumbnailSize,
                          child: TenturaPhoto.network(
                            url: serverImageUrl(
                              authorId: authorId,
                              imageId: imageId,
                            ),
                            radius: tt.buttonRadius,
                          ),
                        ),
                      if (dismiss != null)
                        TenturaDismissButton(
                          label: l10n.activityDismissRowLabel(rowLabel),
                          onPressed: dismiss,
                        )
                      else if (pending)
                        SizedBox.square(
                          dimension: kMinInteractiveDimension,
                          child: Icon(
                            Icons.chevron_right,
                            size: tt.iconSize,
                            color: tt.textMuted,
                          ),
                        ),
                    ],
                  ),
                )
              : null,
        ),
        toolbarEnd:
            tt.screenHPadding +
            tt.tightGap +
            (showPhoto ? tt.activityRowThumbnailSize : 0) +
            (dismiss != null || pending ? kMinInteractiveDimension : 0),
      );
    } else {
      final compact = context.windowClass == WindowClass.compact;
      row = Padding(
        padding: tt.listRowPadding,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            leading,
            SizedBox(width: tt.avatarTextGap),
            Expanded(
              child: interaction(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // A phone gives the whole column to the event; the age
                    // sits under the copy, as in Activity. Wider rows have
                    // room for it on the first line at its own width.
                    if (compact)
                      headlineText
                    else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: headlineText),
                          SizedBox(width: tt.avatarTextGap),
                          age,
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
                        // Reasons and fixed sentences of advice read in full.
                        maxLines: carriesReason ? _reasonBodyMaxLines : 2,
                        overflow: TextOverflow.ellipsis,
                        style: TenturaText.bodySmall(tt.textMuted),
                      ),
                    if (compact) age,
                    ?rowAction,
                  ],
                ),
              ),
            ),
            if (dismiss != null)
              TenturaDismissButton(
                label: l10n.attentionEventDismiss,
                onPressed: dismiss,
              )
            else
              _UpdatesFeedRowOverflow(itemBuilder: _buildMarkMenu),
          ],
        ),
      );
    }
    return Semantics(
      identifier: TestIds.updatesReceipt(widget.receipt.id),
      label: rowLabel,
      button: true,
      child: Material(color: Colors.transparent, child: row),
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
    required this.showHoverMore,
    required this.toolbarEnd,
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
  final double toolbarEnd;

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
            PositionedDirectional(
              top: 0,
              end: toolbarEnd,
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
              tooltip: L10n.of(context)!.updatesRowMenuTooltip,
              icon: const Icon(Icons.more_horiz),
              onPressed: onMore,
            ),
        ],
      ),
    );
  }
}

class _UpdatesFeedRowOverflow extends StatelessWidget {
  const _UpdatesFeedRowOverflow({required this.itemBuilder});

  final PopupMenuItemBuilder<void> itemBuilder;

  @override
  Widget build(BuildContext context) {
    final label = L10n.of(context)!.updatesRowMenuTooltip;
    return IconButton(
      // #416: a specific name, not the generic "Show menu" the Activity
      // screen's own top-right menu also wears.
      tooltip: label,
      padding: EdgeInsets.zero,
      icon: const Icon(Icons.more_vert),
      onPressed: () => unawaited(
        showAnchoredPopupMenu<void>(
          anchorContext: context,
          sheetTitle: label,
          items: itemBuilder(context),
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
    required this.size,
  });

  final UpdatesFeedGlyph glyph;
  final double size;
  final bool unread;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return SizedBox.square(
      dimension: size,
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
            PositionedDirectional(
              end: 0,
              top: 0,
              child: TenturaUnreadDot(
                key: UpdatesFeedTile.unreadDotKey,
                ringColor: tt.bg,
              ),
            ),
        ],
      ),
    );
  }
}

class _LeadingAvatar extends StatelessWidget {
  const _LeadingAvatar({
    required this.profile,
    required this.showDot,
    required this.size,
  });

  final Profile profile;
  final double size;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          TenturaAvatar.medium(
            profile: profile,
            size: size,
            onTap: () => context.read<ScreenCubit>().showProfile(profile.id),
          ),
          if (showDot)
            PositionedDirectional(
              end: 0,
              top: 0,
              child: TenturaUnreadDot(
                key: UpdatesFeedTile.unreadDotKey,
                ringColor: tt.bg,
              ),
            ),
        ],
      ),
    );
  }
}
