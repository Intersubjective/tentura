import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_create/ui/screen/beacon_create_screen.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';

import '../../support/remote_wire_harness.dart';
import 'copy_existing_action_test_support.dart';

const _recipients = {'Uanna0000001', 'Uboris000001'};
const _notes = {'Uanna0000001': 'Could you bring a trolley?'};

class _SlowCandidatesWire extends CopyEditorWire {
  final releaseCandidates = Completer<void>();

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
