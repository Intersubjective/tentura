import 'dart:ui' show Locale;

import 'package:flutter/widgets.dart' show SizedBox;
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';

import '../../support/remote_wire_harness.dart';
import '../../support/test_forward_case.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/transparency_hint_expectations.dart';
import 'support/forward_preapproval_test_support.dart';
import 'support/forward_send_form_driver.dart';
import 'support/forward_transparency_harness.dart';

void main() {
  testWidgets(
    'the send form of a Request says who will see the forward, with no '
    'attribution choice',
    (tester) async {
      await pumpForwardTransparencyPage(tester);
      expect(find.text(forwardVisibilityCopy), findsNothing);
      await selectTransparencyRecipient(tester);
      await openForwardSendForm(tester);
      expect(find.text(forwardVisibilityCopy), findsOneWidget);
      for (final copy in confirmationAttributionOptions) {
        expect(find.text(copy), findsNothing);
      }
    },
  );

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
          await openPreapprovalForm(tester);
          expect(
            find.text(forwardVisibilityCopy),
            findsOneWidget,
            reason: 'The notice also precedes the send',
          );
          await sendFromForwardForm(tester);
          final delivery = sent.singleWhere(
            (request) => request.operationName == 'ForwardBeacon',
          );
          expect(
            delivery.variables['recipientIds'],
            unorderedEquals(preapprovalRecipients),
          );
          await tester.pumpWidget(const SizedBox.shrink());
          await pumpPreapprovalForwardScreen(tester, viewer: preapprovalViewer);
          await openPreapprovalForm(tester);
          expect(find.text(forwardVisibilityCopy), findsOneWidget);
        },
      );
    },
  );

  testWidgets('person forward: the visibility sheet explains access', (
    tester,
  ) async {
    useDisclosurePhoneSurface(tester);
    final observer = VisibilityRouteObserver();
    await pumpPersonForwardTransparencyPage(tester, observer: observer);
    await openVisibilitySheet(tester, observer);
    expect(find.text('Bring a ladder'), findsOneWidget);
  });

  testWidgets(
    'Russian person forward discloses visibility and localizes the explanation',
    (tester) async {
      useDisclosurePhoneSurface(tester);
      final observer = VisibilityRouteObserver();
      await pumpPersonForwardTransparencyPage(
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
      await pumpPersonForwardTransparencyPage(tester, observer: observer);
      final english = await openVisibilitySheet(tester, observer);
      expectRussianVisibilitySheet(english, russian);
    },
  );
}
