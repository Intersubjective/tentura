import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';

import 'package:tentura/domain/entity/beacon_kind.dart';

import '../../support/remote_wire_harness.dart';
import 'copy_existing_action_test_support.dart';

// The server copy mutation is a prerequisite and its contract is open. This
// double accepts any mutation that carries the chosen Post's ID, whatever its
// name, other than the blank create and draft update. The one assumption: it
// returns the new draft's ID, as a scalar or as an object's `id`/`beaconId`.
class _PostCopyWire extends CopyEditorWire {
  _PostCopyWire({super.postSourceIsDraft});

  static const copiedDraftId = 'Bcopiedpost1';
  final copyOperationNames = <String>[];

  Iterable<WireSent> get copies => sent.where(
    (call) => copyOperationNames.contains(call.operationName),
  );

  @override
  Map<String, dynamic> beacon(String id) => id == copiedDraftId
      ? {
          ...super.beacon(savedPostId),
          'id': id,
          'description': postSourceBody,
          'post_lifetime_hours': 24,
        }
      : super.beacon(id);

  @override
  Map<String, dynamic> selectResponse(
    String document,
    Map<String, dynamic> data,
  ) {
    super.selectResponse(document, data);
    final operation = parseString(
      document,
    ).definitions.whereType<OperationDefinitionNode>().single;
    final call = sent.last;
    if (operation.type != OperationType.mutation ||
        const {'BeaconCreate', 'PostUpdateDraft'}.contains(
          call.operationName,
        ) ||
        !_scalarValues(call.variables).contains(postSourceId)) {
      return data;
    }
    // Ferry also selects `__typename` on the operation root.
    final field = operation.selectionSet.selections
        .whereType<FieldNode>()
        .singleWhere((node) => node.name.value != '__typename');
    copyOperationNames.add(call.operationName);
    final selections = field.selectionSet?.selections.whereType<FieldNode>();
    return {
      (field.alias ?? field.name).value: selections == null
          ? copiedDraftId
          : {
              '__typename': 'v2_Beacon',
              for (final selected in selections)
                if (const {'id', 'beaconId'}.contains(selected.name.value))
                  (selected.alias ?? selected.name).value: copiedDraftId,
            },
    };
  }
}

Iterable<Object?> _scalarValues(Object? value) sync* {
  if (value is Map<String, dynamic>) {
    yield* _scalarValues(value.values);
  } else if (value is Iterable<Object?>) {
    for (final item in value) {
      yield* _scalarValues(item);
    }
  } else {
    yield value;
  }
}

void main() {
  testWidgets(
    'the first edit copies the chosen Post once and both edits save to the returned draft',
    (tester) async {
      final wire = _PostCopyWire();
      await withCopyEditor(tester, wire, (router) async {
        await openNewEditor(tester, router, BeaconKind.post);
        await pickSource(tester, BeaconKind.post);
        await waitForEditorState(
          tester,
          () =>
              postBodyField.evaluate().length == 1 &&
              fieldText(tester, postBodyField) == postSourceBody,
          description:
              'The chosen Post body should populate the editor before typing',
        );
        await settleEditor(tester);
        // Outlast the Post autosave delay on both the real and the test clock.
        await Future<void>.delayed(const Duration(milliseconds: 1700));
        await tester.pump(const Duration(milliseconds: 1700));
        await settleEditor(tester);
        expect(
          wire.mutations,
          isEmpty,
          reason: 'Picking a Post must not copy or save it before an edit',
        );
        expect(wire.copies, isEmpty);

        for (final (index, body) in [
          'hello again',
          'hello again, everyone',
        ].indexed) {
          await tester.enterText(postBodyField, body);
          await tester.pump(const Duration(milliseconds: 1550));
          await waitForEditorState(
            tester,
            () =>
                wire.mutations.length >= index + 2 &&
                wire
                    .calls('PostUpdateDraft')
                    .any(
                      (call) => call.variables['body'] == body,
                    ),
            description: 'Editing the copy should save "$body" to its draft',
          );
          expect(wire.calls('BeaconCreate'), isEmpty);
          expect(wire.copies, hasLength(1));
          final copy = wire.copies.single;
          expect(_scalarValues(copy.variables), contains(postSourceId));
          final saves = wire.calls('PostUpdateDraft');
          expect(saves, hasLength(index + 1));
          expect(saves.last.variables['id'], _PostCopyWire.copiedDraftId);
          expect(saves.last.variables['body'], body);
          expect(
            wire.sent.indexOf(copy),
            lessThan(wire.sent.indexOf(saves.first)),
          );
          expect(wire.mutations, hasLength(index + 2));
        }
      });
    },
  );

  testWidgets(
    'going to recipients without editing saves the closed forwarding and lifetime to the copy',
    (tester) async {
      // A draft source reports a non-default lifetime, so a lost one shows.
      final wire = _PostCopyWire(postSourceIsDraft: true);
      await withCopyEditor(tester, wire, (router) async {
        await openNewEditor(tester, router, BeaconKind.post);
        await pickSource(tester, BeaconKind.post);
        await waitForEditorState(
          tester,
          () =>
              postBodyField.evaluate().length == 1 &&
              fieldText(tester, postBodyField) == postSourceBody,
          description: 'The chosen Post body should populate the editor',
        );
        await settleEditor(tester);

        await tester.tap(postNextButton);
        await waitForEditorState(
          tester,
          () => wire.calls('PostUpdateDraft').isNotEmpty,
          description: 'The copy should receive the settings the editor shows',
        );

        expect(wire.copies, hasLength(1));
        final save = wire.calls('PostUpdateDraft').single.variables;
        expect(save['id'], _PostCopyWire.copiedDraftId);
        expect(save['body'], postSourceBody);
        expect(save['forwardPolicy'], BeaconForwardPolicyValue.closed.value);
        expect(save['lifetimeHours'], 24);
      });
    },
  );
}
