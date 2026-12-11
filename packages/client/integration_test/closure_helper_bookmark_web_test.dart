import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/closure/data/gql/_g/beacon_close.req.gql.dart';
import 'package:tentura/features/closure/data/gql/_g/closure_state.req.gql.dart';
import 'package:tentura/features/closure/domain/entity/closure_member.dart';
import 'package:tentura/features/closure/domain/use_case/closure_case.dart';
import 'package:tentura/features/closure/ui/screen/closure_helper_screen.dart';
import 'package:tentura/features/closure/ui/screen/closure_review_page.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:web/web.dart' as web;

import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Chrome announces the helper bookmark before and after a mark', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      await launchApp(app.main);
      final fixture = await bootstrapClosureFixture(
        runId: uniqueRunId('closure-bookmark'),
      );
      final helper = fixture.helperEmails.first;
      await postGraphQlAsUser(
        email: fixture.authorEmail,
        restoreEmail: helper,
        request: GBeaconCloseReq((b) => b.vars.beaconId = fixture.beaconId),
      );
      await loginAs(tester, helper);
      final closure = await GetIt.I<ClosureCase>().fetchState(fixture.beaconId);
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          locale: const Locale('ru'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: ClosureReviewPage(
            beaconId: fixture.beaconId,
            role: closure.role,
            viewerId: fixture.helperUserIds.first,
            author: ClosureMember(
              id: fixture.authorUserId,
              displayName: fixture.authorName,
            ),
          ),
        ),
      );

      final view = find.byType(ClosureHelperView);
      await pumpUntilVisible(tester, view);
      final label = L10n.of(
        tester.element(view),
      )!.closureAuthorBookmarkLabel(fixture.authorName);
      final row = find.byKey(
        ValueKey('closure.helper.person.${fixture.authorUserId}'),
      );
      Finder icon({required bool on}) => find.descendant(
        of: row,
        matching: find.byIcon(on ? Icons.bookmark : Icons.bookmark_border),
      );

      Future<void> expectBookmark({required bool on}) async {
        final bookmark = icon(on: on);
        await pumpUntilVisible(tester, bookmark);
        expect(bookmark, findsOneWidget);
        final node = tester.getSemantics(bookmark);
        final nodeId = 'flt-semantic-node-${node.id}';
        final element = web.document.getElementById(nodeId);
        expect(element, isNotNull, reason: 'Chrome should expose $nodeId');
        expect(element?.getAttribute('role'), 'switch');
        expect(element?.getAttribute('aria-checked'), '$on');
        expect(element?.getAttribute('aria-label'), label);
      }

      await expectBookmark(on: false);
      for (final on in [true, false]) {
        await tapAndSettle(tester, icon(on: !on));
        await expectBookmark(on: on);
        final response = await postGraphQlAsUser(
          email: helper,
          restoreEmail: helper,
          request: GClosureStateReq((b) => b.vars.beaconId = fixture.beaconId),
        );
        expect(
          response['data'],
          containsPair(
            'closureState',
            containsPair('myMarks', [if (on) fixture.authorUserId]),
          ),
        );
      }
    } finally {
      semantics.dispose();
    }
  });
}
