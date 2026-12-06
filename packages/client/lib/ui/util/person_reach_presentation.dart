import 'package:flutter/material.dart';
import 'package:tentura/domain/entity/person_visibility_state.dart';
import 'package:tentura/ui/l10n/l10n.dart';

extension PersonReachPresentation on PersonVisibilityState {
  IconData get reachIcon => this.isReachable ? Icons.link : Icons.link_off;

  String reachText(L10n l10n, {String? sharedRequestTitle}) => switch (this) {
    PersonVisibilityState.mutual => l10n.profileReachOpen,
    PersonVisibilityState.sharedContext =>
      sharedRequestTitle == null
          ? l10n.profileReachSharedContext
          : l10n.profileVisibilitySharedContext(sharedRequestTitle),
    PersonVisibilityState.viewerOnly => l10n.profileReachViewerOnly,
    PersonVisibilityState.subjectOnly => l10n.profileReachSubjectOnly,
    PersonVisibilityState.neither => l10n.profileReachNeither,
  };
}
