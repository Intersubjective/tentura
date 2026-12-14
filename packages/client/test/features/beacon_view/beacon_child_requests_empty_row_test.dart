import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_capabilities.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_summary.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_state.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_child_requests_section.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/fake_app_navigator.dart';
import '../../support/request_card_localized_copy.dart';
import 'beacon_view_screen_harness.dart';

class _LoadedHierarchy extends Cubit<BeaconHierarchyState>
    implements BeaconHierarchyCubit {
  _LoadedHierarchy(super.initialState);

  void allowCreate() => emit(
    state.copyWith(
      capabilities: const BeaconHierarchyCapabilities(
        canListChildren: true,
        canCreateChild: true,
      ),
    ),
  );

  void clearActiveChildren() => emit(
    state.copyWith(active: const BeaconHierarchyGroupSlice()),
  );

  void setActiveChild() => emit(
    state.copyWith(
      active: BeaconHierarchyGroupSlice(
        items: [
          BeaconHierarchySummary(
            beaconId: 'child-station-a',
            title: 'Collect gloves',
            status: BeaconStatus.open,
            publishedAt: DateTime.utc(2026, 9),
            isTombstone: false,
          ),
        ],
      ),
    ),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  tearDown(() => GetIt.I.reset());

  for (final language in ['en', 'ru']) {
    testWidgets(
      'empty Child requests stays hidden without Create permission and otherwise offers one localized Create row in $language',
      (tester) async {
        final locale = Locale(language);
        final l10n = lookupL10n(locale);
        final navigator = registerFakeAppNavigator();
        final state = beaconViewHarnessAuthorState();
        final hierarchy = _LoadedHierarchy(
          const BeaconHierarchyState(
            capabilities: BeaconHierarchyCapabilities(
              canListChildren: true,
              canCreateChild: false,
            ),
          ),
        );
        addTearDown(hierarchy.close);
        Future<void> pump() => tester.pumpWidget(
          MaterialApp(
            theme: TenturaTheme.light(),
            locale: locale,
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: TenturaResponsiveScope(
              child: Scaffold(
                body: BlocProvider<BeaconHierarchyCubit>.value(
                  value: hierarchy,
                  child: BeaconChildRequestsSection(beaconState: state),
                ),
              ),
            ),
          ),
        );
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await pump();
        await tester.pumpAndSettle();

        final title = find.text(l10n.beaconChildRequestsTitle);
        final action = find.byKey(TestIds.key(TestIds.childRequestCreate));
        final section = find.byType(BeaconChildRequestsSection);
        expect(section, findsOneWidget);
        expect(tester.getSize(section).height, 0);
        expect(title, findsNothing);
        expect(action, findsNothing);

        hierarchy.allowCreate();
        hierarchy.setActiveChild();
        await tester.pumpAndSettle();
        expect(find.text(l10n.beaconChildRequestsActiveTitle), findsOneWidget);
        expect(find.text('Collect gloves'), findsOneWidget);
        hierarchy.clearActiveChildren();
        await tester.pumpAndSettle();
        expect(action, findsOneWidget);
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(navigator.intents, [
          NavIntent('createBeacon', {'parentBeaconId': state.beacon.id}),
        ]);
        final create = find.text(
          RequestCardCopy.requestChildRequestsCreate.text(locale),
        );
        final empty = find.textContaining(
          RequestCardCopy.requestChildRequestsNone.text(locale),
        );
        expect(create, findsOneWidget);
        expect(empty, findsOneWidget);
        // Whether split into labels or combined, the empty message and Create
        // belong to the same horizontal row, not a second explanatory block.
        final titleOrCombined = title.evaluate().isNotEmpty ? title : empty;
        expect(
          tester.widget<Text>(titleOrCombined).data,
          contains(l10n.beaconChildRequestsTitle),
        );
        final rowY = tester.getCenter(action).dy;
        expect(tester.getRect(empty).inflate(4).top, lessThan(rowY));
        expect(tester.getRect(empty).inflate(4).bottom, greaterThan(rowY));
        expect(
          tester.getRect(action).left,
          greaterThan(tester.getRect(empty).left),
        );
        hierarchy.setActiveChild();
        await tester.pumpAndSettle();
        expect(find.text('Collect gloves'), findsOneWidget);
        expect(empty, findsNothing);
      },
    );
  }
}
