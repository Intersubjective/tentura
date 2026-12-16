import 'dart:ui' show CheckedState, SemanticsAction, Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/features/closure/domain/entity/closure_member.dart';
import 'package:tentura/features/closure/domain/entity/closure_role.dart';
import 'package:tentura/features/closure/ui/bloc/closure_author_cubit.dart';
import 'package:tentura/features/closure/ui/screen/closure_review_page.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../support/people_tags_widget_harness.dart';

const closureRequestId = 'Bclosure00001';

Future<void> pumpClosureTransparencyPage(
  WidgetTester tester,
  ClosureAuthorCubit cubit, {
  Locale locale = const Locale('en'),
  NavigatorObserver? observer,
}) async {
  await tester.pumpPeopleTagsWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: L10n.supportedLocales,
      localizationsDelegates: L10n.localizationsDelegates,
      navigatorObservers: [?observer],
      theme: TenturaTheme.light(),
      home: ClosureReviewPage(
        beaconId: closureRequestId,
        role: ClosureRole.author,
        viewerId: 'Uauthor000001',
        author: const ClosureMember(id: 'Uauthor000001', displayName: 'Alex'),
        authorCubit: cubit,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Check the exposed selection state without tying the test to radio, segment,
/// or other specific controls.
void expectClosureOptionSelected(
  WidgetTester tester,
  Finder option, {
  required bool selected,
}) {
  expect(option, findsOneWidget);
  final semantics = tester.getSemantics(option).getSemanticsData();
  final flags = semantics.flagsCollection;
  expect(semantics.hasAction(SemanticsAction.tap), isTrue);
  // Some controls, such as TenturaListRow, omit the selection flag on
  // unselected rows. The paired positive assertion still requires the
  // chosen row to expose its selected state.

  expect(
    flags.isChecked == CheckedState.isTrue ||
        flags.isSelected == Tristate.isTrue,
    selected,
  );
}
