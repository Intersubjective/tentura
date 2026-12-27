import 'dart:async';

import 'package:get_it/get_it.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:shelf_cors_headers/shelf_cors_headers.dart';

import 'package:tentura_server/env.dart';
import 'package:tentura_server/app/sentry/sentry_request_tracing.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    show DatabaseConnectionUser, TenturaDb;
import 'package:tentura_server/data/repository/agent_attention_repository.dart';
import 'package:tentura_server/data/repository/agent_beacon_read_repository.dart';
import 'package:tentura_server/data/repository/agent_budget_repository.dart';
import 'package:tentura_server/data/repository/agent_inbox_repository.dart';
import 'package:tentura_server/data/repository/agent_operation_repository.dart';
import 'package:tentura_server/data/repository/onboarding_run_repository.dart';
import 'package:tentura_server/data/repository/agent_people_read_repository.dart';
import 'package:tentura_server/data/repository/agent_context_repository.dart';
import 'package:tentura_server/domain/entity/oidc_provider_id.dart';
import 'package:tentura_server/domain/port/person_capability_event_repository_port.dart';
import 'package:tentura_server/domain/port/oidc_provider_lookup.dart';
import 'package:tentura_server/domain/port/oidc_provider_port.dart';
import 'package:tentura_server/domain/port/user_block_repository_port.dart';
import 'package:tentura_server/domain/port/user_profile_batch_lookup_port.dart';
import 'package:tentura_server/domain/use_case/beacon_forward_graph_case.dart';
import 'package:tentura_server/domain/use_case/beacon_help_offerer_forward_path_case.dart';
import 'package:tentura_server/domain/use_case/capability_case.dart';
import 'package:tentura_server/domain/use_case/forward_inbound_query_case.dart';
import 'package:tentura_server/domain/use_case/oidc_case.dart';
import 'package:tentura_server/domain/use_case/people_list_meta_case.dart';
import 'package:tentura_server/domain/use_case/invite_genealogy_case.dart';
import 'package:tentura_server/domain/use_case/constellation_trust_chain_case.dart';
import 'package:tentura_server/domain/use_case/constellation_mutual_trust_case.dart';
import 'package:tentura_server/domain/use_case/beacon_member_webs_case.dart';
import 'package:tentura_server/domain/use_case/invite_seed_attestation_case.dart';
import 'package:tentura_server/data/repository/agent_private_text_repository.dart';
import 'package:tentura_server/data/repository/beacon_repository.dart'
    show BeaconRepository;
import 'package:tentura_server/data/repository/candidate_familiarity_repository.dart';
import 'package:tentura_server/data/repository/dev_participant_blocked_repository.dart';
import 'package:tentura_server/data/repository/dev_request_deadline_repository.dart';
import 'package:tentura_server/data/repository/notification_outbox_repository.dart';
import 'package:tentura_server/data/repository/semantic_health_repository.dart';
import 'package:tentura_server/data/service/email/qa_email_sink.dart';
import 'package:tentura_server/data/service/guarded_fetcher.dart';
import 'package:tentura_server/domain/notification/notification_identity.dart';
import 'package:tentura_server/domain/policy/agent_exfiltration_policy.dart';
import 'package:tentura_server/domain/port/agent_auth_repository_port.dart';
import 'package:tentura_server/domain/port/attention_ack_port.dart';
import 'package:tentura_server/domain/port/attention_query_port.dart';
import 'package:tentura_server/domain/port/attention_reconciliation_port.dart';
import 'package:tentura_server/domain/port/beacon_child_create_port.dart';
import 'package:tentura_server/domain/port/beacon_hierarchy_repository_port.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/beacon_room_repository_port.dart';
import 'package:tentura_server/domain/port/closure_repository_port.dart';
import 'package:tentura_server/domain/port/effective_limits_service.dart';
import 'package:tentura_server/domain/port/dev_puppet_repository_port.dart';
import 'package:tentura_server/domain/port/forward_edge_repository_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/port/notification_preference_repository_port.dart';
import 'package:tentura_server/domain/port/post_lock_port.dart';
import 'package:tentura_server/domain/port/oauth_rate_limiter_port.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/private_avatar_repository_port.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/port/semantic_search_status_port.dart';
import 'package:tentura_server/domain/port/email_discoverability_port.dart';
import 'package:tentura_server/domain/port/room_baton_repository_port.dart';
import 'package:tentura_server/domain/port/user_contact_repository_port.dart';
import 'package:tentura_server/domain/use_case/agent_attention_case.dart';
import 'package:tentura_server/domain/use_case/agent_bearer_case.dart';
import 'package:tentura_server/domain/use_case/attention_clear_case.dart';
import 'package:tentura_server/domain/use_case/attention_settlement_case.dart';
import 'package:tentura_server/domain/use_case/attention_sweep_case.dart';
import 'package:tentura_server/domain/use_case/author_invite_case.dart';
import 'package:tentura_server/domain/port/people_tags_repository_port.dart';
import 'package:tentura_server/domain/use_case/agent_person_update.dart';
import 'package:tentura_server/domain/use_case/agent_onboarding_resume.dart';
import 'package:tentura_server/domain/use_case/agent_tags_apply.dart';
import 'package:tentura_server/domain/use_case/feedback_prompt_case.dart';
import 'package:tentura_server/domain/use_case/field_arrange_case.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/qa_agent_grant_fixture_case.dart';
import 'package:tentura_server/domain/use_case/beacon_fact_card_case.dart';
import 'package:tentura_server/domain/use_case/saved_fact_case.dart';
import 'package:tentura_server/domain/use_case/beacon_plan_case.dart';
import 'package:tentura_server/domain/use_case/beacon_people_seen_case.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/candidate_familiarity_case.dart';
import 'package:tentura_server/domain/use_case/capability_routing_case.dart';
import 'package:tentura_server/domain/use_case/capability_projection_case.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/commitment_query_case.dart';
import 'package:tentura_server/domain/use_case/contact_case.dart';
import 'package:tentura_server/domain/use_case/contact_check_case.dart';
import 'package:tentura_server/domain/use_case/agent_resource_registry.dart';
import 'package:tentura_server/domain/use_case/cimd_client_resolver.dart';
import 'package:tentura_server/domain/use_case/closure_expiry_fixture_case.dart';
import 'package:tentura_server/domain/use_case/closure_finalize_sweep_case.dart';
import 'package:tentura_server/domain/use_case/constellation_field_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/deadline_reminder_sweep_case.dart';
import 'package:tentura_server/domain/use_case/dev_account_case.dart';
import 'package:tentura_server/domain/use_case/dev_notification_evidence_case.dart';
import 'package:tentura_server/domain/use_case/dev_request_deadline_case.dart';
import 'package:tentura_server/domain/use_case/dev_login_link_case.dart';
import 'package:tentura_server/domain/use_case/forward_candidate_context_case.dart';
import 'package:tentura_server/domain/use_case/forward_candidates_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/forward_removal_case.dart';
import 'package:tentura_server/domain/use_case/forward_suggestions_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/oauth_authorize_case.dart';
import 'package:tentura_server/domain/use_case/oauth_token_case.dart';
import 'package:tentura_server/domain/use_case/constellation_anchor_case.dart';
import 'package:tentura_server/domain/use_case/constellation_new_people_case.dart';
import 'package:tentura_server/domain/use_case/field_search_case.dart';
import 'package:tentura_server/domain/use_case/field_visibility_case.dart';
import 'package:tentura_server/domain/use_case/constellation_field_requests_case.dart';
import 'package:tentura_server/domain/use_case/constellation_tag_magnet_case.dart';
import 'package:tentura_server/domain/use_case/constellation_layout_snapshot_case.dart';
import 'package:tentura_server/domain/use_case/people_tags_case.dart';
import 'package:tentura_server/domain/use_case/person_context_case.dart';
import 'package:tentura_server/domain/use_case/person_note_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/phantom_forward_delivery_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/domain/use_case/phantom_tie_case.dart';
import 'package:tentura_server/domain/use_case/polling_case.dart';
import 'package:tentura_server/domain/use_case/notification_preference_case.dart';
import 'package:tentura_server/domain/use_case/trust_preference_case.dart';
import 'package:tentura_server/domain/use_case/user_availability_case.dart';
import 'package:tentura_server/domain/use_case/obligation_reconciliation_case.dart';
import 'package:tentura_server/domain/use_case/offer_accepted_dismissal_case.dart';
import 'package:tentura_server/domain/use_case/post_bud_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';
import 'package:tentura_server/domain/use_case/post_expiry_sweep_case.dart';
import 'package:tentura_server/domain/use_case/room_baton_case.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';
import 'package:tentura_server/domain/use_case/stale_request_reminder_sweep_case.dart';
import 'package:tentura_server/domain/use_case/statement_authoring_case.dart';
import 'package:tentura_server/domain/use_case/statement_review_case.dart';
import 'package:tentura_server/domain/use_case/user_block_case.dart';
import 'package:tentura_server/domain/use_case/user_case.dart';
import 'package:tentura_server/domain/use_case/user_trust_edge_case.dart';
import 'package:tentura_server/domain/util/oauth_refresh_grace.dart';

import 'controllers/account_credentials_controller.dart';
import 'controllers/account_profile_controller.dart';
import 'controllers/agent_client_registration_controller.dart';
import 'controllers/auth_email_controller.dart';
import 'controllers/dev_login_controller.dart';
import 'controllers/unsubscribe_controller.dart';
import 'controllers/auth_oidc_controller.dart';
import 'controllers/firebase_sw_controller.dart';
import 'controllers/websocket_controller.dart';
import 'controllers/graphiql_controller.dart';
import 'controllers/health_controller.dart';
import 'controllers/image_download_controller.dart';
import 'controllers/graphql_controller.dart';
import 'controllers/invite_accept_existing_controller.dart';
import 'controllers/invite_preview_controller.dart';
import 'controllers/mcp/mcp_agent_guide.dart';
import 'controllers/mcp/mcp_attention.dart';
import 'controllers/mcp/mcp_attention_writes.dart';
import 'controllers/mcp/mcp_contacts_check.dart';
import 'controllers/mcp/mcp_dev_evidence.dart';
import 'controllers/mcp/mcp_dev_users.dart';
import 'controllers/mcp/mcp_discussion_act.dart';
import 'controllers/mcp/mcp_discussion_writes.dart';
import 'controllers/mcp/mcp_fact_writes.dart';
import 'controllers/mcp/mcp_media.dart';
import 'controllers/mcp/mcp_invites_prepare.dart';
import 'controllers/mcp/mcp_onboarding_resume.dart';
import 'controllers/mcp/mcp_people_add.dart';
import 'controllers/mcp/mcp_people_reads.dart';
import 'controllers/mcp/mcp_personal_writes.dart';
import 'controllers/mcp/mcp_person_remove.dart';
import 'controllers/mcp/mcp_person_update.dart';
import 'controllers/mcp/mcp_forward_writes.dart';
import 'controllers/mcp/mcp_invitation_writes.dart';
import 'controllers/mcp/mcp_knowledge_writes.dart';
import 'controllers/mcp/mcp_profile_update.dart';
import 'controllers/mcp/mcp_post_writes.dart';
import 'controllers/mcp/mcp_request_share.dart';
import 'controllers/mcp/mcp_request_writes.dart';
import 'controllers/mcp/mcp_statements.dart';
import 'controllers/mcp/mcp_stub_controller.dart';
import 'controllers/mcp/mcp_tags_apply.dart';
import 'controllers/mcp/mcp_field_arrange.dart';
import 'controllers/mcp/mcp_field_edits.dart';
import 'controllers/mcp/mcp_ties_set.dart';
import 'controllers/mcp/mcp_tool_call.dart';
import 'controllers/mcp/mcp_trust_writes.dart';
import 'controllers/oauth/oauth_authorize_controller.dart';
import 'controllers/oauth/oauth_authorize_page.dart';
import 'controllers/oauth/oauth_discovery_controller.dart';
import 'controllers/oauth/oauth_token_controller.dart';
import 'controllers/qa_email_sink_controller.dart';
import 'controllers/qa_integration_controller.dart';
import 'controllers/qa_send_fcm_controller.dart';
import 'controllers/private_avatar_download_controller.dart';
import 'controllers/push_action_controller.dart';
import 'controllers/room_attachment_download_controller.dart';
import 'controllers/semantic_health_controller.dart';
import 'controllers/session_controller.dart';
import 'http/client_ip_resolver.dart';
import 'http/dev_login_path.dart';
import 'http/oauth_state_codec.dart';
import 'http/qa_request_gate.dart';
import 'http/request_log_sanitizer.dart';
import 'middleware/auth_middleware.dart';

@Injectable(order: 4)
class RootRouter {
  RootRouter(
    this._env,
    this._authMiddleware,
    this._wsController,
    this._graphqlController,
    this._graphiqlController,
    this._healthController,
    this._firebaseSwController,
    this._roomAttachmentDownloadController,
    this._invitePreviewController,
    this._inviteAcceptExistingController,
    this._accountCredentialsController,
    this._accountProfileController,
    this._sessionController,
    this._authGoogleController,
    this._authEmailController,
    this._qaEmailSinkController,
    this._qaIntegrationController,
    this._qaSendFcmController,
    this._unsubscribeController,
    this._pushActionController,
  );

  final Env _env;

  final AuthMiddleware _authMiddleware;

  final WebSocketController _wsController;

  final GraphqlController _graphqlController;

  final GraphiqlController _graphiqlController;

  final HealthController _healthController;

  final FirebaseSwController _firebaseSwController;

  final RoomAttachmentDownloadController _roomAttachmentDownloadController;

  final InvitePreviewController _invitePreviewController;

  final InviteAcceptExistingController _inviteAcceptExistingController;

  final AccountCredentialsController _accountCredentialsController;

  final AccountProfileController _accountProfileController;

  final SessionController _sessionController;

  final AuthOidcController _authGoogleController;

  final AuthEmailController _authEmailController;

  final QaEmailSinkController _qaEmailSinkController;

  final QaIntegrationController _qaIntegrationController;

  final QaSendFcmController _qaSendFcmController;

  final UnsubscribeController _unsubscribeController;

  final PushActionController _pushActionController;

  static final _log = Logger('RootRouter');
  static const _mcpPath = '/mcp';
  static const _devMcpPath = '/_qa/mcp';
  static const _agentCorsPaths = {
    _mcpPath,
    OAuthDiscoveryController.tokenPath,
    AgentClientRegistrationController.path,
    OAuthDiscoveryController.revokePath,
  };

  late final _issuer = Uri.parse(_env.serverUri.origin);
  late final _mcpResource = _issuer.resolve(_mcpPath);

  @postConstruct
  Future<void> registerMcpResource() async {
    if (_env.agentApiEnabled) {
      await GetIt.I<AgentAuthRepositoryPort>().ensureResource(_mcpResource);
    }
  }

  McpDeveloperAccess _developerAccess(
    String token,
    Future<Uri> Function(String) issueLoginUrl,
  ) {
    final puppets = GetIt.I<DevPuppetRepositoryPort<DatabaseConnectionUser>>();
    return McpDeveloperAccess(
      token: token,
      instructions: mcpDeveloperInstructions,
      resolveAgent: (userId) async {
        final (:principal, :grant) = await puppets.resolvePrincipalWithGrant(
          userId,
        );
        final user = await GetIt.I<UserCase>().getProfile(id: userId);
        return (principal: principal, grant: grant, user: user);
      },
      tools: mcpDevUserTools(
        DevAccountCase(
          puppets,
          GetIt.I<CredentialAuthCase>(),
          GetIt.I<InvitationCase>(),
          GetIt.I<MutatingUnitOfWorkPort>(),
        ),
        evidenceTools: mcpDevEvidenceTools(
          resolveActor: puppets.resolvePrincipal,
          lookupPuppetEmail: puppets.findEmailByUserId,
          emailSink: QaEmailSink(_env),
          notifications: DevNotificationEvidenceCase(
            NotificationOutboxRepository(GetIt.I<TenturaDb>()).forDevEvidence,
            GetIt.I<NotificationPreferenceRepositoryPort>(),
            GetIt.I<NotificationIdentityPort>(),
          ),
        ),
        issueLoginUrl: issueLoginUrl,
        eraseUser: (userId) async {
          if (!await puppets.isPuppet(userId)) {
            throw const DevPuppetPrincipalRefused(
              DevPuppetRefusalKind.notPuppet,
            );
          }
          await GetIt.I<UserCase>().deleteById(id: userId);
        },
        blockParticipant: (actorId, requestId, userId) async {
          final principal = await puppets.resolvePrincipal(actorId);
          if (!await puppets.isPuppet(userId)) {
            throw const DevPuppetPrincipalRefused(
              DevPuppetRefusalKind.notPuppet,
            );
          }
          final result =
              await DevParticipantBlockedRepository(
                GetIt.I<TenturaDb>(),
              ).block(
                requestId: requestId,
                authorId: principal.userId,
                userId: userId,
              );
          switch (result) {
            case DevParticipantBlockedResult.blocked:
              return;
            case DevParticipantBlockedResult.requestNotFound:
              throw const McpOperatorToolRefusal(
                'request_not_found',
                'Request not found',
              );
            case DevParticipantBlockedResult.notAuthor:
              throw const McpOperatorToolRefusal(
                'not_author',
                'Only the Request author can run this fixture',
              );
            case DevParticipantBlockedResult.requestNotOpen:
              throw const McpOperatorToolRefusal(
                'request_not_open',
                'Request must be open',
              );
            case DevParticipantBlockedResult.participantNotFound:
              throw const McpOperatorToolRefusal(
                'participant_not_found',
                'Participant not found',
              );
          }
        },
        advanceDeadline: (actorId, requestId, phase) async {
          final principal = await puppets.resolvePrincipal(actorId);
          return DevRequestDeadlineCase(
            DevRequestDeadlineRepository(GetIt.I<TenturaDb>()),
            GetIt.I<MutatingUnitOfWorkPort>(),
            GetIt.I<DeadlineReminderSweepCase>(),
            GetIt.I<StaleRequestReminderSweepCase>(),
          ).run(requestId: requestId, authorId: principal.userId, phase: phase);
        },
        expirePost: (actorId, postId) async {
          final principal = await puppets.resolvePrincipal(actorId);
          await GetIt.I<PostExpirySweepCase>().runDue(
            qaTarget: (postId: postId, authorId: principal.userId),
          );
        },
        adjustClosure: (actorId, requestId, mode) async {
          final principal = await puppets.resolvePrincipal(actorId);
          await ClosureExpiryFixtureCase(
            GetIt.I<ClosureRepositoryPort>(),
            GetIt.I<ClosureFinalizeSweepCase>(),
          ).runAsAuthor(
            beaconId: requestId,
            authorId: principal.userId,
            mode: mode,
            beacons: GetIt.I<BeaconRepositoryPort>(),
            unitOfWork: GetIt.I<MutatingUnitOfWorkPort>(),
          );
        },
      ),
    );
  }

  Handler routeHandler() {
    late final resources = AgentResourceRegistry(
      GetIt.I<AgentAuthRepositoryPort>(),
    );
    late final oauthAuthorize = OAuthAuthorizeCase(
      GetIt.I<AgentAuthRepositoryPort>(),
      resources,
      GetIt.I<CimdClientResolver>(),
      GetIt.I<SessionCase>(),
      GetIt.I<MutatingUnitOfWorkPort>(),
      termsVersion: _env.agentTermsVersion,
      users: GetIt.I<UserCase>(),
    );
    late final onNewOAuthAccount = _env.agentApiEnabled
        ? oauthAuthorize.requireProfileSetup
        : null;
    final authTelegramController = AuthOidcController(
      _env,
      GetIt.I<OidcProviderPort>(instanceName: kTelegramOidcProvider),
      GetIt.I<OidcCase>(),
      GetIt.I<SessionCase>(),
      GetIt.I<OAuthStateCodec>(),
    );
    late final images = ImageDownloadController(GetIt.I<RemoteStoragePort>());
    final router = Router().plus
      ..use(
        logRequests(
          logger: (message, isError) =>
              sanitizedRequestLogger(message, isError: isError),
        ),
      )
      ..use(sentryRequestTracing(env: _env))
      ..get('/health', _healthController.handler)
      ..get('/graphiql', _graphiqlController.handler)
      ..get(kPathFirebaseSwJs, _firebaseSwController.handler)
      ..get(kPathWebSocketEndpoint, _wsController.handler)
      ..post(
        kPathGraphQLEndpointV2,
        _graphqlController.handler,
        use: _authMiddleware.extractJwtClaims,
      )
      ..get(
        '$kPathRoomAttachmentDownload/<attachmentId>',
        _roomAttachmentDownloadController.handler,
        use: _authMiddleware.verifyBearerJwt,
      )
      ..get(
        '$kPathImageDownload/placeholder/<fileName>',
        (Request _, String fileName) => images.placeholder(fileName),
      )
      ..get(
        '$kPathImageDownload/<authorId>/<fileName>',
        (Request _, String authorId, String fileName) =>
            images.uploaded(authorId, fileName),
        use: _authMiddleware.requireBearerJwt(body: ''),
      )
      ..get(
        PrivateAvatarDownloadController.path,
        (Request request) =>
            GetIt.I<PrivateAvatarDownloadController>().handler(request),
        use: _authMiddleware.verifyBearerJwt,
      )
      ..get(
        '/api/v2/invite/<code>/preview',
        _invitePreviewController.handler,
        use: _authMiddleware.extractJwtOrSessionClaims,
      )
      ..post(
        '/api/v2/invite/<code>/preview',
        _invitePreviewController.handler,
        use: _authMiddleware.verifyBearerJwt,
      )
      ..post(
        '/api/v2/session/access-token',
        _sessionController.accessToken,
      )
      ..post(
        '/api/v2/session/logout',
        _sessionController.logout,
      )
      ..post(
        '/api/v2/session/from-bearer',
        _sessionController.fromBearer,
        use: _authMiddleware.verifyBearerJwt,
      )
      ..get(
        '/api/auth/google/start',
        _authGoogleController.start,
      )
      ..post(
        '/api/auth/google/link/intent',
        _authGoogleController.linkIntent,
        use: _authMiddleware.verifyBearerJwt,
      )
      ..get(
        '/api/auth/google/link/start',
        _authGoogleController.linkStart,
      )
      ..get(
        '/api/auth/google/callback',
        (Request request) => _authGoogleController.callback(
          request,
          onNewOAuthAccount: onNewOAuthAccount,
        ),
      )
      ..get(
        '/api/auth/telegram/start',
        authTelegramController.start,
      )
      ..post(
        '/api/auth/telegram/link/intent',
        authTelegramController.linkIntent,
        use: _authMiddleware.verifyBearerJwt,
      )
      ..get(
        '/api/auth/telegram/link/start',
        authTelegramController.linkStart,
      )
      ..get(
        '/api/auth/telegram/callback',
        (Request request) => authTelegramController.callback(
          request,
          onNewOAuthAccount: onNewOAuthAccount,
        ),
      )
      ..post(
        '/api/auth/telegram/confirm',
        (Request request) => authTelegramController.confirm(
          request,
          onNewOAuthAccount: onNewOAuthAccount,
        ),
      )
      ..post(
        '/api/v2/auth/email/start',
        _authEmailController.start,
      )
      ..post(
        '/api/v2/auth/email/test-login',
        _authEmailController.testLogin,
      )
      ..post(
        '/api/v2/auth/email/link/start',
        _authEmailController.linkStart,
        use: _authMiddleware.verifyBearerJwt,
      )
      ..get(
        '/auth/email/verify',
        _authEmailController.verifyGet,
      )
      ..post(
        '/auth/email/verify',
        _authEmailController.verifyPost,
      )
      ..get(
        '/email/unsubscribe',
        _unsubscribeController.getPage,
      )
      ..post(
        '/email/unsubscribe',
        _unsubscribeController.post,
      )
      // Plan push buttons (#220 §5.9): the signed action token is the only
      // credential, so no auth middleware.
      ..post(PushActionController.path, _pushActionController.post)
      ..get(PushActionController.path, _pushActionController.methodNotAllowed)
      ..post(
        '/api/v2/invite/<code>/accept-as-existing',
        _inviteAcceptExistingController.handler,
        use: _authMiddleware.verifyBearerJwt,
      )
      ..get(
        '/api/v2/accounts/me/credentials',
        _accountCredentialsController.list,
        use: _authMiddleware.verifyBearerJwt,
      )
      ..post(
        '/api/v2/accounts/me/credentials',
        _accountCredentialsController.link,
        use: _authMiddleware.verifyBearerJwt,
      )
      ..post(
        '/api/v2/accounts/me/credentials/google',
        _accountCredentialsController.linkGoogle,
        use: _authMiddleware.verifyBearerJwt,
      )
      ..delete(
        '/api/v2/accounts/me/credentials/<credentialId>',
        _accountCredentialsController.remove,
        use: _authMiddleware.verifyBearerJwt,
      )
      // Cookie or Bearer: the static landing post-signup name step uses the
      // session cookie directly (no JWT in landing JS).
      ..get(
        '/api/v2/accounts/me/profile',
        _accountProfileController.get,
        use: _authMiddleware.extractJwtOrSessionClaims,
      )
      ..patch(
        '/api/v2/accounts/me/profile',
        _accountProfileController.patch,
        use: _authMiddleware.extractJwtOrSessionClaims,
      );

    if (_env.semanticHealthToken.isNotEmpty) {
      router.get(
        SemanticHealthController.path,
        SemanticHealthController(
          _env,
          SemanticHealthRepository(GetIt.I<TenturaDb>()).read,
          GetIt.I<SemanticSearchStatusPort>(),
        ).handler,
      );
    }

    if (_env.isQaAuthEnabled) {
      router
        ..get(
          '/_qa/latest-email',
          _qaEmailSinkController.latestEmail,
        )
        ..post('/_qa/integration/bootstrap', _qaIntegrationController.bootstrap)
        ..post(
          '/_qa/integration/witness-fixture',
          _qaIntegrationController.witnessFixture,
        )
        ..post(
          '/_qa/send-fcm',
          _qaSendFcmController.sendFcm,
        )
        ..post(
          '/_qa/integration/realtime-socket',
          _qaIntegrationController.realtimeSocket,
        )
        ..post(
          '/_qa/integration/closure-fixture',
          _qaIntegrationController.closureFixture,
        )
        ..post(
          '/_qa/integration/expire-closure',
          _qaIntegrationController.expireClosure,
        );
    }

    final devMcpBearer = _env.devMcpBearer;
    if (_env.devMcpEnabled && devMcpBearer == null) {
      _log.severe(
        'DEV_MCP_ENABLED requires ENVIRONMENT=dev and a DEV_MCP_TOKEN of at least 32 characters',
      );
    }
    late final publicOrigin = _env.publicOrigin.isEmpty
        ? _issuer
        : Uri.parse(_env.publicOrigin);
    late final devLogin = DevLoginController(
      publicOrigin,
      DevLoginLinkCase(
        GetIt.I<DevPuppetRepositoryPort<DatabaseConnectionUser>>(),
        GetIt.I<SessionCase>(),
        GetIt.I<MutatingUnitOfWorkPort>(),
      ),
      GetIt.I<SessionCase>(),
    );
    final developer = devMcpBearer == null
        ? null
        : _developerAccess(devMcpBearer, devLogin.issueUrl);
    late final peopleReadRepository = AgentPeopleReadRepository(
      GetIt.I<TenturaDb>(),
    );
    late final candidates = CandidateFamiliarityRepository(
      GetIt.I<TenturaDb>(),
    );
    late final familiarity = CandidateFamiliarityCase(
      candidates.read,
      GetIt.I<BeaconHelpOffererForwardPathCase>(),
      GetIt.I<PersonNoteCase>(),
      GetIt.I<PeopleTagsCase>(),
    );
    late final userContexts = AgentContextRepository(GetIt.I<TenturaDb>());
    late final agentBeacons = AgentBeaconReadRepository(GetIt.I<TenturaDb>());
    late final agentInbox = AgentInboxRepository(GetIt.I<TenturaDb>());
    late final agentAttention = AgentAttentionRepository(GetIt.I<TenturaDb>());
    late final peopleReads = McpPeopleReads(
      facts: GetIt.I<BeaconFactCardCase>(),
      savedFacts: GetIt.I<SavedFactCase>(),
      plans: GetIt.I<BeaconPlanCase>(),
      search: GetIt.I<FieldSearchCase>(),
      suggestions: GetIt.I<ForwardSuggestionsCase>(),
      visibility: GetIt.I<FieldVisibilityCase>(),
      fieldRequests: GetIt.I<ConstellationFieldRequestsCase>(),
      magnets: GetIt.I<ConstellationTagMagnetCase>(),
      snapshots: GetIt.I<ConstellationLayoutSnapshotCase>(),
      posts: GetIt.I<PostCase>(),
      postCandidates: peopleReadRepository.postCandidates,
      field: GetIt.I<ConstellationFieldCase>(),
      tags: GetIt.I<PeopleTagsCase>(),
      capabilities: GetIt.I<CapabilityProjectionCase>(),
      routing: GetIt.I<CapabilityRoutingCase>(),
      notes: GetIt.I<PersonNoteCase>(),
      contexts: GetIt.I<PersonContextCase>(),
      contacts: GetIt.I<UserContactRepositoryPort>(),
      limits: GetIt.I<EffectiveLimitsService>(),
      attention: GetIt.I<AttentionQueryPort>(),
      inbox: agentInbox,
      acceptedCards: GetIt.I<OfferAcceptedDismissalCase>(),
      clearing: GetIt.I<AttentionClearCase>(),
      contactChecksToday: peopleReadRepository.contactChecksToday,
      genealogy: GetIt.I<InviteGenealogyCase>(),
      trustChain: GetIt.I<ConstellationTrustChainCase>(),
      mutualTrust: GetIt.I<ConstellationMutualTrustCase>(),
      memberWebs: GetIt.I<BeaconMemberWebsCase>(),
      isVisible: peopleReadRepository.isVisible,
      mutualFriendIds: peopleReadRepository.mutualFriendIds,
      invitees: peopleReadRepository.invitees,
      profiles: peopleReadRepository.profiles,
      history: GetIt.I<PeopleListMetaCase>(),
      labels: GetIt.I<CapabilityCase>(),
      phantoms: GetIt.I<PhantomCase>(),
      merges: GetIt.I<PhantomMergeCase>(),
      seeds: GetIt.I<InviteSeedAttestationCase>(),
      invitations: peopleReadRepository.invitations,
      invitationTTL: _env.invitationTTL,
      memberships: userContexts.list,
      forwards: GetIt.I<ForwardCase>(),
      forwardCandidates: GetIt.I<ForwardCandidatesCase>(),
      forwardGraph: GetIt.I<BeaconForwardGraphCase>(),
      forwardPath: GetIt.I<BeaconHelpOffererForwardPathCase>(),
      inbound: GetIt.I<ForwardInboundQueryCase>(),
      forwardReasons: GetIt.I<PersonCapabilityEventRepositoryPort>(),
      blocks: GetIt.I<UserBlockRepositoryPort>(),
      profileLookup: GetIt.I<UserProfileBatchLookup>(),
      forwardContext: GetIt.I<ForwardCandidateContextCase>(),
      candidateFamiliarity: familiarity,
      beacons: agentBeacons,
      hierarchy: GetIt.I<BeaconHierarchyRepositoryPort>(),
      growth: GetIt.I<PostBudCase>(),
      authorInvites: GetIt.I<AuthorInviteCase>(),
      room: GetIt.I<BeaconRoomCase>(),
      coordination: GetIt.I<CoordinationCase>(),
      settings: publicOrigin.resolve('/#/settings/sign-in-methods'),
      availability: GetIt.I<UserAvailabilityCase>(),
      notificationPreferences: GetIt.I<NotificationPreferenceCase>(),
      trustPreferences: GetIt.I<TrustPreferenceCase>(),
      discoverability: GetIt.I<EmailDiscoverabilityPort>(),
      secret: _env.privateKey.seed,
    );
    late final operations = AgentOperationRepository(GetIt.I<TenturaDb>());
    late final requestWrites = McpRequestWrites(
      GetIt.I<BeaconCase>(),
      GetIt.I<ClosureCase>(),
      GetIt.I<CapabilityRoutingCase>(),
      GetIt.I<CommitmentQueryCase>(),
      GetIt.I<CoordinationCase>(),
      GetIt.I<HelpOfferCase>(),
      GetIt.I<ForwardCase>(),
      GetIt.I<BeaconRepositoryPort>(),
      operations,
      GetIt.I<MutatingUnitOfWorkPort>(),
      BeaconRepository(GetIt.I<TenturaDb>()).copiedFactTextsForPublication,
      familiarity,
      GetIt.I<AuthorInviteCase>(),
      GetIt.I<BeaconRoomCase>(),
      candidates.allKnown,
      GetIt.I<BeaconPlanCase>(),
      agentBeacons.setArchived,
      GetIt.I<BeaconChildCreatePort>(),
      GetIt.I<PostBudCase>(),
      GetIt.I<BeaconFactCardCase>(),
      agentBeacons.ownRequestByClientOp,
    );
    late final mcp = McpStubController(
      resource: _mcpResource,
      publicOrigin: publicOrigin,
      resources: resources,
      bearer: AgentBearerCase(GetIt.I<AgentAuthRepositoryPort>()),
      developer: developer,
      registry: loadMcpAgentGuide(
        principalTools: {
          mcpContactsCheckName: mcpContactsCheck(GetIt.I<ContactCheckCase>()),
          mcpInvitesPrepareName: mcpInvitesPrepare(
            GetIt.I<PhantomCase>(),
            publicOrigin,
          ),
          mcpPeopleAddName: mcpPeopleAdd(GetIt.I<PhantomCase>(), operations),
          mcpOnboardingResumeName: mcpOnboardingResume(
            AgentOnboardingResume(
              ownerGraph: GetIt.I<OwnerGraphTransactionPort>(),
              work: GetIt.I<MutatingUnitOfWorkPort>(),
              runs: OnboardingRunRepository(GetIt.I<TenturaDb>()),
              people: GetIt.I<PhantomCase>(),
              checks: GetIt.I<ContactCheckCase>(),
              tags: GetIt.I<PeopleTagsCase>(),
              notes: GetIt.I<PersonNoteCase>(),
              beacons: GetIt.I<BeaconCase>(),
              posts: GetIt.I<PostCase>(),
              field: GetIt.I<FieldArrangeCase>(),
              budget: AgentBudgetRepository(GetIt.I<TenturaDb>()),
              operations: operations,
            ),
            publicOrigin,
          ),
          ...mcpInvitationWrites(
            invitationByDigest: peopleReadRepository.invitationByDigest,
            invitations: GetIt.I<InvitationCase>(),
            people: GetIt.I<PhantomCase>(),
            merges: GetIt.I<PhantomMergeCase>(),
            seeds: GetIt.I<InviteSeedAttestationCase>(),
          ),
          ...mcpKnowledgeWrites(
            contacts: GetIt.I<ContactCase>(),
            notes: GetIt.I<PersonNoteCase>(),
            avatars: GetIt.I<PrivateAvatarRepositoryPort>(),
            capabilities: GetIt.I<CapabilityCase>(),
            seeds: GetIt.I<InviteSeedAttestationCase>(),
            visible: peopleReadRepository.isVisible,
            setMembership: userContexts.setMembership,
          ),
          mcpPersonUpdateName: mcpPersonUpdate(
            AgentPersonUpdate(
              GetIt.I<OwnerGraphTransactionPort>(),
              GetIt.I<PhantomCase>(),
              GetIt.I<ContactCase>(),
              GetIt.I<PersonNoteCase>(),
              GetIt.I<PrivateAvatarRepositoryPort>(),
            ),
            operations,
            GetIt.I.maybeGet<GuardedFetcher>() ?? GuardedFetcher(),
            peopleReadRepository.isVisible,
          ),
          mcpProfileUpdateName: mcpProfileUpdate(GetIt.I<UserCase>()),
          ...mcpPersonalWrites(
            GetIt.I<UserAvailabilityCase>(),
            GetIt.I<NotificationPreferenceCase>(),
            GetIt.I<TrustPreferenceCase>(),
          ),
          ...requestWrites.tools,
          ...mcpForwardWrites(
            GetIt.I<ForwardCase>(),
            GetIt.I<ForwardEdgeRepositoryPort>(),
            GetIt.I<PhantomForwardDeliveryCase>(),
            GetIt.I<BeaconCase>(),
            GetIt.I<CapabilityRoutingCase>(),
          ),
          ...mcpPostWrites(
            GetIt.I<NotificationPreferenceCase>(),
            GetIt.I<PostLockPort>(),
            GetIt.I<BeaconCase>(),
            GetIt.I<PostCase>(),
            GetIt.I<ForwardCase>(),
            GetIt.I<MutatingUnitOfWorkPort>(),
            operations,
            agentBeacons.setPinned,
          ),
          ...mcpDiscussionWrites(GetIt.I<BeaconRoomCase>()),
          for (final write in FactWrite.values)
            write.name: write.tool(
              GetIt.I<BeaconFactCardCase>(),
              GetIt.I<SavedFactCase>(),
            ),
          ...mcpMedia(
            GetIt.I<PostCase>(),
            GetIt.I<BeaconRoomCase>(),
            GetIt.I<BeaconFactCardCase>(),
            operations,
            AgentBeaconReadRepository(
              GetIt.I<TenturaDb>(),
            ).postOfDraftAttachment,
          ),
          mcpDiscussionActName: mcpDiscussionAct(
            GetIt.I<BeaconRoomCase>(),
            GetIt.I<BeaconRoomRepositoryPort>(),
            GetIt.I<PollingCase>(),
            GetIt.I<RoomBatonCase>(),
            GetIt.I<RoomBatonRepositoryPort>(),
          ),
          ...mcpTrustWrites(
            GetIt.I<UserTrustEdgeCase>(),
            GetIt.I<UserBlockCase>(),
            peopleReadRepository.isVisible,
          ),
          mcpRequestShareName: mcpRequestShare(
            GetIt.I<ForwardCase>(),
            GetIt.I<PhantomCase>(),
            candidates.allKnown,
            publicOrigin,
          ),
          mcpPersonRemoveName: mcpPersonRemove(GetIt.I<PhantomCase>()),
          mcpTiesSetName: mcpTiesSet(GetIt.I<PhantomTieCase>(), operations),
          ...mcpFieldEdits(
            operations: operations,
            ownerGraph: GetIt.I<OwnerGraphTransactionPort>(),
            anchors: GetIt.I<ConstellationAnchorCase>(),
            snapshots: GetIt.I<ConstellationLayoutSnapshotCase>(),
            magnets: GetIt.I<ConstellationTagMagnetCase>(),
            newcomers: GetIt.I<ConstellationNewPeopleCase>(),
            visibility: GetIt.I<FieldVisibilityCase>(),
            tags: GetIt.I<PeopleTagsCase>(),
            deletedTag: peopleReadRepository.deletedTag,
          ),
          ...mcpFieldWrites(GetIt.I<FieldArrangeCase>(), operations),
          mcpTagsApplyName: mcpTagsApply(
            AgentTagsApply(
              GetIt.I<PeopleTagsCase>(),
              GetIt.I<ScopedPeopleTagsRepositoryPort>(),
            ),
            operations,
          ),
          ...peopleReads.tools,
          ...mcpAttention(
            AgentAttentionCase(
              agentAttention,
              GetIt.I<AttentionAckPort>(),
              GetIt.I<AttentionReconciliationPort>(),
              GetIt.I<MutatingUnitOfWorkPort>(),
            ),
            operations,
          ),
          ...mcpAttentionWrites(
            operations: operations,
            work: GetIt.I<MutatingUnitOfWorkPort>(),
            beacons: agentBeacons,
            sweeps: agentAttention,
            inbox: agentInbox,
            removals: GetIt.I<ForwardRemovalCase>(),
            marks: GetIt.I<AttentionAckPort>(),
            settlement: GetIt.I<AttentionSettlementCase>(),
            clearing: GetIt.I<AttentionClearCase>(),
            sweeping: GetIt.I<AttentionSweepCase>(),
            reconciliation: GetIt.I<ObligationReconciliationCase>(),
            room: GetIt.I<BeaconRoomCase>(),
            people: GetIt.I<BeaconPeopleSeenCase>(),
            accepted: GetIt.I<OfferAcceptedDismissalCase>(),
            feedback: GetIt.I<FeedbackPromptCase>(),
          ),
          ...mcpStatements(
            authoring: GetIt.I<StatementAuthoringCase>(),
            reviews: GetIt.I<StatementReviewCase>(),
            feedback: GetIt.I<FeedbackPromptCase>(),
            publicOrigin: publicOrigin,
          ),
        },
      ),
      toolCall: McpToolCall(
        () => AgentOperationRepository(GetIt.I<TenturaDb>()),
        AgentBudgetRepository(GetIt.I<TenturaDb>()),
        _env.privateKey.seed,
        ownerGraph: GetIt.I<OwnerGraphTransactionPort>(),
        requests: requestWrites,
        facts: GetIt.I<BeaconFactCardCase>(),
        factRevisionText: agentBeacons.factRevisionText,
        people: GetIt.I<PhantomCase>(),
        posts: GetIt.I<PostCase>(),
        exfiltration: AgentExfiltrationPolicy(
          AgentPrivateTextRepository(GetIt.I<TenturaDb>()).read,
          _env.contactMatchKeyRing,
        ),
      ),
    );

    if (developer != null) {
      router
        ..post(_devMcpPath, (Request request) => mcp.postDeveloper(request))
        ..get('$devLoginPath<token>', devLogin.redeem);
    }
    if (_env.agentApiEnabled) {
      late final discovery = OAuthDiscoveryController(_issuer, resources);
      late final authorize = OAuthAuthorizeController(
        oauthAuthorize,
        _issuer,
        _authEmailController,
        needInvite: _env.isNeedInvite,
        providers: [
          if (_authGoogleController.isConfigured) OidcProviderId.google,
          if (authTelegramController.isConfigured) OidcProviderId.telegram,
        ],
      );
      late final tokens = OAuthTokenController(
        OAuthTokenCase(
          GetIt.I<AgentAuthRepositoryPort>(),
          resources,
          GetIt.I<MutatingUnitOfWorkPort>(),
          OAuthRefreshGrace(_env.privateKey.seed),
        ),
      );
      late final limits = GetIt.I<OAuthRateLimiterPort>();
      Future<Response> limited(
        Request request,
        OAuthRateBucket bucket,
        FutureOr<Response> Function(String ip) next,
      ) async {
        final ip = ClientIpResolver.resolve(request, _env.trustedProxyCidrs);
        try {
          await limits.check(bucket, ip);
          return await next(ip);
        } on OAuthRateLimitExceeded catch (limit) {
          final seconds =
              (limit.retryAfter.inMicroseconds / Duration.microsecondsPerSecond)
                  .ceil();
          return Response(
            429,
            headers: {
              'retry-after': seconds.toString(),
              'cache-control': 'no-store',
            },
          );
        }
      }

      if (_env.isQaAuthEnabled) {
        router
          ..post(
            '/_qa/integration/first-circle-fixture',
            (Request request) => _qaIntegrationController.firstCircleFixture(
              request,
              beacons: GetIt.I<BeaconCase>(),
              grants: QaAgentGrantFixtureCase(
                GetIt.I<AgentAuthRepositoryPort>(),
                GetIt.I<MutatingUnitOfWorkPort>(),
              ),
              resource: _mcpResource,
            ),
          )
          // A QA browser test plays the user's assistant, which is not a
          // browser: relay its call to the real MCP endpoint without the
          // page's Origin, which MCP rejects. The QA token rides in the
          // `_qa_token` query; Authorization carries the agent's bearer.
          ..post(
            '/_qa/integration/mcp',
            (Request request) => isQaRequestAllowed(request, _env)
                ? mcp.post(request.change(headers: {'origin': null}))
                : Response.notFound(null),
          );
      }

      const protectedResource = OAuthDiscoveryController.protectedResourcePath;
      router
        ..get(_mcpPath, (Request request) => mcp.get(request))
        ..post(_mcpPath, (Request request) => mcp.post(request))
        ..get(
          OAuthDiscoveryController.authorizationServerPath,
          (Request request) => discovery.authorizationServer(request),
        )
        ..get(
          OAuthDiscoveryController.authorizePath,
          (Request request) => limited(
            request,
            OAuthRateBucket.authorize,
            (ip) => authorize.get(request, clientIp: ip),
          ),
        )
        ..post(
          '${OAuthDiscoveryController.authorizePath}/decision',
          (Request request) => authorize.decision(request),
        )
        ..post(
          OAuthDiscoveryController.tokenPath,
          (Request request) => limited(
            request,
            OAuthRateBucket.token,
            (_) => tokens.token(request),
          ),
        )
        ..post(
          OAuthDiscoveryController.revokePath,
          (Request request) => tokens.revoke(request),
        )
        ..post(
          oauthEmailStartPath,
          (Request request) => authorize.startEmail(request),
        )
        ..post(
          oauthEmailCodePath,
          (Request request) => authorize.confirmEmailCode(request),
        )
        ..post(
          oauthProfilePath,
          (Request request) => authorize.saveProfile(request),
        )
        ..get(
          protectedResource,
          (Request request) => discovery.protectedResource(_mcpPath),
        )
        ..get(
          '$protectedResource/<resourcePath|.+>',
          (Request request, String resourcePath) =>
              discovery.protectedResource('/$resourcePath'),
        )
        ..post(
          AgentClientRegistrationController.path,
          (Request request) => limited(
            request,
            OAuthRateBucket.register,
            (_) => GetIt.I<AgentClientRegistrationController>().post(request),
          ),
        );
    }

    final apiHandler = corsHeaders(
      headers: {
        ACCESS_CONTROL_ALLOW_CREDENTIALS: 'false',
        ACCESS_CONTROL_ALLOW_ORIGIN: _env.serverUri.origin,
        ACCESS_CONTROL_ALLOW_HEADERS:
            'sentry-trace, baggage, content-type, authorization, '
            '$kHeaderQueryContext, accept, user-agent',
      },
    )(router.call);
    final agentHandler = corsHeaders(
      headers: const {
        ACCESS_CONTROL_ALLOW_CREDENTIALS: 'false',
        ACCESS_CONTROL_ALLOW_ORIGIN: '*',
        ACCESS_CONTROL_ALLOW_HEADERS:
            'Authorization, Content-Type, Mcp-Protocol-Version, '
            'Mcp-Method, Mcp-Name, Mcp-Session-Id',
        ACCESS_CONTROL_EXPOSE_HEADERS: 'WWW-Authenticate',
      },
    )(router.call);

    return (request) {
      final path = '/${request.url.path}';
      if (path.startsWith('/api/')) return apiHandler(request);
      if (_env.agentApiEnabled &&
          (_agentCorsPaths.contains(path) ||
              path.startsWith('/.well-known/oauth-'))) {
        return agentHandler(request);
      }
      return router.call(request);
    };
  }
}
