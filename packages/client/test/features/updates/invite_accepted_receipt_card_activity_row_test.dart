import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/updates/domain/use_case/invite_accepted_setup_case.dart';
import 'package:tentura/features/updates/ui/widget/invite_accepted_receipt_card.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/activity_stream_row_fixtures.dart';

final class _Setup extends Fake implements InviteAcceptedSetupPort {
  final requestedSubjects = <String>[];
  final profile = Completer<Profile>();

  @override
  Future<Profile> fetchProfile(String subjectId) {
    requestedSubjects.add(subjectId);
    return profile.future;
  }
}

Future<void> _pumpCard(WidgetTester tester, _Setup setup, Locale locale) =>
    tester.pumpWidget(
      MaterialApp(
        locale: locale,
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: InviteAcceptedReceiptCard(
              receipt: activityInviteReceipt(DateTime.now()),
              setupCase: setup,
              activityRow: true,
              onDismiss: () {},
              onTap: () {},
              onMarkSeen: () async {},
              onMarkUnseen: () {},
            ),
          ),
        ),
      ),
    );

void main() {
  for (final (language, generic, named) in const [
    ('en', 'Invitation accepted', 'Lena Smit accepted your invite'),
    ('ru', 'Приглашение принято', 'Lena Smit принял(а) приглашение'),
  ]) {
    testWidgets(
      'an invite receipt uses generic copy without a usable profile and names a loaded joiner ($language)',
      (
        tester,
      ) async {
        final locale = Locale(language);
        final unavailable = _Setup();
        await _pumpCard(tester, unavailable, locale);
        expect(unavailable.requestedSubjects, [activityJoiner.id]);
        expect(find.text(generic), findsOneWidget);
        unavailable.profile.completeError(StateError('Profile unavailable'));
        await tester.pumpAndSettle();
        expect(find.text(generic), findsOneWidget);
        expect(find.text(named), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        // fetchProfile returns a non-nullable Profile. A successful lookup
        // without any display name, private name or handle is the distinct
        // case where there is still no name to render.
        final unnamed = _Setup();
        await _pumpCard(tester, unnamed, locale);
        expect(unnamed.requestedSubjects, [activityJoiner.id]);
        unnamed.profile.complete(Profile(id: activityJoiner.id));
        await tester.pumpAndSettle();
        expect(find.text(generic), findsOneWidget);
        expect(find.text(named), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        final available = _Setup();
        await _pumpCard(tester, available, locale);
        expect(available.requestedSubjects, [activityJoiner.id]);
        expect(find.text(generic), findsOneWidget);
        available.profile.complete(activityJoiner);
        await tester.pumpAndSettle();

        final headline = find.text(named);
        expect(headline, findsOneWidget);
        expect(find.text(generic), findsNothing);
        final meta = activityConnectedText(language);
        expect(meta, findsOneWidget);
        expect(
          tester.getTopLeft(meta).dy,
          greaterThan(tester.getTopLeft(headline).dy),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
