import 'package:tentura_root/consts.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/domain/capability/capability_tag.dart';
import 'package:tentura_server/domain/coordination/withdraw_reason.dart';
import 'package:tentura_server/domain/entity/beacon_entity.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/policy/beacon_kind_policy.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/use_case/agent_bearer_case.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/domain/util/agent_operation_digest.dart';

import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const mcpRequestPublishName = 'tentura_request_publish';
const _draft = 'tentura_request_draft';
const mcpOfferWithdrawName = 'tentura_offer_withdraw';
const _string = {'type': 'string'};
const _outward = {
  'operation_id': _string,
  'confirm': {'type': 'boolean'},
  'request_id': _string,
};
const _text = {
  'title': {
    'type': 'string',
    'minLength': kTitleMinLength,
    'maxLength': kBeaconTitleMaxLength,
  },
  'description': {'type': 'string', 'maxLength': kBeaconDescriptionMaxLength},
};
const _statuses = {
  'enough_help': BeaconStatus.enoughHelp,
  'open': BeaconStatus.open,
};
const _draftFields = {
  'operation_id': _string,
  'request_id': _string,
  ..._text,
  'needs': {
    'type': 'array',
    'items': {'enum': kCapabilitySlugOrder},
  },
  'primary_need': {'enum': kCapabilitySlugOrder},
};
const _unavailable = McpPrivateWriteRefusal({'code': 'request_unavailable'});
typedef _Json = Map<String, Object?>;

final class McpRequestWrites {
  const McpRequestWrites(
    this._beacons,
    this._coordination,
    this._offers,
    this._forwards,
    this._repository,
    this._operations,
    this._work,
    this._copiedFactTextsForPublication,
  );

  final BeaconCase _beacons;
  final CoordinationCase _coordination;
  final HelpOfferCase _offers;
  final ForwardCase _forwards;
  final BeaconRepositoryPort _repository;
  final AgentOperationPort _operations;
  final MutatingUnitOfWorkPort _work;
  final Future<List<String>> Function(String) _copiedFactTextsForPublication;

  Map<String, McpPrincipalTool> get tools => {
    _draft: _tool(
      'Save a private Request draft',
      _draftFields,
      const ['operation_id', 'title'],
      _saveDraft,
      outward: false,
    ),
    mcpRequestPublishName: _tool(
      'Publish my Request draft',
      _outward,
      const ['request_id'],
      _publish,
    ),
    'tentura_request_update': _tool(
      'Edit my published Request text or change its help status',
      {
        ..._outward,
        ..._text,
        'status': {'enum': _statuses.keys.toList()},
      },
      const ['request_id'],
      _update,
    ),
    'tentura_share_cancel': _responseTool(
      'Cancel my Request share and revoke its pre-approval',
      fields: const {'recipient_id': _string},
      requiredFields: const ['recipient_id'],
      negative: true,
      respond: (owner, id, args) async {
        final recipient = args['recipient_id'];
        if (recipient is! String) {
          throw const FormatException('Expected recipient_id');
        }
        if (!await _forwards.cancelRequestShare(
          beaconId: id,
          senderId: owner,
          recipientId: recipient,
        )) {
          throw _unavailable;
        }
      },
    ),
    'tentura_offer_help': _responseTool(
      'Offer help on a Request',
      fields: const {'message': _string},
      respond: (owner, id, args) async {
        final message = args['message'];
        if (message is! String? ||
            (message == null && args.containsKey('message'))) {
          throw const FormatException('Expected a message string');
        }
        await _offers.offerHelp(
          beaconId: id,
          userId: owner,
          message: message ?? '',
        );
      },
    ),
    mcpOfferWithdrawName: _responseTool(
      'Withdraw my help offer',
      fields: {
        'reason': {
          'type': 'string',
          'enum': kAllowedWithdrawReasonKeys.toList(),
        },
      },
      requiredFields: const ['reason'],
      negative: true,
      respond: (owner, id, args) {
        final reason = args['reason'];
        if (reason is! String) throw const FormatException('Expected reason');
        return _offers.withdraw(
          beaconId: id,
          userId: owner,
          withdrawReason: reason,
        );
      },
    ),
    'tentura_cant_help': _responseTool(
      'Decline a Request I received',
      negative: true,
      respond: (owner, id, _) async {
        if (!await _forwards.cantHelp(beaconId: id, userId: owner)) {
          throw _unavailable;
        }
      },
    ),
  };

  McpPrincipalTool _responseTool(
    String title, {
    required Future<void> Function(String owner, String id, _Json args) respond,
    _Json fields = const {},
    List<String> requiredFields = const [],
    bool negative = false,
  }) => _tool(
    title,
    {..._outward, ...fields},
    ['request_id', ...requiredFields],
    (agent, args) async {
      final id = args['request_id'];
      if (id is! String ||
          !args.keys.every(
            (key) => key == 'request_id' || fields.containsKey(key),
          )) {
        throw const FormatException('Invalid Request response arguments');
      }
      const notFound = McpPrivateWriteRefusal({'code': 'request_not_found'});
      try {
        await respond(agent.principal.userId, id, args);
      } on UnauthorizedException {
        throw notFound;
      } on IdNotFoundException {
        throw notFound;
      } on BeaconNotRequestException {
        throw notFound;
      }
      return {'request_id': id};
    },
    outward: !negative,
    destructive: negative,
  );

  McpPrincipalTool _tool(
    String title,
    _Json fields,
    List<String> requiredFields,
    Future<_Json> Function(AuthenticatedAgent, _Json) invoke, {
    bool outward = true,
    bool destructive = false,
  }) => (
    title: title,
    requiredScopes: const ['requests.write'],
    readOnlyHint: false,
    openWorldHint: outward,
    destructiveHint: destructive,
    inputSchema: {
      'type': 'object',
      'properties': fields,
      'required': requiredFields,
      'additionalProperties': false,
    },
    outputSchema: const {
      'type': 'object',
      'properties': {'request_id': _string},
      'required': ['request_id'],
    },
    invoke: (agent, args) async {
      try {
        return await invoke(agent, args);
      } on IdNotFoundException {
        throw _unavailable;
      } on BeaconNotRequestException {
        throw _unavailable;
      } on HelpOfferCoordinationException {
        throw _unavailable;
      } on BeaconCreateException {
        throw const McpPrivateWriteRefusal({'code': 'invalid_request'});
      }
    },
  );

  // Publish takes only an ID. Bind the privacy scan and confirmation hash to
  // the actual text, never to a caller-supplied copy of it.
  Future<Map<String, Object?>> publication(
    String owner,
    Map<String, Object?> args,
  ) async {
    final id = args['request_id'];
    if (id is! String || args.length != 1) {
      throw const FormatException('Expected request_id');
    }
    try {
      final request = await _repository.getBeaconById(
        beaconId: id,
        filterByUserId: owner,
      );
      if (request.kind != BeaconKind.request) throw _unavailable;
      final copiedFactTexts = await _copiedFactTextsForPublication(id);
      return {
        'request_id': id,
        'title': request.title,
        'description': request.description,
        if (copiedFactTexts.isNotEmpty) 'copied_fact_texts': copiedFactTexts,
      };
    } on IdNotFoundException {
      throw _unavailable;
    }
  }

  Future<_Json> _publish(AuthenticatedAgent agent, _Json args) async {
    final id = args['request_id'];
    if (id is! String) throw const FormatException('Expected request_id');
    final published = await _beacons.publishDraft(
      userId: agent.principal.userId,
      beaconId: id,
    );
    // Publication holds the row lock until the outward transaction commits.
    // Roll it back if another writer changed the text after the privacy scan.
    if (published.title != args['title'] ||
        published.description != args['description']) {
      throw const McpPrivateWriteRefusal({'code': 'draft_changed'});
    }
    return {'request_id': id};
  }

  Future<_Json> _update(AuthenticatedAgent agent, _Json args) async {
    final owner = agent.principal.userId;
    final id = args['request_id'];
    const invalid = McpPrivateWriteRefusal({'code': 'invalid_request_update'});
    if (id is! String || args.length < 2) throw invalid;
    if (args.containsKey('status')) {
      final status = _statuses[args['status']];
      if (status == null || args.length != 2) throw invalid;
      await _coordination.setBeaconStatus(
        beaconId: id,
        authorUserId: owner,
        status: status.smallintValue,
        authorOpenOnly: true,
      );
    } else {
      final description = args['description'];
      if (description is! String? ||
          (description == null && args.containsKey('description')) ||
          !args.keys.every(
            (key) => key == 'request_id' || _text.containsKey(key),
          )) {
        throw invalid;
      }
      await _edit(
        owner,
        id,
        args.containsKey('title') ? _title(args['title']) : null,
        description,
        draft: false,
      );
    }
    return {'request_id': id};
  }

  Future<_Json> _saveDraft(AuthenticatedAgent agent, _Json args) async {
    final operation = args['operation_id'];
    final id = args['request_id'];
    final title = _title(args['title']);
    final description = args['description'];
    final needs = args['needs'];
    final primary = args['primary_need'];
    if (!args.keys.every(_draftFields.containsKey) ||
        operation is! String ||
        id is! String? ||
        description is! String? ||
        primary is! String? ||
        needs is! List<Object?>? ||
        (needs != null && !needs.every(kAllowedCapabilitySlugs.contains)) ||
        (primary != null && (needs == null || !needs.contains(primary)))) {
      throw const FormatException('Invalid Request draft');
    }
    final owner = agent.principal.userId;
    final key = AgentOperationKey(
      grantId: agent.principal.grantId,
      tool: _draft,
      operationId: operation,
    );
    // Commit the draft and the replayable ID together, including in-place edits.
    final result = await _work.run(
      actorUserId: owner,
      action: () => runMcpPrivateWrite(_operations, key, args, (_) async {
        final draft = id == null
            ? await _beacons.create(
                userId: owner,
                title: title,
                description: description,
                needs: needs?.join(','),
                primaryNeedSlug: primary,
                primaryNeedSlugProvided: primary != null,
                draft: true,
                clientOpId: deriveAgentOperationKey(
                  key.grantId,
                  key.tool,
                  operation,
                  0,
                  64,
                ),
              )
            : await _edit(
                owner,
                id,
                title,
                description,
                draft: true,
                needs: needs?.join(','),
                primary: primary,
              );
        return AgentOperationResult({'request_id': draft.id});
      }),
    );
    return result.fields;
  }

  // Beacon edits replace the entire form. Preserve omitted fields from the
  // locked row, not from an earlier read that a concurrent edit could invalidate.
  Future<BeaconEntity> _edit(
    String owner,
    String id,
    String? title,
    String? description, {
    required bool draft,
    String? needs,
    String? primary,
  }) => _repository.runInBeaconStateTransaction(
    beaconId: id,
    userId: owner,
    fn: (before) {
      if (before.author.id != owner) throw _unavailable;
      BeaconKindPolicy.requireRequest(before);
      final save = draft ? _beacons.updateDraft : _beacons.update;
      return save(
        userId: owner,
        beaconId: id,
        title: title ?? before.title,
        description: description ?? before.description,
        needs: needs ?? before.needs.join(','),
        primaryNeedSlug: needs == null ? before.primaryNeedSlug : primary,
        primaryNeedSlugProvided: needs == null || primary != null,
        context: before.context,
        tags: before.tags?.join(','),
        coordinates: before.coordinates,
        addressLabel: before.addressLabel,
        startAt: before.startAt,
        endAt: before.endAt,
        deadlineDate: before.deadlineDate,
      );
    },
  );
}

String _title(Object? value) {
  if (value is! String ||
      value.trim().length < kTitleMinLength ||
      value.length > kBeaconTitleMaxLength) {
    throw const McpPrivateWriteRefusal({'code': 'invalid_request_title'});
  }
  return value.trim();
}
