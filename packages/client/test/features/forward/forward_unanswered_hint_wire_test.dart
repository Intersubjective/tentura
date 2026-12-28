import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/forward/domain/forward_target_profile.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_row.dart';
import 'package:tentura/features/forward/ui/widget/forward_send_form.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/forward_unanswered_contract.dart';
import '../../support/typography_expectations.dart';
import 'support/forward_screen_wire_harness.dart';
import 'support/forward_transparency_wire_fixture.dart';

const _anna = 'Uanna00000001';

ForwardScreenWire _wire() => ForwardScreenWire(
  people: [
    {...wireForwardPerson(_anna, 'Анна Белова'), unansweredField: 3},
    wireForwardPerson('Uboris0000001', 'Борис', score: 20),
  ],
);

final _hint = find.descendant(
  of: forwardRow(_anna),
  matching: find.text(unansweredThreeRu, findRichText: true),
);

Future<void> _tick(WidgetTester tester) async {
  final checkbox = forwardCheckbox(_anna);
  expect(checkbox.hitTestable(), findsOneWidget);
  expect(tester.widget<ForwardRowCheckbox>(checkbox).value, isFalse);
  await tester.tap(checkbox);
  await tester.pumpAndSettle();
  expect(tester.widget<ForwardRowCheckbox>(checkbox).value, isTrue);
  expect(find.byType(Dialog), findsNothing);
  expect(find.byType(BottomSheet), findsNothing);
}

void main() {
  setUpAll(loadBundledBodyFont);

  testWidgets('a person with three unanswered Requests can be sent to '
      'without confirmation', (tester) async {
    final wire = _wire();
    await wire.run(tester, () async {
      expect(wire.sentNamed('ForwardCandidatesFetch'), isNotEmpty);
      await revealInForwardList(tester, forwardRow(_anna));
      expect(_hint, findsOneWidget);
      await _tick(tester);
      expect(wire.cubit.state.selectedIds, {_anna});
      await tester.tap(find.byKey(TestIds.key(TestIds.forwardSubmit)));
      await tester.pumpAndSettle();
      expect(find.byType(ForwardSendForm), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
      expect(wire.sentNamed('ForwardBeacon'), isEmpty);
      await tester.tap(find.byKey(TestIds.key(TestIds.forwardSendFormSubmit)));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(ForwardSendForm), findsNothing);
      expect(wire.sentNamed('ForwardBeacon').single.variables['recipientIds'], [
        _anna,
      ]);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('375x667 RU at 1.3 shows the full unanswered hint beside the '
      'checkbox before and after selection', (tester) async {
    await _wire().run(tester, () async {
      for (final selected in [false, true]) {
        if (selected) await _tick(tester);
        await revealInForwardList(tester, forwardRow(_anna));
        final context = tester.element(forwardRow(_anna));
        expect(MediaQuery.sizeOf(context), const Size(375, 667));
        expect(Localizations.localeOf(context), const Locale('ru'));
        expect(MediaQuery.textScalerOf(context).scale(10), closeTo(13, 0.001));
        expect(_hint, findsOneWidget);
        final text = tester.renderObject<RenderParagraph>(_hint);
        expect(text.didExceedMaxLines, isFalse);
        final bounds = tester.getRect(_hint);
        final row = tester.getRect(forwardRow(_anna));
        expect(row.intersect(bounds), bounds);
        expect(
          bounds.overlaps(tester.getRect(forwardCheckbox(_anna))),
          isFalse,
        );
        final boxes = text.getBoxesForSelection(
          const TextSelection(
            baseOffset: 0,
            extentOffset: unansweredThreeRu.length,
          ),
        );
        expect(boxes, isNotEmpty);
        for (final box in boxes) {
          expect(box.right, lessThanOrEqualTo(bounds.width + 0.5));
          expect(box.bottom, lessThanOrEqualTo(bounds.height + 0.5));
        }
        expect(tester.takeException(), isNull);
      }
    }, textScale: 1.3);
  });

  testWidgets(
    'the unanswered Request hint also appears when forwarding a Post',
    (tester) async {
      final wire = _wire();
      final response = forwardTransparencyWireResponses['BeaconFetchById']!;
      wire.responses['BeaconFetchById'] = {
        ...response,
        'beacon_by_pk': {
          ...response['beacon_by_pk'] as Map<String, dynamic>,
          'kind': 1,
          'title': '',
          'is_discoverable': false,
        },
      };
      await wire.run(tester, () async {
        expect(wire.cubit.state.profile, ForwardTargetProfile.post);
        await revealInForwardList(tester, forwardRow(_anna));
        expect(_hint, findsOneWidget);
        expect(forwardCheckbox(_anna), findsOneWidget);
      });
    },
  );
}
