import 'dart:async';
import 'dart:developer';
import 'package:ferry/ferry.dart'
    show
        Client,
        FetchPolicy,
        Link,
        NextLink,
        OperationRequest,
        OperationResponse,
        OperationType;
import 'package:gql_exec/gql_exec.dart' show GraphQLError, Request, Response;
import 'package:gql_http_link/gql_http_link.dart';
import 'package:gql_error_link/gql_error_link.dart';
import 'package:http/http.dart' as http;
import 'package:meta/meta.dart' show visibleForTesting;
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:tentura/app/sentry/sentry_init.dart';
import 'package:tentura/data/service/network_reachability.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/features/beacon_threads/domain/exception/baton_exceptions.dart';
import 'package:tentura/features/beacon_threads/domain/exception/beacon_fact_card_exceptions.dart';
import 'package:tentura/features/beacon_lobby/data/model/beacon_lobby_error_mapper.dart';
import 'package:tentura/features/beacon_plan/data/model/beacon_plan_error_mapper.dart';
import 'package:tentura/features/beacon_threads/data/model/now_line_error_mapper.dart';
import 'package:tentura/features/beacon_threads/domain/exception/beacon_fact_already_pinned_exception.dart';
import 'package:tentura_root/consts.dart';

import 'auth_link.dart';
import 'fetch_cancellation_link.dart';
import 'auth_loss_classifier.dart';
import 'package:tentura/features/constellation/data/model/constellation_error_mapper.dart';
import 'package:tentura/features/closure/data/model/closure_error_mapper.dart';
import 'package:tentura/features/people_tags/data/model/people_tags_error_mapper.dart';

import 'beacon_hierarchy_error_mapper.dart';
import 'v2_upload_multipart_link.dart';

typedef ClientParams = ({
  String apiEndpointUrl,
  String apiEndpointUrlV2,
  String userAgent,
  Duration requestTimeout,
});

Future<Client> buildClient({
  required ClientParams params,
  required Future<String?> Function() getToken,
  http.Client? httpClient,
  NetworkReachability? reachability,
}) async {
  final defaultHeaders = {
    kHeaderAccept: kContentApplicationJson,
    kHeaderUserAgent: params.userAgent,
  };

  final hasuraHttpClient = AbortableGraphqlHttpClient(
    httpClient ?? _createGraphqlHttpClient(),
  );
  final tenturaV2HttpClient = AbortableGraphqlHttpClient(
    httpClient ?? _createGraphqlHttpClient(),
  );

  return _DeferredDeliveryClient(
    defaultFetchPolicies: {
      OperationType.query: FetchPolicy.NoCache,
      OperationType.mutation: FetchPolicy.NoCache,
      OperationType.subscription: FetchPolicy.NoCache,
    },
    link: Link.from([
      if (reachability != null) _ReachabilityLink(reachability),

      _TimeoutLink(params.requestTimeout),

      _HasuraSetofScalarFixLink(),

      CancellableDedupeLink(),
      FetchCancellationLink(),

      AuthLink(getToken),

      ErrorLink(
        onException: (request, forward, exception) {
          log(exception.toString());
          // Classify the link/transport exception (ServerException carrying
          // GraphQL errors, HTTP status, parse failures, socket errors, …) so
          // the UI shows the real cause instead of a flattened, type-erased
          // `Exception` that always looked like "no internet".
          throw mapRemoteFailure(exception);
        },
        onGraphQLError: (request, forward, response) {
          log(response.errors.toString());
          throwGraphQLErrors(response.errors);
        },
      ),

      _V2RoutingLink(
        hasuraLink: HttpLink(
          params.apiEndpointUrl,
          defaultHeaders: defaultHeaders,
          httpClient: hasuraHttpClient,
        ),
        tenturaV2Link: Link.from([
          V2UploadMultipartLink(
            uri: Uri.parse(params.apiEndpointUrlV2),
            httpClient: tenturaV2HttpClient,
            defaultHeaders: defaultHeaders,
          ),
          HttpLink(
            params.apiEndpointUrlV2,
            defaultHeaders: defaultHeaders,
            httpClient: tenturaV2HttpClient,
          ),
        ]),
      ),
    ]),
  );
}

/// Operations that stream large multipart bodies over potentially slow
/// connections and must not be capped by a fixed request timeout —
/// [V2UploadMultipartLink] already carries them unbounded today. Shared by
/// [_TimeoutLink] and the outer request timeout in `RemoteApiClient.request`
/// so both caps agree on which operations are allowed to run long.
const kUnboundedGraphQLOperationNames = {
  'BeaconAddImage',
  'BeaconStageImage',
  'BeaconSetMedia',
};

/// Every other operation must complete or fail within [timeout] instead of
/// hanging the caller (and therefore the UI's loading state) forever.
class _TimeoutLink extends Link {
  _TimeoutLink(this.timeout);

  final Duration timeout;

  @override
  Stream<Response> request(Request request, [NextLink? forward]) {
    final stream = forward!(request);
    if (kUnboundedGraphQLOperationNames.contains(
      request.operation.operationName,
    )) {
      return stream;
    }
    return stream.timeout(
      timeout,
      onTimeout: (sink) {
        sink
          ..addError(
            mapRemoteFailure(
              TimeoutException('GraphQL request timed out', timeout),
            ),
          )
          ..close();
      },
    );
  }
}

/// Hands every response to the caller one microtask after ferry produced it.
///
/// Ferry shares one cached stream between equal requests until its last
/// listener leaves. Delivered synchronously, a caller awaiting `.first`
/// resumes while that stream is still firing: its cancel cannot release the
/// shared stream, and an equal request it sends right away joins it and is
/// handed the previous answer instead of its own (#513: a retry after an
/// offline failure kept seeing that failure). Delivered a microtask later, the
/// caller leaves before anything else is sent, so every request gets its own
/// answer.
class _DeferredDeliveryClient extends Client {
  _DeferredDeliveryClient({
    required super.link,
    super.defaultFetchPolicies,
  });

  @override
  Stream<OperationResponse<TData, TVars>> request<TData, TVars>(
    OperationRequest<TData, TVars> request, [
    Stream<OperationResponse<TData, TVars>> Function(
      OperationRequest<TData, TVars>,
    )?
    forward,
  ]) {
    final source = super.request(request, forward);
    return Stream.multi(
      (controller) {
        final subscription = source.listen(
          controller.add,
          onError: controller.addError,
          onDone: controller.close,
        );
        controller
          ..onPause = subscription.pause
          ..onResume = subscription.resume
          ..onCancel = subscription.cancel;
      },
      isBroadcast: source.isBroadcast,
    );
  }
}

/// Tells [NetworkReachability] what each request learned about the network
/// (#513): any answer from the server (data or its own error) means online, a
/// transport failure means offline. A timeout says neither: the server may be
/// slow on a working network, so it leaves the reachability as it was. Sits
/// outermost so it sees the errors already classified by the error link and
/// the timeout link.
class _ReachabilityLink extends Link {
  _ReachabilityLink(this.reachability);

  final NetworkReachability reachability;

  @override
  Stream<Response> request(Request request, [NextLink? forward]) =>
      forward!(request).transform(
        StreamTransformer.fromHandlers(
          handleData: (response, sink) {
            reachability.reportSuccess();
            sink.add(response);
          },
          handleError: (error, stackTrace, sink) {
            switch (mapRemoteFailure(error)) {
              case ConnectionUplinkException():
                reachability.reportTransportFailure();
              case RequestTimeoutException():
                break;
              default:
                reachability.reportSuccess();
            }
            sink.addError(error, stackTrace);
          },
        ),
      );
}

/// The error link's GraphQL-error handler: a typed domain exception for a
/// known server code, else [mapRemoteFailure]. A null or empty [errs]
/// (which `ErrorLink` itself never passes) maps like every other failure
/// path, to `UnknownException` / `RemoteApiException`, not a bare
/// `Exception`.
@visibleForTesting
Never throwGraphQLErrors(List<GraphQLError>? errs) {
  if (errs != null && errs.isNotEmpty) {
    final ext = errs.first.extensions;
    if (ext != null) {
      final code = int.tryParse(ext['code']?.toString() ?? '');
      final factId = ext['factCardId'] as String?;
      if (code == BeaconFactAlreadyPinnedException.codeNumber &&
          factId != null &&
          factId.isNotEmpty) {
        throw BeaconFactAlreadyPinnedException(
          factCardId: factId,
        );
      }
      throwIfBeaconFactCardError(code, ext);
      throwIfBeaconHierarchyError(code, ext);
      throwIfConstellationError(code, ext);
      throwIfClosureError(code);
      throwIfBatonError(code);
      throwIfPeopleTagsError(code);
      throwIfBeaconPlanError(code, ext);
      throwIfBeaconLobbyError(code);
      throwIfNowLineError(code, ext);
    }
  }
  // Same exception family as every other failure path: a null or
  // empty error list maps to UnknownException / RemoteApiException.
  throw mapRemoteFailure(errs);
}

http.Client _createGraphqlHttpClient() {
  if (sentryDsn.isEmpty) {
    return http.Client();
  }
  return SentryHttpClient(
    client: http.Client(),
    captureFailedRequests: false,
  );
}

/// Routes each request to Hasura v1 or Tentura v2 by **operation name** only.
///
/// Operations implemented on Tentura V2 (`/api/v2/graphql`) **must** be
/// listed in `_V2RoutingLink._tenturaDirectOperationNames` so the client calls
/// V2 directly instead of going through Hasura (which would proxy to V2 via
/// remote schema, adding latency and coupling V2 availability to Hasura).
///
/// When adding a new V2 query or mutation on the server:
/// 1. Add the operation name (as in the client `.graphql` file) to
///    `_V2RoutingLink._tenturaDirectOperationNames`.
/// 2. Ensure the client operation selects only fields/types V2 exposes (same
///    names as in Hasura-introspected `schema.graphql` where applicable).
/// 3. File uploads use multipart on V2; the server `GraphqlController`
///    accepts both JSON and multipart — no extra client routing is needed.
///
/// Operations not listed here use `_V2RoutingLink.hasuraLink` (Hasura
/// `/api/v1/graphql`).
bool isTenturaDirectOperation(String? operationName) =>
    operationName != null &&
    _V2RoutingLink._tenturaDirectOperationNames.contains(operationName);

class _V2RoutingLink extends Link {
  _V2RoutingLink({
    required this.hasuraLink,
    required this.tenturaV2Link,
  });

  final Link hasuraLink;
  final Link tenturaV2Link;

  /// Client operation names whose resolvers live on Tentura V2.
  static const _tenturaDirectOperationNames = {
    'BeaconAddImage',
    'BeaconStageImage',
    'BeaconSetMedia',
    'BeaconOfferHelp',
    'BeaconHelpOfferRoleLabelSet',
    'BeaconCreate',
    'PostPublish',
    'PostUpdateDraft',
    'PostDraftAttachmentAdd',
    'PostDraftAttachmentRemove',
    'PostShorten',
    'PostClose',
    'BeaconChildCreate',
    'BeaconHierarchyCapabilities',
    'BeaconChildren',
    'BeaconChildPreview',
    'BeaconParentReference',
    'BeaconPromotionSource',
    'BeaconFork',
    'BeaconLineageForwardSuggestions',
    'BeaconUpdate',
    'BeaconUpdateDraft',
    'BeaconForwardGraph',
    'BeaconHelpOffererForwardPath',
    'BeaconInvolvementData',
    'BeaconInvolvementsData',
    'BeaconDeleteById',
    'BeaconRemoveImage',
    'BeaconReorderImages',
    'BeaconClose',
    'BeaconCancel',
    'BeaconExtendClosure',
    'BeaconReopen',
    'BeaconCloseNow',
    'ClosureState',
    'ClosureResultForViewer',
    'ClosureSaveOutcome',
    'ClosureSaveAcknowledgements',
    'ClosureSaveAuthorSplit',
    'ClosureToggleSupport',
    'ClosureDone',
    'ClosureSkip',
    'ClosureSetMark',
    'ClosureSaveStory',
    'BeaconWithdraw',
    // #486: «Can't help» tells the author (server `ForwardCase.cantHelp`).
    'InboxCantHelp',
    // #952: a plain recipient's first open stamps the sender's read receipt.
    'BeaconForwardMarkRead',
    'HelpOffersWithCoordination',
    'MyHelpOffer',
    'SetCoordinationResponse',
    'AcceptHelpOffer',
    'DeclineHelpOffer',
    'DeclineRemainingHelpOffers',
    'RemoveFromRoom',
    'BeaconReleaseCommitment',
    'SetBeaconStatus',
    'BeaconDisplayStatuses',
    'CreateComplaint',
    'FcmRegisterToken',
    'FcmTokenDelete',
    'FcmSendTestNotification',
    'EmailSendTest',
    'UserRecalculateBookkeeping',
    'ForwardBeacon',
    'ForwardPreapprovalRevoke',
    'ConfirmOfferedRequestForward',
    'PhantomForwardCancel',
    'ForwardCandidatesFetch',
    'ForwardCandidateContextFetch',
    'ForwardInboundSources',
    'ForwardReasonsFetch',
    'InvitationCreate',
    'InvitationUpdate',
    'InvitationAccept',
    'InvitationById',
    'InvitationTtl',
    'InviteGenealogy',
    'InviteGenealogyBetween',
    'InviteGenealogyChildren',
    'InviteGenealogyChildCounts',
    'InvitationDeleteById',
    'MyContacts',
    'ContactSet',
    'ContactDelete',
    'ConstellationFieldFetch',
    'ForwardRequestToPlaceholder',
    'PersonNote',
    'PersonNoteSearch',
    'PersonNoteUpsert',
    'PersonNoteDelete',
    'PersonPrivateAvatarUpload',
    'PersonPrivateAvatarDelete',
    'PhantomCreate',
    'PhantomCreateBatch',
    'MyEffectiveLimits',
    'PhantomUpdate',
    'PhantomDelete',
    'PhantomAddToMyMap',
    'PhantomInviteFromShared',
    'PhantomRequestRemoval',
    'PhantomHide',
    'PhantomUnhide',
    'PhantomHiddenEntries',
    'PhantomInviteEnsure',
    'PhantomInviteRotate',
    'PhantomLink',
    'JoinerReview',
    'JoinerReviewAcknowledge',
    'PhantomLinkProposalAnswer',
    'PhantomLinkProposalRemoveMe',
    'PhantomTieCreate',
    'PhantomTieDelete',
    'PhantomUnmerge',
    'PhantomHintDismiss',
    'ConstellationAnchorsFetch',
    'ConstellationFieldRequestsFetch',
    'ConstellationMutualTrustFetch',
    'ConstellationTrustChainFetch',
    'ConstellationAnchorsApply',
    'ConstellationAnchorsReset',
    'ConstellationAcknowledgeNew',
    'FieldHide',
    'FieldUnhide',
    // #1046: Field reads implemented on V2 — bypass Hasura remote schema.
    'FieldSearch',
    'FieldHiddenItems',
    'PersonFieldItems',
    'ConstellationViewerRelations',
    'BeaconMemberWebs',
    'ConstellationLayoutSnapshotRestore',
    'ConstellationLayoutSnapshotSave',
    'ConstellationLayoutFavouriteRestore',
    'ConstellationLayoutSnapshots',
    'ConstellationTagMagnets',
    'ConstellationTagMagnetUpsert',
    'ConstellationTagMagnetRemove',
    'UserBlock',
    'UserUnblock',
    'UserBlockPromote',
    'MyBlocks',
    'BlockInherited',
    'BlockPreview',
    'MutualFriendsFetch',
    'PollingAct',
    'ProfileDelete',
    'ProfileUpdate',
    'UserAvailabilityPause',
    'UserAvailabilityResume',
    'UserAvailabilitySetLimited',
    'SignIn',
    'SignOut',
    'ActivityAttention',
    'ActivityOffersV2',
    'AttentionFeed',
    'AttentionMarkers',
    'AttentionLiveObligations',
    'AttentionMarkSeen',
    'AttentionMarkUnseen',
    'AttentionMarkAllSeen',
    'AttentionMarkSeenForBeacon',
    'AttentionSurfaceSummary',
    'AttentionClearSnapshot',
    'AttentionClear',
    'AttentionDismissAll',
    'AttentionUndo',
    'AttentionReconcile',
    'AttentionRequestHistory',
    'MyWorkAttention',
    'AttentionSettle',
    'NotificationPreferencesFetch',
    'NotificationPreferencesUpdate',
    'RoomMessageTarget',
    'SignUp',
    'UserVote',
    'trustForceRefreshAll',
    'trustForceRefreshStar',
    'RoomMessageList',
    'BeaconParticipantList',
    'BeaconRoomReadWatermarks',
    'BeaconUpdateSeenBy',
    'RoomMessageCreate',
    'RoomMessageAttachmentAdd',
    'BeaconParticipantOfferHelp',
    'BeaconRoomNowLineUpdate',
    'BeaconStewardPromote',
    'RoomMessageReactionToggle',
    'BeaconRoomStateGet',
    'BeaconThreadsList',
    'BeaconActivityEventList',
    'InboxRoomContextBatch',
    'MyPosts',
    'RoomMessageEdit',
    'RoomMessageDelete',
    'MarkThreadSeen',
    'MarkBeaconPeopleSeen',
    'MarkBeaconUpdateSeen',
    'OfferAcceptedDismissals',
    'DismissOfferAccepted',
    'BeaconFactCardList',
    'BeaconFactCardPin',
    'BeaconFactCardCopy',
    'BeaconFactCardOrigin',
    'BeaconFactCopyDestinations',
    'BeaconFactCardCorrect',
    'BeaconFactCardAttachmentUpload',
    'BeaconFactCardRestore',
    'BeaconFactCardRevisions',
    'BeaconFactCardRemove',
    'BeaconFactCardSetVisibility',
    'BeaconFactCardSave',
    'BeaconFactCardUnsave',
    'BeaconFactCardSavedList',
    'BeaconFactCardSearch',
    'CapabilityPrivateLabelSet',
    'CapabilitySetViewerVisible',
    'PhantomCapabilityLabels',
    'PhantomCapabilityLabelsSet',
    'MyPrivateLabelsForUser',
    'PersonCapabilityCues',
    'PersonFriendContextBatch',
    'PeopleListMetaFetch',
    'PersonSharedContexts',
    'PersonTopCapabilitiesBatch',
    'SubjectiveTags',
    'ForwardContext',
    'MyRoutingTags',
    'TagExplanation',
    'CapabilityTagEvidence',
    'SeedRoutingAttestation',
    'RevokeAcknowledgement',
    'SetRoutingMute',
    'NoisyWallEnabled',
    'SetNoisyWallEnabled',
    'MyAgentGrants',
    'AgentGrantUpdate',
    'AgentGrantRevoke',
    'AgentOperations',
    'AgentOperationUndo',
    'EmailDiscoverability',
    'EmailDiscoverabilitySet',
    'EmailDiscoverabilityExplainerDismissed',
    'EmailDiscoverabilityExplainerDismiss',
    'InviteSeedPromptState',
    'InvitePromptStates',
    'InviteSeedPromptAnswer',
    'InviteSeedPromptSkip',
    'CoordinationItemList',
    'CoordinationItemMarkBlocker',
    'CoordinationItemResolveBlocker',
    'CoordinationItemCancelBlocker',
    'CoordinationItemMarkAsk',
    'CoordinationItemCreatePromise',
    'CoordinationItemCreateDraftPromise',
    'CoordinationItemPublishPromise',
    'CoordinationItemUpdateDraftPromise',
    'CoordinationItemDeleteDraftPromise',
    'CoordinationItemAcceptPromise',
    'CoordinationItemResolvePromise',
    'CoordinationItemCancelPromise',
    'CoordinationItemRedirectPromise',
    'CoordinationItemCreateDraftAsk',
    'CoordinationItemPublishAsk',
    'CoordinationItemUpdateDraftAsk',
    'CoordinationItemDeleteDraftAsk',
    'CoordinationItemCreateDraftBlocker',
    'CoordinationItemPublishBlocker',
    'CoordinationItemUpdateDraftBlocker',
    'CoordinationItemDeleteDraftBlocker',
    'CoordinationItemAcceptAsk',
    'CoordinationItemResolveAsk',
    'CoordinationItemCancelAsk',
    'CoordinationItemRedirectAsk',
    'CoordinationItemUpdate',
    'CoordinationItemUpdatePlan',
    'CoordinationItemAddPlanStep',
    'CoordinationItemResolvePlanStep',
    'CoordinationItemRemind',
    'CoordinationResponsibilityBatch',
    'CoordinationMyResponsibilityItems',
    'MarkBeaconItemsSeen',
    'MyWorkCoordinationItemActivity',
    'MyWorkLastActivityEvent',
    'BeaconPublish',
    'PostBudFromPost',
    'PostBudInviteCandidates',
    'AuthorInviteCreate',
    'AuthorInviteAccept',
    'AuthorInviteDecline',
    'AuthorInviteRevertDecline',
    'AuthorInviteWithdraw',
    'MyPendingAuthorInvites',
    'BeaconAuthorInvites',
    'BeaconBudObservers',
    'BeaconPlanGet',
    'BeaconPlanRevisions',
    'BeaconPlanRevision',
    'BeaconPlanSave',
    'BeaconPlanRestore',
    'BeaconPlanStepSetDone',
    'BeaconPlanAck',
    'BeaconPlanStepCantMake',
  };

  @override
  Stream<Response> request(Request request, [NextLink? forward]) {
    if (_tenturaDirectOperationNames.contains(
      request.operation.operationName,
    )) {
      return tenturaV2Link.request(request, forward);
    }
    return hasuraLink.request(request, forward);
  }

  @override
  Future<void> dispose() async {
    await hasuraLink.dispose();
    await tenturaV2Link.dispose();
  }
}

/// Normalizes Hasura `SETOF scalar` computed fields that are serialized as a
/// bare value instead of a JSON array when the result set contains exactly one
/// row.  See `packages/server/WORKAROUNDS.md` § 5.
class _HasuraSetofScalarFixLink extends Link {
  @override
  Stream<Response> request(Request request, [NextLink? forward]) {
    return forward!(request).map((response) {
      _wrapBareRejectedUserIds(response.data);
      return response;
    });
  }

  static void _wrapBareRejectedUserIds(Map<String, dynamic>? data) {
    if (data == null) return;
    final beacon = data['beacon_by_pk'];
    if (beacon is Map<String, dynamic>) {
      final val = beacon['rejected_user_ids'];
      if (val is String) {
        beacon['rejected_user_ids'] = <String>[val];
      }
    }
  }
}
