import 'package:meta/meta.dart';

import 'forward_reach_record.dart';
import 'image_public_record.dart';
import 'mutual_score_record.dart';
import 'user_availability_record.dart';
import 'user_presence_record.dart';

/// Public user projection used by `mutualFriends` and nested `user` on
/// coordination rows (same shape as Hasura `UserModel` / `gqlTypeUserPublic`).
@immutable
class UserPublicRecord {
  const UserPublicRecord({
    required this.id,
    required this.displayName,
    required this.description,
    this.handle,
    this.myVote,
    this.isMutualFriend = false,
    this.subjectExplicitlyTrustsViewer = false,
    this.sharesActiveContext = false,
    this.mutualSince,
    this.forwardReach,
    this.unansweredRequestCount,
    this.image,
    this.scores = const [],
    this.userPresence,
    required this.userAvailability,
  });

  final String id;
  final String displayName;

  /// Nullable public handle for display / @mentions (mirrors `user.handle`).
  final String? handle;

  final String description;
  final int? myVote;

  /// Reciprocal positive `vote_user` with the viewing user (matches Hasura
  /// `user.is_mutual_friend`).
  final bool isMutualFriend;

  /// Subject has a positive `vote_user` edge toward the viewing user (matches
  /// Hasura `user.trusts_viewer`).
  final bool subjectExplicitlyTrustsViewer;

  /// Viewer and subject share an active request (co-participant bond, m0173).
  /// Only set by forward candidates; other producers leave it false.
  final bool sharesActiveContext;

  /// Later creation time of the two current trust edges, if both exist.
  /// Populated by forward candidates; unrelated user projections omit it.
  final DateTime? mutualSince;

  /// Why forward candidates suggest this person; null on other producers.
  final ForwardReachRecord? forwardReach;

  /// Only on the sender's forward candidates, and only from three Requests.
  final int? unansweredRequestCount;
  final ImagePublicRecord? image;
  final List<MutualScoreRecord> scores;
  final UserPresenceRecord? userPresence;

  /// Null means open / no visible availability relationship.
  final UserAvailabilityRecord? userAvailability;
}
