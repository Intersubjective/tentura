import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_root/domain/plan/plan.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_fact_card_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/port/realtime_sync_port.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/features/beacon_plan/ui/widget/plan_step_edit_sheet.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_room_hints_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_threads_repository.dart';
import 'package:tentura/features/beacon_threads/domain/room_read_watermark_store.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_room_poll_sheet.dart';
import 'package:tentura/features/beacon_threads/ui/widget/fact_actions_sheet.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_baton_plan_step_sheet.dart';
import 'package:tentura/features/beacon_view/ui/dialog/help_offer_admission_reason_dialog.dart';
import 'package:tentura/features/beacon_view/ui/dialog/help_offer_message_dialog.dart';
import 'package:tentura/features/beacon_view/ui/dialog/help_offer_role_label_dialog.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_current_line_sheet.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/forward/ui/widget/forward_send_form.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/polling/data/repository/polling_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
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
      await _pumpWithInset(tester, inset, viewport, _launcher(open));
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

Widget _launcher(void Function(BuildContext) open) => Center(
  child: Builder(
    builder: (context) => TextButton(
      onPressed: () => open(context),
      child: const Text('Открыть'),
    ),
  ),
);

Future<void> _pumpWithInset(
  WidgetTester tester,
  ValueNotifier<double> inset,
  Size? viewport,
  Widget body,
) => tester.pumpWidget(
  // Above the navigator, as in app.dart.
  BlocProvider<ProfileCubit>.value(
    value: _Profile(),
    child: MaterialApp(
      locale: const Locale('ru'),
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
      home: Scaffold(body: body),
    ),
  ),
);

class _Threads extends Fake implements BeaconThreadsRepository {}

class _Facts extends Fake implements BeaconFactCardRepository {}

class _RoomHints extends Fake implements BeaconRoomHintsRepository {}

class _Polling extends Fake implements PollingRepository {}

class _Realtime extends Fake implements RealtimeSyncPort {
  @override
  Stream<RealtimeEntityChange> get entityChanges => const Stream.empty();
}

class _FactRoom extends Mock implements RoomCubit {
  @override
  RoomState get state => const RoomState(
    beaconId: 'request',
    myUserId: 'author',
    beaconStatus: BeaconStatus.open,
  );
}

class _Invitations extends Fake implements InvitationRepository {
  @override
  Stream<void> get changes => const Stream.empty();
}

class _Effects extends Mock implements UiEffectPort {}

class _Profile extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState();

  @override
  Stream<ProfileState> get stream => const Stream.empty();
}

void editorSheetInsetTests({
  Future<void> Function(WidgetTester)? prepare,
  Size? viewport,
  bool checkEscape = false,
}) {
  final l10n = lookupL10n(const Locale('ru'));
  for (final (name, title) in [
    ('plan step', l10n.planEditTitle),
    ('new plan step', l10n.planEditNewStep),
    ('current line', l10n.beaconHudEditCurrentLineTitle),
    ('fact edit', l10n.beaconRoomFactCardEditTitle),
    ('send form', l10n.forwardSendFormTitle(2)),
  ]) {
    final isNewStep = name == 'new plan step';
    final isPlanStep = name == 'plan step' || isNewStep;
    testWidgets('$name keeps its primary action above the keyboard', (
      tester,
    ) async {
      await prepare?.call(tester);
      GetIt.I.pushNewScope();
      addTearDown(GetIt.I.popScope);
      final inset = ValueNotifier<double>(0);
      addTearDown(inset.dispose);

      final Widget body;
      final isSendForm = name == 'send form';
      switch (name) {
        case 'plan step':
        case 'new plan step':
          body = _launcher(
            (context) => showPlanStepEditSheet(
              context,
              step: PlanStepSnapshot(
                id: 'step',
                title: isNewStep ? '' : 'План',
              ),
              people: const [],
              isNew: isNewStep,
            ),
          );
        case 'current line':
          final watermark = RoomReadWatermarkStore.testing();
          addTearDown(watermark.dispose);
          GetIt.I.registerSingleton<BeaconThreadsCase>(
            BeaconThreadsCase(
              _Threads(),
              _Facts(),
              _Polling(),
              _RoomHints(),
              watermark,
              RealtimeSyncCase(_Realtime()),
            ),
          );
          body = _launcher(
            (context) => showBeaconCurrentLineSheet(
              context,
              beaconId: 'request',
              initialText: 'Текущий план',
              baseRevision: 1,
            ),
          );
        case 'fact edit':
          body = _launcher(
            (context) => showFactActionsSheet(
              context,
              cubit: _FactRoom(),
              fact: BeaconFactCard(
                id: 'fact',
                beaconId: 'request',
                factText: 'Факт',
                visibility: BeaconFactCardVisibilityBits.public,
                pinnedBy: 'author',
                status: BeaconFactCardStatusBits.corrected,
                pinnedByTitle: 'Анна',
                createdAt: DateTime.utc(2026),
              ),
            ),
          );
        case 'send form':
          (_, body) = _sendFormPicker(
            onSend: () => fail('The layout check must not send'),
          );
        default:
          throw StateError('Unknown sheet: $name');
      }
      await _pumpWithInset(tester, inset, viewport, body);
      await tester.pumpAndSettle();
      final open = find.text(
        isSendForm ? l10n.forwardNextToCount(2) : 'Открыть',
      );
      await tester.tap(open.hitTestable());
      await tester.pumpAndSettle();
      if (name == 'fact edit') {
        await tester.tap(find.text(l10n.beaconRoomFactCardActionEdit));
        await tester.pumpAndSettle();
      }

      final Finder field;
      if (isPlanStep) {
        field = find.descendant(
          of: find.byKey(PlanStepEditSheet.titleFieldKey),
          matching: find.byType(EditableText),
        );
      } else {
        field = find.byType(EditableText).hitTestable();
      }
      expect(field, findsOneWidget);
      final editor = tester.widget<EditableText>(field);
      final primary = switch (name) {
        'plan step' || 'new plan step' => l10n.planEditApply,
        'send form' => l10n.forwardToCount(2),
        _ => MaterialLocalizations.of(tester.element(field)).saveButtonLabel,
      };
      final action = find.widgetWithText(
        isSendForm ? OutlinedButton : FilledButton,
        primary,
      );
      if (isNewStep || isSendForm) {
        expect(editor.controller.text, isEmpty);
      }
      if (isNewStep) {
        expect(tester.widget<FilledButton>(action).onPressed, isNull);
      }
      await tester.tap(field);
      await tester.pump();
      expect(editor.focusNode.hasFocus, isTrue);
      await tester.enterText(field, 'Черновик');
      inset.value = 300;
      await tester.pumpAndSettle();
      expect(editor.controller.text, 'Черновик');
      expect(tester.takeException(), isNull);

      final header = find.byType(TenturaSheetHeader);
      final headerCount = header.evaluate().length;
      final headerTitleCount = find
          .descendant(of: header, matching: find.text(title))
          .evaluate()
          .length;
      expect(action, findsOneWidget);
      final rect = tester.getRect(action);
      final keyboardTop =
          MediaQuery.sizeOf(tester.element(action)).height - inset.value;
      expect(
        action.hitTestable(),
        findsOneWidget,
        reason: '$primary must be hit-testable above the keyboard',
      );
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(keyboardTop));
      expect(tester.widget<ButtonStyleButton>(action).onPressed, isNotNull);
      if (isPlanStep) {
        expect(
          tester.widget(find.byKey(PlanStepEditSheet.applyKey)),
          same(tester.widget(action)),
        );
      }

      // The send form keeps its notes, so closing it asks nothing.
      if (checkEscape && !isPlanStep && !isSendForm) {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text(l10n.composerDiscardTitle), findsOneWidget);
        expect(find.text(title), findsOneWidget);
      }

      expect(headerCount, 1, reason: 'One TenturaSheetHeader is shown');
      expect(headerTitleCount, 1, reason: 'The header shows $title');
      expect(tester.takeException(), isNull);
    });
  }
}

(ForwardCubit, Widget) _sendFormPicker({
  required VoidCallback onSend,
}) {
  GetIt.I.registerSingleton<InvitationRepository>(_Invitations());
  GetIt.I.registerSingleton<UiEffectPort>(_Effects());
  final cubit = ForwardCubit(
    beaconId: 'request',
    debugSkipInitialLoad: true,
    embedded: true,
    debugInitialState: const ForwardState(
      beaconId: 'request',
      candidatesLoad: ForwardCandidatesReady(),
      candidates: [
        ForwardCandidate(
          profile: Profile(id: 'a', displayName: 'Анна'),
        ),
        ForwardCandidate(
          profile: Profile(id: 'b', displayName: 'Борис'),
        ),
      ],
      selectedIds: {'a', 'b'},
    ),
  );
  addTearDown(cubit.close);
  final body = BlocProvider<ForwardCubit>.value(
    value: cubit,
    child: ForwardRecipientPicker(
      beaconId: 'request',
      embedded: true,
      sendEnabled: true,
      onSendPressed: onSend,
    ),
  );
  return (cubit, body);
}

/// Closing the send form sends nothing, asks nothing and keeps the notes.
Future<void> checkSendFormKeepsDraft(
  WidgetTester tester, {
  required Size viewport,
}) async {
  final l10n = lookupL10n(const Locale('ru'));
  GetIt.I.pushNewScope();
  addTearDown(GetIt.I.popScope);
  final inset = ValueNotifier<double>(0);
  addTearDown(inset.dispose);
  var sends = 0;
  final (forward, body) = _sendFormPicker(onSend: () => sends++);
  await _pumpWithInset(tester, inset, viewport, body);
  await tester.pumpAndSettle();

  final open = find.text(l10n.forwardNextToCount(2));
  final field = find.byKey(ForwardSendForm.sharedNoteKey);
  await tester.tap(open.hitTestable());
  await tester.pumpAndSettle();
  await tester.enterText(field, 'Черновик');
  await tester.pumpAndSettle();
  await tester.tap(find.byType(TenturaDismissButton).hitTestable());
  await tester.pumpAndSettle();
  expect(find.text(l10n.composerDiscardTitle), findsNothing);
  expect(find.byType(ForwardSendForm), findsNothing);
  expect(sends, 0);
  expect(forward.state.note, 'Черновик');
  expect(forward.state.selectedIds, {'a', 'b'});

  await tester.tap(open.hitTestable());
  await tester.pumpAndSettle();
  expect(tester.widget<TextField>(field).controller!.text, 'Черновик');
  await tester.tap(
    find.widgetWithText(OutlinedButton, l10n.forwardToCount(2)).hitTestable(),
  );
  await tester.pumpAndSettle();
  expect(sends, 1);
}
