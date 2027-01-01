import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:crypto/crypto.dart';
import 'package:sentry/sentry.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_server/consts/beacon_fact_card_consts.dart';
import 'package:tentura_server/domain/coordination/withdraw_reason.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/post_draft_attachment.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/policy/agent_exfiltration_policy.dart';
import 'package:tentura_server/domain/port/agent_budget_port.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/use_case/beacon_fact_card_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';
import 'package:tentura_server/domain/util/agent_operation_digest.dart';

import 'mcp_discussion_act.dart';
import 'mcp_discussion_writes.dart';
import 'mcp_fact_writes.dart';
import 'mcp_forward_writes.dart';
import 'mcp_invitation_writes.dart';
import 'mcp_invites_prepare.dart';
import 'mcp_knowledge_writes.dart';
import 'mcp_media.dart';
import 'mcp_onboarding_resume.dart';
import 'mcp_personal_writes.dart';
import 'mcp_post_writes.dart';
import 'mcp_read_output.dart';
import 'mcp_registry.dart';
import 'mcp_request_share.dart';
import 'mcp_request_writes.dart';
import 'mcp_statements.dart';
import 'mcp_trust_writes.dart';

/// A user-facing domain refusal translated by an operator tool adapter.
final class McpOperatorToolRefusal implements Exception {
  const McpOperatorToolRefusal(this.code, this.message);

  final String code;
  final String message;
}

final class McpPrivateWriteRefusal implements Exception {
  const McpPrivateWriteRefusal(this.output);
  final Map<String, Object?> output;
}

/// A missing, hidden or blocked person is refused alike, so a refusal never
/// tells whether an account exists.
const mcpPersonUnavailable = McpPrivateWriteRefusal({
  'code': 'person_unavailable',
  'message': 'Person is unavailable',
});

/// Private tools claim the same lease and replay the same audit result.
/// A write that completes the claim inside its domain transaction sets
/// [completesInTransaction]; chunked writes complete after their final chunk.
Future<AgentOperationResult> runMcpPrivateWrite(
  AgentOperationPort operations,
  AgentOperationKey key,
  Map<String, Object?> arguments,
  Future<AgentOperationResult> Function(AgentOperationAcquired) write, {
  bool completesInTransaction = false,
}) async {
  final claim = await operations.claim(key, arguments);
  switch (claim) {
    case AgentOperationAcquired():
      final result = await write(claim);
      if (!completesInTransaction) {
        await operations.complete(key, claim.fence, result);
      }
      return result;
    case AgentOperationDone(:final result):
      return result;
    case AgentOperationInProgress(:final retryAfterSeconds):
      throw McpPrivateWriteRefusal({
        'code': 'operation_in_progress',
        'retry_after_seconds': retryAfterSeconds,
      });
    case AgentOperationIdReused():
      throw const McpPrivateWriteRefusal({'code': 'operation_id_reused'});
    case AgentOperationAwaitingConfirmation():
      throw StateError('Private writes cannot require confirmation');
  }
}

/// Adapts the two wire confirmation formats to the same operation claim.
final class McpToolCall {
  McpToolCall(
    this._openOperations,
    this._budget,
    List<int> secret, {
    this._ownerGraph,
    this._exfiltration,
    this._requests,
    this._people,
    this._posts,
    this._facts,
    this._factRevisionText,
  }) : _mac = Hmac(
         sha256,
         Hmac(sha256, secret).convert(utf8.encode('mcp-confirmation-v1')).bytes,
       );

  final AgentOperationPort Function() _openOperations;
  final AgentBudgetPort _budget;
  final OwnerGraphTransactionPort? _ownerGraph;
  final AgentExfiltrationPolicy? _exfiltration;
  final McpRequestWrites? _requests;
  final PhantomCase? _people;
  final PostCase? _posts;
  final BeaconFactCardCase? _facts;
  final Future<String?> Function(
    String userId,
    String requestId,
    String factId,
    int seq,
  )?
  _factRevisionText;
  final Hmac _mac;

  static final _statePattern = RegExp(
    r'^([A-Za-z0-9_-]{1,128})\.([0-9a-f]{64})$',
  );

  Future<void> checkBurst(String grantId) =>
      _budget.checkBurst(grantId, clock.now());

  /// An operator tool runs without a puppet and does not create an agent operation.
  Future<Map<String, Object?>> callOperatorTool(
    McpTool tool,
    Map<String, Object?> arguments,
  ) async {
    try {
      return _result(await tool.invoke(arguments));
    } on CredentialConflictException {
      return _result({'code': 'credential_conflict'}, error: true);
    } on ContactConflictException {
      return _result({'code': 'credential_conflict'}, error: true);
    } on McpOperatorToolRefusal catch (refusal) {
      return _result({
        'code': refusal.code,
        'message': refusal.message,
      }, error: true);
    }
  }

  Future<Map<String, Object?>> call({
    required AgentPrincipal principal,
    required String name,
    required McpTool tool,
    required Map<String, Object?> arguments,
    required Map<String, Object?> params,
    required bool modern,
    bool exfiltrationConfirmId = false,
  }) async {
    final invitation = invitationWrites[name];
    final knowledgeEdit = isKnowledgeEdit(name);
    final post = mcpPostChanges[name];
    final forward = forwardWrites[name];
    final fact = factWrites[name];
    final trust = trustWrites[name];
    final personal = personalWrites[name];
    final statement = statementWrites[name];
    final privateEdit =
        fact?.private == true ||
        knowledgeEdit ||
        invitation?.outward == false ||
        post?.private == true ||
        trust?.private == true ||
        personal?.private == true ||
        forward?.private == true;
    if (!privateEdit &&
        (tool.readOnlyHint || !(tool.openWorldHint || tool.destructiveHint))) {
      final Map<String, Object?> output;
      try {
        output = await tool.invoke(arguments);
      } on McpPrivateWriteRefusal catch (refusal) {
        return _result(refusal.output, error: true);
      }
      if (output case {
        'markdown': McpMarkdown(:final text),
      } when tool.readOnlyHint) {
        return _result({'markdown': text}, text: text);
      }
      return _result(
        tool.readOnlyHint ? encodeMcpReadOutput(output, principal) : output,
      );
    }

    trust?.validate(arguments);

    final id = arguments['operation_id'];
    final confirm = arguments['confirm'];
    if ((id != null && id is! String) ||
        (confirm != null && confirm is! bool)) {
      throw const FormatException('Invalid operation controls');
    }
    final supportsForm = modern && _supportsForm(params['_meta']);
    final formAttempt =
        params.containsKey('inputResponses') ||
        (confirm != true && params.containsKey('requestState'));
    final token = params['requestState'];
    final state =
        formAttempt && modern && token is String && token.length <= 193
        ? _statePattern.firstMatch(token)
        : null;
    final echoedId = state?.group(1);
    final planWrite = name.startsWith(mcpPlanWritePrefix);
    final reviewWrite = name == mcpReviewAct;
    final grows = name == mcpPostCreateRequestName;
    // Persist only the released member ID. A missing ID replays as null,
    // even if the draft has since changed.
    final support = reviewWrite && arguments['action'] == 'support';
    if ((knowledgeEdit ||
            invitation != null ||
            post != null ||
            planWrite ||
            fact != null ||
            reviewWrite ||
            grows ||
            personal != null ||
            statement != null ||
            forward != null) &&
        id == null &&
        echoedId == null) {
      throw const FormatException('Expected operation_id');
    }
    final operationId = switch (id) {
      final String explicit => explicit,
      _ => echoedId ?? const Uuid().v4(),
    };

    final key = AgentOperationKey(
      grantId: principal.grantId,
      tool: name,
      operationId: operationId,
    );
    late final operations = _openOperations();
    var business = agentBusinessArguments(arguments);
    if (name == mcpRequestCloseName &&
        business.containsKey(mcpRequestCloseSuccessField) &&
        business[mcpRequestCloseSuccessField] is! bool) {
      throw const FormatException('Expected a success_confirmed Boolean');
    }
    invitation?.validate(business);
    forward?.validate(business);
    personal?.validate(business);
    statement?.validate(business);
    if (personal == PersonalWrite.availability &&
        await operations.completedResult(key) == null) {
      // A replay of an applied pause stays valid after its date has passed.
      validateMcpPauseWindow(business);
    }
    if (name == mcpOfferWithdrawName) {
      // Do not request approval for a withdrawal the caller cannot make.
      final reason = business['reason'];
      if (reason is! String) throw const FormatException('Expected reason');
      if (!isAllowedWithdrawReason(reason)) {
        return _result({'code': 'invalid_withdraw_reason'}, error: true);
      }
    }
    if (McpRequestWrites.requiresAuthor(name)) {
      final requests = _requests;
      if (requests == null) throw StateError('Request tools unavailable');
      final requestId = business['request_id'];
      if (requestId is! String) {
        throw const FormatException('Expected request_id');
      }
      if (name == mcpRequestPublishName) {
        if (business.length != 1) {
          throw const FormatException('Expected request_id');
        }
        // Unlike a confirmation, a completed publication is bound to the
        // caller's Request ID, not to the current text of the Request.
        if (id is String && confirm != true && !formAttempt) {
          final result = await operations.completedResult(key);
          if (result != null) {
            return result.fields['request_id'] == requestId
                ? _resultWithNotice(tool, result.fields)
                : _operationIdReused;
          }
        }
      }
      try {
        business = await requests.prepareAuthoredWrite(
          name,
          principal,
          requestId,
          business,
        );
      } on McpPrivateWriteRefusal catch (refusal) {
        return _result(refusal.output, error: true);
      }
    }
    var outwardText = const <String>[];
    final copiesFact = fact == FactWrite.copy;
    // Publishing a discussion-only Fact shares its stored text, so it takes
    // the same preview and is bound to the same revision as a copy.
    final sharesFact =
        copiesFact ||
        (fact == FactWrite.visibility &&
            business['visibility'] == BeaconFactCardVisibilityBits.public);
    if (sharesFact) {
      // The client supplies only the two IDs. Sign the authorized head, not
      // its text. A completed retry uses the original revision even if the
      // source has since changed or disappeared.
      final source = business['fact_id'];
      if (business.length != (copiesFact ? 2 : 3) ||
          source is! String ||
          business['request_id'] is! String) {
        throw const FormatException('Expected fact_id and request_id');
      }
      final done = await operations.completedResult(key);
      if (done == null) {
        final facts = _facts;
        if (facts == null) throw StateError('Fact tools unavailable');
        try {
          final preview = await facts.copyPreview(source, principal.userId);
          business = {...business, 'revisionSeq': preview.seq};
          outwardText = preview.text;
        } on FactCopySourceUnavailableException {
          return _result(requestShareUnavailable.output, error: true);
        }
      } else if (done.fields['revisionSeq'] case final seq?) {
        business = {...business, 'revisionSeq': seq};
      }
    }
    if (grows) {
      // Copied Facts go public with the Request, so their text is checked too.
      outwardText = await _copyableFactTexts(
        principal.userId,
        business['fact_ids'],
      );
    }
    if (name == mcpPostPublishName) {
      // The draft's files go out with the Post, so the confirmation and the
      // private-text check cover them, never a caller-supplied list.
      if (business.containsKey(mcpPostAttachmentIds)) {
        throw const FormatException('Unexpected attachment_ids');
      }
      final files = await _publicationFiles(
        principal.userId,
        business['post_id'],
      );
      outwardText = [for (final file in files) file.upload.displayName];
      // Publishing empties the draft: a repeat is bound to the files it sent.
      // Read after the draft, so a publication between the two is seen here.
      final done = await operations.completedResult(key);
      final ids = done == null
          ? [for (final file in files) file.id]
          : done.fields[mcpPostAttachmentIds];
      if (ids is List<Object?> && ids.isNotEmpty) {
        business = {...business, mcpPostAttachmentIds: ids};
      }
    }
    // Inline content is checked before it can claim the operation_id.
    final McpInlineFile? upload;
    try {
      upload = name == mcpDiscussionAttachName || fact == FactWrite.attach
          ? readMcpInlineFile(
              business['file'],
              imageOnly: fact == FactWrite.attach,
            )
          : null;
    } on McpPrivateWriteRefusal catch (refusal) {
      return _result(refusal.output, error: true);
    }
    final recipientField = switch (name) {
      'request_forward' || mcpPostPublishName => 'recipient_ids',
      mcpRequestShareName => 'recipients',
      _ => null,
    };
    final units = grows
        ? mcpPostGrowthUnits(mcpPostInvitees(business['invitees']))
        : recipientField == null
        ? 1
        : _recipientCount(
            business[recipientField],
            allowEmpty: name == mcpPostPublishName,
          );
    final AgentConfirmationProof? proof;
    if (formAttempt) {
      final signature = state?.group(2);
      if (echoedId != operationId ||
          signature == null ||
          !_acceptedForm(params['inputResponses'], operationId)) {
        return _refused;
      }
      final hash = agentOperationArgumentHash(business);
      proof = AgentFormProof(
        (expiry) => _matchesSignature(signature, _sign(key, hash, expiry)),
      );
    } else {
      proof = confirm == true ? const AgentConfirmIdProof() : null;
    }

    // A restore or quote sends immutable revision text not present in the
    // arguments. Check it without putting private text into the audit.
    String? revisionText;
    if (fact == FactWrite.restore || name == mcpDiscussionPostName) {
      final request = business['request_id'];
      final id =
          business[fact == FactWrite.restore ? 'fact_id' : 'quoted_fact_id'];
      final seq =
          business[fact == FactWrite.restore
              ? 'from_seq'
              : 'quoted_fact_revision_seq'];
      if (request is String &&
          id is String &&
          seq is int &&
          seq > 0 &&
          seq <= 0x7fffffff) {
        final read = _factRevisionText;
        if (read == null) throw StateError('Fact tools unavailable');
        revisionText = await read(principal.userId, request, id, seq);
      }
    }
    // The onboarding resume only returns links, like preparing invitations:
    // its notes and Post draft stay private and no text leaves Tentura.
    final privateMatch =
        tool.openWorldHint && trust == null && name != mcpOnboardingResumeName
        ? await _checkOutwardText(principal.userId, [
            ...business.values,
            outwardText,
            revisionText,
          ])
        : null;
    final negative =
        tool.destructiveHint ||
        (name == mcpDiscussionActName && mcpDiscussionActIsNegative(business));
    final canPromptForm =
        supportsForm && !(exfiltrationConfirmId && privateMatch != null);
    final requiresConfirmation =
        invitation?.outward == true ||
        privateMatch != null ||
        switch (principal.policy.confirmMode) {
          AgentConfirmMode.negativeOnly => negative,
          AgentConfirmMode.allOutward => !privateEdit || negative,
          AgentConfirmMode.none => false,
        };
    final claim = await operations.claim(
      key,
      business,
      confirmation: (
        now: clock.now,
        requiredPath: requiresConfirmation
            ? (canPromptForm
                  ? AgentConfirmationPath.form
                  : AgentConfirmationPath.confirmId)
            : null,
        canPromptForm: canPromptForm,
        proof: proof,
      ),
    );
    switch (claim) {
      case AgentOperationAcquired(:final fence, :final nextChunk)
          when name == mcpOnboardingResumeName:
        // Each step commits with its own effects and budget charge.
        final Map<String, Object?> output;
        try {
          output = await tool.invoke({
            ...business,
            'onboarding': (
              operation: key,
              fence: fence,
              firstChunk: nextChunk,
            ),
          });
        } on McpPrivateWriteRefusal catch (refusal) {
          await operations.releaseForRetry(key, fence);
          return _result(refusal.output, error: true);
        } on Object {
          // Committed steps keep their effects; the run resumes after them.
          await operations.releaseForRetry(key, fence);
          rethrow;
        }
        await operations.complete(
          key,
          fence,
          AgentOperationResult.fromToolOutput(output),
        );
        return _result(output);
      case AgentOperationAcquired(:final fence):
        final owner = principal.userId;
        AgentOperationResult audit(Map<String, Object?> output) {
          if (sharesFact) {
            return AgentOperationResult({
              ...output,
              'revisionSeq': business['revisionSeq'],
            });
          }
          if (support) {
            return AgentOperationResult({
              'request_id': output['request_id'],
              'released_id': ?output['released'],
            });
          }
          // Every field of a statement result must be kept for its replay.
          if (statement != null) return AgentOperationResult(output);
          if (invitation?.bearerId != true) {
            return AgentOperationResult.fromToolOutput(output);
          }
          // An ordinary invitation ID is itself a bearer code. Only creation
          // needs a lookup key; other calls already supply the ID on replay.
          return AgentOperationResult({
            if (invitation == InvitationWrite.create)
              'invitation_digest': sha256
                  .convert(utf8.encode('$owner:${output['id']}'))
                  .toString(),
          });
        }

        // Object storage cannot roll back: files a write detached go only
        // once its transaction, with the settled operation, has committed.
        final afterCommit = <Future<void> Function()>[];
        final preparesInvites = name == mcpInvitesPrepareName;
        final shares = name == mcpRequestShareName;
        Future<AgentBudgetOutcome<Map<String, Object?>>> dispatch() async {
          // Preparing sends nothing. Under the owner lock, find the exact
          // cost before debiting, so live links work even at the daily cap.
          final prepared = preparesInvites
              ? await invokeMcpBatch(tool, business)
              : null;
          Future<void> complete(Map<String, Object?> output, McpBatch? batch) =>
              operations.complete(
                key,
                fence,
                batch?.audit ?? audit(output),
                effects: batch?.effects ?? const [],
              );

          // Private edits use the same claim, confirmation and owner lock,
          // but never reserve an outward unit, even at the daily limit.
          if (privateEdit) {
            final batch = post == null
                ? null
                : await invokeMcpBatch(tool, business);
            final output = batch?.output ?? await tool.invoke(business);
            await complete(output, batch);
            return (value: _result(output), forwardAlertCount: null);
          }
          final declines = name == mcpDeclineRemainingName;
          final reserved = declines
              ? await _requests!.remainingDeclineCount(
                  owner,
                  business['request_id'],
                )
              : prepared?.units ?? units;
          return _budget.runOutward(
            principal: principal,
            now: clock.now(),
            units: reserved,
            forward: recipientField != null || forward == ForwardWrite.confirm,
            perform: () async {
              final response =
                  prepared?.output ??
                  await tool.invoke(
                    shares ||
                            grows ||
                            statement != null ||
                            name == mcpDiscussionPostName ||
                            name == mcpPostPublishName
                        ? {
                            ...business,
                            'operation': key,
                            if (grows) mcpScannedFactTexts: outwardText,
                          }
                        : {
                            ...business,
                            'file': ?upload,
                            if (fact == FactWrite.remove)
                              'afterCommit': afterCommit.add,
                          },
                  );
              final batch = switch (response['batch']) {
                final McpBatch value => value,
                _ => prepared,
              };
              final output = batch?.output ?? response;
              final performed = switch (output['performed_count']) {
                final int count => count,
                null when declines => output['declined_count']! as int,
                null when recipientField == null => batch?.units ?? 1,
                _ => throw StateError(
                  'MCP tool did not report affected people',
                ),
              };
              if (declines && performed > reserved) {
                // An offer arrived after the count. Roll back: the budget
                // must be reserved before people are declined.
                throw const McpPrivateWriteRefusal({'code': 'conflict'});
              }
              await complete(output, batch);
              return (
                value: _resultWithNotice(tool, output),
                performed: performed,
              );
            },
            refuse: (retry) async {
              if (prepared != null) {
                // Roll back the links before releasing the operation claim.
                throw McpPrivateWriteRefusal({
                  'code': 'rate_limited',
                  'retry_after_seconds': retry,
                });
              }
              await operations.releaseForRetry(key, fence);
              return rateLimited(retry);
            },
          );
        }
        // Owner-scoped mutations, budget and operation settle atomically.
        final AgentBudgetOutcome<Map<String, Object?>> outcome;
        try {
          if (invitation?.anonymous == true) {
            // These actions lock other owners and deliberately suppress the
            // actor on their invalidations. Settle under that same identity.
            Future<void> settle(String entity) async {
              await _budget.runOutward<void>(
                principal: principal,
                now: clock.now(),
                units: 1,
                forward: false,
                anonymous: true,
                perform: () async {
                  await operations.complete(
                    key,
                    fence,
                    AgentOperationResult({'id': entity}),
                  );
                  return (value: null, performed: 1);
                },
                refuse: (retry) => throw McpPrivateWriteRefusal({
                  'code': 'rate_limited',
                  'retry_after_seconds': retry,
                }),
              );
            }

            return _result(
              await tool.invoke({...business, 'beforeCommit': settle}),
            );
          }
          if (invitation?.shared == true) {
            final source = business['phantom_id'];
            if (_people == null || source is! String) {
              throw StateError('Missing shared entry');
            }
            try {
              outcome = await _people.withSharedOwners(
                owner,
                source,
                (_, _) => dispatch(),
              );
            } on IdNotFoundException {
              throw const McpPrivateWriteRefusal({'code': 'not_found'});
            }
          } else if (tool.openWorldHint &&
              !preparesInvites &&
              !shares &&
              forward != ForwardWrite.confirm &&
              (invitation == null || invitation == InvitationWrite.accept)) {
            outcome = await dispatch();
          } else {
            if (_ownerGraph == null) {
              throw StateError(
                'This tool requires an owner transaction',
              );
            }
            outcome = await _ownerGraph.run({owner}, owner, (_) => dispatch());
          }
        } on TrustRemovalException catch (warning) {
          await operations.releaseForRetry(key, fence);
          return _result({
            'code': warning.reason,
            'message': warning.description,
            if (warning.reason == 'sole_trust_source' ||
                trust == TrustWrite.block)
              'hint':
                  'Only after the user explicitly agrees, retry with a new operation_id and confirm_trust_loss: true.',
          }, error: true);
        } on McpPrivateWriteRefusal catch (refusal) {
          await operations.releaseForRetry(key, fence);
          return _result(refusal.output, error: true);
        }
        for (final cleanUp in afterCommit) {
          await cleanUp();
        }
        if (outcome.forwardAlertCount case final count?) {
          await Sentry.captureEvent(
            SentryEvent(
              level: SentryLevel.warning,
              message: SentryMessage('Agent forward recipient burst'),
              tags: {
                'agent.grant_id': principal.grantId,
                'agent.forward_recipient_count': count.toString(),
              },
            ),
            withScope: (scope) async {
              await scope.clear();
              for (final key in scope.contexts.keys) {
                await scope.removeContexts(key);
              }
            },
          );
        }
        return outcome.value;
      case AgentOperationDone() when name == mcpOnboardingResumeName:
        // A completed operation can still have pending items. Only a new
        // operation may work on them; a replay reads the current report.
        try {
          return _result(await tool.invoke({...business, 'onboarding': claim}));
        } on McpPrivateWriteRefusal catch (refusal) {
          return _result(refusal.output, error: true);
        }
      case AgentOperationDone() when name == mcpDiscussionAttachName:
        // The audit keeps the attachment ID; answer with its metadata.
        try {
          return _result(await tool.invoke({'replay': claim}));
        } on McpPrivateWriteRefusal catch (refusal) {
          return _result(refusal.output, error: true);
        }
      case AgentOperationDone(:final result) when name == mcpPostPublishName:
        return _resultWithNotice(
          tool,
          {...result.fields}..remove(mcpPostAttachmentIds),
        );
      case AgentOperationDone(:final result):
        if (sharesFact) {
          return _resultWithNotice(
            tool,
            {...result.fields}..remove('revisionSeq'),
          );
        }
        if (support) {
          return _resultWithNotice(tool, {
            'request_id': result.fields['request_id'],
            'released': result.fields['released_id'],
          });
        }
        if (planWrite ||
            grows ||
            (invitation != null &&
                (invitation.personalLink || invitation.bearerId))) {
          try {
            final output = await tool.invoke({
              ...business,
              'replay': claim,
              if (grows) 'operation': key,
            });
            return planWrite || grows
                ? _resultWithNotice(tool, output)
                : _result(output);
          } on McpPrivateWriteRefusal catch (refusal) {
            return _result(refusal.output, error: true);
          }
        }
        if (name == mcpInvitesPrepareName ||
            (name == mcpRequestShareName &&
                result.fields.containsKey('pending_ids'))) {
          final replay = await invokeMcpBatch(tool, {
            ...business,
            'replay': claim,
          });
          return _result(replay.output);
        }
        return _resultWithNotice(tool, result.fields);
      case AgentOperationAwaitingConfirmation(:final challenge):
        if (challenge == null) return _refused;
        final reason = switch (privateMatch) {
          AgentPrivateTextMatch.contactDetail =>
            'The outward text contains a stored contact detail. ',
          AgentPrivateTextMatch.privateNoteFragment =>
            'The outward text contains a private note fragment. ',
          null => '',
        };
        final summary = '${reason}Confirm the action “${tool.title}”.';
        if (challenge.path == AgentConfirmationPath.confirmId) {
          return _result({
            'code': 'confirmation_required',
            'operation_id': operationId,
            'summary': summary,
            'next_step':
                'To confirm, repeat this call with the same operation_id '
                'and confirm: true.',
          }, error: true);
        }
        final signature = _sign(
          key,
          agentOperationArgumentHash(business),
          challenge.expiresAt,
        );
        return {
          'resultType': 'input_required',
          'requestState': '$operationId.$signature',
          'inputRequests': {
            operationId: {
              'method': 'elicitation/create',
              'params': {
                'mode': 'form',
                'message': summary,
                'requestedSchema': {
                  'type': 'object',
                  'properties': {
                    'confirm': {'type': 'boolean', 'title': 'Confirm'},
                  },
                  'required': ['confirm'],
                },
              },
            },
          },
        };
      case AgentOperationInProgress(:final retryAfterSeconds):
        return _result({
          'code': 'operation_in_progress',
          'retry_after_seconds': retryAfterSeconds,
        }, error: true);
      case AgentOperationIdReused():
        // A form answer is signed over the business arguments: different
        // arguments fail that proof, whatever the stored claim holds.
        return formAttempt ? _refused : _operationIdReused;
    }
  }

  static Map<String, Object?> get _operationIdReused =>
      _result({'code': 'operation_id_reused'}, error: true);

  /// Files on the caller's own Post draft; the publication itself refuses a
  /// Post that is not theirs.
  Future<List<PostDraftAttachment>> _publicationFiles(
    String owner,
    Object? post,
  ) async {
    final posts = _posts;
    if (posts == null) throw StateError('Post tools unavailable');
    if (post is! String) return const [];
    try {
      return await posts.publicationAttachments(
        authorId: owner,
        beaconId: post,
      );
    } on ExceptionBase {
      return const [];
    }
  }

  /// Texts of the Facts in [ids] the caller may copy. Others are not copied.
  Future<List<String>> _copyableFactTexts(String user, Object? ids) async {
    final facts = _facts;
    if (facts == null) throw StateError('Fact tools unavailable');
    if (ids is! List<Object?>) return const [];
    final texts = <String>[];
    for (final id in ids.whereType<String>().toSet().take(
      kMaxFactCopySourcesPerCall,
    )) {
      try {
        texts.addAll((await facts.copyPreview(id, user)).text);
      } on FactCopySourceUnavailableException {
        continue;
      }
    }
    return texts;
  }

  Future<AgentPrivateTextMatch?> _checkOutwardText(
    String ownerId,
    Iterable<Object?> arguments,
  ) {
    final policy = _exfiltration;
    if (policy == null) {
      throw StateError('Outward text privacy policy is unavailable');
    }
    return policy.check(ownerId, arguments.expand(_textValues));
  }

  // The tool annotations identify outward calls. Their business arguments can
  // carry text directly or inside lists and objects, including forward notes.
  static Iterable<String> _textValues(Object? value) sync* {
    switch (value) {
      case final String text:
        yield text;
      case final List<Object?> items:
        yield* items.expand(_textValues);
      case final Map<String, Object?> fields:
        // Inline file content is encoded bytes, not text; its name is text.
        for (final MapEntry(:key, :value) in fields.entries) {
          if (key != 'base64') yield* _textValues(value);
        }
    }
  }

  static int _recipientCount(Object? value, {required bool allowEmpty}) {
    if (value is! List<Object?> ||
        (!allowEmpty && value.isEmpty) ||
        !value.every(
          (recipient) => recipient is String && recipient.isNotEmpty,
        )) {
      throw const FormatException('Expected a nonempty list of recipient IDs');
    }
    return value.length;
  }

  static Map<String, Object?> rateLimited(int retryAfterSeconds) => _result({
    'code': 'rate_limited',
    'retry_after_seconds': retryAfterSeconds,
  }, error: true);

  static bool _supportsForm(Object? meta) => switch (meta) {
    {
      'io.modelcontextprotocol/clientCapabilities': {
        'elicitation': {'form': final Map<String, Object?> _},
      },
    } =>
      true,
    _ => false,
  };

  static bool _acceptedForm(Object? input, String challenge) =>
      input is Map<String, Object?> &&
      switch (input[challenge]) {
        {'action': 'accept', 'content': {'confirm': true}} => true,
        _ => false,
      };

  String _sign(AgentOperationKey key, String hash, DateTime expiry) => _mac
      .convert(
        utf8.encode(
          jsonEncode([
            key.grantId,
            key.tool,
            key.operationId,
            hash,
            expiry.microsecondsSinceEpoch,
            key.operationId, // Challenge ID in inputRequests.
            AgentConfirmationPath.form.value,
          ]),
        ),
      )
      .toString();

  static bool _matchesSignature(String provided, String expected) {
    var mismatch = 0;
    for (var index = 0; index < expected.length; index++) {
      mismatch |= provided.codeUnitAt(index) ^ expected.codeUnitAt(index);
    }
    return mismatch == 0;
  }

  static final _refused = _result({
    'code': 'confirmation_refused',
    'next_step':
        'No confirmation is pending for this operation_id. Call the tool '
        'without confirm to get a confirmation request, then repeat that '
        'call with the same operation_id and confirm: true.',
  }, error: true);

  // A fixed tool notice is public output, not part of the IDs-only audit.
  static Map<String, Object?> _resultWithNotice(
    McpTool tool,
    Map<String, Object?> output,
  ) => _result({
    // PostgreSQL jsonb reorders keys. Keep the text echo identical on replay.
    for (final key in output.keys.toList()..sort()) key: output[key],
    if (tool.outputSchema case {
      'properties': {'notice': {'const': final String notice}},
    })
      'notice': notice,
  });

  static Map<String, Object?> _result(
    Map<String, Object?> output, {
    bool error = false,
    String? text,
  }) => {
    if (error) 'isError': true,
    if (!error) 'structuredContent': output,
    'content': [
      {'type': 'text', 'text': text ?? jsonEncode(output)},
    ],
  };
}
