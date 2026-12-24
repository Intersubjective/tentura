import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_layout_history_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'fixtures/constellation_layout_history_harness.dart';

void main() {
  const wireMagnets = [
    {
      '__typename': 'v2_ConstellationLayoutSnapshotMagnet',
      'tagId': 'T1',
      'xUnits': 10.0,
      'yUnits': -5.0,
    },
    {
      '__typename': 'v2_ConstellationLayoutSnapshotMagnet',
      'tagId': 'T2',
      'xUnits': -20.0,
      'yUnits': 30.0,
    },
  ];
  const positions = {
    'T1': (xUnits: 10.0, yUnits: -5.0),
    'T2': (xUnits: -20.0, yUnits: 30.0),
  };

  group('listLayoutSnapshots', () {
    test('decodes both magnet coordinates by tag ID', () async {
      final server = LayoutHistoryServer();
      final saved = server.seed(
        kind: 1,
        createdAt: DateTime.utc(2026, 10, 25),
        at: server.anchors,
        magnets: wireMagnets,
      );
      final h = await layoutHistoryHarness(server);

      final listed = await h.repository.listLayoutSnapshots();

      expect(listed.single.id, saved.id);
      expect(listed.single.anchors, saved.anchors);
      expect(listed.single.magnets, positions);
    });

    test('decodes an explicit empty magnet list as an empty map', () async {
      final server = LayoutHistoryServer();
      final old = server.seed(
        kind: 1,
        createdAt: DateTime.utc(2026, 10, 24),
        at: server.anchors,
      );
      expect(old.wire, containsPair('magnets', <Map<String, Object>>[]));
      final h = await layoutHistoryHarness(server);

      final listed = await h.repository.listLayoutSnapshots();

      expect(listed.single.id, old.id);
      expect(listed.single.anchors, old.anchors);
      expect(listed.single.magnets, isEmpty);
    });
  });

  testWidgets(
    'history receives each saved tag position alongside the anchors',
    (tester) async {
      final server = LayoutHistoryServer();
      final saved = server.seed(
        kind: 1,
        reason: 3,
        createdAt: DateTime.utc(2026, 10, 25),
        at: server.anchors,
        magnets: wireMagnets,
      );
      final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: Scaffold(
              body: ConstellationLayoutHistorySheet(cubit: h.cubit),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final thumbnail = tester.widget<ConstellationLayoutThumbnail>(
        find.byType(ConstellationLayoutThumbnail),
      );
      expect(thumbnail.snapshot.id, saved.id);
      expect(thumbnail.snapshot.anchors, saved.anchors);
      expect(thumbnail.snapshot.magnets, positions);
    },
  );

  test('all four wire reasons round-trip with an empty magnet map', () async {
    final server = LayoutHistoryServer();
    final h = await layoutHistoryHarness(server);
    const reasons = ['manual', 'restore', 'reset', 'rebuild'];
    final reasonById = <String, String>{};
    for (final reason in reasons) {
      final id = await h.repository.saveLayoutSnapshot(
        reason: reason,
        clientOpId: 'save-$reason',
      );
      reasonById[id] = reason;
    }
    expect(server.snapshots.map((s) => s.reason), [0, 1, 2, 3]);

    final listed = await h.repository.listLayoutSnapshots();
    expect(listed.map((s) => s.id), unorderedEquals(reasonById.keys));
    // The list is newest first, not in the order the reasons were saved.
    for (final snapshot in listed) {
      final expected = reasonById[snapshot.id]!;
      expect(
        snapshot.reason,
        anyOf(expected, isA<Enum>().having((r) => r.name, 'name', expected)),
        reason: 'Snapshot ${snapshot.id} must decode to $expected',
      );
    }
    for (final snapshot in listed) {
      expect(snapshot.magnets, isEmpty);
    }
  });
}
