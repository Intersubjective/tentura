import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/constellation_field_map_person.dart';
import 'package:tentura/features/constellation/domain/port/constellation_account_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_hull_layer.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_lens_panel.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_tag_lens_body_harness.dart';
import '../../support/fake_clock_port.dart';
import '../../support/fake_wake_up_port.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';

const _trioTag = PersonTag(
  id: 'T-trio',
  name: 'Trio',
  glyph: 'T',
  color: 0,
  ord: 0,
);

const _pairTag = PersonTag(
  id: 'T-pair',
  name: 'Pair',
  glyph: 'P',
  color: 1,
  ord: 1,
);

const _phantomId = 'PHpat0000001';

const _memberships = [
  PersonTagMembers(
    tagId: 'T-trio',
    personIds: ['ann', 'bob', _phantomId],
  ),
  PersonTagMembers(
    tagId: 'T-pair',
    personIds: [_phantomId, 'ann'],
  ),
];

Finder _node(String graphId) =>
    find.byKey(TestIds.key(TestIds.graphNode(graphId)));

Future<TagLensBodyHarness> _mountTrioField(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
  Size surfaceSize = const Size(1200, 1400),
}) async {
  final now = DateTime.utc(2026, 12, 6, 12);
  final sent = <WireSent>[];
  late TagLensBodyHarness harness;
  await tester.runAsync(
    () => withRemoteWire(
      {
        'ConstellationFieldFetch': constellationFieldWire(
          now: now,
          viewerId: tagLensHarnessEgo.id,
          contacts: const {
            'ann': 'PalA',
            'bob': 'PalB',
          },
          phantoms: [
            constellationPhantomWire(
              _phantomId,
              'Pat',
              now: now,
              tags: ['T-trio', 'T-pair'],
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
          logger: Logger('TagPhantomHullTest'),
          phantomsEnabled: true,
        );
        addTearDown(() async {
          await store.dispose();
          await realtime.port.dispose();
        });
        harness = await mountTagLensBody(
          tester,
          fieldStore: store,
          tagList: const [_trioTag, _pairTag],
          memberList: _memberships,
          locale: locale,
          surfaceSize: surfaceSize,
        ).timeout(const Duration(seconds: 15));
      },
    ),
  );
  expect(
    sent.map((call) => call.operationName),
    contains('ConstellationFieldFetch'),
  );
  return harness;
}

void main() {
  testWidgets(
    'Trio hull includes the phantom and the lens counts three people',
    (tester) async {
      final harness = await _mountTrioField(tester);
      await settleTagLensBody(tester);

      final graph = harness.field.graphController;
      final palA = graph.getPositionOrNullForId('fp:ann')!;
      final palB = graph.getPositionOrNullForId('fp:bob')!;
      final pat = graph.getPositionOrNullForId(
        constellationFieldMapPersonGraphId(_phantomId),
      )!;
      final trioCentres = [palA, palB, pat];
      final hull = buildConstellationTagHullPath(trioCentres);
      expect(hull.contains(pat), isTrue);

      harness.lens.toggleOwn(_trioTag.id);
      await settleTagLensBody(tester);

      expect(find.byType(ConstellationTagLensPanel), findsOneWidget);
      final summary = tester.widgetList<Text>(
        find.descendant(
          of: find.byType(ConstellationTagLensPanel),
          matching: find.byType(Text),
        ),
      );
      expect(
        summary.any((text) => (text.data ?? '').contains('3 people')),
        isTrue,
      );
      expect(_node('fh:$_phantomId'), findsOneWidget);
    },
  );

  testWidgets(
    'a placeholder inside a tag hull keeps both own tags on its map caption and announcement',
    (tester) async {
      final harness = await _mountTrioField(tester);
      harness.lens.toggleOwn(_trioTag.id);
      await settleTagLensBody(tester);
      final graph = harness.field.graphController;
      graph.zoomBy(1 / graph.cameraScale);
      await settleTagLensBody(tester);
      expect(_node('fh:$_phantomId'), findsOneWidget);
      final plate = find.byKey(
        const ValueKey('constellation.label.fh:$_phantomId'),
      );
      final caption = tester.widget<Text>(
        find.descendant(of: plate, matching: find.byType(Text)),
      );
      final announcements = tester.semantics
          .simulatedAccessibilityTraversal()
          .where(
            (node) =>
                node.getSemanticsData().identifier ==
                'constellation.mapNode:fh:$_phantomId',
          )
          .map((node) => node.label)
          .toList();
      expect(announcements, hasLength(1));
      expect(
        {
          'caption': caption.data ?? caption.textSpan?.toPlainText(),
          'announcement': announcements.single,
        },
        {
          'caption': allOf(
            contains('Pat'),
            contains('Not on Tentura yet'),
            contains('Trio'),
            contains('Pair'),
          ),
          'announcement': allOf(
            contains('Pat'),
            contains('Not on Tentura yet'),
            contains('tags: Trio, Pair'),
          ),
        },
      );
    },
  );

  testWidgets('RU 375x667 tag strip counts the phantom in Trio', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final harness = await _mountTrioField(
      tester,
      locale: const Locale('ru'),
      surfaceSize: kPhoneSurface,
    );
    await settleTagLensBody(tester);

    harness.lens.toggleOwn(_trioTag.id);
    await settleTagLensBody(tester);

    final l10n = lookupL10n(const Locale('ru'));
    expect(
      find.text(
        l10n.constellationTagLensSummary('Trio', 3, 0),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Pair order still counts phantom and palA', (tester) async {
    final harness = await _mountTrioField(tester);
    await settleTagLensBody(tester);

    harness.lens.toggleOwn(_pairTag.id);
    await settleTagLensBody(tester);

    final summary = tester.widgetList<Text>(
      find.descendant(
        of: find.byType(ConstellationTagLensPanel),
        matching: find.byType(Text),
      ),
    );
    expect(
      summary.any((text) => (text.data ?? '').contains('2 people')),
      isTrue,
    );
  });
}

class _FieldAccount implements ConstellationAccountPort {
  const _FieldAccount();

  @override
  Stream<String> get currentAccountChanges =>
      Stream.value(tagLensHarnessEgo.id);
}
