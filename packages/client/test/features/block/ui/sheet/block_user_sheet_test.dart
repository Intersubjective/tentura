import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import 'package:tentura/app/router/home_tab_branches.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/features/block/domain/entity/user_block.dart';
import 'package:tentura/features/block/domain/use_case/block_case.dart';
import 'package:tentura/features/block/ui/sheet/block_user_sheet.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../../../support/confirm_flow.dart';
import '../../../../support/notice_expectations.dart';
import '../../../../support/phone_surface.dart';
import '../../../../ui/effect/fake_ui_effect_port.dart';

void main() {
  for (final code in ['1201', '1202']) {
    testWidgets('375×667 RU: safety block can proceed after $code', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      const locale = Locale('ru');
      final copy = lookupL10n(locale);
      final fake = FakeBlockCase()..warningCode = code;
      await pumpBlockUserSheet(tester, fakeCase: fake, locale: locale);
      final block = find.byKey(const Key('block_confirm_button'));
      await tester.ensureVisible(block);
      await tester.tap(block);
      await tester.pumpAndSettle();
      expect(fake.consents, [false]);
      expect(
        find.text(
          code == '1201' ? copy.blockLastConnection : copy.soleSupportBody,
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(
          of: find.byType(TenturaConfirmDialog),
          matching: find.text(copy.blockConfirmButton),
        ),
      );
      await tester.pumpAndSettle();
      expect(fake.consents, [false, true]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a trust withdrawal is explained in a keyed shared notice', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    await pumpBlockUserSheet(
      tester,
      fakeCase: FakeBlockCase()
        ..previewResults = [const BlockPreview(willWithdrawEdge: true)],
    );

    final copy = lookupL10n(const Locale('en')).blockWithdrawNotice;
    final message = find.text(copy);
    final keyed = find.byKey(const ValueKey('block_withdraw_notice'));
    expect(message, findsOneWidget);
    expect(keyed, findsOneWidget);
    expectNoticeMessageSemantics(copy);
    final notice = expectWrappedNotice(
      tester,
      message: message,
      wrapper: null,
      tone: TenturaTone.info,
    );
    expect(
      find.descendant(of: notice, matching: keyed, matchRoot: true),
      findsOneWidget,
    );
  });

  testWidgets(
    'the keyed block action is wider and disables Cancel while busy',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      const locale = Locale('ru');
      final block = Completer<void>();
      await pumpBlockUserSheet(
        tester,
        fakeCase: FakeBlockCase()..pendingBlock = block.future,
        locale: locale,
      );
      final primary = find.byKey(const Key('block_confirm_button'));
      final material = MaterialLocalizations.of(tester.element(primary));
      final cancel = find.widgetWithText(
        TextButton,
        material.cancelButtonLabel,
      );
      final colors = captureDestructiveColors(
        tester,
        lookupL10n(locale).blockConfirmButton,
      );
      expect(colors.actual, colors.expected);
      expect(tester.getCenter(cancel).dy, tester.getCenter(primary).dy);
      expect(
        tester.getSize(primary).width,
        greaterThan(tester.getSize(cancel).width),
      );
      expect(tester.widget<TextButton>(cancel).onPressed, isNotNull);

      await tester.tap(primary);
      await tester.pump();
      expect(tester.widget<TextButton>(cancel).onPressed, isNull);
      expect(tester.widget<FilledButton>(primary).onPressed, isNull);
      expect(tester.takeException(), isNull);
      block.complete();
      await tester.pumpAndSettle();
    },
  );

  group('BlockUserSheetBody C3', () {
    testWidgets(
      'cascade switch off by default; on always sends mode 1 and re-fetches',
      (
        tester,
      ) async {
        final fakeCase = FakeBlockCase()
          ..previewResults = [
            const BlockPreview(),
            const BlockPreview(cascadeCandidateCount: 3),
          ];

        await pumpBlockUserSheet(tester, fakeCase: fakeCase);

        final l10n = lookupL10n(const Locale('en'));
        final switchFinder = find.byKey(const Key('block_cascade_switch'));
        expect(tester.widget<SwitchListTile>(switchFinder).value, isFalse);
        expect(fakeCase.previewCalls, [0]);

        await tester.tap(switchFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        expect(tester.widget<SwitchListTile>(switchFinder).value, isTrue);
        expect(fakeCase.previewCalls, [0, 1]);
        expect(
          find.text(l10n.blockPreviewCascade(3)),
          findsOneWidget,
        );
      },
    );
  });

  group('BlockUserSheetBody C4', () {
    testWidgets('withdrawal notice renders when willWithdrawEdge is true', (
      tester,
    ) async {
      final fakeCase = FakeBlockCase()
        ..previewResults = [
          const BlockPreview(willWithdrawEdge: true),
        ];

      await pumpBlockUserSheet(tester, fakeCase: fakeCase);

      final l10n = lookupL10n(const Locale('en'));
      final noticeFinder = find.text(l10n.blockWithdrawNotice);
      expect(noticeFinder, findsOneWidget);
      expect(find.byKey(const Key('block_withdraw_notice')), findsOneWidget);

      expect(
        find.ancestor(of: noticeFinder, matching: find.byType(InkWell)),
        findsNothing,
      );
      expect(
        find.ancestor(of: noticeFinder, matching: find.byType(SwitchListTile)),
        findsNothing,
      );
      expect(
        find.ancestor(of: noticeFinder, matching: find.byType(Checkbox)),
        findsNothing,
      );
    });

    testWidgets('withdrawal notice absent when willWithdrawEdge is false', (
      tester,
    ) async {
      final fakeCase = FakeBlockCase()
        ..previewResults = [
          const BlockPreview(willWithdrawEdge: false),
        ];

      await pumpBlockUserSheet(tester, fakeCase: fakeCase);

      final l10n = lookupL10n(const Locale('en'));
      expect(find.text(l10n.blockWithdrawNotice), findsNothing);
      expect(find.byKey(const Key('block_withdraw_notice')), findsNothing);
    });
  });

  group('BlockUserSheetBody C5', () {
    testWidgets('open-commitment warning renders when count > 0', (
      tester,
    ) async {
      final fakeCase = FakeBlockCase()
        ..previewResults = [
          const BlockPreview(openCommitmentCount: 2),
        ];

      await pumpBlockUserSheet(tester, fakeCase: fakeCase);

      final l10n = lookupL10n(const Locale('en'));
      expect(find.text(l10n.blockPreviewOpenCommitments), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_outlined), findsOneWidget);
      expect(
        find.byKey(const Key('block_open_commitment_warning')),
        findsOneWidget,
      );
    });

    testWidgets('open-commitment warning absent when count is 0', (
      tester,
    ) async {
      final fakeCase = FakeBlockCase()
        ..previewResults = [
          const BlockPreview(openCommitmentCount: 0),
        ];

      await pumpBlockUserSheet(tester, fakeCase: fakeCase);

      final l10n = lookupL10n(const Locale('en'));
      expect(find.text(l10n.blockPreviewOpenCommitments), findsNothing);
      expect(find.byIcon(Icons.warning_amber_outlined), findsNothing);
    });
  });

  group('BlockUserSheetBody P4', () {
    testWidgets(
      'cascade preview shows capped copy when cascadeCapped is true',
      (
        tester,
      ) async {
        final fakeCase = FakeBlockCase()
          ..previewResults = [
            const BlockPreview(),
            const BlockPreview(
              cascadeCandidateCount: 5000,
              cascadeCapped: true,
            ),
          ];

        await pumpBlockUserSheet(tester, fakeCase: fakeCase);

        final l10n = lookupL10n(const Locale('en'));
        final switchFinder = find.byKey(const Key('block_cascade_switch'));

        await tester.tap(switchFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        expect(
          find.text(l10n.blockPreviewCascadeCapped(5000)),
          findsOneWidget,
        );
        expect(find.text(l10n.blockPreviewCascade(5000)), findsNothing);
      },
    );

    testWidgets(
      'cascade preview shows uncapped copy when cascadeCapped is false',
      (
        tester,
      ) async {
        final fakeCase = FakeBlockCase()
          ..previewResults = [
            const BlockPreview(),
            const BlockPreview(cascadeCandidateCount: 3, cascadeCapped: false),
          ];

        await pumpBlockUserSheet(tester, fakeCase: fakeCase);

        final l10n = lookupL10n(const Locale('en'));
        final switchFinder = find.byKey(const Key('block_cascade_switch'));

        await tester.tap(switchFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        expect(find.text(l10n.blockPreviewCascade(3)), findsOneWidget);
        expect(find.text(l10n.blockPreviewCascadeCapped(3)), findsNothing);
      },
    );
  });

  group('BlockUserSheetBody P3.1', () {
    testWidgets(
      'successful block shows confirmation snackbar with manage action',
      (
        tester,
      ) async {
        final fakeCase = FakeBlockCase()
          ..previewResults = [const BlockPreview()];

        await pumpBlockUserSheet(tester, fakeCase: fakeCase);
        final l10n = lookupL10n(const Locale('en'));

        await tester.tap(find.byKey(const Key('block_confirm_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byType(SnackBar), findsOneWidget);
        expect(find.text(l10n.blockManageAction), findsOneWidget);
        expect(fakeCase.blockCalls, [0]);
      },
    );

    testWidgets('manage action emits NavigateBlockedUsers', (tester) async {
      final fakeCase = FakeBlockCase()..previewResults = [const BlockPreview()];
      final effects = FakeUiEffectPort();
      final screenCubit = ScreenCubit.local(effects);
      final getIt = GetIt.instance;
      if (getIt.isRegistered<ScreenCubit>()) {
        await getIt.unregister<ScreenCubit>();
      }
      getIt.registerSingleton<ScreenCubit>(screenCubit);
      addTearDown(() async {
        if (getIt.isRegistered<ScreenCubit>()) {
          await getIt.unregister<ScreenCubit>();
        }
        await screenCubit.close();
      });

      await pumpBlockUserSheet(tester, fakeCase: fakeCase);
      final l10n = lookupL10n(const Locale('en'));

      await tester.tap(find.byKey(const Key('block_confirm_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(SnackBar), findsOneWidget);
      await tester.tap(find.text(l10n.blockManageAction));
      await tester.pump();

      expect(effects.emitted.whereType<NavigateBlockedUsers>(), hasLength(1));
    });

    // #394 remainder: on the wide profile route (people list beside the
    // profile) the confirmation used to be painted twice and never left.
    testWidgets(
      'Profile navigation: two-pane profile shows one Person blocked bar that auto-dismisses',
      (
        tester,
      ) async {
        tester.view.physicalSize = const Size(1280, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        GetIt.I.registerSingleton<Logger>(Logger('block-two-pane'));
        addTearDown(GetIt.I.reset);
        final fakeCase = FakeBlockCase()
          ..previewResults = [const BlockPreview()];
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            scaffoldMessengerKey: snackbarKey,
            home: TenturaResponsiveScope(
              child: HomeRailFrame(
                selectedTab: HomeTab.me,
                child: TenturaListDetailLayout(
                  list: const Scaffold(body: Text('people list')),
                  detail: Scaffold(
                    body: Builder(
                      builder: (context) => ElevatedButton(
                        onPressed: () => showBlockUserSheet(
                          context,
                          const Profile(id: 'user-blocked', displayName: 'Bob'),
                          blockCase: fakeCase,
                        ),
                        child: const Text('block'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final l10n = lookupL10n(const Locale('en'));
        expect(find.byKey(TenturaListDetailLayout.listPaneKey), findsOneWidget);

        await tester.tap(find.text('block'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('block_confirm_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 750));

        expect(
          tester
              .widget<NavigationRail>(find.byType(NavigationRail))
              .selectedIndex,
          4,
        );
        expect(fakeCase.blockCalls, [0]);
        expect(find.byType(SnackBar), findsOneWidget);
        expect(
          find.text(l10n.blockConfirmedMessage, findRichText: true),
          findsOneWidget,
        );

        await tester.pump(const Duration(seconds: kSnackBarDuration));
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing);
        expect(
          find.text(l10n.blockConfirmedMessage, findRichText: true),
          findsNothing,
        );
      },
    );
  });
}

Future<void> pumpBlockUserSheet(
  WidgetTester tester, {
  required FakeBlockCase fakeCase,
  Locale locale = const Locale('en'),
  Profile profile = const Profile(
    id: 'user-blocked',
    displayName: 'Bob Blocked',
  ),
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: Navigator(
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => BlockUserSheetBody(
                profile: profile,
                blockCase: fakeCase,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class FakeBlockCase implements BlockCase {
  List<BlockPreview> previewResults = [const BlockPreview()];
  final List<int> previewCalls = [];
  final List<int> blockCalls = [];
  Future<void>? pendingBlock;
  String? warningCode;
  final consents = <bool>[];

  @override
  Future<void> block({
    bool confirmTrustLoss = false,
    required String objectId,
    required int cascadeMode,
  }) async {
    blockCalls.add(cascadeMode);
    consents.add(confirmTrustLoss);
    if (!confirmTrustLoss && warningCode != null) {
      throw RemoteApiException('trust warning', code: warningCode);
    }
    await pendingBlock;
  }

  @override
  Future<BlockPreview> preview({
    required String objectId,
    required int cascadeMode,
  }) async {
    previewCalls.add(cascadeMode);
    final index = previewCalls.length - 1;
    if (index < previewResults.length) {
      return previewResults[index];
    }
    return previewResults.last;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
