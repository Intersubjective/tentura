import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:logging/logging.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_no_contacts.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/port/constellation_account_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_tag_lens_body_harness.dart';
import '../../support/fake_clock_port.dart';
import '../../support/fake_wake_up_port.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';

void main() {
  testWidgets('a placeholder-only tag draws and selects its one member', (
    tester,
  ) async {
    final harness = await _mountPlaceholderField(tester, includeUntagged: true);
    final markers = find.byKey(const Key('constellation.phantom.ghost_badge'));
    expect(markers, findsNWidgets(2));

    await tester.tap(find.text(tagLensNeighbour.name));
    await settleTagLensBody(tester);
    await tester.tap(find.text('Open tag view'));
    await settleTagLensBody(tester);

    expect(find.text('${tagLensNeighbour.name} · 1'), findsOneWidget);
    await tester.tap(find.text('Find in tag'));
    await settleTagLensBody(tester);
    final results = find.byKey(
      const Key('constellation-tag-view-find-results'),
    );
    final anna = find.descendant(of: results, matching: find.text('Anna K.'));
    expect(anna, findsOneWidget);
    expect(
      find.descendant(of: results, matching: find.text('Boris')),
      findsNothing,
    );
    expect(markers, findsOneWidget);
    final graph = harness.field.graphController;
    final position = graph.getPositionOrNullForId('fh:PHanna0000001')!;
    final viewportCentre = (Offset.zero & graph.viewportSize!).center;
    graph.jumpToPosition(position + const Offset(800, 800));
    await tester.pump();
    expect(
      (graph.sceneToViewportLocal(position) - viewportCentre).distance,
      greaterThan(100),
      reason: 'Start with the camera away from Anna.',
    );

    await tester.tap(anna);
    await settleTagLensBody(tester);

    expect(harness.field.state.selectedPhantomId, 'PHanna0000001');
    expect(
      (graph.sceneToViewportLocal(position) - viewportCentre).distance,
      lessThan(100),
      reason:
          'Choosing the search result must bring Anna into the centre of the map.',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a Field with only a placeholder offers one route to Invites', (
    tester,
  ) async {
    final harness = await _mountPlaceholderField(
      tester,
      locale: const Locale('ru'),
      surfaceSize: const Size(375, 667),
    );
    expect(
      find.byKey(const Key('constellation.phantom.ghost_badge')),
      findsOneWidget,
    );
    final banner = find.byKey(ConstellationNoContactsBanner.bannerKey);
    expect(banner, findsOneWidget);
    final invite = find.text('Пригласить того, кому доверяете');
    expect(invite, findsOneWidget);
    await tester.tap(invite);
    await settleTagLensBody(tester);
    expect(
      harness.navigator.named('openInvitations'),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a queued compact Field fit separates overlapping nodes', (
    tester,
  ) async {
    final harness = await _mountPlaceholderField(
      tester,
      locale: const Locale('ru'),
      surfaceSize: const Size(375, 667),
    );
    final field = harness.field;
    final graph = field.graphController;
    final layout = _HeldOverlappingLayout();
    field.requestConstellationLayoutForTest(algorithm: layout);
    tester.binding.scheduleFrame();
    await tester.pump();
    expect(graph.isRelayoutInFlight, isTrue);

    field.fitWholeField(insets: EdgeInsets.zero);
    expect(field.fieldCameraPendingForTest, isTrue);
    layout.release.complete();
    await settleTagLensBody(tester);

    expect(tester.takeException(), isNull);
    expect(field.fieldCameraPendingForTest, isFalse);
    final ego = graph.getPositionForId('fp:ego');
    final placeholder = graph.getPositionForId('fh:PHanna0000001');
    expect(
      (graph.sceneToViewportLocal(ego) -
              graph.sceneToViewportLocal(placeholder))
          .distance,
      greaterThanOrEqualTo(kMinInteractiveDimension),
    );
  });

  for (final (tag, members) in [
    (tagLensNeighbour, ['Ann', 'Bob', 'Anna K.']),
    (tagLensWorkshop, ['Ann', 'Boris']),
  ]) {
    testWidgets('Find in ${tag.name} lists only the selected tag’s members', (
      tester,
    ) async {
      final now = DateTime.utc(2026, 11, 8);
      final sent = <WireSent>[];
      await tester.runAsync(
        () => withRemoteWire(
          {
            'ConstellationFieldFetch': constellationFieldWire(
              now: now,
              viewerId: tagLensHarnessEgo.id,
              contacts: const {
                'ann': 'Ann',
                'bob': 'Bob',
                'cid': 'Cid',
                'dan': 'Dan',
              },
              phantoms: [
                constellationPhantomWire(
                  'PHanna0000001',
                  'Anna K.',
                  now: now,
                  tags: [tagLensNeighbour.id],
                ),
                constellationPhantomWire(
                  'PHboris000001',
                  'Boris',
                  now: now,
                  tags: [tagLensWorkshop.id],
                ),
              ],
            ),
          },
          sent,
          (remote) async {
            final realtime = buildTestRealtimeSync();
            final store = ConstellationFieldStoreCase(
              ConstellationRepository(remote),
              const _FieldAccount(),
              FakeClockPort(now),
              FakeWakeUpPort(),
              realtime.case_,
              env: const Env(),
              logger: Logger('FieldTagMembersTest'),
              phantomsEnabled: true,
            );
            addTearDown(() async {
              await store.dispose();
              await realtime.port.dispose();
            });
            final harness = await mountTagLensBody(
              tester,
              fieldStore: store,
            ).timeout(const Duration(seconds: 10));
            final people = harness.field.state.field!.phantoms;
            expect(
              {
                for (final person in people)
                  person.displayName: person.ownTagIds,
              },
              {
                'Anna K.': [tagLensNeighbour.id],
                'Boris': [tagLensWorkshop.id],
              },
              reason:
                  'The Field response must reach the cubit with both tag assignments.',
            );
          },
        ),
      );
      expect(
        sent
            .where(
              (request) => request.operationName == 'ConstellationFieldFetch',
            )
            .map((request) => request.variables['projection']),
        contains('FULL'),
      );
      await tester.tap(find.text(tag.name));
      await settleTagLensBody(tester);

      await tester.tap(find.text('Open tag view'));
      await settleTagLensBody(tester);
      await tester.tap(find.text('Find in tag'));
      await settleTagLensBody(tester);

      final results = find.byKey(
        const Key('constellation-tag-view-find-results'),
      );
      expect(results, findsOneWidget);
      const fieldNames = {
        'Ann',
        'Bob',
        'Cid',
        'Dan',
        'Ego',
        'Anna K.',
        'Boris',
      };
      final names = tester
          .widgetList<Text>(
            find.descendant(of: results, matching: find.byType(Text)),
          )
          .map((text) => text.data ?? text.textSpan?.toPlainText())
          .where(fieldNames.contains);

      expect(names, unorderedEquals(members));
    });
  }
}

Future<TagLensBodyHarness> _mountPlaceholderField(
  WidgetTester tester, {
  bool includeUntagged = false,
  Locale locale = const Locale('en'),
  Size surfaceSize = const Size(1200, 900),
}) async {
  final now = DateTime.utc(2026, 11, 8);
  final sent = <WireSent>[];
  late TagLensBodyHarness harness;
  await tester.runAsync(
    () => withRemoteWire(
      {
        'ConstellationFieldFetch': constellationFieldWire(
          now: now,
          viewerId: tagLensHarnessEgo.id,
          phantoms: [
            constellationPhantomWire(
              'PHanna0000001',
              'Anna K.',
              now: now,
              tags: [tagLensNeighbour.id],
            ),
            if (includeUntagged)
              constellationPhantomWire('PHboris000001', 'Boris', now: now),
          ],
        ),
      },
      sent,
      (remote) async {
        final realtime = buildTestRealtimeSync();
        final store = ConstellationFieldStoreCase(
          ConstellationRepository(remote),
          const _FieldAccount(),
          FakeClockPort(now),
          FakeWakeUpPort(),
          realtime.case_,
          env: const Env(),
          logger: Logger('PlaceholderFieldTest'),
          phantomsEnabled: true,
        );
        addTearDown(() async {
          await store.dispose();
          await realtime.port.dispose();
        });
        harness = await mountTagLensBody(
          tester,
          fieldStore: store,
          locale: locale,
          surfaceSize: surfaceSize,
        ).timeout(const Duration(seconds: 10));
      },
    ),
  );
  expect(
    sent.map((call) => call.operationName),
    contains('ConstellationFieldFetch'),
  );
  return harness;
}

class _HeldOverlappingLayout implements SceneLayoutAlgorithm {
  final release = Completer<void>();

  @override
  Stream<GraphLayoutFrame> layout(GraphLayoutRequest request) async* {
    await release.future;
    yield GraphLayoutFrame(
      ticket: request.ticket,
      sequence: 0,
      positions: {
        for (final id in request.nodeIds) id: ScenePoint(x: 500, y: 500),
      },
      isTerminal: true,
    );
  }
}

class _FieldAccount implements ConstellationAccountPort {
  const _FieldAccount();

  @override
  Stream<String> get currentAccountChanges =>
      Stream.value(tagLensHarnessEgo.id);
}
