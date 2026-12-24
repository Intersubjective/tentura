import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/invite_seed_attestation_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';

import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const _string = {'type': 'string'};
const _list = {'type': 'array', 'items': _string, 'maxItems': 100};
const _phantom = {'phantom_id': _string};
const _pair = {..._phantom, 'user_id': _string};
const _id = {'id': _string};
const _name = {'addressee_name': _string};
const _subject = {'subject_id': _string};
const _notFound = McpPrivateWriteRefusal({'code': 'not_found'});
const _unavailable = McpPrivateWriteRefusal({'code': 'phantom_unavailable'});

enum InvitationWrite {
  create(
    'invitation_create',
    'Create an ordinary invitation without sending it',
    _name,
    outward: true,
  ),
  rename('invitation_update', 'Rename my pending invitation', {
    ..._id,
    ..._name,
  }),
  delete(
    'invitation_delete',
    'Revoke my pending invitation',
    _id,
    destructive: true,
  ),
  accept(
    'invitation_accept',
    'Accept the invitation and connect with its issuer',
    _id,
    outward: true,
  ),
  rotate(
    'phantom_invite_rotate',
    'Invalidate the old personal link and prepare a new one',
    _phantom,
    outward: true,
    destructive: true,
  ),
  skip('invite_seed_prompt_skip', 'Skip my invite routing prompt', _subject),
  answer('invite_seed_prompt_answer', 'Answer my invite routing prompt', {
    ..._subject,
    'slugs': _list,
  }, outward: true),
  link(
    'phantom_link',
    'Propose a link to an account in my Field',
    _pair,
    outward: true,
  ),
  unlink(
    'phantom_unmerge',
    'Undo a link or withdraw a proposal',
    _phantom,
    destructive: true,
  ),
  acknowledge(
    'joiner_review_acknowledge',
    'Dismiss reviewed proposals without answering',
    {'proposal_ids': _list, 'owner_ids': _list},
  ),
  respond(
    'phantom_link_proposal_answer',
    'Confirm or decline a proposed link to me',
    {
      ..._id,
      'answer': {
        'type': 'string',
        'enum': ['confirm', 'decline'],
      },
    },
    outward: true,
  ),
  removeMe(
    'phantom_link_proposal_remove_me',
    'Remove me from other people’s maps',
    {},
    destructive: true,
    outward: true,
  ),
  hide('phantom_hide', 'Hide a shared entry from my map', _phantom),
  unhide('phantom_unhide', 'Restore a shared entry I hid', _phantom),
  dismiss('phantom_hint_dismiss', 'Dismiss a link suggestion on my map', _pair),
  request(
    'phantom_request_removal',
    'Ask the owner to remove a shared entry',
    _phantom,
    outward: true,
  ),
  copy(
    'phantom_add_to_my_map',
    'Copy just the shared name to my map',
    _phantom,
  ),
  invite(
    'phantom_invite_from_shared',
    'Copy the shared name and prepare a personal link',
    _phantom,
    outward: true,
  );

  const InvitationWrite(
    this.suffix,
    this.title,
    this.fields, {
    this.outward = false,
    this.destructive = false,
  });
  final String suffix;
  final String title;
  final Map<String, Object?> fields;
  final bool outward;
  final bool destructive;
  String get tool => 'tentura_$suffix';
  bool get shared =>
      this == copy || this == invite || this == hide || this == request;
  bool get anonymous => this == respond || this == removeMe;
  bool get personalLink => this == rotate || this == invite;
  bool get bearerId =>
      this == create || this == rename || this == delete || this == accept;

  Iterable<String> get requiredFields =>
      this == answer ? _subject.keys : fields.keys;

  void validate(Map<String, Object?> args) {
    if (!args.keys.every(fields.containsKey) ||
        !requiredFields.every(args.containsKey)) {
      throw const FormatException('Unexpected arguments');
    }
    for (final MapEntry(:key, :value) in args.entries) {
      if (fields[key] == _list) {
        if (value is! List<Object?> ||
            value.length > 100 ||
            value.any((e) => e is! String || e.contains('\u0000'))) {
          throw const FormatException('Expected a bounded string list');
        }
      } else if (value is! String ||
          value.contains('\u0000') ||
          (key == 'answer' && value != 'confirm' && value != 'decline')) {
        throw const FormatException('Invalid invitation argument');
      }
    }
  }
}

final invitationWrites = {
  for (final edit in InvitationWrite.values) edit.tool: edit,
};

Map<String, McpPrincipalTool> mcpInvitationWrites({
  required InvitationCase invitations,
  required Future<String?> Function(String, String) invitationByDigest,
  required PhantomCase people,
  required PhantomMergeCase merges,
  required InviteSeedAttestationCase seeds,
}) => {
  for (final edit in InvitationWrite.values)
    edit.tool: (
      title: edit.title,
      requiredScopes: [
        'people.write',
        if (edit == InvitationWrite.accept) 'trust.write',
      ],
      readOnlyHint: false,
      destructiveHint: edit.destructive,
      openWorldHint: edit.outward,
      inputSchema: {
        'type': 'object',
        'properties': {
          'operation_id': _string,
          if (edit.outward || edit.destructive) 'confirm': {'type': 'boolean'},
          ...edit.fields,
        },
        'required': ['operation_id', ...edit.requiredFields],
        'additionalProperties': false,
      },
      outputSchema: {
        'type': 'object',
        'properties': {..._id, if (edit.personalLink) 'code': _string},
        'required': ['id', if (edit.personalLink) 'code'],
      },
      invoke: (agent, args) async {
        final owner = agent.user.id;
        String text(String key) => switch (args[key]) {
          final String value => value,
          _ => throw const FormatException('Missing string'),
        };
        List<String> list(String key) => switch (args[key]) {
          final List<Object?> values => values.whereType<String>().toList(),
          _ => throw const FormatException('Missing list'),
        };
        late final id = text('id');
        late final phantom = text('phantom_id');
        late final subject = text('subject_id');
        late final name = text('addressee_name');
        late final complete = switch (args['beforeCommit']) {
          final Future<void> Function(String) callback => callback,
          _ => throw StateError('Expected operation completion'),
        };
        try {
          // The claim already matched the business arguments. Echo a supplied
          // code, or recover the original from the issuer's invitations.
          if (args['replay'] case AgentOperationDone(:final result)) {
            if (edit.bearerId) {
              if (edit != InvitationWrite.create) return {'id': id};
              if (result.fields['invitation_digest'] case final String digest) {
                final code = await invitationByDigest(owner, digest);
                if (code == null) throw _notFound;
                return {'id': code};
              }
              // Operations completed before redaction stored the ID itself.
              return result.fields;
            }
            // Re-read the current personal link, never mint on replay.
            final person = result.fields['id'];
            if (person is! String) throw _unavailable;
            final links = await people.phantomInviteEnsureBatch(
              ownerId: owner,
              ids: [person],
              createMissing: false,
            );
            final code = links.single.code;
            if (code == null) throw _unavailable;
            return {'id': person, 'code': code};
          }
          switch (edit) {
            case InvitationWrite.create:
              final invitation = await invitations.create(
                userId: owner,
                addresseeName: name,
              );
              return {'id': invitation.id};
            case InvitationWrite.rename:
              await invitations.update(
                invitationId: id,
                userId: owner,
                addresseeName: name,
              );
              return {'id': id};
            case InvitationWrite.delete:
              if (!await invitations.delete(invitationId: id, userId: owner)) {
                throw _notFound;
              }
              return {'id': id};
            case InvitationWrite.accept:
              final result = await invitations.accept(
                invitationId: id,
                userId: owner,
                reportExpiry: true,
              );
              if (!result.isConsumed) throw _notFound;
              return {'id': id};
            case InvitationWrite.rotate:
              return {
                'id': phantom,
                'code': await people.saveInvite(
                  ownerId: owner,
                  id: phantom,
                  rotate: true,
                ),
              };
            case InvitationWrite.skip:
              await seeds.skip(actorId: owner, subjectId: subject);
              return {'id': subject};
            case InvitationWrite.answer:
              await seeds.answer(
                actorId: owner,
                subjectId: subject,
                slugs: args.containsKey('slugs') ? list('slugs') : null,
              );
              return {'id': subject};
            case InvitationWrite.link:
              await merges.link(
                ownerId: owner,
                phantomId: phantom,
                userId: text('user_id'),
              );
            case InvitationWrite.unlink:
              await merges.unmerge(ownerId: owner, phantomId: phantom);
            case InvitationWrite.acknowledge:
              await merges.acknowledgeJoinerReview(
                userId: owner,
                proposalIds: list('proposal_ids').toSet(),
                ownerIds: list('owner_ids').toSet(),
                dismissProposals: true,
              );
              return {'id': owner};
            case InvitationWrite.respond:
              await merges.answerLinkProposal(
                id: id,
                userId: owner,
                confirm: text('answer') == 'confirm',
                beforeCommit: () => complete(id),
              );
              return {'id': id};
            case InvitationWrite.removeMe:
              await merges.removeFromMaps(
                owner,
                beforeCommit: () => complete(owner),
              );
              return {'id': owner};
            case InvitationWrite.hide:
              await people.hideSharedEntry(viewerId: owner, id: phantom);
            case InvitationWrite.unhide:
              await people.unhideSharedEntry(viewerId: owner, id: phantom);
            case InvitationWrite.dismiss:
              await people.dismissLinkHint(
                ownerId: owner,
                phantomId: phantom,
                userId: text('user_id'),
              );
            case InvitationWrite.request:
              await people.requestRemoval(viewerId: owner, id: phantom);
            case InvitationWrite.copy:
              return {
                'id': await people.addToMyMap(viewerId: owner, id: phantom),
              };
            case InvitationWrite.invite:
              final copy = await people.prepareSharedInvite(
                viewerId: owner,
                id: phantom,
              );
              return {'id': copy.id, 'code': copy.code};
          }
          return {'id': phantom};
        } on PhantomJoiningException {
          throw const McpPrivateWriteRefusal({'code': 'phantom_joining'});
        } on IdNotFoundException {
          if (edit == InvitationWrite.link ||
              edit == InvitationWrite.unlink ||
              edit == InvitationWrite.rotate ||
              edit == InvitationWrite.dismiss) {
            throw _unavailable;
          }
          throw _notFound;
        } on UnauthorizedException {
          throw _notFound;
        } on InvitationWrongException catch (e) {
          if (e.reason == InvitationWrongReason.expired) {
            throw const McpPrivateWriteRefusal({'code': 'expired'});
          }
          throw _notFound;
        } on RateLimitedException {
          throw const McpPrivateWriteRefusal({'code': 'rate_limited'});
        } on PhantomCapReachedException {
          throw const McpPrivateWriteRefusal({'code': 'cap_reached'});
        } on ExceptionBase catch (error) {
          if (error is IdWrongException ||
              error.code is CapabilityExceptionCodes) {
            throw const McpPrivateWriteRefusal({'code': 'conflict'});
          }
          rethrow;
        }
      },
    ),
};
