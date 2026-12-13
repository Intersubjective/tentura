import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon/domain/exception.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_unavailable_body.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'beacon_detail_header_finders.dart';
import 'beacon_view_case_test_support.dart';
import 'beacon_view_screen_harness.dart';

void main() {
  for (final (reason, error, authorName) in [
    ('missing', const BeaconFetchException(), null),
    ('blocked', const BlockedRequestFetchException('Ann'), 'Ann'),
  ]) {
    testWidgets(
      'A $reason Request has no default identity or management actions',
      (tester) async {
        addTearDown(unregisterBeaconViewHarnessGetIt);
        final author = beaconViewHarnessAuthorState(beaconId: 'Blinked000001');
        final requestedIds = <String>[];
        final repo = TrackingBeaconRepository()
          ..fetchByIdHandler = (id) async {
            requestedIds.add(id);
            throw error;
          };
        addTearDown(repo.dispose);
        final cubit = BeaconViewCubit(
          id: author.beacon.id,
          myProfile: author.myProfile,
          beaconViewCase: buildTestBeaconViewCase(beaconRepo: repo),
          effects: FakeUiEffectPort(),
        );
        addTearDown(cubit.close);
        // An ordinary not-found is retried once before the unavailable screen.
        for (var i = 0; i < 20 && !cubit.state.beaconUnavailable; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(
          requestedIds,
          everyElement(author.beacon.id),
        );
        expect(requestedIds, isNotEmpty);
        expect(
          cubit.state.load,
          BeaconViewUnavailable(authorName: authorName),
          reason: '${cubit.state.loadError}',
        );
        await pumpBeaconViewHarness(
          tester,
          size: kBeaconViewHarnessCompact,
          beaconState: cubit.state,
          beaconViewCubit: cubit,
          threadsState: beaconViewHarnessThreadsState(),
        );

        final en = lookupL10n(const Locale('en'));
        final body = find.byType(BeaconUnavailableBody);
        expect(body, findsOneWidget);
        if (authorName != null) {
          expect(
            inside(body, find.text(en.beaconViewAuthorLine(authorName))),
            findsOneWidget,
          );
        }
        expect(requestDetailHeader, findsNothing);
        expect(find.byType(TenturaStatusPill), findsNothing);
        expect(
          find.text(en.beaconPhaseLookingForHelpers, findRichText: true),
          findsNothing,
        );
        final overflow = find.byKey(TestIds.key(TestIds.beaconOverflowMenu));
        if (overflow.evaluate().isNotEmpty) {
          await tester.tap(overflow);
          await tester.pumpAndSettle();
        }
        for (final action in [
          en.deleteBeacon,
          en.myWorkArchive,
          en.editBeacon,
          en.closeBeacon,
          en.beaconStatusSheetTitle,
        ]) {
          expect(find.text(action), findsNothing);
        }
        expect(
          inside(find.byType(TenturaTopBar), find.text(en.beaconViewTitle)),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final language in ['en', 'ru']) {
    testWidgets(
      'Unavailable Request shows localized copy, conditional author and recovery actions ($language)',
      (tester) async {
        await usePhoneSurface(tester);
        final locale = Locale(language);
        final l10n = lookupL10n(locale);
        var retries = 0;
        var backs = 0;

        Future<void> pump(String? author) async {
          await tester.pumpWidget(
            MaterialApp(
              locale: locale,
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              theme: TenturaTheme.light(),
              home: TenturaResponsiveScope(
                child: Scaffold(
                  body: BeaconUnavailableBody(
                    load: BeaconViewUnavailable(authorName: author),
                    onRetry: () => retries++,
                    onGoBack: () => backs++,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        await pump('Ann');
        final author = find.text(l10n.beaconViewAuthorLine('Ann'));
        expect(author, findsOneWidget);
        expect(find.byType(TenturaMetaText), findsOneWidget);
        await pump(null);
        expect(author, findsNothing);
        expect(find.byType(TenturaMetaText), findsNothing);

        final title = find.text(l10n.beaconHudBeaconUnavailable);
        final body = find.text(l10n.beaconViewUnavailableBody);
        expect(title, findsOneWidget);
        expect(body, findsOneWidget);
        final empty = find.byType(TenturaEmptyState);
        expect(empty, findsOneWidget);
        Finder inside(Finder matching) =>
            find.descendant(of: empty, matching: matching);

        expect(inside(title), findsOneWidget);
        expect(inside(body), findsOneWidget);
        final retry = inside(find.byKey(TenturaEmptyState.actionKey));
        expect(
          find.descendant(of: retry, matching: find.text(l10n.myWorkRetry)),
          findsOneWidget,
        );
        final back = inside(
          find.widgetWithText(TenturaTextAction, l10n.beaconViewErrorGoBack),
        );
        expect(back, findsOneWidget);
        await tester.tap(retry);
        expect(retries, 1);
        expect(backs, 0);
        await tester.tap(back);
        expect(retries, 1);
        expect(backs, 1);

        final glyph = inside(find.byIcon(Icons.error_outline));
        expect(glyph, findsOneWidget);
        expect(
          tester.widget<Icon>(glyph).color,
          tester.element(glyph).tt.danger,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
