import '../entity/person_subject.dart';
import '../exception.dart';
import '../port/agent_operation_port.dart';
import '../port/owner_graph_transaction_port.dart';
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
  );

  final OwnerGraphTransactionPort _ownerGraph;
  final PhantomCase _people;
  final ContactCase _contacts;
  final PersonNoteCase _notes;

  Future<AgentOperationResult> commit(
    String ownerId,
    PersonEdit edit,
    AgentOperationPort operations,
    AgentOperationKey key,
    AgentOperationAcquired claim,
  ) async {
    final id = edit.subject.id;
    await operations.commitChunk(
      key,
      fence: claim.fence,
      chunkIndex: 0,
      transact: (body) => _ownerGraph.run({ownerId}, ownerId, (_) => body()),
      mutate: () async {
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
      },
      settleBudget: () async {},
    );
    return AgentOperationResult({'person_id': id});
  }
}
