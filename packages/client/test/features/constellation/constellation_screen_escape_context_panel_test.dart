// Issue #1638: after closing a person context panel with ×, opening another
// inspection (e.g. a Request) and moving focus to the root scope, Escape must
// dismiss the open panel. Only [ConstellationScreen]'s late key handler covers
// that path; pumping [ConstellationBody] alone does not.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_post_preview_sheet.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/graph/ui/widget/graph_person_context_panel.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/constellation_store_fixture.dart';
import '../../support/people_tags_widget_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';

ConstellationField _smallField() => ConstellationField(
  loadedAt: DateTime.utc(2026, 9, 9),
  context: '',
  peers: const [ConstellationPerson(id: 'a', displayName: 'Ann')],
  edges: const [ConstellationTrustEdgeEntity(src: 'ego', dst: 'a', tier: 1)],
  posts: [
    ConstellationPost(
      id: 'post-a',
      authorId: 'a',
      rootExcerpt: 'Anyone free Saturday?',
      lastActivityAt: DateTime.utc(2026, 9, 9),
    ),
  ],
);

Future<ConstellationCubit> _loadCubit() async {
  final cubit = ConstellationCubit(
    case_: ConstellationStoreFixture(
      _SmallRepo(_smallField()),
      accountId: 'ego',
    ).store,
    viewer: const Profile(id: 'ego', displayName: 'Ego'),
  )..reduceMotionMediaOverrideForTest = true;
  await cubit.stream.firstWhere((state) => state.status is StateIsSuccess);
  return cubit;
}

final class _SmallRepo implements ConstellationRepositoryPort {
  _SmallRepo(this.field);
  final ConstellationField field;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async =>
      field;
}

Finder _node(String id) => find.byKey(TestIds.key(TestIds.graphNode(id)));

Future<void> _pressNode(WidgetTester tester, String id) async {
  final at = tester.getCenter(_node(id));
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: at);
  await mouse.down(at);
  await tester.pump();
  await mouse.up();
  await tester.pump();
  await mouse.removePointer();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _mountFieldScreen(
  WidgetTester tester,
  ConstellationCubit cubit,
  Size size,
) async {
  await pumpConstellationBody(
    tester,
    cubit,
    size: size,
    disableAnimations: true,
    wrapBody: (_) => BlocProvider(
      create: (_) => HomeTabReselectCubit(),
      child: const ConstellationScreen(),
    ),
  );
  expect(find.byType(ConstellationScreen), findsOneWidget);
}

Future<void> _focusRootScope(WidgetTester tester) async {
  FocusManager.instance.rootScope.requestScopeFocus();
  await tester.pump();
  expect(
    FocusManager.instance.primaryFocus,
    FocusManager.instance.rootScope,
    reason: 'Escape at root scope is what #1638 fixes',
  );
}

void main() {
  setUp(registerEmptyPeopleTags);

  testWidgets(
    'Escape dismisses inspection after × close and reopen (#1638)',
    (tester) async {
      final cubit = await _loadCubit();
      addTearDown(cubit.close);
      await _mountFieldScreen(tester, cubit, const Size(375, 667));
      expect(_node('a'), findsOneWidget);

      await _pressNode(tester, 'a');
      expect(cubit.state.selectedPersonId, 'a');
      expect(find.byType(GraphPersonContextPanel), findsOneWidget);

      await tester.tap(
        find.byKey(TestIds.key(TestIds.graphPersonContextClose)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(cubit.state.selectedPersonId, isNull);

      await _pressNode(tester, 'post-a');
      expect(cubit.state.selectedRequestId, 'post-a');
      expect(find.byType(ConstellationPostPreviewSheet), findsOneWidget);

      await _focusRootScope(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(cubit.state.selectedRequestId, isNull);
      expect(find.byType(ConstellationPostPreviewSheet), findsNothing);
    },
  );
}