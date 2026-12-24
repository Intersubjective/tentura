import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/private_avatar_repository_port.dart';
import 'package:tentura_server/domain/use_case/capability_case.dart';
import 'package:tentura_server/domain/use_case/contact_case.dart';
import 'package:tentura_server/domain/use_case/invite_seed_attestation_case.dart';
import 'package:tentura_server/domain/use_case/person_note_case.dart';

import '../phantom_import_input.dart';
import 'mcp_person_update.dart' show mcpPersonIdPattern;
import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

enum _Edit {
  forget('contact_delete', 'Remove my private contact name', delete: true),
  note('person_note_delete', 'Remove my private note', delete: true),
  photo('person_photo_delete', 'Remove my private photo', delete: true),
  label('person_private_labels_set', 'Replace my private capability labels'),
  share(
    'capability_set_viewer_visible',
    'Replace labels visible to this person',
    outward: true,
  ),
  attest(
    'seed_routing_attestation',
    'Replace or withdraw my invite routing attestation',
    outward: true,
  ),
  join('context_add', 'Add a personal context'),
  leave('context_delete', 'Remove a personal context', delete: true);

  const _Edit(
    this.suffix,
    this.title, {
    this.delete = false,
    this.outward = false,
  });
  final String suffix;
  final String title;
  final bool delete;
  final bool outward;
  String get tool => 'tentura_$suffix';
  bool get context => this == join || this == leave;
  bool get labels => outward || this == label;
}

/// Outward edits always require approval. Private edits still claim an
/// operation for replay, but must never consume the outward budget.
final _edits = {for (final edit in _Edit.values) edit.tool: edit};
bool? knowledgeEditIsOutward(String name) => _edits[name]?.outward;

const _string = {'type': 'string'};
const _unavailable = McpPrivateWriteRefusal({'code': 'person_unavailable'});

Map<String, McpPrincipalTool> mcpKnowledgeWrites({
  required ContactCase contacts,
  required PersonNoteCase notes,
  required PrivateAvatarRepositoryPort avatars,
  required CapabilityCase capabilities,
  required InviteSeedAttestationCase seeds,
  required Future<bool> Function(String, String) visible,
  required Future<int> Function(String, String, {required bool add})
  setMembership,
}) => {
  for (final edit in _edits.values)
    edit.tool: (
      title: edit.title,
      requiredScopes: const ['people.write'],
      readOnlyHint: false,
      destructiveHint: edit.delete,
      openWorldHint: edit.outward,
      inputSchema: {
        'type': 'object',
        'properties': {
          'operation_id': _string,
          if (edit.delete || edit.outward) 'confirm': {'type': 'boolean'},
          if (edit.context)
            'name': {'type': 'string', 'minLength': 3, 'maxLength': 32}
          else
            'person_id': _string,
          if (edit.labels) 'slugs': {'type': 'array', 'items': _string},
        },
        'required': [
          'operation_id',
          if (edit.context) 'name' else 'person_id',
          if (edit.labels) 'slugs',
        ],
        'additionalProperties': false,
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          if (edit.context)
            'context_count': {'type': 'integer'}
          else
            'person_id': _string,
        },
        'required': [if (edit.context) 'context_count' else 'person_id'],
      },
      invoke: (agent, args) async {
        final owner = agent.user.id;
        if (edit.context) {
          final name = args['name'];
          if (name is! String ||
              name.runes.length < 3 ||
              name.runes.length > 32 ||
              name.contains('\u0000')) {
            throw const McpPrivateWriteRefusal({'code': 'invalid_context'});
          }
          return {
            'context_count': await setMembership(
              owner,
              name,
              add: edit == _Edit.join,
            ),
          };
        }
        final id = args['person_id'];
        if (id is! String || !mcpPersonIdPattern.hasMatch(id)) {
          throw _unavailable;
        }
        final subject = id.startsWith('PH')
            ? PersonSubject.phantom(id)
            : PersonSubject.user(id);
        // Phantom deletes are scoped to the owner's own rows. For accounts,
        // a private record can outlive the person's visibility in the Field.
        if (edit.labels && subject.userId == null) throw _unavailable;
        if (subject.userId != null &&
            (edit.labels || edit == _Edit.note || edit == _Edit.photo) &&
            !await visible(owner, id)) {
          throw _unavailable;
        }
        try {
          if (edit.labels && args['slugs'] == null) {
            throw const IdWrongException();
          }
          final slugs = readContactValues(args['slugs']);
          switch (edit) {
            case _Edit.forget:
              if (!await contacts.delete(viewerId: owner, subjectId: id)) {
                throw _unavailable;
              }
            case _Edit.note:
              if (!await notes.delete(owner, subject)) throw _unavailable;
            case _Edit.photo:
              if (!await avatars.remove(ownerId: owner, subject: subject)) {
                throw _unavailable;
              }
            case _Edit.label:
              await capabilities.upsertPrivateLabel(
                observerId: owner,
                subjectId: id,
                slugs: slugs,
              );
            case _Edit.share:
              await capabilities.setViewerVisible(
                observerId: owner,
                subjectId: id,
                slugs: slugs,
              );
            case _Edit.attest:
              if (slugs.isEmpty) {
                await seeds.withdraw(actorId: owner, subjectId: id);
              } else {
                await seeds.replaceAttestation(
                  actorId: owner,
                  subjectId: id,
                  slugs: slugs,
                );
              }
            case _Edit.join || _Edit.leave:
              throw StateError('Expected a person edit');
          }
          return {'person_id': id};
        } on ExceptionBase catch (error) {
          throw McpPrivateWriteRefusal({'code': '${error.code.codeNumber}'});
        }
      },
    ),
};
