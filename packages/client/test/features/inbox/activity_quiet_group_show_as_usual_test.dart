// «Show as usual» in the open group of quiet forwards: who has it, what it
// changes, and how the group follows changes made elsewhere.

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';

import '../../support/quiet_forwards_client.dart';
import '../../support/quiet_forwards_contract.dart';
import '../../support/statement_app_harness.dart';
import 'activity_forward_removal_support.dart';
import 'activity_quiet_group_support.dart';

const _farFuture = '2099-01-09T10:00:00.000Z';

/// Every way the server may report that Alex is quiet.
final _activeQuiets = <String, List<Map<String, Object?>>>{
  'by hand': [manualQuiet(alexForwards)],
  for (final (name, source) in [
    ('after an accepted offer', QuietWire.accepted),
    ('automatically', QuietWire.automatic),
  ])
    for (final (kindName, kind) in [
      ('Requests', QuietWire.request),
      ('Chats', QuietWire.post),
    ])
      '$name, for $kindName only': [
        QuietPeer.quietRow(alexForwards.id, kind, source, _farFuture),
      ],
  'for each kind separately': [
    for (final kind in [QuietWire.request, QuietWire.post])
      QuietPeer.quietRow(
        alexForwards.id,
        kind,
        QuietWire.accepted,
        _farFuture,
      ),
  ],
};

void main() {
  late ForwardedItem fromAlex;
  late ForwardedItem fromSofia;
  List<ForwardedItem> items() => [
    fromAlex = quietRequest(1),
    fromSofia = quietRequest(2, from: const [sofiaForwards]),
  ];

  /// Alex and Sofia have an item each, in an open group.
  Future<void> open(Viewer viewer, QuietGroup group) async {
    group.expectHeader('Quiet: Alex, Sofia · 2');
    await group.toggle();
    expect(group.items, [fromAlex.id, fromSofia.id]);
  }

  /// Lets [change] take effect while the cards of [kept] never leave.
  Future<void> watch(
    Viewer viewer,
    QuietGroup group,
    void Function() change, {
    required List<ForwardedItem> kept,
  }) async {
    change();
    for (var round = 0; round < 12; round++) {
      await viewer.app.settle(rounds: 1);
      expect(
        group.items,
        containsAll([for (final item in kept) item.id]),
        reason: 'the group stays open all the time',
      );
    }
  }

  for (final MapEntry(key: how, value: rows) in _activeQuiets.entries) {
    quietGroupTest(
      'Only a person who is quiet now can be shown as usual: Alex is, $how',
      quiets: rows,
      items: items,
      body: (viewer, group) async {
        await open(viewer, group);

        expect(group.controlOwners, ['Alex']);
        expect(group.controls.hitTestable(), findsOneWidget);
      },
    );
  }

  quietGroupTest(
    '«Show as usual» ends the quiet of that person alone and moves nothing',
    quiets: [manualQuiet(alexForwards), manualQuiet(sofiaForwards)],
    items: items,
    body: (viewer, group) async {
      await open(viewer, group);
      expect(group.controlOwners, unorderedEquals(['Alex', 'Sofia']));

      await viewer.press(group.controlOf(alexForwards));

      expect(viewer.server.askedQuiet(QuietWire.showAsUsual), [
        {QuietWire.showAsUsual.argument: alexForwards.id},
      ]);
      expect(viewer.server.decisions, hasLength(1));
      expect(group.controlOwners, ['Sofia']);
      expect(group.items, [fromAlex.id, fromSofia.id]);
      group.expectHeader('Quiet: Alex, Sofia · 2');
    },
  );

  group('While the group is open', () {
    quietGroupTest(
      'the controls follow quiets begun and ended in another session, on the '
      'hint about that contact',
      items: items,
      body: (viewer, group) async {
        await open(viewer, group);
        expect(group.controlOwners, isEmpty);

        await watch(
          viewer,
          group,
          () => viewer.server
            ..quiets = [manualQuiet(sofiaForwards)]
            ..hint(RealtimeEntityKind.contact, sofiaForwards.id),
          kept: [fromAlex, fromSofia],
        );
        expect(group.controlOwners, ['Sofia']);

        await watch(
          viewer,
          group,
          () => viewer.server
            ..quiets = []
            ..hint(RealtimeEntityKind.contact, sofiaForwards.id),
          kept: [fromAlex, fromSofia],
        );
        expect(group.controlOwners, isEmpty);
        group.expectHeader('Quiet: Alex, Sofia · 2');
      },
    );

    for (final (name, kind) in [
      ('an inbox item', RealtimeEntityKind.inboxItem),
      ('the notifications', RealtimeEntityKind.notification),
    ]) {
      quietGroupTest(
        'a new quiet forward joins it on a hint about $name',
        items: () => [fromAlex = quietRequest(1)],
        body: (viewer, group) async {
          group.expectHeader('Quiet: Alex · 1');
          await group.toggle();

          fromSofia = quietRequest(2, from: const [sofiaForwards]);
          await watch(
            viewer,
            group,
            () {
              // The newest comes first.
              viewer.server.items.insert(0, fromSofia);
              viewer.server.hint(
                kind,
                kind == RealtimeEntityKind.inboxItem
                    ? fromSofia.id
                    : accountA.id,
              );
            },
            kept: [fromAlex],
          );

          group.expectHeader('Quiet: Sofia, Alex · 2');
          expect(group.items, [fromSofia.id, fromAlex.id]);
        },
      );

      quietGroupTest(
        'an item removed in another session leaves it on a hint about $name',
        items: items,
        body: (viewer, group) async {
          await open(viewer, group);

          await watch(
            viewer,
            group,
            () {
              fromSofia
                ..arrived = false
                ..status = statusDismissed;
              viewer.server.hint(
                kind,
                kind == RealtimeEntityKind.inboxItem
                    ? fromSofia.id
                    : accountA.id,
              );
            },
            kept: [fromAlex],
          );

          group.expectHeader('Quiet: Alex · 1');
          expect(group.items, [fromAlex.id]);
        },
      );
    }
  });
}
