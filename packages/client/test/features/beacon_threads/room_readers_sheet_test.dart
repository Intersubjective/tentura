import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_readers_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/relative_time.dart';

import '../../support/person_list_row_expectations.dart';
import '../../support/typography_expectations.dart';

void main() {
  setUpAll(loadBundledBodyFont);

  testWidgets(
    'person list row fits a scaled compact reader sheet without a tap target',
    (
      tester,
    ) async {
      await usePersonRowPhone(tester);
      const locale = Locale('ru');
      final l10n = lookupL10n(locale);
      final now = DateTime.now();
      final readAt = now.subtract(const Duration(minutes: 5, seconds: 15));
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          locale: locale,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: personRowTextScaler),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => unawaited(
                  showRoomReadersSheet(
                    context,
                    readers: [
                      RoomReaderEntry(
                        profile: const Profile(
                          id: 'Ureader',
                          displayName: longRussianPersonName,
                        ),
                        readAt: readAt,
                      ),
                    ],
                  ),
                ),
                child: Text(l10n.beaconRoomReadByTitle),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text(l10n.beaconRoomReadByTitle));
      await tester.pumpAndSettle();

      final title = find.text(longRussianPersonName);
      final row = find.ancestor(
        of: title,
        matching: personRowType('_ReaderRow'),
      );
      expect(row, findsOneWidget);
      final avatar = find.descendant(
        of: row,
        matching: find.byType(TenturaAvatar),
      );
      final tt = tester.element(title).tt;
      expect(
        tester.getTopLeft(avatar).dx - tester.getTopLeft(row).dx,
        tt.screenHPadding,
      );
      expect(
        tester.getTopLeft(title).dx - tester.getTopRight(avatar).dx,
        tt.avatarTextGap,
      );
      expect(tester.widget<Text>(title).maxLines, 2);
      final relative = compactRelativeTimeAgo(
        when: readAt,
        now: now,
        l10n: l10n,
      );
      expect(
        find.text(l10n.beaconRoomReadAtRelative(relative)),
        findsOneWidget,
      );
      expect(
        tester.getSize(row).height,
        greaterThanOrEqualTo(kMinInteractiveDimension),
      );
      expect(
        find.descendant(of: row, matching: find.byType(InkWell)),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      expect(sharedPersonRow(row), findsExactly(1));
    },
  );
}
