import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_room_poll_sheet.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_baton_plan_step_sheet.dart';
import 'package:tentura/features/beacon_view/ui/dialog/help_offer_admission_reason_dialog.dart';
import 'package:tentura/features/beacon_view/ui/dialog/help_offer_message_dialog.dart';
import 'package:tentura/features/beacon_view/ui/dialog/help_offer_role_label_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';

class _Room extends Mock implements RoomCubit {}

/// Shared by the structural test and the Chrome integration scenario.
void textInputSheetTests({
  Future<void> Function(WidgetTester)? prepare,
  Size? viewport,
  bool checkEscape = false,
}) {
  const locale = Locale('ru');
  final l10n = lookupL10n(locale);
  final sheets = <String, (String, void Function(BuildContext))>{
    'baton': (
      l10n.batonPlanStepCreate,
      (context) => RoomBatonPlanStepSheet.show(
        context,
        offer: const BatonPlanStepOffer(
          beaconId: 'request',
          batonId: 'baton',
          stepId: 'step',
          assigneeId: 'helper',
          assigneeName: 'Александра',
          title: 'Привезти материалы',
        ),
        onCreate: (_) async => fail('The layout check must not submit'),
      ),
    ),
    'poll': (
      l10n.beaconRoomSendPollButton,
      (context) => showBeaconRoomPollSheet(context, cubit: _Room()),
    ),
    'offer message': (
      l10n.helpOfferSubmitAction,
      (context) => HelpOfferMessageDialog.show(
        context,
        title: l10n.dialogOfferHelpTitle,
        hintText: l10n.hintOfferHelpMessage,
        showHelpTypeChips: true,
      ),
    ),
    'admission reason': (
      l10n.buttonOk,
      (context) => HelpOfferAdmissionReasonDialog.show(
        context,
        title: 'Причина отказа',
        hintText: 'Укажите причину',
        explanatoryNote: 'Это пояснение увидит человек, предложивший помощь.',
      ),
    ),
    'role label': (l10n.buttonSave, HelpOfferRoleLabelDialog.show),
  };
  for (final MapEntry(key: name, value: (primary, open)) in sheets.entries) {
    testWidgets('$name keeps its actions above the 300 px inset', (
      tester,
    ) async {
      await prepare?.call(tester);
      final inset = ValueNotifier<double>(0);
      addTearDown(inset.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (context, child) => ValueListenableBuilder<double>(
            valueListenable: inset,
            child: child,
            builder: (_, bottom, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                size: viewport,
                viewInsets: EdgeInsets.only(bottom: bottom),
              ),
              child: child!,
            ),
          ),
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => TextButton(
                  onPressed: () => open(context),
                  child: const Text('Открыть'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Открыть'));
      await tester.pumpAndSettle();
      final field = find.byType(EditableText).first;
      await tester.tap(field);
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      await tester.enterText(field, 'Черновик');
      inset.value = 300;
      await tester.pumpAndSettle();

      final action = find.widgetWithText(FilledButton, primary);
      expect(action.hitTestable(), findsOneWidget);
      final rect = tester.getRect(action);
      final height = MediaQuery.sizeOf(tester.element(action)).height;
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(height - inset.value));
      expect(find.byType(TenturaSheetHeader), findsOneWidget);
      expect(tester.takeException(), isNull);

      if (checkEscape && name != 'baton') {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text(l10n.composerDiscardTitle), findsOneWidget);
      }
    });
  }
}
