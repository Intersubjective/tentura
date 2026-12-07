import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'posts_tab_wire_test_support.dart';

/// Only the desk's data loading is held pending. The real MyWorkScreen
/// builds its controls and handles menu selections and sort presses.
class _DeskCubit extends Cubit<MyWorkState> implements MyWorkCubit {
  _DeskCubit() : super(const MyWorkState());

  @override
  void setFilter(MyWorkFilter filter) => emit(state.copyWith(filter: filter));

  @override
  void setSort(MyWorkSort sort) => emit(state.copyWith(sort: sort));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Finder _filterControl() => find.byWidgetPredicate(
  (w) => w is TenturaTopBarControl && w.icon == Icons.filter_list,
);

Finder _sortControl() => find.byWidgetPredicate(
  (w) => w is TenturaTopBarControl && w.icon != Icons.filter_list,
);

void _expectControlLabel(WidgetTester tester, Finder control, String label) {
  final widget = tester.widget<TenturaTopBarControl>(control);
  expect(widget.label, label);
  expect(
    widget.collapsed
        ? find.descendant(
            of: control,
            matching: find.byTooltip('${widget.tooltip}: $label'),
          )
        : find.descendant(of: control, matching: find.text(label)),
    findsOneWidget,
  );
}

void _expectSharedToolbarFilter(String pageTitle) {
  final bar = find.byType(TenturaTopBar);
  expect(
    find.descendant(of: bar, matching: find.text(pageTitle)),
    findsNothing,
  );
  final shared = find.descendant(
    of: bar,
    matching: find.byType(TenturaTitleFilterControls),
  );
  expect(shared, findsOneWidget);
  expect(
    find.descendant(of: shared, matching: _filterControl()),
    findsOneWidget,
  );
}

void main() {
  final l10n = lookupL10n(const Locale('ru'));
  final menuLabels = [
    l10n.myWorkFilterActive,
    l10n.myWorkFilterAuthored,
    l10n.myWorkFilterHelpOffered,
    l10n.myWorkFilterDrafts,
    l10n.myWorkFilterAll,
    l10n.myWorkFilterArchived,
  ];
  final chipLabels = [
    l10n.myWorkFilterActive,
    l10n.myWorkFilterAuthored,
    l10n.myWorkFilterHelpOfferedChip,
    l10n.myWorkFilterDrafts,
    l10n.myWorkFilterAll,
    l10n.myWorkFilterArchived,
  ];

  for (final viewport in postsTabViewports) {
    testWidgets(
      'Requests and Posts share toolbar controls at rest (${viewport.name})',
      (tester) async {
        tester.view.physicalSize = viewport.size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final desk = _DeskCubit();
        final reselect = HomeTabReselectCubit();
        try {
          await tester.pumpWidget(
            MaterialApp(
              locale: const Locale('ru'),
              theme: TenturaTheme.light(),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: TenturaResponsiveScope(
                child: MultiBlocProvider(
                  providers: [
                    BlocProvider<MyWorkCubit>.value(value: desk),
                    BlocProvider<HomeTabReselectCubit>.value(value: reselect),
                    BlocProvider<ScreenCubit>(
                      create: (_) => ScreenCubit.local(),
                    ),
                  ],
                  child: const MyWorkScreen(),
                ),
              ),
            ),
          );
          await tester.pump();
          _expectSharedToolbarFilter(l10n.myWork);
          expect(_filterControl().hitTestable(), findsOneWidget);
          expect(_sortControl().hitTestable(), findsOneWidget);
          _expectControlLabel(
            tester,
            _filterControl(),
            l10n.myWorkFilterActive,
          );
          _expectControlLabel(tester, _sortControl(), l10n.myWorkSortRecent);
          for (var i = 0; i < menuLabels.length; i++) {
            await tester.tap(_filterControl());
            await tester.pumpAndSettle(const Duration(milliseconds: 50));
            expect(
              openMenuLabels(tester),
              menuLabels,
              reason: 'My Work keeps all six options, in order, without counts',
            );
            await tester.tap(
              find.descendant(
                of: openMenuItems,
                matching: find.text(menuLabels[i]),
              ),
            );
            await tester.pumpAndSettle(const Duration(milliseconds: 50));
            _expectControlLabel(tester, _filterControl(), chipLabels[i]);
          }
          for (final label in [
            l10n.myWorkSortOldest,
            l10n.myWorkSortAlphabetical,
            l10n.myWorkSortRecent,
          ]) {
            // The production sort button debounces taps on wall-clock time.
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 240)),
            );
            await tester.tap(_sortControl());
            await tester.pump();
            _expectControlLabel(tester, _sortControl(), label);
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await withPostsTab(
            tester,
            size: viewport.size,
            wire: PostsTabWire([]),
            body: (h) async {
              _expectSharedToolbarFilter(l10n.activityTabConversations);
              expect(_filterControl().hitTestable(), findsOneWidget);
              await pickPostsFilter(
                tester,
                current: 'Активные',
                next: 'Черновики',
              );
              _expectControlLabel(tester, _filterControl(), 'Черновики');
            },
          );
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await desk.close();
          await reselect.close();
        }
      },
    );
  }
}
