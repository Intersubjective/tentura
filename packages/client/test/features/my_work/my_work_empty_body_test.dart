import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_filter.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_empty_body.dart';
import 'package:tentura/ui/l10n/l10n.dart';

void main() {
  testWidgets('inbox primary CTA when needs-me count positive', (
    tester,
  ) async {
    var inboxTapped = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: MyWorkEmptyBody(
            filter: MyWorkFilter.active,
            inboxNeedsMeCount: 2,
            inboxLoadComplete: true,
            onCreateBeacon: () {},
            onOpenInbox: () => inboxTapped = true,
            onBrowsePosts: () {},
            onOpenConstellation: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('View Activity (2)'), findsOneWidget);
    expect(find.text('Create request'), findsOneWidget);

    await tester.tap(find.text('View Activity (2)'));
    expect(inboxTapped, isTrue);
  });

  testWidgets('active empty shows onboarding CTAs', (tester) async {
    var createTapped = false;
    var postsTapped = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: MyWorkEmptyBody(
            filter: MyWorkFilter.active,
            onCreateBeacon: () => createTapped = true,
            onOpenInbox: () {},
            onBrowsePosts: () => postsTapped = true,
            onOpenConstellation: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Create request'), findsOneWidget);
    expect(find.text('Browse Posts'), findsOneWidget);

    await tester.tap(find.text('Create request'));
    await tester.tap(find.text('Browse Posts'));
    expect(createTapped, isTrue);
    expect(postsTapped, isTrue);
  });

  testWidgets('an empty All filter has one next step and no filter shortcuts', (
    tester,
  ) async {
    var fieldTapped = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: MyWorkEmptyBody(
            filter: MyWorkFilter.all,
            onCreateBeacon: () {},
            onOpenInbox: () {},
            onBrowsePosts: () {},
            onOpenConstellation: () => fieldTapped = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.bySubtype<FilledButton>(), findsOneWidget);
    expect(find.bySubtype<TextButton>(), findsNothing);
    await tester.tap(find.text('Go to Field'));
    expect(fieldTapped, isTrue);
  });
}
