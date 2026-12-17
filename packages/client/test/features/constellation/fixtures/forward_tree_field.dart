import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/constellation/ui/util/constellation_forward_tree_request.dart';
import 'package:tentura/features/constellation/ui/util/constellation_presentation_frame.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/forward_graph.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../support/constellation_store_fixture.dart';
import '../../../support/phone_surface.dart';
import '../../../support/test_forward_case.dart';
import 'constellation_reference_fixture.dart';

const treeRequest = 'req-am-1';
const otherRequest = 'req-in-1';
final closeTree = find.byKey(const Key('constellation.forward_tree.close'));

final class TreeFieldRepository implements ConstellationRepositoryPort {
  Completer<void>? gate;
  bool includeRequest = true;
  int reads = 0;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async {
    final revision = ++reads;
    await gate?.future;
    final field = constellationReferenceField(egoRequestCount: 0);
    return field.copyWith(
      loadedAt: field.loadedAt.add(Duration(seconds: revision)),
      requests: [
        for (final request in field.requests)
          if (request.id != treeRequest)
            request
          else if (includeRequest)
            request.copyWith(viewerHasForwardEdge: true),
      ],
      memberWebs: [
        if (includeRequest)
          const ConstellationMemberWeb(
            beaconId: treeRequest,
            personId: 'in',
            state: ConstellationMemberWebState.forwarded,
          ),
      ],
    );
  }
}

ForwardGraph singleDelivery(String id) {
  final author = id == treeRequest ? 'am' : 'in';
  return ForwardGraph(
    beaconId: id,
    authorId: author,
    edges: [
      ForwardGraphEdge(
        id: 'to-ego-$id',
        beaconId: id,
        senderId: author,
        recipientId: 'ego',
        createdAt: DateTime.utc(2026, 11, 6),
      ),
    ],
  );
}

final class TreeReads implements ForwardRepository {
  TreeReads([this.respond = singleDelivery]);

  final FutureOr<ForwardGraph> Function(String) respond;
  final ids = <String>[];

  @override
  Future<ForwardGraph> fetchForwardGraph({required String beaconId}) async {
    ids.add(beaconId);
    return respond(beaconId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ConstellationCubit treeField(
  ForwardRepository repository, {
  TreeFieldRepository? field,
}) {
  final fixture = ConstellationStoreFixture(
    field ?? TreeFieldRepository(),
    accountId: kRefEgo.id,
  );
  addTearDown(ConstellationForwardTreeRequest.instance.take);
  return fixture.createCubit(
    viewer: kRefEgo,
    forwardCase: buildTestForwardCase(repository),
  )..reduceMotionMediaOverrideForTest = true;
}

Future<void> mountTreeField(
  WidgetTester tester,
  ConstellationCubit cubit, {
  Size size = kPhoneSurface,
  Locale locale = const Locale('ru'),
}) async {
  await pumpConstellationBody(
    tester,
    cubit,
    size: size,
    locale: locale,
    disableAnimations: true,
    wrapBody: (_) => BlocProvider(
      create: (_) => HomeTabReselectCubit(),
      child: const ConstellationScreen(),
    ),
  );
  if (cubit.state.status is StateIsSuccess) await tester.pumpAndSettle();
}

void requestTree(WidgetTester tester) {
  tester
      .element(find.byType(ConstellationScreen))
      .read<ScreenCubit>()
      .showConstellationForwardTreeFor(beaconId: treeRequest);
  // FakeUiEffectPort records the navigation without scheduling a route frame.
  tester.binding.scheduleFrame();
}

void expectReadable(ConstellationCubit cubit) {
  final scale = cubit.graphController.cameraScale;
  expect(scale, greaterThanOrEqualTo(kConstellationDistrictDetailScale));
  expect(
    settledConstellationDetailLevel(scale),
    isNot(ConstellationDetailLevel.overview),
  );
}

Offset _centre(ConstellationCubit cubit) {
  final graph = cubit.graphController;
  final safe = cubit.fieldCameraViewportSnapshotForTest.deflateRect(
    Offset.zero & graph.viewportSize!,
  );
  return graph.viewportLocalToScene(safe.center);
}

/// Start somewhere distinct from both the automatic framing and the tree fit.
Future<FieldCaller> frameCaller(
  WidgetTester tester,
  ConstellationCubit cubit,
) async {
  await tester.pumpAndSettle();
  final graph = cubit.graphController;
  graph.zoomBy(1.35 / graph.cameraScale);
  graph.jumpToPosition(const Offset(87, -53));
  await tester.pumpAndSettle();
  expectReadable(cubit);
  return FieldCaller(cubit);
}

final class FieldCaller {
  FieldCaller(ConstellationCubit cubit)
    : state = cubit.state,
      scale = cubit.graphController.cameraScale,
      centre = _centre(cubit);

  final ConstellationState state;
  final double scale;
  final Offset centre;

  void expectFitted(ConstellationCubit cubit) {
    expectReadable(cubit);
    expect(
      (cubit.graphController.cameraScale - scale).abs() > 0.01 ||
          (_centre(cubit) - centre).distance > 1,
      isTrue,
      reason: 'Opening the tree must actually reframe the graph',
    );
  }

  void expectRestored(ConstellationCubit cubit) {
    expect(cubit.state.forwardTreeOverlay, isNull);
    expect(closeTree, findsNothing);
    expect(cubit.state.viewMode, state.viewMode);
    expect(cubit.state.selectedPersonId, state.selectedPersonId);
    expect(cubit.state.selectedRequestId, state.selectedRequestId);
    expect(cubit.state.selectedPhantomId, state.selectedPhantomId);
    expectCamera(cubit);
  }

  void expectCamera(ConstellationCubit cubit) {
    expectReadable(cubit);
    expect(cubit.graphController.cameraScale, closeTo(scale, 0.01));
    expect((_centre(cubit) - centre).distance, lessThanOrEqualTo(1));
  }
}

List<String> treeEdgeIds(ConstellationCubit cubit) => [
  for (final edge in cubit.graphController.edges)
    if (edge.semanticId.contains('#ft_')) edge.semanticId,
];

Future<void> expectExplainedTree(
  WidgetTester tester,
  ConstellationCubit cubit,
  Locale locale, {
  String? errorCode,
}) async {
  final l10n = lookupL10n(locale);
  final error = RemoteApiException('internal', code: errorCode);
  final messages = errorCode == null
      ? [l10n.beaconForwardsEmpty]
      : [
          l10n.beaconViewUnavailableBody,
          if (locale.languageCode == 'ru') error.toRu else error.toEn,
        ];
  expect(cubit.state.forwardTreeOverlay?.beaconId, treeRequest);
  expect(treeEdgeIds(cubit), isEmpty);
  expect(closeTree, findsOneWidget);
  final explanation = find.byWidgetPredicate(
    (widget) => widget is Text && messages.contains(widget.data),
    description: 'localized explanation: ${messages.join(' or ')}',
  );
  expect(explanation, findsOneWidget);
  expect(
    tester.widget<Text>(explanation).overflow,
    isNot(TextOverflow.ellipsis),
  );
  expect(tester.takeException(), isNull);
  await tester.tap(closeTree);
  await tester.pumpAndSettle();
  expect(cubit.state.forwardTreeOverlay, isNull);
  expect(closeTree, findsNothing);
  expect(explanation, findsNothing);
}
