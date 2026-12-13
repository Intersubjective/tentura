import 'package:uuid/uuid.dart';

import 'package:tentura_server/consts/people_tag_consts.dart';
import '../entity/person_tag.dart';
import '../port/agent_operation_port.dart';
import '../port/people_tags_repository_port.dart';
import 'people_tags_case.dart';

typedef AgentTagMember = ({String personId, bool add, int source});

sealed class AgentTagEdit {
  const AgentTagEdit(this.glyph, this.color, this.members);

  String? get name;
  final String? glyph;
  final int? color;
  final List<AgentTagMember> members;
}

final class AgentTagCreate extends AgentTagEdit {
  const AgentTagCreate(this.name, super.glyph, super.color, super.members);

  @override
  final String name;
}

final class AgentTagUpdate extends AgentTagEdit {
  const AgentTagUpdate(
    this.id,
    this.name,
    super.glyph,
    super.color,
    super.members,
  );

  final String id;
  @override
  final String? name;
}

final class AgentTagsApply {
  const AgentTagsApply(this._tags, this._repository);

  final PeopleTagsCase _tags;
  final ScopedPeopleTagsRepositoryPort _repository;

  void validate(List<AgentTagEdit> edits) {
    for (final edit in edits) {
      _tags.validateFields(
        name: edit.name,
        glyph: edit.glyph,
        color: edit.color,
      );
    }
  }

  Future<AgentOperationResult> commit(
    String ownerId,
    List<AgentTagEdit> edits,
    AgentOperationPort operations,
    AgentOperationKey key,
    AgentOperationAcquired claim,
  ) {
    const uuid = Uuid();
    return _repository.withApplyUndo(
      ownerId: ownerId,
      existingIds: {
        for (final edit in edits)
          if (edit is AgentTagUpdate) edit.id,
      },
      write: () async {
        final created = <String>[];
        final members = <PersonTagMemberOp>[];
        final affected = <String>[];
        for (final edit in edits) {
          final tag = switch (edit) {
            AgentTagCreate(:final name) => await _tags.create(
              ownerId: ownerId,
              name: name,
              glyph: edit.glyph,
              color: edit.color,
              clientOpId: uuid.v4(),
            ),
            AgentTagUpdate(:final id) => await _tags.update(
              ownerId: ownerId,
              id: id,
              name: edit.name,
              glyph: edit.glyph,
              color: edit.color,
              clientOpId: uuid.v4(),
            ),
          };
          affected.add(tag.id);
          if (edit is AgentTagCreate) created.add(tag.id);
          for (final member in edit.members) {
            members.add(
              PersonTagMemberOp(
                tagId: tag.id,
                personId: member.personId,
                add: member.add,
                source: member.source,
              ),
            );
          }
        }
        for (
          var start = 0;
          start < members.length;
          start += kPersonTagMaxOpsPerCall
        ) {
          await _tags.applyMemberOps(
            ownerId: ownerId,
            ops: members.skip(start).take(kPersonTagMaxOpsPerCall).toList(),
            clientOpId: uuid.v4(),
          );
        }
        return (created: created, affected: affected);
      },
      complete: (handle, ids) async {
        final result = AgentOperationResult({'tag_ids': ids.affected});
        await operations.complete(key, claim.fence, result, undoHandle: handle);
        return result;
      },
    );
  }
}
