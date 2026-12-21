import 'package:collection/collection.dart';

import 'package:tentura_root/consts.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/domain/capability/capability_tag.dart';
import 'package:tentura_server/domain/coordination/coordination_response_type.dart';
import 'package:tentura_server/domain/coordination/withdraw_reason.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/beacon_entity.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/policy/beacon_kind_policy.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/use_case/agent_bearer_case.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/candidate_familiarity_case.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/commitment_query_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/domain/util/agent_operation_digest.dart';

import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const mcpRequestPublishName = 'tentura_request_publish';
const _draft = 'tentura_request_draft';
const _discard = 'tentura_request_discard';
const mcpOfferWithdrawName = 'tentura_offer_withdraw';
const _accept = 'tentura_offer_accept';
const _decline = 'tentura_offer_decline';
const _declineRemaining = 'tentura_offer_decline_remaining';
const _roleLabel = 'tentura_offer_role_label_set';
const _response = 'tentura_coordination_response_set';
const _release = 'tentura_commitment_release';
const _admissionTools = {
  _declineRemaining: 'Decline remaining pending offers after Enough help',
  _roleLabel: 'Set or clear a helper’s role label',
  _response: 'Respond to an offer and optionally change room access',
  _release: 'Release a helper’s commitment with a reason',
  _accept: 'Accept a help offer or keep a backup on standby',
  _decline: 'Decline a help offer with a reason',
  'tentura_member_remove': 'Remove a member from the Request with a reason',
};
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
  ..._timing,
};
// Sent together: a deadline day needs end_at and no start_at.
const _timing = {
  'start_at': {'type': 'string', 'format': 'date-time'},
  'end_at': {'type': 'string', 'format': 'date-time'},
  'deadline_date': {'type': 'string', 'format': 'date'},
};
// RFC 3339 date-time: an explicit offset, never the server's local zone.
final _instantPattern = RegExp(
  r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:\d{2})$',
);
final _dayPattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');
typedef _Timing = ({
  DateTime? startAt,
  DateTime? endAt,
  DateTime? deadlineDate,
});
const _admissionDenied = McpPrivateWriteRefusal({
  'code': 'admission_not_allowed',
});
const _unavailable = McpPrivateWriteRefusal({'code': 'request_unavailable'});
typedef _Json = Map<String, Object?>;

final class McpRequestWrites {
  const McpRequestWrites(
    this._beacons,
    this._closure,
    this._commitments,
    this._coordination,
    this._offers,
    this._forwards,
    this._repository,
    this._operations,
    this._work,
    this._copiedFactTextsForPublication,
    this._familiarity,
  );

  final BeaconCase _beacons;
  final ClosureCase _closure;
  final CommitmentQueryCase _commitments;
  final CoordinationCase _coordination;
  final HelpOfferCase _offers;
  final ForwardCase _forwards;
  final BeaconRepositoryPort _repository;
  final AgentOperationPort _operations;
  final MutatingUnitOfWorkPort _work;
  final Future<List<String>> Function(String) _copiedFactTextsForPublication;
  final CandidateFamiliarityCase _familiarity;

  Map<String, McpPrincipalTool> get tools => {
    _draft: _tool(
      'Save a private Request draft',
      _draftFields,
      const ['operation_id', 'title'],
      _saveDraft,
      outward: false,
    ),
    _discard: _tool(
      'Discard my private Request draft',
      const {'operation_id': _string, 'request_id': _string},
      const ['operation_id', 'request_id'],
      _discardDraft,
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
    'tentura_request_close': _responseTool(
      'Close my Request or cancel it if nobody ever committed',
      negative: true,
      reportStatus: true,
      respond: (owner, id, _) async {
        if (await _commitments.everHadCommitter(id)) {
          await _closure.close(authorId: owner, beaconId: id);
        } else {
          await _beacons.beaconCancel(beaconId: id, userId: owner);
        }
      },
    ),
    'tentura_request_reopen': _responseTool(
      'Reopen my Request during Final check',
      reportStatus: true,
      respond: (owner, id, _) => _closure.reopen(authorId: owner, beaconId: id),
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
    for (final MapEntry(key: name, value: title) in _admissionTools.entries)
      name: _admissionTool(name, title),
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
    bool reportStatus = false,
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
        return {
          'request_id': id,
          if (reportStatus)
            'status': (await _repository.getBeaconById(
              beaconId: id,
            )).status.name,
        };
      } on ClosureException {
        throw _unavailable;
      } on EvaluationException {
        throw _unavailable;
      } on UnauthorizedException {
        throw notFound;
      } on IdNotFoundException {
        throw notFound;
      } on BeaconNotRequestException {
        throw notFound;
      }
    },
    reportStatus: reportStatus,
    outward: !negative,
    destructive: negative,
  );

  McpPrincipalTool _tool(
    String title,
    _Json fields,
    List<String> requiredFields,
    Future<_Json> Function(AuthenticatedAgent, _Json) invoke, {
    String scope = 'requests.write',
    bool outward = true,
    bool destructive = false,
    bool reportStatus = false,
    _Json resultFields = const {},
  }) => (
    title: title,
    requiredScopes: [scope],
    readOnlyHint: false,
    openWorldHint: outward,
    destructiveHint: destructive,
    inputSchema: {
      'type': 'object',
      'properties': fields,
      'required': requiredFields,
      'additionalProperties': false,
    },
    outputSchema: {
      'type': 'object',
      'properties': {
        'request_id': _string,
        if (reportStatus) 'status': _string,
        ...resultFields,
      },
      'required': [
        'request_id',
        if (reportStatus) 'status',
        ...resultFields.keys,
      ],
    },
    invoke: (agent, args) async {
      try {
        return await invoke(agent, args);
      } on UnauthorizedException {
        throw _unavailable;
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

  static bool requiresAuthor(String name) =>
      name == mcpRequestPublishName || _admissionTools.containsKey(name);

  // Check before confirmation and again on the confirmed call. The app allows
  // stewards to decide on offers, but the agent may only act for the author.
  Future<Map<String, Object?>> prepareAuthoredWrite(
    String name,
    AgentPrincipal principal,
    String id,
    Map<String, Object?> args,
  ) async {
    if (name != mcpRequestPublishName) {
      if (principal.policy.admissionMode == AgentAdmissionMode.off) {
        throw _admissionDenied;
      }
      if (name != _declineRemaining && args['user_id'] is! String) {
        throw const FormatException('Expected user_id');
      }
      final valid = switch (name) {
        _accept =>
          args.length == 2 || (args.length == 3 && args['standby'] is bool),
        _roleLabel => args.length == 3 && args['role_label'] is String,
        _response => switch (args) {
          {
            'response_type': final int type,
            'invite_to_room': final bool invite,
            'remove_from_room': final bool remove,
          } =>
            args.length == 5 &&
                !(invite && remove) &&
                CoordinationResponseType.tryFromInt(type) != null,
          _ => false,
        },
        _ => switch (args['reason']) {
          final String reason =>
            args.length == (name == _declineRemaining ? 2 : 3) &&
                reason.trim().isNotEmpty &&
                reason.length <= CoordinationCase.maxReasonLength,
          _ => false,
        },
      };
      if (!valid) throw const FormatException('Invalid admission arguments');
    }
    try {
      final request = await _repository.getBeaconById(
        beaconId: id,
        filterByUserId: principal.userId,
      );
      if (request.kind != BeaconKind.request) throw _unavailable;
      if (name != mcpRequestPublishName) return args;

      // Publish takes only an ID. Bind the privacy scan and confirmation hash
      // to the actual text, never to a caller-supplied copy of it.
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

  McpPrincipalTool _admissionTool(String name, String title) {
    final fields = switch (name) {
      _accept => const {
        'standby': {'type': 'boolean'},
      },
      _roleLabel => const {
        'role_label': {
          'type': 'string',
          'maxLength': kMaxHelpOfferRoleLabelLength,
        },
      },
      _response => {
        'response_type': {
          'type': 'integer',
          'enum': [
            for (final type in CoordinationResponseType.values)
              type.smallintValue,
          ],
        },
        'invite_to_room': const {'type': 'boolean'},
        'remove_from_room': const {'type': 'boolean'},
      },
      _ => const {
        'reason': {
          'type': 'string',
          'minLength': 1,
          'maxLength': CoordinationCase.maxReasonLength,
        },
      },
    };
    final targeted = name != _declineRemaining;
    return _tool(
      title,
      {..._outward, if (targeted) 'user_id': _string, ...fields},
      [
        'request_id',
        if (targeted) 'user_id',
        if (name != _accept) ...fields.keys,
      ],
      (agent, args) async {
        final owner = agent.principal.userId;
        final id = args['request_id'];
        final user = args['user_id'];
        if (id is! String) throw const FormatException('Expected request_id');
        final output = <String, Object?>{'request_id': id};
        if (name == _declineRemaining) {
          final reason = args['reason'];
          if (reason is! String) throw const FormatException('Expected reason');
          output['declined_count'] = await _coordination
              .declineRemainingHelpOffers(
                beaconId: id,
                actorUserId: owner,
                reason: reason,
              );
          return output;
        }
        if (user is! String) throw const FormatException('Expected user_id');
        if ((name == _accept || args['invite_to_room'] == true) &&
            agent.principal.policy.admissionMode ==
                AgentAdmissionMode.knownOnly) {
          final candidate = await _familiarity.assess(owner, id, user);
          if (candidate?.familiarity != CandidateFamiliarity.known) {
            throw _admissionDenied;
          }
        }
        if (name == _roleLabel) {
          final label = args['role_label'];
          if (label is! String) {
            throw const FormatException('Expected role_label');
          }
          await _offers.setRoleLabel(
            beaconId: id,
            offerUserId: user,
            actorUserId: owner,
            roleLabel: label,
          );
        } else if (name == _response) {
          final type = args['response_type'];
          final invite = args['invite_to_room'];
          final remove = args['remove_from_room'];
          if (type is! int || invite is! bool || remove is! bool) {
            throw const FormatException('Expected coordination response');
          }
          await _coordination.setCoordinationResponse(
            beaconId: id,
            offerUserId: user,
            authorUserId: owner,
            responseType: type,
            inviteToRoom: invite,
            removeFromRoom: remove,
          );
        } else if (name != _accept) {
          final reason = args['reason'];
          if (reason is! String) throw const FormatException('Expected reason');
          if (name == _release) {
            await _coordination.releaseCommitment(
              beaconId: id,
              offerUserId: user,
              authorUserId: owner,
              reason: reason,
              requireCurrent: true,
            );
            return output;
          }
          final decide = name == _decline
              ? _coordination.declineHelpOffer
              : _coordination.removeFromRoom;
          await decide(
            beaconId: id,
            offerUserId: user,
            actorUserId: owner,
            reason: reason,
          );
        } else {
          if (args['standby'] == true) {
            await _coordination.keepHelpOfferAsStandby(
              beaconId: id,
              offerUserId: user,
              actorUserId: owner,
            );
          } else {
            final result = await _coordination.acceptHelpOffer(
              beaconId: id,
              offerUserId: user,
              actorUserId: owner,
            );
            if (result.joinedRoom) {
              final batch = (
                output: output,
                audit: AgentOperationResult(output),
                units: 1,
                effects: [
                  AgentOperationEffect(
                    kind: AgentEffectKind.admission,
                    entityId: user,
                    outcome: AgentEffectOutcome.accepted,
                  ),
                ],
              );
              return {'batch': batch};
            }
          }
        }
        return output;
      },
      scope: 'admission.write',
      destructive: name != _accept && name != _roleLabel,
      resultFields: {
        if (name == _declineRemaining)
          'declined_count': const {'type': 'integer'},
      },
    );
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
    final scannedFacts = args['copied_fact_texts'] ?? const <String>[];
    if (published.title != args['title'] ||
        published.description != args['description'] ||
        scannedFacts is! List<String> ||
        !const ListEquality<String>().equals(
          scannedFacts,
          await _copiedFactTextsForPublication(id),
        )) {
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
    final timing = _readTiming(args);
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
                startAt: timing?.startAt,
                endAt: timing?.endAt,
                deadlineDate: timing?.deadlineDate,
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
                timing: timing,
              );
        return AgentOperationResult({'request_id': draft.id});
      }),
    );
    return result.fields;
  }

  Future<_Json> _discardDraft(AuthenticatedAgent agent, _Json args) async {
    final operation = args['operation_id'];
    final id = args['request_id'];
    if (args.length != 2 || operation is! String || id is! String) {
      throw const FormatException('Expected operation_id and request_id');
    }
    final owner = agent.principal.userId;
    final key = AgentOperationKey(
      grantId: agent.principal.grantId,
      tool: _discard,
      operationId: operation,
    );
    DraftFileCleanup? cleanup;
    final result = await _work.run(
      actorUserId: owner,
      action: () => runMcpPrivateWrite(_operations, key, args, (_) async {
        try {
          cleanup = await _beacons.deleteByIdDeferringCleanup(
            beaconId: id,
            userId: owner,
            requestDraftOnly: true,
          );
        } on EvaluationException {
          throw _unavailable;
        }
        return AgentOperationResult({'request_id': id});
      }),
    );
    // Stored files go only after the deletion commits.
    await cleanup?.call();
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
    _Timing? timing,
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
        // Timing is replaced as a whole, like needs with their primary need.
        startAt: timing == null ? before.startAt : timing.startAt,
        endAt: timing == null ? before.endAt : timing.endAt,
        deadlineDate: timing == null
            ? before.deadlineDate
            : timing.deadlineDate,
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

/// The timing fields of [args], or null when none was sent. A malformed value
/// is refused here; the shape rule is BeaconCase's.
_Timing? _readTiming(Map<String, Object?> args) {
  if (!_timing.keys.any(args.containsKey)) return null;
  String? text(String key) => switch (args[key]) {
    final String value => value,
    null when !args.containsKey(key) => null,
    _ => throw const FormatException('Invalid Request timing'),
  };
  DateTime? instant(String key) {
    final value = text(key);
    if (value == null) return null;
    final parsed = _instantPattern.hasMatch(value)
        ? DateTime.tryParse(value)
        : null;
    // DateTime.tryParse rolls an impossible day (2027-02-30) into the next
    // month: the day must exist in its month.
    final month = int.tryParse(value.substring(5, 7));
    final dayOfMonth = int.tryParse(value.substring(8, 10));
    if (parsed == null ||
        month == null ||
        dayOfMonth == null ||
        DateTime.utc(int.parse(value.substring(0, 4)), month, dayOfMonth).day !=
            dayOfMonth) {
      throw const FormatException('Invalid Request timing');
    }
    return parsed.toUtc();
  }

  final day = text('deadline_date');
  final deadline = day == null || !_dayPattern.hasMatch(day)
      ? null
      : DateTime.tryParse('${day}T00:00:00Z');
  // DateTime.tryParse rolls an impossible day (2027-02-30) into the next month.
  if (day != null && deadline?.toIso8601String().substring(0, 10) != day) {
    throw const FormatException('Invalid Request timing');
  }
  return (
    startAt: instant('start_at'),
    endAt: instant('end_at'),
    deadlineDate: deadline,
  );
}
