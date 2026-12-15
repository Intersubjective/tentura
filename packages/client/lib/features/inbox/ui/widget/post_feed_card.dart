import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/post_view/ui/post_remaining_label.dart';
import 'package:tentura/ui/l10n/l10n.dart';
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
    this.onDeleteDraft,
    this.selected = false,
    super.key,
  });

  final PostSummary post;
  final DateTime now;
  final VoidCallback onOpen;
  final VoidCallback? onDeleteDraft;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    if (post.isDraft) return _card(context, l10n);
    if (post.isClosed) {
      return _card(
        context,
        l10n,
        lifetime: PostLifetimeState.inactive(label: l10n.postClosedMarker),
      );
    }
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
    final forwarder = post.forwardedByName;
    final attribution = draft
        ? l10n.beaconLifecycleDraft
        : post.isAuthor
        ? l10n.postConversationYours
        : forwarder != null
        ? l10n.postCardForwardedVia(forwarder)
        : l10n.postCardAddressedToYou;
    final excerpt = postRootExcerptForPlainPreview(post.rootExcerpt);
    final imageUrl = post.rootImageUrl?.trim() ?? '';
    final counts = draft
        ? null
        : postConversationParticipantsLine(l10n, post, includeReplies: true);
    final unread = !draft && post.unreadCount > 0
        ? l10n.postCardNewReplies(post.unreadCount)
        : null;
    final muted = !draft && post.isMutedAt(now);
    final remaining = lifetime?.remaining;
    final spokenLifetime = remaining == null
        ? lifetime?.label
        : postRemainingLabel(l10n, remaining, spoken: true);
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
        surfaceOverride: selected
            ? Theme.of(context).colorScheme.secondaryContainer
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Open and the draft menu stay outside the summary node, so
            // assistive technology can focus each action independently.
            Semantics(
              container: true,
              selected: selected,
              onTap: onOpen,
              excludeSemantics: true,
              label: [
                if (!draft) post.authorName,
                attribution,
                if (spokenLifetime != null && spokenLifetime.isNotEmpty)
                  spokenLifetime,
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
                              style: TenturaText.titleSmall(
                                draft ? tt.textMuted : tt.text,
                              ),
                            ),
                            if (!draft && post.isAuthor)
                              Text(
                                attribution,
                                style: TenturaText.labelLarge(
                                  Theme.of(context).colorScheme.primary,
                                ),
                              ),
                            Wrap(
                              spacing: tt.iconTextGap,
                              children: [
                                RelativeTimestampTicker(
                                  builder: (context) => Text(
                                    relativeOrDate(
                                      when: post.lastActivityAt,
                                      now: RelativeTimestampTicker.now(),
                                      l10n: l10n,
                                    ),
                                    style: TenturaText.bodySmall(tt.textMuted),
                                  ),
                                ),
                                if (!draft && !post.isAuthor)
                                  Text(
                                    attribution,
                                    style: TenturaText.bodySmall(tt.textMuted),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (lifetime != null && lifetime.label.isNotEmpty) ...[
                        SizedBox(width: tt.iconTextGap),
                        Flexible(child: TenturaLifetimePill(state: lifetime)),
                      ],
                    ],
                  ),
                  if (excerpt.isNotEmpty) ...[
                    SizedBox(height: tt.cardGap),
                    Text(
                      excerpt,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TenturaText.bodyMedium(
                        draft ? tt.textMuted : tt.text,
                      ),
                    ),
                  ],
                  if (imageUrl.isNotEmpty) ...[
                    SizedBox(height: tt.cardGap),
                    AspectRatio(
                      aspectRatio: 16 / 9,
                      child: TenturaPhoto.network(
                        url: imageUrl,
                        radius: TenturaRadii.thumbnail,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (counts != null) ...[
              SizedBox(height: tt.tightGap),
              _PostCardFooter(
                post: post,
                counts: counts,
                unread: unread,
                muted: muted,
                onOpen: onOpen,
              ),
            ],
            if (draft)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Builder(builder: _draftMenu),
              ),
          ],
        ),
      ),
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
    required this.onOpen,
  });

  final PostSummary post;
  final String counts;
  final String? unread;
  final bool muted;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    return Row(
      children: [
        Expanded(
          child: ExcludeSemantics(
            child: Wrap(
              spacing: tt.iconTextGap,
              runSpacing: tt.tightGap,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (post.previewParticipants.isNotEmpty)
                  TenturaAvatarStack(
                    profiles: [
                      for (final peer in post.previewParticipants)
                        peer.toProfile(),
                    ],
                    max: 4,
                    sizeBucket: TenturaAvatarSize.tiny,
                  ),
                Text(counts, style: TenturaText.bodySmall(tt.textMuted)),
                if (unread != null)
                  TenturaCountBadge.neutral(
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
        ),
        SizedBox(width: tt.iconTextGap),
        Semantics(
          container: true,
          child: TextButton.icon(
            onPressed: onOpen,
            style: TextButton.styleFrom(
              minimumSize: TenturaSpacing.interactiveMinConstraints.smallest,
            ),
            icon: const Icon(Icons.chat_bubble_outline),
            label: Text(l10n.postCardOpen),
          ),
        ),
      ],
    );
  }
}
