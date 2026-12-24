import 'dart:ui' show SemanticsActionEvent;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/inbox/ui/widget/activity_offer_bounded_shell.dart';
import 'package:tentura/features/inbox/ui/widget/post_attention_row.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';

import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Activity dismiss actions have one browser label and activate', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      await launchApp(app.main);
      await pumpSettleBounded(tester);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('post-dismiss'),
      );
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      final beaconId = await createPublishedPost(
        body: uniqueRequestTitle('An Activity Post to dismiss'),
        recipientIds: [fixture.helperUserId],
      );
      await logout(tester);
      await loginAs(tester, fixture.helperEmail);
      await goToPath(tester, kPathInbox);
      final post = find.byWidgetPredicate(
        (widget) =>
            widget is PostAttentionRow && widget.receipt.beaconId == beaconId,
      );
      await pumpUntilVisible(tester, post, label: 'forwarded Post in Activity');
      await tester.ensureVisible(post);
      await pumpBounded(tester);

      _activateDismiss(
        tester,
        post,
        L10n.of(tester.element(post))!.attentionEventDismiss,
      );
      await pumpUntil(
        tester,
        () => !finderHasMatch(post),
        label: 'dismissed Post',
      );

      // The pinned invite card's production shell has no dismiss callback.
      // Mount the shell with its public optional action to exercise that state.
      await _checkDismissibleOfferShell(tester);
    } finally {
      semantics.dispose();
    }
  });
}

Future<void> _checkDismissibleOfferShell(WidgetTester tester) async {
  final visible = ValueNotifier(true);
  addTearDown(visible.dispose);
  const locale = Locale('en');
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (context, showOffer, _) => showOffer
                ? ActivityOfferBoundedShell(
                    leading: const Icon(Icons.person_outline),
                    headline: 'Anna offered help',
                    whyLine: 'I can bring tools',
                    createdAt: DateTime.utc(2026, 6, 19),
                    showUnseenDot: true,
                    onBodyTap: () {},
                    onDismiss: () => visible.value = false,
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final offer = find.byType(ActivityOfferBoundedShell);
  _activateDismiss(tester, offer, lookupL10n(locale).inboxDismissTooltip);
  await tester.pumpAndSettle();
  expect(offer, findsNothing);
}

void _activateDismiss(WidgetTester tester, Finder row, String label) {
  expect(row, findsOneWidget);
  final semantics = <int, SemanticsNode>{};
  void visit(Element element) {
    final node = element.renderObject?.debugSemantics;
    if (node != null && !node.isMergedIntoParent) semantics[node.id] = node;
    element.visitChildren(visit);
  }

  visit(row.evaluate().single);
  final named = <int, web.Element>{};
  for (final id in semantics.keys) {
    final element = web.document.getElementById('flt-semantic-node-$id');
    if (element != null && _accessibleName(element) == label) {
      named[id] = element;
    }
  }

  expect(
    (
      exactBrowserNames: named.length,
      dismissTooltips: semantics.values
          .where((node) => node.getSemanticsData().tooltip == label)
          .length,
    ),
    (exactBrowserNames: 1, dismissTooltips: 0),
    reason: 'One spoken dismiss action on this row for "$label"',
  );
  final entry = named.entries.single;
  expect(entry.value.getAttribute('role'), 'button');
  final data = semantics[entry.key]!.getSemanticsData();
  expect(data.label, label);
  expect(data.tooltip, isEmpty);
  expect(data.hasAction(SemanticsAction.tap), isTrue);
  tester.binding.platformDispatcher.onSemanticsActionEvent!(
    SemanticsActionEvent(
      type: SemanticsAction.tap,
      viewId: tester.view.viewId,
      nodeId: entry.key,
    ),
  );
}

String _accessibleName(web.Element node) =>
    node.getAttribute('aria-label') ??
    (node.querySelector('flt-semantics') == null ? node.textContent : null) ??
    '';
