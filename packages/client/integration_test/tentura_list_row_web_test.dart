import 'dart:ui' show Tristate;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/features/block/domain/use_case/block_case.dart';
import 'package:tentura/features/block/ui/widget/blocked_user_tile.dart';
import 'package:tentura/features/post_view/ui/widget/post_participants_list.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:web/web.dart' as web;

import 'support/e2e_test_helpers.dart';

Finder _listRowIn(Finder parent) => find.descendant(
  of: parent,
  matching: find.byWidgetPredicate(
    (widget) => widget.runtimeType.toString() == 'TenturaListRow',
    description: 'TenturaListRow',
  ),
);

Set<String> _browserLabelsIn(Finder row) {
  final labels = <String>{};

  void visit(Element element) {
    final semantics = element.renderObject?.debugSemantics;
    if (semantics != null && !semantics.isMergedIntoParent) {
      final node = web.document.getElementById(
        'flt-semantic-node-${semantics.id}',
      );
      final label =
          node?.getAttribute('aria-label') ??
          (node?.querySelector('flt-semantics') == null
              ? node?.textContent
              : null);
      if (label != null) labels.add(label);
    }
    element.visitChildren(visit);
  }

  visit(row.evaluate().single);
  return labels;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Chrome exposes the selected state of a person list row', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: const Scaffold(
          body: TenturaListRow(title: Text('Ivan'), selected: true),
        ),
      ),
    );

    final semantics = tester.getSemantics(find.byType(TenturaListRow));
    expect(semantics.flagsCollection.isSelected, Tristate.isTrue);
    final node = web.document.getElementById(
      'flt-semantic-node-${semantics.id}',
    );
    expect(node, isNotNull);
    expect(
      node?.getAttribute('aria-selected') ?? node?.getAttribute('aria-current'),
      'true',
    );
  });

  testWidgets('a Post participant menu opens on web by touch and right click', (
    tester,
  ) async {
    final joined = DateTime.utc(2026, 10, 2);
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: PostParticipantsList(
            viewerId: 'Uviewer',
            participants: [
              BeaconParticipant(
                id: 'Pparticipant',
                beaconId: 'Bpost',
                userId: 'Uparticipant',
                userTitle: 'Avery',
                role: BeaconParticipantRoleBits.addressee,
                roomAccess: RoomAccessBits.admitted,
                status: 0,
                createdAt: joined,
                updatedAt: joined,
                opened: true,
              ),
            ],
            forwardEdges: const [],
            onForwardsGraph: () {},
            peopleTagsEnabled: true,
          ),
        ),
      ),
    );
    final name = find.text('Avery');
    final menuItem = find.text(
      lookupL10n(const Locale('en')).peopleTagsAddToTag,
    );
    for (final open in <Future<void> Function()>[
      () => tester.longPress(name),
      () => tester.tap(
        name,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      ),
    ]) {
      await open();
      await pumpUntilVisible(tester, menuItem);
      Navigator.of(tester.element(menuItem)).pop();
      await pumpSettleBounded(tester);
    }

    expect(_listRowIn(find.byType(PostParticipantsList)), findsOneWidget);
  });

  testWidgets(
    'a blocked row announces its person and supports Unblock in Chrome',
    (
      tester,
    ) async {
      await launchApp(app.main);
      final fixture = await bootstrapFixture(runId: uniqueRunId('blocked-row'));
      await loginAs(tester, fixture.authorEmail);
      final blocks = GetIt.I<BlockCase>();
      await blocks.block(objectId: fixture.helperUserId, cascadeMode: 0);
      addTearDown(() async {
        final remaining = await blocks.fetchMyBlocks();
        if (remaining.any((intent) => intent.id == fixture.helperUserId)) {
          await blocks.unblock(objectId: fixture.helperUserId);
        }
      });

      await GetIt.I<AppNavigator>().openBlockedUsers();
      final row = find.byType(BlockedUserTile);
      await pumpUntilVisible(tester, row);
      final tile = tester.widget<BlockedUserTile>(row);
      expect(tile.intent.id, fixture.helperUserId);
      final name = tile.intent.blocked.shownName;
      final unblock = L10n.of(tester.element(row))!.unblockUserMenuItem;
      await tester.pump();
      final labels = _browserLabelsIn(row);
      expect(labels, contains(unblock));

      final sharedRows = _listRowIn(row).evaluate().length;
      await tapAndSettle(
        tester,
        find.descendant(of: row, matching: find.text(unblock)),
      );
      await pumpUntil(
        tester,
        () => !finderHasMatch(row),
        label: 'the unblocked person disappears from the list',
      );
      expect(await blocks.fetchMyBlocks(), isEmpty);
      expect(
        (
          sharedRows: sharedRows,
          announcesName: labels.any((label) => label.contains(name)),
        ),
        (sharedRows: 1, announcesName: true),
        reason: 'One shared row exposes the blocked person’s name in Chrome',
      );
    },
  );
}
