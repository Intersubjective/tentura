import 'package:flutter/foundation.dart';
import 'package:tentura_root/domain/entity/beacon_post_lifetime.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'post_participant_preview.dart';

/// One Post the viewer is in, as the «Разговоры» tab lists it.
@immutable
final class PostSummary {
  const PostSummary({
    required this.id,
    required this.authorId,
    required this.authorName,
    required this.lastActivityAt,
    this.authorAvatar = '',
    this.forwardedByName,
    this.rootImageUrl,
    this.rootImageUrls = const [],
    this.rootImageCount = 0,
    this.rootExcerpt = '',
    this.lastMessageExcerpt,
    this.lastMessageIsRoot = false,
    this.pinnedAt,
    this.mutedUntil,
    this.mutedForever = false,
    this.unreadCount = 0,
    this.replyCount = 0,
    this.participantCount = 0,
    this.notOpenedCount = 0,
    this.myDeclinedForwardCount = 0,
    this.previewParticipants = const [],
    this.isAuthor = false,
    this.status = BeaconStatus.open,
    this.expiresAt,
  });

  final String id;
  final String authorId;
  final String authorName;
  final String authorAvatar;
  final String? forwardedByName;

  /// First image attached to the Post root message, in attachment order.
  final String? rootImageUrl;

  /// Up to three attachments in order, and the total before truncation.
  final List<String> rootImageUrls;
  final int rootImageCount;

  final String rootExcerpt;
  final String? lastMessageExcerpt;

  /// Whether the latest message has the Post root message id.
  final bool lastMessageIsRoot;
  final DateTime lastActivityAt;
  final DateTime? pinnedAt;
  final DateTime? mutedUntil;

  /// Muted with no expiry ([mutedUntil] is null then).
  final bool mutedForever;
  final int unreadCount;

  /// Visible discussion replies, excluding the opening message.
  final int replyCount;

  /// Admitted members except the viewer (MyPosts participantCount).
  final int participantCount;

  /// Admitted members who have not opened the Post yet.
  final int notOpenedCount;

  /// The viewer's forwards of this Post that were declined.
  final int myDeclinedForwardCount;

  /// Up to four peers for the row avatar stack (most recently active first).
  final List<PostParticipantPreview> previewParticipants;

  final bool isAuthor;

  /// Unpublished draft, open Post, or closed after budding a Request.
  final BeaconStatus status;

  /// Fixed publication deadline; activity does not extend it.
  final DateTime? expiresAt;

  bool get isDraft => status == BeaconStatus.draft;

  bool get isClosed => status == BeaconStatus.closed;

  bool isArchivedAt(DateTime now) =>
      isClosed ||
      BeaconPostLifetime.isExpired(
        kind: 1,
        status: status,
        expiresAt: expiresAt,
        now: now,
      );

  bool get isPinned => pinnedAt != null;

  /// Mute expiry is silent: past [mutedUntil] the Post is simply not muted.
  bool isMutedAt(DateTime now) =>
      mutedForever || (mutedUntil?.isAfter(now) ?? false);
}
