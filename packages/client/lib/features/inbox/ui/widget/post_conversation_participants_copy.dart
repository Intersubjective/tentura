import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/entity/post_summary.dart';

/// Builds the viewer-inclusive people line, including replies on the feed.
///
/// «N people» counts the viewer too, as the Participants sheet does;
/// [PostSummary.participantCount] leaves the viewer out.
String postConversationParticipantsLine(
  L10n l10n,
  PostSummary post, {
  bool includeReplies = false,
}) {
  if (!includeReplies &&
      post.participantCount == 0 &&
      post.notOpenedCount == 0 &&
      post.myDeclinedForwardCount == 0) {
    return l10n.postConversationOnlyYou;
  }
  final parts = <String>[
    if (includeReplies || post.participantCount > 0)
      l10n.postConversationPeople(post.participantCount + 1),
    if (includeReplies) l10n.postCardReplies(post.replyCount),
    if ((!includeReplies || post.isAuthor) && post.notOpenedCount > 0)
      l10n.postConversationNotOpened(post.notOpenedCount),
    if ((!includeReplies || post.isAuthor) && post.myDeclinedForwardCount > 0)
      l10n.postConversationDeclined(post.myDeclinedForwardCount),
  ];
  return parts.isEmpty ? l10n.postConversationOnlyYou : parts.join(' · ');
}
