import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/components/tentura_avatar.dart';
import 'package:tentura/domain/entity/profile.dart';

const mutuallyTrustedRatedProfile = Profile(
  id: 'Umutual000001',
  displayName: 'Алиса',
  score: 80,
  rScore: 70,
  myVote: 1,
  subjectExplicitlyTrustsViewer: true,
  isMutualFriend: true,
);

Finder avatarFor(String profileId) => find.byWidgetPredicate(
  (widget) => widget is TenturaAvatar && widget.profile.id == profileId,
  description: 'avatar of $profileId',
);

Set<String> avatarRatingPaints(WidgetTester tester, Finder avatars) {
  expect(avatars, findsWidgets);
  final customPaints = tester.widgetList<CustomPaint>(
    find.descendant(of: avatars, matching: find.byType(CustomPaint)),
  );
  return {
    for (final paint in customPaints)
      for (final painter in [paint.painter, paint.foregroundPainter])
        if (painter != null &&
            const {
              '_AvatarBadgePainter',
              '_RatingArcsPainter',
            }.contains(painter.runtimeType.toString()))
          painter.runtimeType.toString(),
  };
}
