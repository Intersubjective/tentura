import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_showcase_surface.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import 'beacon_detail_header_finders.dart';
import 'beacon_view_screen_harness.dart';

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  for (final showcase in [false, true]) {
    testWidgets(
      'Russian ${showcase ? 'showcase' : 'Overview'} fits at 375×667 with larger text',
      (tester) async {
        const locale = Locale('ru');
        const title = 'Помогите перенести коробки в библиотеку';
        const activeToday = 'активно сегодня';
        final author = beaconViewHarnessAuthorState();
        await pumpBeaconViewHarness(
          tester,
          size: kPhoneSurface,
          locale: locale,
          textScaler: const TextScaler.linear(1.3),
          beaconState: author.copyWith(
            beacon: author.beacon.copyWith(
              title: title,
              status: BeaconStatus.needsMoreHelp,
              updatedAt: DateTime.now(),
              accessLevel: showcase
                  ? BeaconAccessLevel.observer
                  : BeaconAccessLevel.author,
            ),
            myProfile: showcase
                ? const Profile(id: 'visitor', displayName: 'Вера')
                : author.myProfile,
            roomParticipants: showcase ? const [] : author.roomParticipants,
          ),
          threadsState: beaconViewHarnessThreadsState(),
        );

        expect(tester.takeException(), isNull);
        expect(
          find.byType(BeaconShowcaseSurface),
          showcase ? findsOneWidget : findsNothing,
        );
        final arbFreshness = lookupL10n(locale).beaconPhaseActiveToday;
        if (!showcase) {
          expect(arbFreshness, activeToday);
        }
        expect(requestDetailHeader, findsOneWidget);
        expect(inside(requestDetailHeader, find.text(title)), findsOneWidget);
        if (!showcase) {
          final freshness = inside(
            requestDetailHeader,
            find.text(arbFreshness),
          );
          expect(freshness, findsOneWidget);
          final text = tester.widget<Text>(freshness);
          expect(text.overflow, isNot(TextOverflow.ellipsis));
          expect(text.maxLines, isNot(1));
          final paragraph = tester.renderObject<RenderParagraph>(freshness);
          expect(paragraph.text.toPlainText(), equals(arbFreshness));
          expect(paragraph.didExceedMaxLines, isFalse);
        }
      },
    );
  }
}
