import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile/ui/widget/profile_app_bar.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/profile_app_bar_title.dart';

void main() {
  testWidgets(
    'own profile top bar shows identity only when requested, without an avatar',
    (
      tester,
    ) async {
      for (final showTitle in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Builder(
              builder: (context) => Scaffold(
                appBar: buildProfileAppBar(
                  context,
                  showTitle: showTitle,
                  profile: const Profile(
                    id: 'U-self',
                    displayName: 'Alice',
                    handle: 'alice',
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final expectedIdentity = showTitle ? findsOneWidget : findsNothing;
        expect(find.text('Alice'), expectedIdentity);
        expect(find.text('@alice'), expectedIdentity);
        expect(find.byType(TenturaAvatar), findsNothing);
        expect(find.byIcon(Icons.edit_outlined), findsNothing);
        expect(find.byIcon(Icons.qr_code), findsOneWidget);
        expect(find.byIcon(Icons.more_vert), findsOneWidget);
      }
    },
  );

  for (final width in [320.0, 375.0]) {
    testWidgets('RU profile top bar, 2x at $width keeps both lines', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 667));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (_, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: 2,
            maxScaleFactor: 2,
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              appBar: buildProfileAppBar(
                context,
                showTitle: true,
                profile: const Profile(
                  id: 'U-self',
                  displayName: 'Александра Николаевна',
                  handle: 'alexandra',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final secondary = find.text('@alexandra');
      expect(tester.widget<Text>(secondary).style?.fontSize, 14);
      expect(
        tester.getBottomLeft(secondary).dy,
        lessThanOrEqualTo(tester.getBottomLeft(find.byType(TenturaTopBar)).dy),
      );
      expect(tester.takeException(), isNull);
    });
  }

  Future<void> pumpTitle(WidgetTester tester, Profile profile) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(body: ProfileAppBarTitle(profile: profile)),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows nickname then canonical secondary', (tester) async {
    await pumpTitle(
      tester,
      const Profile(
        id: 'U-peer',
        contactName: 'Mom',
        displayName: 'Alice',
        handle: 'alice',
      ),
    );

    expect(find.text('Mom'), findsOneWidget);
    final secondary = find.text('Alice · @alice');
    expect(tester.widget<Text>(secondary).style?.fontSize, 14);
  });

  testWidgets('empty shownName uses noName with handle secondary', (
    tester,
  ) async {
    await pumpTitle(
      tester,
      const Profile(id: 'U-peer', handle: 'alice'),
    );

    expect(find.text('No name'), findsOneWidget);
    expect(find.text('@alice'), findsOneWidget);
  });

  testWidgets('blocked profile still shows canonical secondary', (
    tester,
  ) async {
    await pumpTitle(
      tester,
      const Profile(
        id: 'U-blocked',
        displayName: 'Blocked Person',
        handle: 'blocked',
      ),
    );

    expect(find.text('Blocked Person'), findsOneWidget);
    expect(find.text('@blocked'), findsOneWidget);
  });
}
