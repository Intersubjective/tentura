@Tags(['repo-files'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:get_it/get_it.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:tentura/features/friends/ui/screen/friends_screen.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/block/domain/entity/user_block.dart';
import 'package:tentura/features/block/ui/bloc/blocked_users_cubit.dart';
import 'package:tentura/features/block/ui/screen/blocked_users_screen.dart';
import 'package:tentura/features/block/ui/widget/blocked_user_tile.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../profile/profile_people_test_fixture.dart';
import '../../../../ui/effect/fake_ui_effect_port.dart';
import '../../../../support/fake_block_case.dart';
import '../../../../support/person_list_row_expectations.dart';
import '../../../../support/typography_expectations.dart';

Future<void> _pumpScreen(
  WidgetTester tester, {
  required BlockedUsersCubit cubit,
  required Size logicalSize,
  Locale locale = const Locale('en'),
  TextScaler textScaler = TextScaler.noScaling,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(size: logicalSize, textScaler: textScaler),
        child: TenturaResponsiveScope(
          child: Scaffold(
            body: BlocProvider<BlockedUsersCubit>.value(
              value: cubit,
              child: const BlockedUsersBody(),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

class _BlockActions extends FakeBlockCase {
  final promoteCalls = <String>[];

  @override
  Future<List<Profile>> fetchInherited({required String originId}) async => [
    const Profile(id: 'Uinherited', displayName: longRussianPersonName),
  ];

  @override
  Future<void> promote({required String objectId}) async {
    promoteCalls.add(objectId);
  }
}

void main() {
  setUpAll(initializeDateFormatting);
  testWidgets(
    'Profile navigation: Back from Blocked users shows People before Profile',
    (tester) async {
      await withNestedPeople(tester, (router) async {
        GetIt.I.registerFactory<BlockedUsersCubit>(
          () => BlockedUsersCubit(FakeBlockCase(), FakeUiEffectPort()),
        );
        await router.openBlockedUsers();
        await tester.pumpAndSettle();
        final blocked = find.byType(BlockedUsersScreen);
        expect(blocked, findsOneWidget);
        await tester.tap(find.byIcon(Icons.arrow_back).hitTestable());
        await tester.pumpAndSettle();
        expect(blocked, findsNothing);
        expect(find.byType(FriendsScreen), findsOneWidget);
        expect(router.activeHomeTabIndex, 4);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text(wireProfileName), findsOneWidget);
        expect(router.activeHomeTabIndex, 4);
      });
    },
  );
  testWidgets(
    'person list row expands inherited blocks and keeps all block actions',
    (
      tester,
    ) async {
      await tester.runAsync(loadBundledBodyFont);
      await tester.binding.setSurfaceSize(personRowPhone);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const locale = Locale('ru');
      final l10n = lookupL10n(locale);
      const directName = 'Екатерина Владимировна Смирнова';
      const originId = 'Uorigin';
      const inheritedId = 'Uinherited';
      const otherId = 'Uother';
      final actions = _BlockActions()
        ..fetchMyBlocksResult = [
          const BlockIntent(
            blocked: Profile(id: originId, displayName: directName),
            inheritedCount: 1,
            cascadePending: false,
          ),
          const BlockIntent(
            blocked: Profile(id: otherId, displayName: 'Иван'),
            cascadePending: false,
          ),
        ];
      final cubit = BlockedUsersCubit.test(
        case_: actions,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      await cubit.fetch();
      await _pumpScreen(
        tester,
        cubit: cubit,
        logicalSize: personRowPhone,
        locale: locale,
        textScaler: personRowTextScaler,
      );
      final origin = find.widgetWithText(BlockedUserTile, directName);
      final other = find.widgetWithText(BlockedUserTile, 'Иван');
      Finder inside(Finder parent, Finder child) =>
          find.descendant(of: parent, matching: child);
      Finder action(Finder row, String label) =>
          inside(row, find.widgetWithText(TenturaTextAction, label));

      final originAvatar = inside(origin, find.byType(TenturaAvatar));
      expect(
        tester.getTopLeft(originAvatar).dx - tester.getTopLeft(origin).dx,
        16,
      );
      expect(
        inside(origin, find.text(l10n.blockedHiddenViaInvites(1))),
        findsOneWidget,
      );
      expect(
        inside(other, find.text(l10n.blockedHiddenViaInvites(0))),
        findsNothing,
      );
      await tester.tap(action(other, l10n.unblockUserMenuItem));
      await tester.pumpAndSettle();
      expect(actions.unblockCalls, [otherId]);

      final inherited = personRowType('_InheritedBlockRow');
      final originTitle = inside(origin, find.text(directName));
      expect(inherited, findsNothing);
      await tester.tap(originTitle);
      await tester.pumpAndSettle();
      expect(inherited, findsOneWidget);
      expect(
        inside(inherited, find.text(longRussianPersonName)),
        findsOneWidget,
      );
      await tester.tap(originTitle);
      await tester.pumpAndSettle();
      expect(inherited, findsNothing);
      await tester.tap(originTitle);
      await tester.pumpAndSettle();

      final gutter = tester.element(inherited).tt.screenHPadding;
      final inheritedAvatar = inside(
        inherited,
        find.byType(TenturaAvatar),
      );
      final promote = action(inherited, l10n.blockPromoteToDirect);
      final unhide = action(inherited, l10n.blockUnhideOne);
      expect(
        tester.getTopLeft(inheritedAvatar).dx - tester.getTopLeft(inherited).dx,
        2 * gutter,
      );
      expect(
        tester.getTopRight(inherited).dx - tester.getTopRight(promote).dx,
        gutter,
      );
      expect(tester.takeException(), isNull);
      final directUsesSharedRow = sharedPersonRow(origin).evaluate().length;
      final inheritedUsesSharedRow = sharedPersonRow(
        inherited,
      ).evaluate().length;

      // Exercise the actions at a width that fits their full Russian labels.
      const actionsSurface = Size(640, 800);
      await tester.binding.setSurfaceSize(actionsSurface);
      await _pumpScreen(
        tester,
        cubit: cubit,
        logicalSize: actionsSurface,
        locale: locale,
        textScaler: personRowTextScaler,
      );
      await tester.tap(promote);
      await tester.pumpAndSettle();
      expect(actions.promoteCalls, [inheritedId]);
      await tester.tap(unhide);
      await tester.pumpAndSettle();
      final dialog = find.byType(TenturaConfirmDialog);
      expect(dialog, findsOneWidget);
      await tester.tap(inside(dialog, find.text(l10n.blockUnhideOne)));
      await tester.pumpAndSettle();
      expect(actions.unblockCalls, [otherId, originId]);
      expect(inherited, findsNothing);
      expect(
        [directUsesSharedRow, inheritedUsesSharedRow],
        [1, 1],
        reason: 'Each direct and inherited block uses the shared person row',
      );
    },
  );

  group('BlockedUsersScreen responsive layout (C6)', () {
    late BlockedUsersCubit cubit;

    setUp(() {
      final blocks = [
        BlockIntent(
          blocked: const Profile(id: 'blocked-1', displayName: 'Blocked One'),
          inheritedCount: 2,
          cascadePending: false,
        ),
        BlockIntent(
          blocked: const Profile(id: 'blocked-2', displayName: 'Blocked Two'),
          cascadePending: false,
        ),
      ];
      final case_ = FakeBlockCase()..fetchMyBlocksResult = blocks;
      cubit = BlockedUsersCubit.test(case_: case_, effects: FakeUiEffectPort())
        ..emit(
          BlockedUsersState(
            blocks: blocks,
            status: const StateIsSuccess(),
          ),
        );
    });

    tearDown(() async {
      await cubit.close();
    });

    testWidgets('narrow viewport uses full-width list', (tester) async {
      const logicalSize = Size(400, 800);
      tester.view.physicalSize = logicalSize;
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await _pumpScreen(tester, cubit: cubit, logicalSize: logicalSize);

      final listBox = tester.getRect(find.byType(ListView));
      expect(listBox.width, closeTo(logicalSize.width, 1));
    });

    testWidgets(
      'wide viewport constrains list to contentMaxWidth and centers it',
      (
        tester,
      ) async {
        const logicalSize = Size(1200, 800);
        tester.view.physicalSize = logicalSize;
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await _pumpScreen(tester, cubit: cubit, logicalSize: logicalSize);

        final constrained = tester.widget<ConstrainedBox>(
          find.descendant(
            of: find.byType(TenturaContentColumn),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is ConstrainedBox &&
                  widget.constraints.maxWidth == 720,
            ),
          ),
        );
        expect(constrained.constraints.maxWidth, 720);

        final listBox = tester.getRect(find.byType(ListView));
        expect(listBox.width, closeTo(720, 1));
        expect(listBox.left, closeTo((logicalSize.width - 720) / 2, 1));
      },
    );
  });
}
