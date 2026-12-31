import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_create/ui/screen/beacon_create_screen.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';

import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/people_tags_widget_harness.dart';
import '../forward/support/forward_screen_wire_harness.dart';
import '../forward/support/picker_add_person_driver.dart';

import '../../support/remote_wire_harness.dart';
import 'copy_existing_action_test_support.dart';

const _recipients = {'Uanna0000001', 'Uboris000001'};
const _notes = {'Uanna0000001': 'Could you bring a trolley?'};

class _SlowCandidatesWire extends CopyEditorWire {
  final releaseCandidates = Completer<void>();
  final peopleWire = ForwardScreenWire(people: []);

  @override
  Map<String, dynamic> beacon(String id) => {
    ...super.beacon(id),
    if (id == savedRequestId) ...{
      'title': 'Move a piano',
      'description': 'Two flights of stairs, this weekend.',
    },
  };

  @override
  Future<Map<String, dynamic>> respond(WireSent call) async {
    if ([
      'PhantomCreate',
      'ConstellationFieldFetch',
      'InvitationCreate',
      'InvitationTtl',
    ].contains(call.operationName)) {
      return peopleWire.respond(call);
    }
    if (call.operationName != 'ForwardCandidatesFetch') {
      return super.respond(call);
    }
    await releaseCandidates.future;
    return {
      'forwardCandidates': [
        for (final id in _recipients)
          {
            '__typename': 'v2_user',
            'id': id,
            'displayName': id == 'Uanna0000001' ? 'Анна' : 'Борис',
            'handle': null,
            'description': '',
            'my_vote': 1,
            'trusts_viewer': true,
            'is_mutual_friend': true,
            'shares_active_context': true,
            'scores': <Object>[],
            'image': null,
            'user_presence': null,
            'user_availability': null,
          },
      ],
    };
  }
}

void main() {
  for (final (locale, size, scale) in pickerLayouts) {
    final l10n = lookupL10n(locale);
    final label =
        '${locale.languageCode} ${size.width.toInt()}×${size.height.toInt()}';
    testWidgets(
      '$label Request draft keeps its picks and notes when adding a personal contact',
      (tester) async {
        final wire = _SlowCandidatesWire()..releaseCandidates.complete();
        final mutations = <WireSent>[];
        await withCopyEditor(
          tester,
          wire,
          (router) async {
            final picker = find.byType(ForwardRecipientPicker);
            unawaited(
              router.createBeacon(
                draftId: savedRequestId,
                initialTab: kBeaconCreateTabRecipients,
                initialRecipientIds: _recipients,
                initialNotes: _notes,
              ),
            );
            Future<void> settle() => settleEditor(tester);
            await waitForEditorState(
              tester,
              () =>
                  picker.evaluate().isNotEmpty &&
                  tester
                          .element(picker)
                          .read<ForwardCubit>()
                          .state
                          .candidatesLoad
                      is ForwardCandidatesReady,
              description:
                  'The Request draft and its wire recipients have loaded',
            );
            final route = ModalRoute.of(tester.element(picker))!;
            void expectDraftAndPicks() {
              expect(picker, findsOneWidget);
              expect(ModalRoute.of(tester.element(picker)), same(route));
              expect(route.isCurrent, isTrue);
              final create = tester
                  .element(find.byType(BeaconCreateScreen))
                  .read<BeaconCreateCubit>()
                  .state;
              expect(create.draftId, savedRequestId);
              expect(create.title, 'Move a piano');
              expect(
                create.description,
                'Two flights of stairs, this weekend.',
              );
              expect(create.isLive, isFalse);
              final forward = tester.element(picker).read<ForwardCubit>().state;
              expect(forward.selectedIds, _recipients);
              expect(forward.perRecipientNotes, _notes);
              expect(
                forward.candidates.map((row) => row.id),
                isNot(contains(ForwardScreenWire.createdPhantomId)),
              );
              expect(find.text(pickerNewPerson), findsNothing);
              expect(tester.takeException(), isNull);
            }

            expectDraftAndPicks();
            final before = mutations.length;
            await openPickerAddPerson(tester, l10n, settle);
            expect(tester.takeException(), isNull);
            await closePickerAddPerson(tester, l10n, settle);
            expectDraftAndPicks();
            expect(mutations.skip(before), isEmpty);
            expect(pickerSavedOnlyNotice(l10n), findsNothing);
            await openPickerAddPerson(tester, l10n, settle);
            await savePickerPerson(tester, l10n, settle);
            expectDraftAndPicks();
            final after = mutations.skip(before).toList();
            expect(after.map((call) => call.operationName), ['PhantomCreate']);
            expect(after.single.variables['name'], pickerNewPerson);
            expectPickerSavedOnlyMessage(
              tester,
              l10n,
              checkOnScreen: scale == 1.3,
            );
            await tapPickerAction(
              tester,
              pickerPublicationInvite(l10n, skipOffstage: false),
              settle,
            );
            final dialog = find.byType(TenturaConfirmDialog);
            expect(dialog, findsOneWidget);
            expect(
              find.descendant(
                of: dialog,
                matching: find.text(
                  l10n.beaconCreateInviteMakeLiveConfirmTitle,
                ),
              ),
              findsOneWidget,
            );
            // The editor footer has the same label as the dialog action.
            expect(
              find.descendant(
                of: dialog,
                matching: find.text(l10n.beaconMakeLiveWithoutSending),
              ),
              findsOneWidget,
            );
            expect(find.text(l10n.personCreateTitle), findsNothing);
            expect(mutations.skip(before).map((call) => call.operationName), [
              'PhantomCreate',
            ]);
            expect(tester.takeException(), isNull);
          },
          locale: locale,
          surface: size,
          textScale: scale,
          showFeedback: true,
          registerRemote: (remote, _) {
            registerEmptyPeopleTags();
            GetIt.I
              ..registerSingleton<PhantomRepositoryPort>(
                PhantomRepository(remote),
              )
              ..registerSingleton<ConstellationRepositoryPort>(
                ConstellationRepository(remote),
              )
              ..registerSingleton<InvitationRepository>(
                InvitationRepository(remote),
                dispose: (repo) => repo.dispose(),
              );
          },
          onOperation: (call, document) {
            if (document.trimLeft().startsWith('mutation ')) {
              mutations.add(call);
            }
          },
        );
      },
    );
  }

  testWidgets(
    'closing a Request before its people load returns the original picks and notes',
    (tester) async {
      final wire = _SlowCandidatesWire();
      final returned = <({Set<String> ids, Map<String, String> notes})>[];
      await withCopyEditor(tester, wire, (router) async {
        try {
          unawaited(
            router.createBeacon(
              draftId: savedRequestId,
              initialTab: kBeaconCreateTabRecipients,
              initialRecipientIds: _recipients,
              initialNotes: _notes,
              onRecipientsChanged: (ids, notes) =>
                  returned.add((ids: Set.of(ids), notes: Map.of(notes))),
            ),
          );
          final loading = find.descendant(
            of: find.byType(ForwardRecipientPicker),
            matching: find.byType(TenturaCircularProgress),
          );
          final close = find
              .widgetWithIcon(IconButton, Icons.close)
              .hitTestable();
          await waitForEditorState(
            tester,
            () =>
                close.evaluate().isNotEmpty &&
                wire.calls('ForwardCandidatesFetch').isNotEmpty &&
                loading.evaluate().isNotEmpty,
            description: 'The recipients picker should be awaiting candidates',
          );
          expect(returned, isEmpty);

          expect(tester.widget<IconButton>(close).tooltip, 'Закрыть');
          await tester.tap(close);
          await waitForEditorState(
            tester,
            () => find.byType(BeaconCreateScreen).evaluate().isEmpty,
            description: 'Close should leave without waiting for the people',
          );
          await settleEditor(tester);

          expect(returned, hasLength(1));
          expect(returned.single.ids, _recipients);
          expect(returned.single.notes, _notes);
        } finally {
          wire.releaseCandidates.complete();
        }
      }, locale: const Locale('ru'));
    },
  );
}
