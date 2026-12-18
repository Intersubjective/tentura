import 'package:flutter_test/flutter_test.dart';

import '../../support/profile_help_evidence_wire.dart';
import '../../support/profile_screen_harness.dart';
import '../../support/profile_tier_findings.dart';

void main() {
  testWidgets(
    'details from the selected tier query the viewed person and show each dated event',
    (tester) async {
      await withProfileEvidenceWire(
        tester,
        pages: {
          '': evidencePage([
            evidenceEvent(
              kind: 'outcome_confirmation',
              day: 16,
              actor: confirmer,
              request: airportRequest,
            ),
            evidenceEvent(
              kind: 'forward',
              day: 15,
              actor: forwarder,
              request: (id: 'request-station', title: 'Station ride'),
            ),
            evidenceEvent(kind: 'seed', day: 14),
          ]),
        },
        exercise: (sent, _) async {
          final evidence = sent.where(
            (r) => r.operationName == evidenceOperation,
          );
          expect(
            evidence,
            isEmpty,
            reason: 'Opening the explanation is not a details read',
          );
          await openEvidenceDetails(tester);
          expect(evidence, hasLength(1));
          final variables = evidence.single.variables;
          expect(variables['targetId'], tierProfile.id);
          expect(variables['slug'], 'transport');
          expect(variables['cursor'], isNull);

          for (final (actor, phrase, date) in [
            (confirmer, 'confirmed after Airport pickup', '16 Dec 2026'),
            (forwarder, 'forwarded you to them for Transport', '15 Dec 2026'),
          ]) {
            final otherActor = actor == confirmer ? forwarder : confirmer;
            final row = evidenceRow(
              actorAvatar(actor),
              date,
              separateFrom: actorAvatar(otherActor),
            );
            expect(
              inside(row, evidenceText(actor.displayName)),
              findsOneWidget,
            );
            expect(inside(row, evidenceText(phrase)), findsOneWidget);
          }
          evidenceRow(
            evidenceText('picked by people in your network'),
            '14 Dec 2026',
          );
          expect(find.text('Load more', findRichText: true), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    },
  );

  testWidgets('load more sends the cursor and appends the final page', (
    tester,
  ) async {
    const cursor = 'c1';
    await withProfileEvidenceWire(
      tester,
      pages: {
        '': evidencePage([
          evidenceEvent(
            kind: 'outcome_confirmation',
            day: 16,
            actor: confirmer,
            request: airportRequest,
          ),
        ], nextCursor: cursor),
        cursor: evidencePage([
          evidenceEvent(kind: 'forward', day: 15, actor: forwarder),
        ]),
      },
      exercise: (sent, _) async {
        await openEvidenceDetails(tester);
        final evidence = sent.where(
          (r) => r.operationName == evidenceOperation,
        );
        final firstRowText = evidenceText('confirmed after Airport pickup');
        final nextRowText = evidenceText('forwarded you to them for Transport');
        final more = find.text('Load more', findRichText: true);
        expect(evidence, hasLength(1));
        expect(evidence.single.variables['cursor'], isNull);
        expect(firstRowText, findsOneWidget);
        expect(nextRowText, findsNothing);

        await tapEvidenceControl(tester, more);
        expect(evidence, hasLength(2));
        expect(evidence.last.variables, {
          'targetId': tierProfile.id,
          'slug': 'transport',
          'cursor': cursor,
        });
        expect(firstRowText, findsOneWidget);
        expect(nextRowText, findsOneWidget);
        expect(
          tester.getTopLeft(firstRowText).dy,
          lessThan(tester.getTopLeft(nextRowText).dy),
        );
        expect(more, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
