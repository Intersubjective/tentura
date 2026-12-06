import 'profile.dart';

enum PersonVisibilityState {
  neither,
  viewerOnly,
  subjectOnly,
  mutual,
  sharedContext;

  bool get isReachable => this == mutual || this == sharedContext;
}

PersonVisibilityState personVisibilityStateOf(Profile profile) => switch ((
  profile.viewerCanSeeSubject,
  profile.subjectCanSeeViewer,
  profile.sharesActiveContext,
)) {
  (true, true, _) => PersonVisibilityState.mutual,
  (_, _, true) => PersonVisibilityState.sharedContext,
  (true, false, false) => PersonVisibilityState.viewerOnly,
  (false, true, false) => PersonVisibilityState.subjectOnly,
  (false, false, false) => PersonVisibilityState.neither,
};

bool isReachable(Profile profile) =>
    personVisibilityStateOf(profile).isReachable;
