import 'profile.dart';

/// Keeps trust-derived profile fields aligned with a viewer trust write when the
/// public profile fetch still carries a stale MeritRank projection.
Profile reconcileAfterViewerTrustWrite({
  required Profile before,
  required Profile fetched,
  required int myVote,
}) {
  var profile = fetched.myVote == myVote
      ? fetched
      : fetched.copyWith(myVote: myVote);
  profile = profile.copyWith(
    isMutualFriend: myVote > 0 && profile.subjectExplicitlyTrustsViewer,
  );
  if (myVote == 0 &&
      before.viewerExplicitlyTrustsSubject &&
      profile.score > 0) {
    profile = profile.copyWith(score: 0);
  }
  return profile;
}

/// Unblocking restores an earlier vouch; the first fetch can still show no
/// outgoing trust until the relationship projection catches up.
Profile reconcileAfterUnblock({
  required Profile? beforeBlock,
  required Profile fetched,
}) {
  if (beforeBlock == null || !beforeBlock.viewerExplicitlyTrustsSubject) {
    return fetched;
  }
  if (fetched.myVote > 0) return fetched;
  return fetched.copyWith(
    myVote: 1,
    isMutualFriend: fetched.subjectExplicitlyTrustsViewer,
  );
}
