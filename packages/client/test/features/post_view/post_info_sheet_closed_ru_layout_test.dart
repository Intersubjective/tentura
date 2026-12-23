import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/post_view/ui/widget/post_info_sheet.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../support/phone_surface.dart';
import 'support/post_details_harness.dart';
import 'support/post_screen_harness.dart';

void main() {
  testWidgets(
    'RU 375×667 closed post About sheet fits within the phone width',
    (tester) async {
      await usePhoneSurface(tester);
      await showFixturePostDetails(
        tester,
        surface: kPhoneSurface,
        locale: const Locale('ru'),
        beacon: fixturePost(viewerCanForward: false).copyWith(
          status: BeaconStatus.closed,
          expiresAt: postFixtureCreatedAt.subtract(const Duration(days: 1)),
        ),
        viewer: postFixtureReader,
      );

      expect(find.byType(PostInfoSheet), findsOneWidget);

      RenderBox? widest;
      var maxRight = 0.0;
      for (final element
          in find
              .descendant(
                of: find.byType(PostInfoSheet),
                matching: find.byType(RenderObjectWidget),
              )
              .evaluate()) {
        final box = element.renderObject;
        if (box is! RenderBox || !box.hasSize) continue;
        final right = box.localToGlobal(Offset.zero).dx + box.size.width;
        if (right > maxRight) {
          maxRight = right;
          widest = box;
        }
      }
      expect(
        maxRight,
        lessThanOrEqualTo(kPhoneSurface.width + 0.5),
        reason: 'widest box $widest',
      );
      expect(find.textContaining('…'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
