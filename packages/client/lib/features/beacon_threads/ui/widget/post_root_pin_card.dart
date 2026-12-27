import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:tentura/design_system/components/room_message_bubble_shape.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_attachment_widgets.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_file_attachment_open.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_text_body.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_trailing_meta_layout.dart';
import 'package:tentura/features/post_view/ui/post_remaining_label.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/ui/widget/url_link_annotations.dart';

enum PostRootPresentation { card, page }

/// Expanded or collapsed Post root card for the Post room, composer preview,
/// and recipient-picker header (#248). Collapsed matches the legacy pinned strip.
class PostRootPinCard extends StatelessWidget {
  const PostRootPinCard({
    required this.pin,
    required this.collapsed,
    required this.onTap,
    required this.now,
    this.presentation = PostRootPresentation.card,
    this.rootMessage,
    this.highlighted = false,
    this.draftExcerpt = '',
    this.author,
    this.expiresAt,
    this.archived = false,
    this.participants,
    this.isAuthor = false,
    this.muted = false,
    this.pinned = false,
    this.onOpenPeople,
    this.clock,
    this.forwardPolicyOpen = true,
    this.editorBody,
    this.editorLifetimeLabel = '',
    this.onRootMessageActions,
    super.key,
  });

  final PostRootPresentation presentation;
  final RoomPostRootPin pin;
  final bool collapsed;
  final VoidCallback? onTap;
  final DateTime now;
  final RoomMessage? rootMessage;
  final bool highlighted;
  final String draftExcerpt;
  final Profile? author;
  final DateTime? expiresAt;
  final bool archived;
  final List<Profile>? participants;
  final bool isAuthor;
  final bool muted;
  final bool pinned;
  final VoidCallback? onOpenPeople;
  final DateTime Function()? clock;
  final bool forwardPolicyOpen;
  final Widget? editorBody;
  final String editorLifetimeLabel;
  final VoidCallback? onRootMessageActions;

  bool get _isEditor => editorBody != null;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final isPage = presentation == PostRootPresentation.page;
    final key = collapsed
        ? const Key('PostRootPinCard.collapsed')
        : const Key('PostRootPinCard.expanded');
    final brand = Theme.of(context).colorScheme.primary;

    Widget body;
    if (_isEditor) {
      body = _EditorBody(
        author: author!,
        lifetimeLabel: editorLifetimeLabel,
        body: editorBody!,
      );
    } else {
      final content = collapsed
          ? _CollapsedBody(
              pin: pin,
              excerpt: _collapsedExcerpt(),
              page: isPage,
              author: author ?? rootMessage?.author,
            )
          : _ExpandedBody(
              pin: pin,
              message: rootMessage,
              author: author ?? rootMessage?.author,
              now: now,
              expiresAt: expiresAt,
              archived: archived,
              participants: participants,
              isAuthor: isAuthor,
              muted: muted,
              pinned: pinned,
              onOpenPeople: onOpenPeople,
              clock: clock,
              forwardPolicyOpen: forwardPolicyOpen,
              onMessageActions: onRootMessageActions,
            );
      body = reduceMotion
          ? content
          : AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: content,
            );
    }

    if (isPage) {
      final padded = Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          tt.screenHPadding,
          tt.rowGap,
          tt.screenHPadding,
          collapsed ? tt.rowGap : tt.tightGap,
        ),
        child: body,
      );
      return DecoratedBox(
        decoration: BoxDecoration(
          color: highlighted
              ? tt.selection
              // On the wide chat pane the Post lies on the card itself.
              : collapsed || TenturaChatOnCard.of(context)
              ? tt.card
              : tt.bg,
          border: highlighted
              ? Border.all(color: brand, width: TenturaSpacing.focusRing)
              : collapsed
              ? Border(bottom: BorderSide(color: tt.divider))
              : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(key: key, onTap: onTap, child: padded),
        ),
      );
    }

    final card = Material(
      color: tt.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tt.cardRadius),
        side: highlighted
            ? BorderSide(
                color: brand,
                width: TenturaSpacing.focusRing,
              )
            : BorderSide(color: tt.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: _isEditor ? null : key,
        onTap: onTap,
        child: Padding(
          padding: tt.cardPadding,
          child: body,
        ),
      ),
    );

    if (_isEditor) return card;

    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        tt.screenHPadding,
        tt.rowGap,
        tt.screenHPadding,
        tt.rowGap,
      ),
      child: card,
    );
  }

  String _collapsedExcerpt() {
    if (draftExcerpt.trim().isNotEmpty) return draftExcerpt.trim();
    if (pin.excerpt.isNotEmpty) return pin.excerpt;
    return rootMessage?.body.trim() ?? '';
  }
}

class _EditorBody extends StatelessWidget {
  const _EditorBody({
    required this.author,
    required this.lifetimeLabel,
    required this.body,
  });

  final Profile author;
  final String lifetimeLabel;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TenturaAvatar.small(profile: author),
            SizedBox(width: tt.avatarTextGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    author.shownName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TenturaText.titleSmall(tt.text),
                  ),
                  if (lifetimeLabel.isNotEmpty)
                    Text(
                      lifetimeLabel,
                      style: TenturaText.bodySmall(tt.textMuted),
                    ),
                ],
              ),
            ),
          ],
        ),
        SizedBox(height: tt.rowGap),
        body,
      ],
    );
  }
}

class _CollapsedBody extends StatelessWidget {
  const _CollapsedBody({
    required this.pin,
    required this.excerpt,
    required this.page,
    this.author,
  });

  final RoomPostRootPin pin;
  final String excerpt;
  final bool page;
  final Profile? author;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final forwardedLine = _forwardedLine(l10n, pin);
    final showExcerpt = excerpt.isNotEmpty && pin.startedBy.isEmpty;

    final author = this.author;
    return Row(
      crossAxisAlignment: page
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        if (page && author != null)
          TenturaAvatar.small(profile: author)
        else if (!page)
          Icon(Icons.push_pin_outlined, size: tt.iconSize),
        SizedBox(width: tt.iconTextGap),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (showExcerpt)
                Text(
                  excerpt,
                  maxLines: page ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: TenturaText.bodySmall(tt.text),
                ),
              if (forwardedLine != null && (!page || !showExcerpt))
                Text(
                  forwardedLine,
                  maxLines: page ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: TenturaText.bodySmall(tt.textMuted),
                ),
            ],
          ),
        ),
        if (page) ...[
          SizedBox(width: tt.iconTextGap),
          Icon(Icons.expand_more, size: tt.iconSize, color: tt.icon),
        ],
      ],
    );
  }
}

class _ExpandedBody extends StatelessWidget {
  const _ExpandedBody({
    required this.pin,
    required this.message,
    required this.author,
    required this.now,
    this.expiresAt,
    this.archived = false,
    this.participants,
    this.isAuthor = false,
    this.muted = false,
    this.pinned = false,
    this.onOpenPeople,
    this.clock,
    this.forwardPolicyOpen = true,
    this.onMessageActions,
  });

  final RoomPostRootPin pin;
  final RoomMessage? message;
  final Profile? author;
  final DateTime now;
  final DateTime? expiresAt;
  final bool archived;
  final List<Profile>? participants;
  final bool isAuthor;
  final bool muted;
  final bool pinned;
  final VoidCallback? onOpenPeople;
  final DateTime Function()? clock;
  final bool forwardPolicyOpen;
  final VoidCallback? onMessageActions;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final forwardedLine = _forwardedLine(l10n, pin);
    final author = this.author;
    final createdAt = message?.createdAt;
    final body = (message?.body ?? pin.excerpt).trim();
    final attachments = message?.attachments ?? const [];
    final metaStyle = TenturaText.bodySmall(tt.textMuted);
    const metrics = TrailingMetaMetrics(
      reserveWidth: 0,
      reserveHeight: 0,
      trailingGapH: 0,
      trailingGapV: 0,
    );
    final participants = this.participants;
    final nameStyle = TenturaText.titleSmall(tt.text);
    final bodyAnnotations = buildUrlAnnotations(linkColor: tt.info);

    return _PostRootMessageActionsHost(
      onActions: onMessageActions,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (author != null) ...[
                TenturaAvatar.medium(profile: author),
                SizedBox(width: tt.avatarTextGap),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: tt.iconTextGap,
                      runSpacing: tt.tightGap,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (author != null)
                          Text(author.shownName, style: nameStyle),
                        if (expiresAt != null || archived)
                          PostLifetimeTicker.state(
                            expiresAt: expiresAt,
                            archived: archived,
                            clock: clock,
                            builder: (_, state) =>
                                TenturaLifetimePill(state: state),
                          ),
                      ],
                    ),
                    if (createdAt != null || isAuthor)
                      Wrap(
                        spacing: tt.iconTextGap,
                        runSpacing: tt.tightGap,
                        children: [
                          if (createdAt != null)
                            Text(
                              relativeOrDate(
                                when: createdAt,
                                now: now,
                                l10n: l10n,
                              ),
                              style: metaStyle,
                            ),
                          if (isAuthor)
                            Text(
                              l10n.postYourPostLabel,
                              style: TenturaText.labelMedium(
                                Theme.of(context).colorScheme.primary,
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (body.isNotEmpty) ...[
            SizedBox(height: tt.rowGap),
            RoomMessageTextBody(
              display: body,
              dateLine: '',
              bodyStyle: TenturaText.bodyMedium(tt.text),
              metaStyle: metaStyle,
              metrics: metrics,
              mentionAnnotations: bodyAnnotations,
            ),
          ],
          if (attachments.isNotEmpty) ...[
            SizedBox(height: tt.rowGap),
            RoomPinnedStyleAttachments(
              attachments: attachments,
              l10n: l10n,
              onOpenFileAttachment: (a) =>
                  openRoomFileAttachment(context, l10n, a),
            ),
          ],
          if (forwardedLine != null) ...[
            SizedBox(height: tt.rowGap),
            Text(forwardedLine, style: metaStyle),
          ],
          if (participants != null) ...[
            SizedBox(height: tt.tightGap),
            _peopleRow(context, l10n, participants),
          ],
        ],
      ),
    );
  }

  Widget _peopleRow(BuildContext context, L10n l10n, List<Profile> people) {
    final tt = context.tt;
    final label = forwardPolicyOpen
        ? l10n.postRootPeopleCanForward(people.length)
        : l10n.postRootPeopleInviteOnly(people.length);
    return TenturaListRow(
      inset: TenturaListRowInset.none,
      onTap: onOpenPeople,
      semanticsLabel: [
        label,
        if (muted) l10n.postConversationMuted,
        if (pinned) l10n.postMenuUnpin,
      ].join(', '),
      leading: people.isEmpty
          ? null
          : TenturaAvatarStack(
              profiles: people,
              max: 4,
              overflowCount: 0,
            ),
      title: Text(label, style: TenturaText.bodySmall(tt.textMuted)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (muted)
            Icon(
              Icons.notifications_off_outlined,
              size: tt.iconSize,
              color: tt.icon,
            ),
          if (pinned)
            Icon(Icons.push_pin_outlined, size: tt.iconSize, color: tt.icon),
          if (onOpenPeople != null)
            Icon(Icons.chevron_right, size: tt.iconSize, color: tt.icon),
        ],
      ),
    );
  }
}

/// Long-press and secondary-tap on the expanded root open the same sheet as a
/// reply bubble (#248 keeps delete/bud on the card).
class _PostRootMessageActionsHost extends StatefulWidget {
  const _PostRootMessageActionsHost({
    required this.child,
    this.onActions,
  });

  final Widget child;
  final VoidCallback? onActions;

  @override
  State<_PostRootMessageActionsHost> createState() =>
      _PostRootMessageActionsHostState();
}

class _PostRootMessageActionsHostState
    extends State<_PostRootMessageActionsHost> {
  int? _secondaryPointer;

  void _onPointerDown(PointerDownEvent event) {
    _secondaryPointer = event.buttons & kSecondaryMouseButton != 0
        ? event.pointer
        : null;
  }

  void _onPointerUp(PointerUpEvent event) {
    if (_secondaryPointer != event.pointer) return;
    _secondaryPointer = null;
    widget.onActions?.call();
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (_secondaryPointer == event.pointer) _secondaryPointer = null;
  }

  @override
  Widget build(BuildContext context) {
    final onActions = widget.onActions;
    if (onActions == null) return widget.child;
    return Listener(
      onPointerDown: _onPointerDown,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
      child: GestureDetector(
        onLongPress: onActions,
        behavior: HitTestBehavior.translucent,
        child: widget.child,
      ),
    );
  }
}

String? _forwardedLine(L10n l10n, RoomPostRootPin pin) {
  if (pin.startedBy.isNotEmpty) {
    return pin.forwardNote.isEmpty
        ? l10n.postStartedByLine(pin.startedBy)
        : l10n.postStartedByLineWithNote(pin.startedBy, pin.forwardNote);
  }
  if (pin.forwardedBy.isEmpty) return null;
  return pin.forwardNote.isEmpty
      ? l10n.postForwardedByLineNoNote(pin.forwardedBy)
      : l10n.postForwardedByLine(pin.forwardedBy, pin.forwardNote);
}

/// Collapsed draft preview for the post composer recipient step.
class PostRootDraftPreviewCard extends StatelessWidget {
  const PostRootDraftPreviewCard({
    required this.excerpt,
    required this.onTap,
    super.key,
  });

  final String excerpt;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final pin = RoomPostRootPin(messageId: '', excerpt: excerpt);
    return PostRootPinCard(
      pin: pin,
      collapsed: true,
      onTap: onTap,
      now: DateTime.now(),
      draftExcerpt: excerpt,
    );
  }
}
