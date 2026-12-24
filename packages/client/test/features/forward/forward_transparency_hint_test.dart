import 'dart:ui' show CheckedState, Locale;

import 'package:flutter/widgets.dart' show SizedBox;
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';

import '../../support/remote_wire_harness.dart';
import '../../support/test_forward_case.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/transparency_hint_expectations.dart';
import 'support/forward_preapproval_test_support.dart';
import 'support/forward_transparency_harness.dart';

void main() {
  CheckedState checked(WidgetTester tester) => tester
      .getSemantics(transparencyRecipientControl)
      .flagsCollection
      .isChecked;

  for (final selected in [false, true]) {
    testWidgets(
      selected
          ? 'Request forwarding shows the hint without a confirmation attribution choice after recipient selection'
          : 'Request forwarding shows the hint without a confirmation attribution choice before recipient selection',
      (tester) async {
        await pumpForwardTransparencyPage(tester);
        expect(checked(tester), CheckedState.isFalse);
        if (selected) {
          await selectTransparencyRecipient(tester);
          expect(checked(tester), CheckedState.isTrue);
        }
        expectPersistentVisibilityDisclosure(tester, forwardVisibilityCopy);
        for (final copy in confirmationAttributionOptions) {
          expect(find.text(copy), findsNothing);
        }
      },
    );
  }

  group('person forward', () {
    testWidgets('shows the hint without a confirmation attribution choice', (
      tester,
    ) async {
      await pumpPersonForwardTransparencyPage(tester);
      expect(find.text('Bring a ladder'), findsOneWidget);
      expectPersistentVisibilityDisclosure(tester, forwardVisibilityCopy);
      for (final copy in confirmationAttributionOptions) {
        expect(find.text(copy), findsNothing);
      }
    });
  });

  testWidgets(
    'reopening Request forwarding after a send shows the disclosure again',
    (
      tester,
    ) async {
      final sent = <WireSent>[];
      await withRemoteWire(
        {
          ...preapprovalShareResponses,
          'ForwardBeacon': {
            'beaconForward': {
              '__typename': 'v2_ForwardDeliveryResult',
              'batchId': 'batch-1',
              'deliveredRecipientIds': preapprovalRecipients,
              'availabilitySkippedRecipientIds': <String>[],
              'alreadyForwardedRecipientIds': <String>[],
              'blockedSkippedRecipientIds': <String>[],
            },
          },
        },
        sent,
        (remote) async {
          final realtime = buildTestRealtimeSync();
          final repository = ForwardRepository(
            remote,
            UnusedBeaconRepository(),
            realtime.port,
          );
          addTearDown(realtime.port.dispose);
          addTearDown(repository.dispose);
          await pumpPreapprovalForwardScreen(
            tester,
            viewer: preapprovalViewer,
            forwardCase: buildTestForwardCase(
              repository,
              accountId: preapprovalViewer.id,
            ),
          );
          final before = hasVisibilityDisclosure(forwardVisibilityCopy);
          await sendPreapprovalBatch(tester);
          final delivery = sent.singleWhere(
            (request) => request.operationName == 'ForwardBeacon',
          );
          expect(
            delivery.variables['recipientIds'],
            unorderedEquals(preapprovalRecipients),
          );
          await tester.pumpWidget(const SizedBox.shrink());
          await pumpPreapprovalForwardScreen(tester, viewer: preapprovalViewer);
          expectPersistentVisibilityDisclosure(tester, forwardVisibilityCopy);
          expect(before, isTrue, reason: 'The notice also precedes the send');
        },
      );
    },
  );

  testWidgets(
    'visibility sheet explains access without losing the selected recipient',
    (tester) async {
      useDisclosurePhoneSurface(tester);
      final observer = VisibilityRouteObserver();
      await pumpForwardTransparencyPage(tester, observer: observer);
      await selectTransparencyRecipient(tester);
      expect(checked(tester), CheckedState.isTrue);
      await openVisibilitySheet(tester, observer);
      expect(checked(tester), CheckedState.isTrue);
    },
  );

  testWidgets(
    'Russian forwarding discloses visibility and localizes the explanation',
    (tester) async {
      useDisclosurePhoneSurface(tester);
      final observer = VisibilityRouteObserver();
      await pumpForwardTransparencyPage(
        tester,
        locale: const Locale('ru'),
        observer: observer,
      );
      expectRussianVisibilityDisclosure(forwardVisibilityCopy);
      final russian = await openVisibilitySheet(
        tester,
        observer,
        language: 'ru',
      );
      await pumpForwardTransparencyPage(tester, observer: observer);
      final english = await openVisibilitySheet(tester, observer);
      expectRussianVisibilitySheet(english, russian);
    },
  );
}
