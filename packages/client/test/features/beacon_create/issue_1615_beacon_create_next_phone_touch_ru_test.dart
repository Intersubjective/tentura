// Refs #1615: Request composer «Далее: получатели» at 375×667 RU.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/min_interactive_hit.dart';
import 'copy_existing_action_test_support.dart';

void main() {
  testWidgets(
    'RU phone: filled Request «Далее: получатели» has a 48 dp hit at the top edge',
    (tester) async {
      final wire = CopyEditorWire();
      await withCopyEditor(
        tester,
        wire,
        (router) async {
          await openNewEditor(tester, router, BeaconKind.request);
          await tester.enterText(requestTitleField, 'Доставка посылки');
          await tester.enterText(requestDescriptionField, 'До шести вечера.');
          await settleEditor(tester);
          final next = find.byKey(TestIds.key(TestIds.requestRecipientsTab));
          expectMinInteractiveHit(tester, next);
          final l10n = lookupL10n(const Locale('ru'));
          expect(
            find.descendant(
              of: next,
              matching: find.text(l10n.beaconCreateNextRecipients),
            ),
            findsOneWidget,
          );
          await tapNearTopEdge(tester, next);
          await settleEditor(tester);
          expect(tester.takeException(), isNull);
        },
        locale: const Locale('ru'),
      );
    },
  );

  testWidgets(
    'RU phone: filled Request «Далее: получатели» advances on a bottom-edge tap',
    (tester) async {
      final wire = CopyEditorWire();
      await withCopyEditor(
        tester,
        wire,
        (router) async {
          await openNewEditor(tester, router, BeaconKind.request);
          await tester.enterText(requestTitleField, 'Доставка посылки');
          await tester.enterText(requestDescriptionField, 'До шести вечера.');
          await settleEditor(tester);
          final next = find.byKey(TestIds.key(TestIds.requestRecipientsTab));
          await tapNearBottomEdge(tester, next);
          await settleEditor(tester);
          expect(find.byType(ForwardRecipientPicker), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
        locale: const Locale('ru'),
        phone: true,
      );
    },
  );
}
