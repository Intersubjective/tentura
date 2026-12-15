import 'dart:typed_data';

import '../entity/person_subject.dart';
import '../exception.dart';
import '../port/agent_operation_port.dart';
import '../port/owner_graph_transaction_port.dart';
import '../port/private_avatar_repository_port.dart';
import '../util/agent_operation_digest.dart';
import 'contact_case.dart';
import 'person_note_case.dart';
import 'phantom_case.dart';

sealed class PersonEdit {
  const PersonEdit(this.subject, this.note);
  final PersonSubject subject;
  final String? note;
}

final class PhantomEdit extends PersonEdit {
  PhantomEdit(
    String id, {
    this.name,
    this.emoji,
    this.emails,
    this.capabilities,
    String? note,
  }) : super(PersonSubject.phantom(id), note);

  final String? name;
  final String? emoji;
  final List<String>? emails;
  final List<String>? capabilities;
}

final class ContactEdit extends PersonEdit {
  ContactEdit(String id, {this.contactName, String? note})
    : super(PersonSubject.user(id), note);

  final String? contactName;
}

/// The field writes join one owner transaction with the operation effect.
final class AgentPersonUpdate {
  const AgentPersonUpdate(
    this._ownerGraph,
    this._people,
    this._contacts,
    this._notes,
    this._avatars,
  );

  final OwnerGraphTransactionPort _ownerGraph;
  final PhantomCase _people;
  final ContactCase _contacts;
  final PersonNoteCase _notes;
  final PrivateAvatarRepositoryPort _avatars;

  Future<AgentOperationResult> commit(
    String ownerId,
    PersonEdit edit,
    AgentOperationPort operations,
    AgentOperationKey key,
    AgentOperationAcquired claim, {
    Future<Uint8List> Function()? preparePhoto,
  }) async {
    final id = edit.subject.id;
    final result = AgentOperationResult({'person_id': id});
    Future<List<AgentOperationEffect>> mutate() async {
      switch (edit) {
        case PhantomEdit(
          :final name,
          :final emoji,
          :final emails,
          :final capabilities,
        ):
          if (name != null || emoji != null) {
            await _people.patchProfile(
              ownerId: ownerId,
              id: id,
              name: name,
              emoji: emoji,
            );
          }
          if (emails != null) {
            await _people.phantomContactsSet(
              ownerId: ownerId,
              id: id,
              emails: emails,
              keepContacts: true,
            );
          }
          if (capabilities != null) {
            await _people.setCapabilityLabels(
              ownerId: ownerId,
              id: id,
              slugs: capabilities,
            );
          }
        case ContactEdit(:final contactName):
          if (contactName != null) {
            await _contacts.set(
              viewerId: ownerId,
              subjectId: id,
              contactName: contactName,
            );
          }
      }
      if (edit.note case final note?) {
        if (!await _notes.upsert(ownerId, edit.subject, note)) {
          throw const IdNotFoundException();
        }
      }
      return [
        AgentOperationEffect(
          kind: edit is PhantomEdit
              ? AgentEffectKind.phantom
              : AgentEffectKind.contact,
          entityId: id,
          outcome: AgentEffectOutcome.updated,
        ),
      ];
    }

    if (preparePhoto != null) {
      try {
        final photo = await preparePhoto();
        await _avatars.put(
          ownerId: ownerId,
          subject: edit.subject,
          bytes: Stream.value(photo),
          publication: (
            retryKey: deriveAgentOperationKey(
              key.grantId,
              key.tool,
              key.operationId,
              0,
              56,
            ),
            commit: () async {
              final effects = await mutate();
              await operations.complete(
                key,
                claim.fence,
                result,
                effects: effects,
              );
            },
          ),
        );
      } on AgentOperationStaleFence {
        rethrow;
      } on Object {
        // Publication has rolled back; only a still-live claim can be released.
        await operations.releaseForRetry(key, claim.fence);
        rethrow;
      }
      return result;
    }

    await operations.commitChunk(
      key,
      fence: claim.fence,
      chunkIndex: 0,
      transact: (body) => _ownerGraph.run({ownerId}, ownerId, (_) => body()),
      mutate: mutate,
      settleBudget: () async {},
    );
    return result;
  }
}
