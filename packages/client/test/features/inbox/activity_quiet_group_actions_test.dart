// What the viewer can do with a quietly forwarded Request or Post in the open
// group: the same as with a usual one. Its place on the Posts screen is in
// posts_tab_test.dart.

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/inbox/ui/widget/post_attention_row.dart';
import 'package:tentura/features/inbox/ui/widget/request_attention_card.dart';

import '../../support/fake_app_navigator.dart';
import '../../support/forward_removal_contract.dart';
import 'activity_forward_removal_support.dart';
import 'activity_quiet_group_support.dart';

void main() {
  group('A quiet Request in the open group', () {
    late ForwardedItem request;

    /// [body] is given the parts of the card of the only quiet Request.
    void requestTest(
      String description,
      Future<void> Function(Viewer viewer, Finder Function(Finder) inCard) body,
    ) => quietGroupTest(
      description,
      items: () => [request = quietRequest(1)],
      body: (viewer, group) async {
        group.expectHeader('Quiet: Alex · 1');
        await group.toggle();
        expect(group.items, [request.id]);
        final card = find.byType(RequestAttentionCard);
        expect(card, findsOneWidget);
        await body(
          viewer,
          (part) => find.descendant(of: card, matching: part),
        );
      },
    );

    requestTest('opens the Request', (viewer, inCard) async {
      await viewer.press(inCard(find.text(request.title)));

      expect(viewer.app.address, contains(request.id));
      expect(viewer.app.address, contains('/beacon/view'));
    });

    requestTest('offers help', (viewer, inCard) async {
      await viewer.press(inCard(find.text(viewer.l10n.labelOfferHelp)));

      expect(find.text(viewer.l10n.dialogOfferHelpTitle), findsOneWidget);
    });

    requestTest('forwards it', (viewer, inCard) async {
      // The recipient picker reads a server of its own.
      final navigator = registerFakeAppNavigator();

      await viewer.press(inCard(find.text(viewer.l10n.labelForward)));

      expect(navigator.intents, [
        NavIntent('forwardBeacon', {'beaconId': request.id}),
      ]);
    });

    requestTest('follows it', (viewer, inCard) async {
      await viewer.press(inCard(find.text(viewer.l10n.beaconHeaderWatch)));

      expect(viewer.server.statusWrites, hasLength(1));
      expect(
        viewer.server.statusWrites.single,
        containsPair('beaconId', request.id),
      );
      expect(
        viewer.server.statusWrites.single,
        containsPair('status', statusWatching),
      );
      QuietGroup(viewer).expectNoGroup(reason: 'it was answered');
    });

    requestTest("answers «Can't help»", (viewer, inCard) async {
      await viewer.press(inCard(find.byKey(RequestAttentionCard.overflowKey)));
      await viewer.press(find.text(viewer.l10n.actionCantHelp));
      expect(find.text(viewer.l10n.rejectionDialogTitle), findsOneWidget);
      await viewer.press(find.text(viewer.l10n.buttonOk));

      expect(
        [
          for (final write in viewer.server.writes)
            if (write.operation == 'beaconCantHelp') write.arguments['id'],
        ],
        [request.id],
      );
    });
  });

  group('Removing quiet items', () {
    late ForwardedItem first;
    late ForwardedItem second;

    Finder closeOf(Viewer viewer, ForwardedItem item) => find.descendant(
      of: find.ancestor(
        of: viewer.title(item).first,
        matching: find.byType(
          item.isPost ? PostAttentionRow : RequestAttentionCard,
        ),
      ),
      matching: item.isPost
          ? find.byKey(PostAttentionRow.dismissKey)
          : find.byTooltip(viewer.l10n.inboxDismissTooltip),
    );

    for (final (name, make) in [
      ('Request', quietRequest),
      ('Post', quietPost),
    ]) {
      quietGroupTest(
        'takes each $name out and counts down, and the group goes with the '
        'last one',
        items: () => [first = make(1), second = make(2)],
        body: (viewer, group) async {
          group.expectHeader('Quiet: Alex · 2');
          await group.toggle();

          await viewer.press(closeOf(viewer, first));

          group.expectHeader('Quiet: Alex · 1');
          expect(group.items, [second.id]);
          viewer.expectGone(first);

          await viewer.press(closeOf(viewer, second));

          group.expectNoGroup();
          viewer.expectGone(second);
          expect(
            [for (final write in viewer.server.decisions) write.operation],
            [RemovalWire.remove.operation, RemovalWire.remove.operation],
            reason: 'removed as any forward is, neither left nor archived',
          );
          expect(viewer.server.asked(RemovalWire.remove), [
            {RemovalWire.remove.argument: first.id},
            {RemovalWire.remove.argument: second.id},
          ]);
        },
      );
    }
  });

  group('A quiet Post', () {
    late ForwardedItem post;

    quietGroupTest(
      'opens from its ordinary row',
      items: () => [post = quietPost(1)],
      body: (viewer, group) async {
        group.expectHeader('Quiet: Alex · 1');
        await group.toggle();
        expect(find.byType(PostAttentionRow), findsOneWidget);

        // The page of a Post reads a server of its own.
        final navigator = registerFakeAppNavigator();

        await viewer.press(viewer.title(post));

        final intent = navigator.intents.single;
        expect(
          navigator.openedReceipts.singleOrNull?.beaconId ?? intent.args['id'],
          post.id,
          reason: '$intent',
        );
      },
    );
  });
}
