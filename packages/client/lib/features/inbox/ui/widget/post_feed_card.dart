import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:tentura/design_system/components/server_image_provider.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/post_view/ui/post_remaining_label.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/date_format.dart';
import 'package:tentura/ui/util/plain_text_preview.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';

import '../../domain/entity/post_participant_preview.dart';
import '../../domain/entity/post_summary.dart';
import 'post_conversation_participants_copy.dart';

enum _DraftAction { edit, delete }

/// The Posts list entry, composed on the shared [TenturaTechCard] surface.
/// Unlike a plain list row, its opening text, optional photo and footer each
/// have their own space.
class PostFeedCard extends StatelessWidget {
  const PostFeedCard({
    required this.post,
    required this.now,
    required this.onOpen,
    this.showOwnership = true,
    this.onDeleteDraft,
    super.key,
  });

  final PostSummary post;
  final DateTime now;
  final VoidCallback onOpen;

  /// False in Mine, where the filter already identifies the viewer as author.
  final bool showOwnership;
  final VoidCallback? onDeleteDraft;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    if (post.isDraft || post.isClosed) return _card(context, l10n);
    return PostLifetimeTicker.state(
      expiresAt: post.expiresAt,
      archived: post.isArchivedAt(now),
      builder: (context, lifetime) => _card(context, l10n, lifetime: lifetime),
    );
  }

  Widget _card(
    BuildContext context,
    L10n l10n, {
    PostLifetimeState? lifetime,
  }) {
    final tt = context.tt;
    final draft = post.isDraft;
    final closed = post.isClosed;
    final deadline = post.expiresAt;
    // The ticker yields an inactive snapshot when a visible post expires.
    // Posts without a deadline also have no countdown, but are still open.
    final archived =
        deadline != null && lifetime != null && lifetime.remaining == null;
    final forwarder = post.forwardedByName;
    final attribution = draft
        ? l10n.postDraftEyebrow
        : post.isAuthor
        ? l10n.postConversationYours
        : forwarder != null
        ? l10n.postCardForwardedVia(forwarder)
        : l10n.postCardAddressedToYou;
    final preview = postRootExcerptForPlainPreview(post.rootExcerpt);
    final excerpt = draft && preview.isEmpty ? l10n.postDraftUntitled : preview;
    final excerptStyle = TenturaText.bodyMedium(draft ? tt.textMuted : tt.text);
    final excerptSize = excerptStyle.fontSize;
    // Keep the content preview readable at accessibility text sizes.
    final expandExcerpt =
        !draft &&
        excerptSize != null &&
        MediaQuery.textScalerOf(context).scale(excerptSize) >= 2 * excerptSize;
    final ended = archived
        ? l10n.postCardEndedOn(
            formatDayShortMonth(deadline, locale: l10n.localeName),
          )
        : null;
    final imageUrl = post.rootImageUrl?.trim() ?? '';
    final counts = draft
        ? null
        : postConversationParticipantsLine(l10n, post, includeReplies: true);
    final unread = !draft && post.unreadCount > 0
        ? l10n.postCardNewReplies(post.unreadCount)
        : null;
    final muted = !draft && post.isMutedAt(now);
    final remaining = lifetime?.remaining;
    final spokenLifetime = closed
        ? l10n.postClosedMarker
        : archived
        ? l10n.postArchivedTag
        : remaining == null
        ? null
        : postRemainingLabel(l10n, remaining, spoken: true, forFeed: true);
    final author = PostParticipantPreview(
      id: post.authorId,
      displayName: post.authorName,
      avatar: post.authorAvatar,
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: TenturaTechCard(
        onTap: onOpen,
        excludeTapSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The action buttons stay outside the summary node, so assistive
            // technology can focus each action independently.
            Semantics(
              container: true,
              onTap: onOpen,
              excludeSemantics: true,
              label: [
                if (!draft) post.authorName,
                if (draft || !post.isAuthor || showOwnership) attribution,
                if (spokenLifetime != null && spokenLifetime.isNotEmpty)
                  spokenLifetime,
                ?ended,
                if (excerpt.isNotEmpty) excerpt,
                ?counts,
                ?unread,
                if (muted) l10n.postConversationMuted,
              ].join(', '),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!draft) ...[
                        TenturaAvatar(profile: author.toProfile()),
                        SizedBox(width: tt.avatarTextGap),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              draft ? attribution : post.authorName,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: draft
                                  ? TenturaText.labelSmall(tt.textMuted)
                                  : TenturaText.titleSmall(tt.text),
                            ),
                            SizedBox(height: tt.tightGap),
                            _meta(
                              context,
                              l10n,
                              attribution: attribution,
                              ended: ended,
                              archived: archived,
                              lifetime: lifetime,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (excerpt.isNotEmpty) ...[
                    SizedBox(height: tt.rowGap),
                    Text(
                      excerpt,
                      maxLines: expandExcerpt ? null : 2,
                      overflow: expandExcerpt ? null : TextOverflow.ellipsis,
                      style: excerptStyle,
                    ),
                  ],
                ],
              ),
            ),
            // Keep the overflow tile's accessible label outside the merged
            // summary, which excludes its descendants from semantics.
            if (post.rootImageCount > 1) ...[
              SizedBox(height: tt.cardGap),
              TenturaPhotoCollage(
                images: post.rootImageUrls.map(serverImageProvider).toList(),
                totalCount: post.rootImageCount,
                onOpenGallery: (_) => onOpen(),
              ),
            ] else if (imageUrl.isNotEmpty) ...[
              SizedBox(height: tt.cardGap),
              AspectRatio(
                aspectRatio: 16 / 9,
                child: TenturaPhoto.network(
                  url: imageUrl,
                  radius: TenturaRadii.thumbnail,
                ),
              ),
            ],
            if (counts != null) ...[
              _PostCardFooter(
                post: post,
                counts: counts,
                unread: unread,
                muted: muted,
                readOnly: archived || closed,
                onOpen: onOpen,
              ),
            ],
            if (draft) ...[
              SizedBox(height: tt.tightGap),
              Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: tt.iconTextGap,
                children: [
                  FilledButton.tonal(
                    onPressed: onOpen,
                    child: Text(l10n.postDraftContinue),
                  ),
                  Builder(builder: _draftMenu),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// One line under the name: whose or via whom, when, and how long the Post
  /// still lives. It wraps only when large text or a long name needs it.
  Widget _meta(
    BuildContext context,
    L10n l10n, {
    required String attribution,
    required String? ended,
    required bool archived,
    required PostLifetimeState? lifetime,
  }) {
    final tt = context.tt;
    final draft = post.isDraft;
    final style = TenturaText.bodySmall(tt.textMuted);
    final facts = [
      RelativeTimestampTicker(
        builder: (context) => Text(
          relativeOrDate(
            when: post.lastActivityAt,
            now: RelativeTimestampTicker.now(),
            l10n: l10n,
            style: draft ? RelativeTimeStyle.ago : RelativeTimeStyle.compact,
            relativeLabel: draft ? l10n.postDraftEdited : null,
          ),
          style: style,
        ),
      ),
      if (!draft && post.isAuthor && showOwnership)
        Text(
          attribution,
          style: TenturaText.labelLarge(Theme.of(context).colorScheme.primary),
        ),
      if (!draft && !post.isAuthor) Text(attribution, style: style),
      if (ended != null) Text(ended, style: style),
      if (post.isClosed) Text(l10n.postClosedMarker, style: style),
    ];
    return Wrap(
      spacing: tt.tightGap,
      runSpacing: tt.tightGap,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (i, fact) in facts.indexed)
          if (i == facts.length - 1)
            fact
          else
            // The dot stays with the fact before it when the line wraps.
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: fact),
                Text(' ·', style: style),
              ],
            ),
        if (post.isClosed)
          const SizedBox.shrink()
        else if (archived)
          TenturaToneChip(
            label: l10n.postArchivedTag,
            tone: TenturaTone.neutral,
          )
        else if (lifetime?.remaining != null)
          Padding(
            padding: EdgeInsetsDirectional.only(start: tt.tightGap),
            child: TenturaLifetimePill(state: lifetime!),
          ),
      ],
    );
  }

  Widget _draftMenu(BuildContext context) {
    final l10n = L10n.of(context)!;
    return IconButton(
      tooltip: MaterialLocalizations.of(context).showMenuTooltip,
      icon: const Icon(Icons.more_vert),
      onPressed: () async {
        final action = await showAnchoredPopupMenu<_DraftAction>(
          anchorContext: context,
          items: [
            PopupMenuItem(
              value: _DraftAction.edit,
              child: Text(l10n.buttonEdit),
            ),
            PopupMenuItem(
              value: _DraftAction.delete,
              child: Text(l10n.buttonDelete),
            ),
          ],
        );
        if (!context.mounted) return;
        switch (action) {
          case _DraftAction.edit:
            onOpen();
          case _DraftAction.delete:
            onDeleteDraft?.call();
          case null:
            break;
        }
      },
    );
  }
}

/// Evolves the participants line into the feed footer; the shared avatar stack
/// and count badge supply the visual treatment, with Open kept separately.
class _PostCardFooter extends StatelessWidget {
  const _PostCardFooter({
    required this.post,
    required this.counts,
    required this.unread,
    required this.muted,
    required this.readOnly,
    required this.onOpen,
  });

  final PostSummary post;
  final String counts;
  final String? unread;
  final bool muted;
  final bool readOnly;
  final VoidCallback onOpen;

  static const _maxFaces = 4;
  static const double _faceOverlap = 6;

  /// Prefer faces that fit without adding a line. Keep one face if the counts
  /// can still wrap at word boundaries beside it.
  int _facesThatFit(BuildContext context, double width) {
    var faces = math.min(post.previewParticipants.length, _maxFaces);
    if (faces == 0) return 0;
    final tt = context.tt;
    final painter = TextPainter(
      text: TextSpan(
        text: counts,
        style: DefaultTextStyle.of(
          context,
        ).style.merge(TenturaText.bodySmall(tt.textMuted)),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.localeOf(context),
    )..layout(maxWidth: width);
    final height = painter.height;
    for (; faces > 0; faces--) {
      final pile =
          tt.avatarTinySize + (faces - 1) * (tt.avatarTinySize - _faceOverlap);
      final rest = width - pile - tt.iconTextGap;
      if (rest <= 0) continue;
      painter.layout(maxWidth: rest);
      if (painter.height <= height ||
          (faces == 1 && rest >= painter.minIntrinsicWidth)) {
        break;
      }
    }
    painter.dispose();
    return faces;
  }

  Widget _openAction(BuildContext context, L10n l10n) => TenturaTextAction(
    label: readOnly ? l10n.postCardView : l10n.postCardOpen,
    flushEnd: true,
    inActionRow: context.windowClass != WindowClass.compact,
    icon: readOnly ? null : const Icon(Icons.chat_bubble_outline),
    onPressed: onOpen,
  );

  Widget _countsRow(BuildContext context, double maxWidth) {
    final tt = context.tt;
    final faces = _facesThatFit(context, maxWidth);
    return Row(
      children: [
        if (faces > 0) ...[
          TenturaAvatarStack(
            profiles: [
              for (final peer in post.previewParticipants.take(faces))
                peer.toProfile(),
            ],
            max: faces,
            overlap: _faceOverlap,
            sizeBucket: TenturaAvatarSize.tiny,
          ),
          SizedBox(width: tt.iconTextGap),
        ],
        Expanded(
          child: Wrap(
            spacing: tt.iconTextGap,
            runSpacing: tt.tightGap,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(counts, style: TenturaText.bodySmall(tt.textMuted)),
              if (unread != null)
                TenturaCountBadge.unread(
                  count: post.unreadCount,
                  text: unread,
                ),
              if (muted)
                Icon(
                  Icons.notifications_off_outlined,
                  size: tt.iconSize,
                  color: tt.textFaint,
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    return ExcludeSemantics(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final reflowOpen =
              constraints.maxWidth < 600 ||
              context.windowClass == WindowClass.compact;
          final countsRow = _countsRow(context, constraints.maxWidth);
          final open = Semantics(
            container: true,
            child: _openAction(context, l10n),
          );
          if (reflowOpen) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                countsRow,
                SizedBox(height: tt.tightGap),
                Align(alignment: AlignmentDirectional.centerEnd, child: open),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: countsRow),
              SizedBox(width: tt.iconTextGap),
              open,
            ],
          );
        },
      ),
    );
  }
}
