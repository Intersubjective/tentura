import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/attention_event_classification.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/updates/updates_receipt_display_copy.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/util/plain_text_preview.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/ui/widget/beacon_image.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../domain/entity/inbox_provenance.dart';

/// The `beacon.kind` of a Post; a Request is 0.
const kBeaconKindPost = 1;

/// What the latest directed event says about a Post (M1).
enum PostAttentionVariant {
  arrival,
  reply,
  mention,
  firstResponses,
  expiringSoon,
}

/// The variant a grouped Post [receipt] is drawn as, off its latest event.
PostAttentionVariant postAttentionVariantOf(AttentionReceipt receipt) {
  final latest = receipt.latestPreviewEvent;
  if (latest == null) return PostAttentionVariant.arrival;
  if (latest.kind == 'roomMention') return PostAttentionVariant.mention;
  return switch (attentionEventTypeOf(latest.presentationPayloadJson)) {
    'postFirstResponse' => PostAttentionVariant.firstResponses,
    'postExpiringSoon' => PostAttentionVariant.expiringSoon,
    'roomMessagePosted' => PostAttentionVariant.reply,
    _ => PostAttentionVariant.arrival,
  };
}

/// Whether [receipt] is drawn as the arrival of a forward that can still be
/// removed: the server refuses once the Post is over.
bool isRemovablePostArrival(AttentionReceipt receipt) {
  final latest = receipt.latestPreviewEvent;
  return latest != null &&
      attentionEventTypeOf(latest.presentationPayloadJson) == 'relayReceived' &&
      (receipt.allowsForward ?? false);
}

/// A Post in the For You stream: lighter than a Request card — one
/// row for the latest directed event or the replies to the viewer’s Post.
class PostAttentionRow extends StatelessWidget {
  const PostAttentionRow({
    required this.receipt,
    required this.onOpen,
    required this.onDismiss,
    this.viewerUserId,
    this.actors = const {},
    super.key,
  });

  static const dismissKey = Key('post-attention-row-dismiss');

  final AttentionReceipt receipt;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;
  final String? viewerUserId;
  final Map<String, Profile> actors;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final variant = postAttentionVariantOf(receipt);
    final latest = receipt.latestPreviewEvent;
    final authorId = receipt.beaconAuthorId ?? '';
    final ownReplies =
        variant == PostAttentionVariant.reply &&
        authorId.isNotEmpty &&
        authorId == viewerUserId;
    final eventTotal = receipt.eventTotal ?? receipt.eventsPreview.length;
    final repliers = ownReplies ? _latestRepliers(authorId) : const <Profile>[];
    final author = Profile(
      id: authorId,
      displayName: receipt.beaconAuthorName ?? '',
      image: _imageOf(receipt.beaconAuthorImageId, authorId),
    );
    final authorName = author.shownName.trim();
    final provenance = InboxProvenance.parse(receipt.provenanceJson);
    final note = provenance.latestNoteForward;
    final noteText = (note?.notePreview ?? provenance.strongestNotePreview)
        .trim();
    final sender = provenance.senders
        .where((sender) => sender.notePreview.trim() == noteText)
        .firstOrNull;
    final senderName = (note?.displayName ?? sender?.displayName ?? '').trim();
    final senderId = note?.senderId ?? sender?.id;
    final fromOther =
        senderId != null && senderId != authorId && senderName.isNotEmpty;

    final actorName = ownReplies || latest == null
        ? null
        : actorNameFromPresentationPayload(latest.presentationPayloadJson);
    final headline = switch (variant) {
      PostAttentionVariant.arrival =>
        fromOther
            ? l10n.postRowSharedByFrom(authorName, senderName)
            : l10n.postRowSharedBy(authorName),
      PostAttentionVariant.reply when ownReplies =>
        l10n.postRowRepliesOnYourPost(eventTotal),
      PostAttentionVariant.reply =>
        actorName == null
            ? l10n.postRowReplied
            : l10n.updatesPostReplyHeadline(actorName),
      PostAttentionVariant.mention =>
        actorName == null
            ? l10n.postRowMentioned
            : l10n.postRowMentionedBy(actorName),
      PostAttentionVariant.firstResponses => l10n.postRowFirstResponses,
      PostAttentionVariant.expiringSoon => l10n.postExpiringPushTitle,
    };

    final rootExcerpt = postRootExcerptForPlainPreview(receipt.postRootExcerpt);
    final photo = variant == PostAttentionVariant.mention
        ? null
        : _imageOf(receipt.postRootImageId, authorId);
    final showReplyBody =
        !ownReplies &&
        (variant == PostAttentionVariant.reply ||
            variant == PostAttentionVariant.mention);
    final eventBody = latest?.body.trim() ?? '';
    final body = showReplyBody && eventBody.isNotEmpty
        ? eventBody
        : rootExcerpt;
    final footer = switch (variant) {
      PostAttentionVariant.arrival =>
        noteText.isEmpty
            ? null
            : (senderName.isEmpty ? noteText : '$senderName: «$noteText»'),
      PostAttentionVariant.reply when ownReplies => _replyNames(
        l10n,
        repliers,
        eventTotal,
      ),
      PostAttentionVariant.reply || PostAttentionVariant.mention => [
        postRowLabel(l10n, receipt.postRootExcerpt, author: authorName),
        if (eventTotal > 1) l10n.postRowMoreMessages(eventTotal - 1),
      ].where((part) => part.isNotEmpty).join(' · '),
      PostAttentionVariant.firstResponses ||
      PostAttentionVariant.expiringSoon => null,
    };

    // #476: the card's short age («7m»), as the tombstones and Request cards
    // beside it read; all follow the shared clock (#532).
    String age() => relativeOrDate(
      when: latest?.createdAt ?? receipt.createdAt,
      now: RelativeTimestampTicker.now(),
      l10n: l10n,
    );

    final ageLine = RelativeTimestampTicker(
      builder: (_) {
        final shortAge = age();
        return Text(
          ownReplies && footer != null ? '$shortAge · $footer' : shortAge,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TenturaText.withTabular(TenturaText.bodySmall(tt.textMuted)),
          semanticsLabel: '',
        );
      },
    );
    final leading = switch (repliers) {
      _ when !ownReplies => TenturaAvatar.medium(profile: author),
      [] => SizedBox.square(
        dimension: tt.activityActorAvatarSize,
        child: Icon(
          Icons.chat_bubble_outline,
          size: tt.iconSize,
          color: tt.icon,
        ),
      ),
      [final replier] => TenturaAvatar.medium(
        profile: replier,
        size: tt.activityActorAvatarSize,
      ),
      _ => TenturaAvatarStack(profiles: repliers, size: tt.avatarSizeSmall),
    };

    return Semantics(
      label: [
        headline,
        body,
        footer,
      ].nonNulls.where((part) => part.isNotEmpty).join(', '),
      child: Material(
        type: MaterialType.transparency,
        child: TenturaListRow(
          onTap: onOpen,
          crossAxisAlignment: CrossAxisAlignment.start,
          leading: leading,
          title: Text(
            headline,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TenturaText.bodyMedium(tt.text),
          ),
          subtitle: body.isEmpty
              ? null
              : Text(
                  body,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TenturaText.titleSmall(tt.text),
                ),
          supporting: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (ownReplies)
                ageLine
              else
                Row(
                  children: [
                    if (footer != null && footer.isNotEmpty)
                      Expanded(
                        child: Text(
                          footer,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TenturaText.bodySmall(tt.textMuted),
                        ),
                      )
                    else
                      const Spacer(),
                    SizedBox(width: tt.iconTextGap),
                    ageLine,
                  ],
                ),
              if (variant == PostAttentionVariant.expiringSoon)
                TextButton(
                  onPressed: () => GetIt.I<AppNavigator>().createBeacon(
                    parentBeaconId: receipt.beaconId ?? '',
                  ),
                  child: Text(l10n.postBudAction),
                ),
            ],
          ),
          trailing: Padding(
            padding: EdgeInsetsDirectional.only(start: tt.tightGap),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (photo != null)
                  ExcludeSemantics(
                    child: SizedBox.square(
                      dimension: tt.activityRowThumbnailSize,
                      child: TenturaPhoto.network(
                        url: serverImageUrl(
                          authorId: photo.authorId,
                          imageId: photo.id,
                        ),
                        radius: tt.buttonRadius,
                        background: const BeaconImagePlaceholder(),
                        frameBuilder: beaconImageFadeInOverPlaceholder,
                        errorBuilder: (_, _, _) =>
                            const BeaconImagePlaceholder(),
                      ),
                    ),
                  ),
                TenturaDismissButton(
                  key: dismissKey,
                  label: l10n.attentionEventDismiss,
                  onPressed: onDismiss,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Profile> _latestRepliers(String viewerId) {
    final newestFirst = [...receipt.eventsPreview]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final profiles = <String, Profile>{};
    for (final event in newestFirst) {
      if (event.kind == 'roomMention') continue;
      final actor = replyActorFromPresentationPayload(
        event.presentationPayloadJson,
      );
      if (actor == null || actor.id == viewerId) continue;
      profiles.putIfAbsent(
        actor.id,
        () => Profile(
          id: actor.id,
          displayName: actor.name,
          image: actors[actor.id]?.image,
        ),
      );
      if (profiles.length == 2) break;
    }
    return profiles.values.toList();
  }
}

String? _replyNames(L10n l10n, List<Profile> profiles, int eventTotal) {
  final names = profiles.map((profile) => profile.shownName).toList();
  final remaining = eventTotal > names.length ? eventTotal - names.length : 0;
  return switch (names) {
    [] => null,
    [final first, final second] when remaining == 0 => l10n.activityActorPair(
      first,
      second,
    ),
    _ => l10n.activityActorsAndMore(names.join(', '), remaining),
  };
}

ImageEntity? _imageOf(String? imageId, String authorId) {
  if (imageId == null || imageId.isEmpty || imageId == 'null') return null;
  if (authorId.isEmpty) return null;
  return ImageEntity(id: imageId, authorId: authorId);
}
