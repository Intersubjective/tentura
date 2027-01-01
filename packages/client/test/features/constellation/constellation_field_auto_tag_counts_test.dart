import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/data/repository/constellation_field_hide_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_lens_panel.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_view_header.dart';
import 'package:tentura/features/graph/ui/widget/graph_person_context_panel.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/constellation_store_fixture.dart';
import '../../support/constellation_tag_lens_body_harness.dart';
import '../../support/fake_wake_up_port.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/auto_tag_field_wire.dart';
import 'fixtures/constellation_case_builders.dart';

class _FieldReads {
  final sent = <WireSent>[];
  Iterable<WireSent> get fetches =>
      sent.where((r) => r.operationName == 'ConstellationFieldFetch');
  Map<String, List<int>?> kinds = trustedFieldPeers;
  Map<String, List<int>?>? graph;
  Completer<void>? hold;
  late final ConstellationFieldStoreCase store;

  Future<void> refresh() =>
      store.requestRefresh(ConstellationRefreshReason.localWrite);
}

Future<void> _withField(
  WidgetTester tester,
  Future<void> Function(TagLensBodyHarness body, _FieldReads reads) check, {
  _FieldReads? initial,
  bool phone = false,
}) async {
  final reads = initial ?? _FieldReads();
  await withRemoteWire(
    const {},
    reads.sent,
    (remote) async {
      reads.store = ConstellationStoreFixture(
        ConstellationRepository(remote),
        accountId: tagLensHarnessEgo.id,
        wakeUp: FakeWakeUpPort(),
      ).store;
      final body = await mountTagLensBody(
        tester,
        fieldStore: reads.store,
        fieldHideCase: buildTestFieldHideCase(
          ConstellationFieldHideRepository(remote),
          reads.store,
        ),
        waitForField: reads.hold == null,
        tagList: const [],
        memberList: const [],
        surfaceSize: phone ? kPhoneSurface : const Size(1280, 900),
        locale: Locale(phone ? 'ru' : 'en'),
      );
      try {
        expect(reads.fetches.single.variables['projection'], 'FULL');
        await check(body, reads);
        expect(tester.takeException(), isNull);
      } finally {
        if (reads.hold case final gate? when !gate.isCompleted) gate.complete();
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
    responseFor: (request) async {
      if (request.operationName == 'FieldHiddenItems') {
        return {
          'fieldHiddenItems': [
            for (final write in reads.sent)
              if (write.operationName == 'FieldHide')
                {
                  'targetKind': 2,
                  'targetId': write.variables['targetId'],
                  'title': 'Bob',
                  'authorId': '',
                  'hiddenAt': '2026-12-30T00:00:00Z',
                },
          ],
        };
      }
      if (request.operationName == 'FieldHide') return {'fieldHide': true};
      await reads.hold?.future;
      return autoTagFieldWire(reads.kinds, reads.graph);
    },
  );
}

Future<void> _choose(WidgetTester tester, [String name = 'I trust']) async {
  final chip = find.text(name);
  await tester.ensureVisible(chip);
  await tester.tap(chip);
  await settleTagLensBody(tester);
}

void _summary(String prefix) {
  expect(
    find.descendant(
      of: find.byType(ConstellationTagLensPanel),
      matching: find.textContaining(RegExp('^${RegExp.escape(prefix)} · ')),
    ),
    findsOneWidget,
  );
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.text('Open tag view'));
  await settleTagLensBody(tester);
  await tester.tap(find.text('Find in tag'));
  await settleTagLensBody(tester);
}

void _members(
  WidgetTester tester,
  List<String> names, {
  String tag = 'I trust',
}) {
  final header = find.byType(ConstellationTagViewHeader);
  expect(
    find.descendant(of: header, matching: find.text('$tag · ${names.length}')),
    findsOneWidget,
  );
  final results = find.byKey(const Key('constellation-tag-view-find-results'));
  expect(results, findsOneWidget);
  final rows = tester.widgetList<Text>(
    find.descendant(of: results, matching: find.byType(Text)),
  );
  expect(rows.map((text) => text.data), unorderedEquals(names));
}

Future<void> _exit(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('constellation-tag-view-exit')));
  await settleTagLensBody(tester);
}

void main() {
  testWidgets('a cold Field counts the two trusted peers and not the peer '
      'with absent membership', (tester) async {
    await _withField(tester, (body, reads) async {
      expect(
        body.field.shownField!.peers.map((p) => p.id),
        unorderedEquals(fieldPeerNames.keys),
      );
      await _choose(tester);
      _summary('I trust · 2 people');
      await _open(tester);
      _members(tester, ['Ann', 'Bob']);
    });
  });

  testWidgets('chip membership wins over direct contacts and trust lines in '
      'both Field views', (tester) async {
    // Only Cid is a direct contact with an outgoing line. His absent
    // membership does not count, and Ann and Bob need no lines to count.
    final initial = _FieldReads()
      ..graph = {
        'Ucid': [1],
      };
    await _withField(tester, (body, reads) async {
      expect(
        body.field.shownField!.peers.map((p) => p.id),
        unorderedEquals(fieldPeerNames.keys),
      );
      await _choose(tester);
      _summary('I trust · 2 people');
      await _open(tester);
      _members(tester, ['Ann', 'Bob']);
    }, initial: initial);
  });

  testWidgets('trust and withdrawal update the selected lens and its open '
      'member list without another read', (tester) async {
    await _withField(tester, (body, reads) async {
      await _choose(tester);
      await _open(tester);
      reads.store.applyOwnTrust('Ucid', trusts: true);
      await settleTagLensBody(tester);
      _members(tester, ['Ann', 'Bob', 'Cid']);
      await _exit(tester);
      _summary('I trust · 3 people');
      reads.store.applyOwnTrust('Ucid', trusts: false);
      await settleTagLensBody(tester);
      _summary('I trust · 2 people');
      await _open(tester);
      _members(tester, ['Ann', 'Bob']);
      expect(reads.fetches, hasLength(1));
    });
  });

  testWidgets('a pending first read has no count, then the selected lens '
      'shows the returned members', (tester) async {
    final first = Completer<void>();
    await _withField(tester, (body, reads) async {
      body.lens.toggleAuto(ConstellationAutoTagKind.iTrust);
      await settleTagLensBody(tester);
      expect(body.field.state.field, isNull);
      expect(body.lens.state.selectedAuto, {ConstellationAutoTagKind.iTrust});
      final count = find.textContaining(RegExp(r'I trust · \d|0 people|· 0\b'));
      expect(count, findsNothing);
      // Exercise the same entry point as Open tag view. A first read gates
      // entry entirely; the identical action must work when the read lands.
      void enter() => body.field.enterTagView(
        filter: body.lens.state,
        ownTagIdsOf: body.rig.peopleTags.tagsOfPerson,
      );
      enter();
      await settleTagLensBody(tester);
      expect(body.field.state.field, isNull);
      expect(body.field.state.tagView, isNull);
      expect(find.byType(ConstellationTagViewHeader), findsNothing);
      expect(count, findsNothing);
      first.complete();
      await settleTagLensBody(tester);
      enter();
      await settleTagLensBody(tester);
      expect(find.byType(ConstellationTagViewHeader), findsOneWidget);
      await tester.tap(find.text('Find in tag'));
      await settleTagLensBody(tester);
      _members(tester, ['Ann', 'Bob']);
      await _exit(tester);
      _summary('I trust · 2 people');
    }, initial: _FieldReads()..hold = first);
  });

  for (final tagOpen in [false, true]) {
    final surface = tagOpen ? 'open tag view' : 'lens';
    testWidgets('the $surface keeps both trusted people while refreshing '
        'and drops only the lost membership when the response arrives', (
      tester,
    ) async {
      await _withField(tester, (body, reads) async {
        await _choose(tester);
        if (tagOpen) await _open(tester);
        reads.graph = trustedFieldPeers;
        reads.kinds = {
          ...trustedFieldPeers,
          'Ubob': [2],
        };
        final gate = reads.hold = Completer<void>();
        final pending = reads.refresh();
        await settleTagLensBody(tester);
        expect(reads.fetches, hasLength(2));
        if (tagOpen) {
          _members(tester, ['Ann', 'Bob']);
        } else {
          _summary('I trust · 2 people');
        }
        gate.complete();
        await pending;
        await settleTagLensBody(tester);
        if (tagOpen) {
          // No exit or re-entry: the already open header and results update.
          _members(tester, ['Ann']);
          await _exit(tester);
          _summary('I trust · 1 person');
        } else {
          _summary('I trust · 1 person');
          await _open(tester);
          _members(tester, ['Ann']);
        }
      });
    });
  }

  testWidgets('refetching the same Field never duplicates people in the tag', (
    tester,
  ) async {
    await _withField(tester, (body, reads) async {
      await _choose(tester);
      await _open(tester);
      final gate = reads.hold = Completer<void>();
      final pending = reads.refresh();
      await settleTagLensBody(tester);
      expect(reads.fetches, hasLength(2));
      _members(tester, ['Ann', 'Bob']);
      gate.complete();
      await pending;
      await settleTagLensBody(tester);
      _members(tester, ['Ann', 'Bob']);
      await _exit(tester);
      _summary('I trust · 2 people');
    });
  });

  testWidgets('Hide from Field on a trusted person removes only that member '
      'from the lens and tag view', (tester) async {
    await _withField(tester, (body, reads) async {
      await _choose(tester);
      body.field.selectPerson('Ubob');
      await settleTagLensBody(tester);
      final panel = find.byType(GraphPersonContextPanel);
      expect(panel, findsOneWidget);
      expect(
        find.descendant(of: panel, matching: find.text('Bob')),
        findsWidgets,
      );
      // No Requests or Posts in this fixture: hide Bob himself, not a
      // contribution. Keep the Field response and its visibility unchanged.
      final hide = find.descendant(
        of: panel,
        matching: find.byKey(TestIds.key(TestIds.constellationHideFromField)),
      );
      expect(hide, findsOneWidget, reason: 'Bob must offer Hide from Field');
      await tester.ensureVisible(hide);
      await tester.tap(hide);
      await settleTagLensBody(tester);
      final mutation = reads.sent.singleWhere(
        (r) => r.operationName == 'FieldHide',
      );
      expect(mutation.variables['targetId'], 'Ubob');
      _summary('I trust · 1 person');
      await _open(tester);
      _members(tester, ['Ann']);
    });
  });

  testWidgets('a trusted person no longer visible on the Field leaves both '
      'counts and the member list', (tester) async {
    await _withField(tester, (body, reads) async {
      await _choose(tester);
      reads.kinds = {...trustedFieldPeers}..remove('Ubob');
      await reads.refresh();
      await settleTagLensBody(tester);
      _summary('I trust · 1 person');
      await _open(tester);
      _members(tester, ['Ann']);
    });
  });

  testWidgets(
    'the trusted people count follows hiding and restoring direct contacts',
    (tester) async {
      await _withField(tester, (body, reads) async {
        await _choose(tester);
        final visible = body.field.state.visibility;
        body.field.setVisibility(visible.copyWith(firstDegree: false));
        await settleTagLensBody(tester);
        _summary('I trust · 0 people');
        await _open(tester);
        _members(tester, []);
        await _exit(tester);
        body.field.setVisibility(visible);
        await settleTagLensBody(tester);
        _summary('I trust · 2 people');
        await _open(tester);
        _members(tester, ['Ann', 'Bob']);
      });
    },
  );

  testWidgets('hiding the direct-contact layer leaves only the visible '
      'incoming trust in the lens and tag view', (tester) async {
    final initial = _FieldReads()
      ..kinds = {
        ...trustedFieldPeers,
        'Ucid': [2],
      };
    await _withField(tester, (body, reads) async {
      await _choose(tester, 'Trusts me');
      body.field.setVisibility(
        body.field.state.visibility.copyWith(firstDegree: false),
      );
      await settleTagLensBody(tester);
      expect(body.field.shownField!.peers.map((p) => p.id), ['Ucid']);
      _summary('Trusts me · 1 person');
      await _open(tester);
      _members(tester, ['Cid'], tag: 'Trusts me');
    }, initial: initial);
  });

  testWidgets('a loaded empty tag shows zero and an empty list until the '
      'first matching peer arrives', (tester) async {
    final initial = _FieldReads()
      ..kinds = {
        'Uann': [2],
        'Ubob': [],
        'Ucid': null,
      };
    await _withField(tester, (body, reads) async {
      await _choose(tester);
      _summary('I trust · 0 people');
      await _open(tester);
      _members(tester, []);
      await _exit(tester);
      reads.kinds = {
        ...reads.kinds,
        'Ubob': [1],
      };
      await reads.refresh();
      await settleTagLensBody(tester);
      _summary('I trust · 1 person');
      await _open(tester);
      _members(tester, ['Bob']);
    }, initial: initial);
  });

  testWidgets('375×667 RU shows the full trusted people count in both views', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    await _withField(tester, (body, reads) async {
      final ru = lookupL10n(const Locale('ru'));
      await _choose(tester, ru.constellationAutoTagITrust);
      _summary('Я доверяю · 2 человека');
      await tester.tap(find.text(ru.constellationTagViewOpen));
      await settleTagLensBody(tester);
      expect(find.text('Я доверяю · 2'), findsOneWidget);
    }, phone: true);
  });
}
