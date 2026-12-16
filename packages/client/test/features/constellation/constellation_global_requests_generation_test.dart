import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/constellation/ui/util/constellation_focus_request.dart';
import 'package:tentura/features/constellation/ui/util/constellation_forward_tree_request.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_request_preview_sheet.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';

import '../../support/constellation_composer_screen_harness.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_forward_case.dart';
import '../../support/test_realtime_sync.dart';
import 'fixtures/constellation_reference_fixture.dart';

const _request = 'req-am-1';
const _tree = ConstellationForwardTreeRequestPayload(beaconId: _request);

const _graph = {
  'BeaconForwardGraph': {
    'beaconForwardGraph': {
      'beaconId': _request,
      'authorId': 'am',
      'viewerId': 'ego',
      'helpOffererIds': <String>[],
      'edges': [
        {
          'id': 'to-viewer',
          'beaconId': _request,
          'senderId': 'am',
          'recipientId': 'ego',
          'parentEdgeId': null,
          'batchId': null,
          'createdAt': '2026-11-06T12:00:00Z',
          'readAt': null,
          'declinedInvite': false,
          'forwardedOn': false,
          'offerStatus': null,
          'sender': {'userId': 'am', 'displayName': 'Am', 'anonymousCount': 0},
          'recipient': {
            'userId': 'ego',
            'displayName': 'Ego',
            'anonymousCount': 0,
          },
        },
      ],
    },
  },
};

Future<void> _mount(WidgetTester tester, ConstellationCubit cubit) async {
  await pumpConstellationBody(
    tester,
    cubit,
    size: kPhoneSurface,
    locale: const Locale('ru'),
    disableAnimations: true,
    wrapBody: (_) => BlocProvider(
      create: (_) => HomeTabReselectCubit(),
      child: const ConstellationScreen(),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.byType(ConstellationScreen), findsOneWidget);
}

void main() {
  final focus = ConstellationFocusRequest.instance;
  final tree = ConstellationForwardTreeRequest.instance;
  final preview = find.byType(ConstellationRequestPreviewSheet);
  final closeTree = find.byKey(const Key('constellation.forward_tree.close'));

  void clearRequests() {
    focus.take();
    tree.take();
  }

  setUp(clearRequests);
  tearDown(clearRequests);

  for (final forward in [false, true]) {
    final action = forward ? 'forward tree' : 'focus';
    testWidgets('the Field drops another viewer’s pending $action but opens '
        'the current viewer’s request once', (tester) async {
      await usePhoneSurface(tester);
      final sent = <WireSent>[];
      await tester.runAsync(
        () => withRemoteWire(_graph, sent, (remote) async {
          // Resolve lazy auth inside the mock HTTP zone, before the screen's
          // post-frame consumer starts its GraphQL read.
          await remote.getAuthToken();
          final sync = buildTestRealtimeSync();
          final beacons = BeaconRepository(remote, sync.port);
          final forwards = ForwardRepository(remote, beacons, sync.port);
          addTearDown(() async {
            await forwards.dispose();
            await beacons.dispose();
            await sync.port.dispose();
          });
          final fixture = ConstellationStoreFixture(
            ComposerHarnessRepository(
              () => constellationReferenceField(egoRequestCount: 0),
            ),
            accountId: kRefEgo.id,
          );
          await fixture.ready();
          final cubit = fixture.createCubit(
            viewer: kRefEgo,
            forwardCase: buildTestForwardCase(forwards),
          )..reduceMotionMediaOverrideForTest = true;
          await cubit.load();
          expect(cubit.requestById(_request), isNotNull);
          final generation = fixture.store.current.generation;
          void request() {
            if (forward) {
              tree.pendingPayload = _tree;
              expect(tree.pendingPayload?.beaconId, _request);
            } else {
              focus.requested = _request;
              expect(focus.pending.value, _request);
            }
          }

          request();
          await _mount(tester, cubit);
          expect(cubit.state.selectedRequestId, _request);
          if (forward) {
            if (cubit.state.forwardTreeOverlay?.loading == true) {
              await cubit.stream
                  .firstWhere((s) => s.forwardTreeOverlay?.loading == false)
                  .timeout(const Duration(seconds: 5));
              await tester.pumpAndSettle();
            }
            expect(cubit.state.forwardTreeOverlay?.error, isNull);
            expect(sent, hasLength(1));
            expect(sent.single.operationName, 'BeaconForwardGraph');
            expect(sent.single.variables, {'id': _request});
            expect(cubit.state.forwardTreeOverlay?.graph, isNotNull);
            expect(closeTree, findsOneWidget);
            cubit.exitForwardTreeMode();
          } else {
            expect(
              tester
                  .widget<ConstellationRequestPreviewSheet>(preview)
                  .request
                  .id,
              _request,
            );
            expect(sent, isEmpty);
          }
          expect(focus.take(), isNull);
          expect(tree.take(), isNull);
          cubit.selectRequest(null);
          await tester.pumpWidget(const SizedBox.shrink());
          await _mount(tester, cubit);
          expect(cubit.state.selectedRequestId, isNull);
          expect(closeTree, findsNothing);
          expect(preview, findsNothing);
          expect(sent, hasLength(forward ? 1 : 0));
          expect(tester.takeException(), isNull);

          // The destination isn't mounted yet. The same Request exists on
          // both Fields, so a missing target cannot hide stale navigation.
          await tester.pumpWidget(const SizedBox.shrink());
          request();
          const other = Profile(id: 'other', displayName: 'Other');
          fixture.account.add(other.id);
          await fixture.ready();
          expect(fixture.store.current.generation, greaterThan(generation));
          final next = fixture.createCubit(
            viewer: other,
            forwardCase: buildTestForwardCase(forwards),
          )..reduceMotionMediaOverrideForTest = true;
          await cubit.close();
          await next.load();
          expect(next.requestById(_request), isNotNull);
          await _mount(tester, next);
          expect(next.state.selectedRequestId, isNull);
          expect(next.state.forwardTreeOverlay, isNull);
          expect(preview, findsNothing);
          expect(closeTree, findsNothing);
          expect(sent, hasLength(forward ? 1 : 0));
          expect(focus.take(), isNull);
          expect(tree.take(), isNull);

          // A consumer other than the screen must also see no stale payload.
          await tester.pumpWidget(const SizedBox.shrink());
          request();
          fixture.account.add(kRefEgo.id);
          await fixture.ready();
          expect(focus.take(), isNull);
          expect(tree.take(), isNull);
        }),
      );
    });
  }
}
