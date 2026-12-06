import 'package:tentura/domain/entity/person_visibility_state.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/util/availability_presets.dart';

export 'package:tentura/domain/entity/person_visibility_state.dart'
    show PersonVisibilityState;

enum PersonPrimaryAction { none, trust, sendRequest }

/// Pure policy for person-profile primary and secondary actions (#100).
class PersonActionPolicy {
  PersonActionPolicy._({
    required this.viewerExplicitlyTrustsSubject,
    required this.subjectExplicitlyTrustsViewer,
    required this.viewerCanSeeSubject,
    required this.subjectCanSeeViewer,
    required this.visibilityState,
    required this.canDirectSendRequest,
    required this.primaryAction,
    required this.showSecondaryTrust,
    required this.showRequestOptions,
    required this.showSubjectCantSeeViewerReason,
  });

  factory PersonActionPolicy.from(
    Profile profile, {
    required bool isSelf,
    required bool isBlocked,
    DateTime? todayUtc,
  }) {
    final effectiveTodayUtc = todayUtc ?? availabilityTodayUtc();
    final base = _baseFrom(
      profile,
      isSelf: isSelf,
      isBlocked: isBlocked,
    );
    if (isSelf ||
        isBlocked ||
        !profile.availability.blocksNewRequestsOn(effectiveTodayUtc)) {
      return base;
    }
    return PersonActionPolicy._(
      viewerExplicitlyTrustsSubject: base.viewerExplicitlyTrustsSubject,
      subjectExplicitlyTrustsViewer: base.subjectExplicitlyTrustsViewer,
      viewerCanSeeSubject: base.viewerCanSeeSubject,
      subjectCanSeeViewer: base.subjectCanSeeViewer,
      visibilityState: base.visibilityState,
      canDirectSendRequest: false,
      primaryAction: base.primaryAction == PersonPrimaryAction.sendRequest
          ? PersonPrimaryAction.none
          : base.primaryAction,
      showSecondaryTrust: base.showSecondaryTrust,
      showRequestOptions: false,
      showSubjectCantSeeViewerReason: false,
    );
  }

  static PersonActionPolicy _baseFrom(
    Profile profile, {
    required bool isSelf,
    required bool isBlocked,
  }) {
    final viewerExplicitlyTrustsSubject = profile.viewerExplicitlyTrustsSubject;
    final subjectExplicitlyTrustsViewer = profile.subjectExplicitlyTrustsViewer;
    final viewerCanSeeSubject = profile.viewerCanSeeSubject;
    final subjectCanSeeViewer = profile.subjectCanSeeViewer;
    final visibilityState = personVisibilityStateOf(profile);

    if (isSelf || isBlocked) {
      return PersonActionPolicy._(
        viewerExplicitlyTrustsSubject: viewerExplicitlyTrustsSubject,
        subjectExplicitlyTrustsViewer: subjectExplicitlyTrustsViewer,
        viewerCanSeeSubject: viewerCanSeeSubject,
        subjectCanSeeViewer: subjectCanSeeViewer,
        visibilityState: visibilityState,
        canDirectSendRequest: false,
        primaryAction: PersonPrimaryAction.none,
        showSecondaryTrust: false,
        showRequestOptions: false,
        showSubjectCantSeeViewerReason: false,
      );
    }

    if (visibilityState.isReachable) {
      return PersonActionPolicy._(
        viewerExplicitlyTrustsSubject: viewerExplicitlyTrustsSubject,
        subjectExplicitlyTrustsViewer: subjectExplicitlyTrustsViewer,
        viewerCanSeeSubject: viewerCanSeeSubject,
        subjectCanSeeViewer: subjectCanSeeViewer,
        visibilityState: visibilityState,
        canDirectSendRequest: true,
        primaryAction: PersonPrimaryAction.sendRequest,
        showSecondaryTrust: !viewerExplicitlyTrustsSubject,
        showRequestOptions: false,
        showSubjectCantSeeViewerReason: false,
      );
    }

    if (!viewerExplicitlyTrustsSubject) {
      return PersonActionPolicy._(
        viewerExplicitlyTrustsSubject: viewerExplicitlyTrustsSubject,
        subjectExplicitlyTrustsViewer: subjectExplicitlyTrustsViewer,
        viewerCanSeeSubject: viewerCanSeeSubject,
        subjectCanSeeViewer: subjectCanSeeViewer,
        visibilityState: visibilityState,
        canDirectSendRequest: false,
        primaryAction: PersonPrimaryAction.trust,
        showSecondaryTrust: false,
        // The person-forward screen is fully disabled while the subject
        // cannot see the viewer, so offer no dead-end entry to it (#679).
        showRequestOptions: subjectCanSeeViewer,
        showSubjectCantSeeViewerReason: false,
      );
    }

    return PersonActionPolicy._(
      viewerExplicitlyTrustsSubject: viewerExplicitlyTrustsSubject,
      subjectExplicitlyTrustsViewer: subjectExplicitlyTrustsViewer,
      viewerCanSeeSubject: viewerCanSeeSubject,
      subjectCanSeeViewer: subjectCanSeeViewer,
      visibilityState: visibilityState,
      canDirectSendRequest: false,
      primaryAction: PersonPrimaryAction.none,
      showSecondaryTrust: false,
      showRequestOptions: subjectCanSeeViewer,
      showSubjectCantSeeViewerReason: !subjectCanSeeViewer,
    );
  }

  final bool viewerExplicitlyTrustsSubject;
  final bool subjectExplicitlyTrustsViewer;
  final bool viewerCanSeeSubject;
  final bool subjectCanSeeViewer;
  final PersonVisibilityState visibilityState;
  bool get isMutuallyVisible => visibilityState.isReachable;
  final bool canDirectSendRequest;
  final PersonPrimaryAction primaryAction;
  final bool showSecondaryTrust;
  final bool showRequestOptions;

  /// Explain why a trusted contact cannot be sent Requests: they do not see
  /// the viewer yet (#679).
  final bool showSubjectCantSeeViewerReason;
}
