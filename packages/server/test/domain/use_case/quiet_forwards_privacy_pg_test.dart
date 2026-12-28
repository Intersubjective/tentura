@Tags(['pg', 'multi-connection'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/forward_contact_probe.dart';
import '../../support/forward_unanswered_fixture.dart';
import '../../support/quiet_delivery_probe.dart';
import '../../support/quiet_forwards_api.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/quiet_forwards_probe.dart';
import '../../support/quiet_placement_probe.dart';

/// Nobody but the viewer can tell that they were asked about a sender, said
/// no, or keep that sender quiet. The people around a Request read the same
/// answers and receive the same realtime hints either way.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_FORWARDS_PRIVACY_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_priv',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late QuietForwardsHarness app;
  late QuietDeliveries forwards;
  late QuietHints hints;

  setUpAll(() async {
    // One answer about a Request reads several things at once.
    app = await QuietForwardsHarness.start(target, connections: 4);
    forwards = QuietDeliveries(app);
    hints = await app.listen();
  });
  setUp(() => app.reset());
  tearDownAll(() async {
    await hints.stop();
    await app.stop();
  });

  const others = [quietSender, quietAuthor, quietSecondSender, quietStranger];

  /// An item the author sent the sender, who may read who has it and what
  /// became of it.
  Future<String> held({int kind = kindRequest}) async {
    final beacon = await app.publish(kind: kind);
    await app.forward(
      beacon: beacon,
      sender: quietAuthor,
      viewer: quietSender,
    );
    // Reading about an item marks it as seen in the background, which would
    // tell the author at some later moment.
    await app.app.data(
      quietSender,
      r'mutation($b: String!) { beaconForwardMarkRead(id: $b) }',
      {'b': beacon},
    );
    return beacon;
  }

  /// The same, and the sender forwarded it to the viewer.
  Future<Forwarded> passedOn({int kind = kindRequest}) async => app.forward(
    beacon: await held(kind: kind),
    kind: kind,
  );

  /// Everything the V2 API tells [others] about [items]; a refusal is an
  /// answer too.
  Future<List<Object?>> readings(List<Forwarded> items) async => [
    for (final user in others) ...[
      for (final item in items) ...[
        await app.app.post(
          user,
          r'''
query($b: String!) { beaconForwardGraph(id: $b) { beaconId authorId viewerId
  helpOffererIds edges { id senderId recipientId parentEdgeId createdAt
    forwardedOn offerStatus readAt declinedInvite recipientPreapproved } } }
''',
          {'b': item.beacon},
        ),
        for (final (operation, argument) in [
          ('beaconInvolvement', 'id: "${item.beacon}"'),
          ('beaconInvolvements', 'ids: ["${item.beacon}"]'),
        ])
          await app.app.post(user, '''
{ $operation($argument) { beaconId forwardedToIds helpOfferedIds withdrawnIds
  declinedOfferIds rejectedIds watchingIds onwardForwarderIds
  myForwardedRecipients { edgeId recipientId note readAt hasOnwardChild
    recipientRejected } } }
'''),
      ],
      await app.app.post(
        user,
        '{ forwardCandidates(context: "") { id displayName $unansweredField } }',
      ),
      await app.app.post(user, '''
{ attentionFeed(view: "all", surface: "activity", limit: 100) {
    page { items { id itemKind beaconId } } }
  attentionSurfaceSummary { forYouDot myDeskDot myDeskCount needsYouTotal } }
'''),
    ],
  ];

  /// What [hints] told anybody but the viewer, without the item it was about.
  Future<List<Object?>> toldOthers(Future<void> Function() action) async {
    final told = <Object?>[];
    for (final hint in await hints.during(action)) {
      final accounts = hintedAccounts(hint)..remove(quietViewer);
      if (accounts.isEmpty) continue;
      told.add(
        '${hint['entity']} ${hint['event']} ${accounts..sort()} '
        '${hint.keys.toList()..sort()}',
      );
    }
    return told..sort((a, b) => '$a'.compareTo('$b'));
  }

  test(
    'unanswered Requests stay the same across opening and quiet changes',
    () async {
      await app.useBondPeersOnly();
      await app.shareRequestWithViewer(quietSender);
      final items = [for (var i = 0; i < 3; i++) await passedOn()];
      Future<void> check() => app.expectUnanswered(quietSender, 3);
      await check();
      for (final item in items) {
        expect((await readContact(app.db, item.edge)).readAt, isNull);
        await app.open(item);
        expect((await readContact(app.db, item.edge)).readAt, isNotNull);
        await check();
      }

      for (var i = 0; i < 3; i++) {
        await app.remove(await passedOn());
      }
      final offer = (await app.state()).offers.single;
      expect(offer.sender, quietSender);
      await check();
      await app.quiet.accept(quietViewer, offer.id);
      expect((await app.state()).quiets, isNotEmpty);
      await check();
      await app.quiet.showAsUsual(quietViewer, quietSender);
      expect((await app.state()).quiets, isEmpty);
      await check();
      final change = await app.quiet.quietManually(quietViewer, quietSender);
      expect((await app.state()).quiets, isNotEmpty);
      await check();
      await app.quiet.undoManual(quietViewer, change);
      expect((await app.state()).quiets, isEmpty);
      await check();
    },
  );

  test(
    'unanswered Requests delivered during automatic quiet count even after it ends',
    () async {
      await app.useBondPeersOnly();
      await app.shareRequestWithViewer(quietSender);
      await app.quietAutomatically(enabled: true);
      for (var i = 0; i < 3; i++) {
        await app.remove(await passedOn());
      }
      expect((await app.state()).quiets, isNotEmpty);
      for (var i = 0; i < 3; i++) {
        final edge = await forwards.deliver(await held());
        expect(edge.quiet, isTrue);
      }
      await app.expectUnanswered(quietSender, 3);
      await app.quiet.showAsUsual(quietViewer, quietSender);
      expect((await app.state()).quiets, isEmpty);
      await app.expectUnanswered(quietSender, 3);
    },
  );

  test('no question, answer, quiet or end of one changes what the others read '
      'or hints them', () async {
    final items = [
      await passedOn(),
      await passedOn(kind: kindPost),
      for (var i = 0; i < 6; i++)
        await passedOn(kind: i < 3 ? kindRequest : kindPost),
    ];
    for (final item in items.skip(2)) {
      await app.remove(item);
    }
    var state = await app.state();
    expect(state.offers, hasLength(2));
    final asked = await readings(items);
    final sender = await app.app.data(
      quietSender,
      r'query($b: String!) { beaconInvolvement(id: $b) '
      '{ rejectedIds myForwardedRecipients { recipientId } } }',
      {'b': items[2].beacon},
    );
    expect(sender['beaconInvolvement'], {
      'rejectedIds': [quietViewer],
      'myForwardedRecipients': [
        {'recipientId': quietViewer},
      ],
    }, reason: 'the sender does read what became of the forward');

    late String change;
    final steps = <String, Future<void> Function()>{
      'a quiet accepted for Requests': () => app.quiet.accept(
        quietViewer,
        state.offers.singleWhere((o) => o.kind == kindRequest).id,
      ),
      'a question about Posts refused': () => app.quiet.decline(
        quietViewer,
        state.offers.singleWhere((o) => o.kind == kindPost).id,
      ),
      'a manual quiet': () async =>
          change = await app.quiet.quietManually(quietViewer, quietSender),
      'the manual quiet taken back': () =>
          app.quiet.undoManual(quietViewer, change),
      'show as usual': () => app.quiet.showAsUsual(quietViewer, quietSender),
      'automatic quiet switched on': () =>
          app.quietAutomatically(enabled: true),
    };
    for (final MapEntry(key: name, value: step) in steps.entries) {
      final before = state;
      expect(await toldOthers(step), isEmpty, reason: name);
      state = await app.state();
      if (name != 'automatic quiet switched on') {
        expect(state, isNot(before), reason: '$name did happen');
      }
      expect(await readings(items), asked, reason: name);
    }
  });

  test('no operation the viewer calls through the API changes what the others '
      'read or hints them, while the sender keeps seeing what became of their '
      'forwards', () async {
    final api = QuietForwardsApi(app.app);
    final items = [
      await passedOn(),
      for (var i = 0; i < 6; i++)
        await passedOn(kind: i < 3 ? kindRequest : kindPost),
    ];
    for (final item in items.skip(1)) {
      await app.remove(item);
    }
    var told = await api.read();
    expect(told.offers, hasLength(2), reason: 'the viewer is asked');
    final before = await readings(items);
    late String change;
    Future<void> applied(Future<QuietAnswer> call) async {
      final answer = await call;
      expect(answer.applied, isTrue, reason: '$answer');
    }

    final steps = <String, Future<void> Function()>{
      'an offer accepted': () => applied(
        api.accept(told.offers.singleWhere((o) => o.kind == kindRequest).id),
      ),
      'an offer declined': () => applied(
        api.decline(told.offers.singleWhere((o) => o.kind == kindPost).id),
      ),
      'a manual quiet': () async => change = await api.quieted(quietSender),
      'its Undo': () => applied(api.undoManual(change)),
      'show as usual': () => applied(api.showAsUsual(quietSender)),
    };
    for (final MapEntry(key: name, value: step) in steps.entries) {
      final previous = told;
      expect(await toldOthers(step), isEmpty, reason: name);
      told = await api.read();
      expect(told, isNot(previous), reason: '$name did happen');
      expect(await readings(items), before, reason: name);
      for (final other in others) {
        final theirs = await api.read(other);
        expect(theirs.offers, isEmpty, reason: '$name, $other');
        expect(theirs.quiets, isEmpty, reason: '$name, $other');
      }
    }
    final opened = await toldOthers(() => app.open(items.first));
    expect(opened, isNotEmpty, reason: 'the sender is told it was seen');
  });

  for (final automatic in [false, true]) {
    test('the removal that reaches the threshold tells the others what every '
        'removal does (automatic quiet ${automatic ? 'on' : 'off'})', () async {
      await app.quietAutomatically(enabled: automatic);
      final items = [for (var i = 0; i < 3; i++) await passedOn()];
      Future<List<Object?>> removal(Forwarded item) =>
          toldOthers(() async => app.remove(item));

      final ordinary = await removal(items[0]);
      expect(await removal(items[1]), ordinary);
      expect(await removal(items[2]), ordinary);

      final state = await app.state();
      expect([...state.offers, ...state.quiets], hasLength(1));
    });

    test('turning a removal into the second «Not for me» hints nobody else '
        'and changes nothing they read (automatic quiet '
        '${automatic ? 'on' : 'off'})', () async {
      await app.quietAutomatically(enabled: automatic);
      await app.notForMe(await passedOn());
      final item = await passedOn();
      final decision = await app.remove(item);
      final removed = await readings([item]);

      expect(await toldOthers(() => app.upgrade(decision)), isEmpty);

      final state = await app.state();
      expect([...state.offers, ...state.quiets], hasLength(1));
      expect(await readings([item]), removed);
    });
  }

  test('turning a removal into «Not for me» does not even reorder the people '
      'the others read about', () async {
    final item = await passedOn();
    await app.forward(beacon: item.beacon, viewer: quietHelper);
    await app.remove(item, as: quietHelper);
    final decision = await app.remove(item);
    // Everybody else's rows are stored after the viewer's, so that a list
    // read in the order of storage changes once the viewer's are rewritten.
    for (final (table, owner) in [
      ('beacon_forward_edge', 'recipient_id'),
      ('inbox_item', 'user_id'),
    ]) {
      await app.db.execute('VACUUM FULL public.$table');
      await app.db.execute(
        'UPDATE public.$table SET $owner = $owner '
        "WHERE $owner <> '$quietViewer'",
      );
    }
    final removed = await readings([item]);

    await app.upgrade(decision);

    expect(await app.outcome(item), outcomeNotForMe);
    expect(await readings([item]), removed);
  });

  test('a sender kept quiet still sees that their forward was seen, and is '
      'told so in the same way', () async {
    Future<(bool, List<Object?>)> opened() async {
      final item = await passedOn();
      final told = await toldOthers(() => app.open(item));
      final answer = await app.app.data(
        quietSender,
        r'query($b: String!) { beaconInvolvement(id: $b) '
        '{ myForwardedRecipients { recipientId readAt } } }',
        {'b': item.beacon},
      );
      final recipient =
          ((answer['beaconInvolvement'] as Map)['myForwardedRecipients']
                      as List)
                  .single
              as Map;
      return (recipient['readAt'] != null, told);
    }

    final (seen, told) = await opened();
    expect(seen, isTrue);
    expect(told, isNotEmpty);

    await app.quiet.quietManually(quietViewer, quietSender);
    expect((await app.state()).quiets, isNotEmpty);

    final (stillSeen, stillTold) = await opened();
    expect(stillSeen, isTrue);
    expect(stillTold, told);
  });

  /// [value] without the identities and times that differ between any two
  /// forwards. The same identity gets the same number everywhere.
  Object? comparable(Object? value) {
    final numbers = <String, int>{};
    return jsonDecode(
      jsonEncode(value)
          .replaceAll(
            RegExp(
              r'\d{4}-\d\d-\d\d[T ]\d\d:\d\d:\d\d[\d.]*(?:Z|[+-]\d\d:?\d\d)?',
            ),
            'a time',
          )
          .replaceAllMapped(
            RegExp(
              r'\b(?:[BF]quiet\d+|[A-Z][0-9a-f]{12}|[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})\b',
            ),
            (match) =>
                'id ${numbers.putIfAbsent(match[0]!, () => numbers.length)}',
          ),
    );
  }

  for (final (name, kind) in [('Request', kindRequest), ('Post', kindPost)]) {
    test('a $name delivered quietly answers, reads and hints everybody but '
        'the viewer like one delivered as usual, whatever they do with '
        'it', () async {
      Future<Map<String, Object?>> life({required bool quietly}) async {
        await app.reset();
        if (quietly) await forwards.quietManually();
        final beacon = await held(kind: kind);
        final item = (beacon: beacon, edge: '', kind: kind);
        final seen = <String, Object?>{};
        Future<List<Object?>> step(
          String name,
          Future<void> Function() action,
        ) async {
          final told = await toldOthers(action);
          seen['$name: hints'] = told;
          seen['$name: readings'] = await readings([item]);
          return told;
        }

        final sent = await step(
          'forwarded',
          () async => seen['answer'] = await forwards.send(
            beacon,
            note: 'Have a look',
          ),
        );
        expect(sent, isNotEmpty);
        expect((await forwards.edge(beacon)).quiet, quietly);

        Future<Object?> readAt() async =>
            (((await app.app.data(
                          quietSender,
                          r'query($b: String!) { beaconInvolvement(id: $b) '
                          '{ myForwardedRecipients { readAt } } }',
                          {'b': beacon},
                        ))['beaconInvolvement']
                        as Map)['myForwardedRecipients']
                    as List)
                .single;
        expect(await readAt(), {'readAt': null});
        expect(await step('opened', () => app.open(item)), isNotEmpty);
        expect(await readAt(), {'readAt': isNotNull});

        late String decision;
        await step('removed', () async => decision = await app.remove(item));
        final upgraded = await step('not for me', () => app.upgrade(decision));
        expect(upgraded, isEmpty, reason: 'the sender hears of it once');
        final edge = await forwards.edge(beacon);
        expect((await readContact(app.db, edge.id)).outcome, outcomeNotForMe);
        return seen;
      }

      final usual = comparable(await life(quietly: false))! as Map;
      final quiet = comparable(await life(quietly: true))! as Map;
      for (final part in usual.keys) {
        expect(quiet[part], usual[part], reason: '$part');
      }
    });
  }

  for (final (name, kind) in [('Request', kindRequest), ('Post', kindPost)]) {
    test('the viewer reading their Quiet list leaves a $name unseen for its '
        'sender, opening it does not, and nobody can tell it was in '
        'Quiet', () async {
      final placement = QuietPlacement(app);

      Future<Map<String, Object?>> life({required bool quietly}) async {
        await app.reset();
        if (quietly) await placement.keepQuiet();
        final beacon = await held(kind: kind);
        final item = (beacon: beacon, edge: '', kind: kind);
        final seen = <String, Object?>{};
        Future<List<Object?>> step(
          String name,
          Future<void> Function() action,
        ) async {
          final told = await toldOthers(action);
          seen['$name: hints'] = told;
          seen['$name: readings'] = await readings([item]);
          seen['$name: Quiet lists'] = [
            for (final other in others)
              '${await placement.page(viewer: other)}',
          ];
          return told;
        }

        /// «Просмотрено» or «Ещё не просмотрено» for the sender.
        Future<bool> seenBySender() async =>
            ((((await app.app.data(
                              quietSender,
                              r'query($b: String!) '
                              r'{ beaconInvolvement(id: $b) '
                              '{ myForwardedRecipients { readAt } } }',
                              {'b': beacon},
                            ))['beaconInvolvement']
                            as Map)['myForwardedRecipients']
                        as List)
                    .single
                as Map)['readAt'] !=
            null;

        await step('forwarded', () async => forwards.send(beacon));
        expect((await forwards.edge(beacon)).quiet, quietly);

        final told = await step('the list read', () async {
          final page = await placement.page();
          expect(page.beacons, quietly ? [beacon] : isEmpty);
          await placement.activity();
        });
        expect(told, isEmpty, reason: 'reading a list tells nobody');
        expect(await seenBySender(), isFalse);

        expect(await step('opened', () => app.open(item)), isNotEmpty);
        expect(await seenBySender(), isTrue);

        late String decision;
        await step('removed', () async => decision = await app.remove(item));
        final upgraded = await step('not for me', () => app.upgrade(decision));
        expect(upgraded, isEmpty);
        expect(seen['not for me: readings'], seen['removed: readings']);
        return seen;
      }

      final usual = comparable(await life(quietly: false))! as Map;
      final quiet = comparable(await life(quietly: true))! as Map;
      for (final part in usual.keys) {
        expect(quiet[part], usual[part], reason: '$part');
      }
    });
  }

  test('the receipt of a quiet forward is read by its recipient and by nobody '
      'else, whoever they say they are', () async {
    for (final kind in [kindRequest, kindPost]) {
      await app.reset();
      await forwards.quietManually();
      final beacon = await held(kind: kind);
      expect((await forwards.deliver(beacon)).quiet, isTrue);
      final receipt = (await forwards.forwardReceipt(beacon)).id;
      String feed([String claim = '']) =>
          '{ attentionFeed(view: "all"$claim) { page { items { id } } } }';
      String history([String claim = '']) =>
          '{ attentionRequestHistory(beaconId: "$beacon"$claim) '
          '{ items { id } } }';

      for (final query in [feed(), history()]) {
        expect(
          jsonEncode(await app.app.data(quietViewer, query)),
          contains(receipt),
        );
      }
      for (final other in others) {
        for (final claim in [
          '',
          for (final name in ['userId', 'accountId', 'viewerId', 'recipientId'])
            ', $name: "$quietViewer"',
        ]) {
          for (final query in [feed(claim), history(claim)]) {
            expect(
              jsonEncode(await app.app.post(other, query)),
              isNot(contains(receipt)),
              reason: '$other: $query',
            );
          }
        }
      }
    }
  });
}
