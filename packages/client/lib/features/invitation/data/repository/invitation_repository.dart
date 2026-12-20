import 'dart:async';

import 'package:injectable/injectable.dart';
import 'package:meta/meta.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/data/model/user_public_model.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/invitation_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/exception/server_exception.dart';

import '../../domain/entity/invite_preview.dart';
import '../../domain/exception.dart';
import '../../domain/port/invitation_accept_port.dart';
import '../gql/_g/invitation_accept.req.gql.dart';
import '../gql/_g/invitation_create.req.gql.dart';
import '../gql/_g/invitation_delete_by_id.req.gql.dart';
import '../gql/_g/invitation_fetch_by_id.req.gql.dart';
import '../gql/_g/invitation_ttl.req.gql.dart';
import '../gql/_g/invitation_update.req.gql.dart';
import '../gql/_g/invitations_fetch_by_user_id.data.gql.dart';
import '../gql/_g/invitations_fetch_by_user_id.req.gql.dart';

typedef InvitationFetchByIdResult = ({
  InvitationEntity invitation,
  Profile issuer,
});

/// Independently-paginated pending/accepted invitation lists from one
/// GraphQL round trip, plus a true aggregate count for the pending badge
/// (not just however many pending rows happen to be loaded so far).
typedef InvitationsFetchResult = ({
  List<InvitationEntity> pending,
  List<InvitationEntity> accepted,
  int pendingCount,
});

@Singleton(env: [Environment.dev, Environment.prod])
class InvitationRepository implements RequestInvitePreviewPort {
  InvitationRepository(this._remoteApiService);

  final RemoteApiService _remoteApiService;

  final _changesController = StreamController<void>.broadcast();

  /// Emits after create/delete so other invitation cubits can refetch.
  Stream<void> get changes => _changesController.stream;

  void invalidate() {
    scheduleMicrotask(() {
      if (!_changesController.isClosed) {
        _changesController.add(null);
      }
    });
  }

  @disposeMethod
  Future<void> dispose() => _changesController.close();

  Future<InvitationFetchByIdResult?> fetchById(String id) async {
    final invitation = await _remoteApiService
        .request(GInvitationByIdReq((b) => b.vars.id = id))
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).invitationById);
    if (invitation == null) {
      return null;
    }
    final timestamp = DateTime.parse(invitation.created_at);
    return (
      invitation: InvitationEntity(
        id: invitation.id,
        createdAt: timestamp,
        updatedAt: timestamp,
      ),
      issuer: (invitation.issuer as UserPublicModel).toEntity(),
    );
  }

  int? _ttlHours;

  /// How long an invitation stays valid, as the server is configured (the
  /// server's INVITATION_TTL, not the compiled default). Asked once.
  Future<int> fetchTtlHours() async {
    final cached = _ttlHours;
    if (cached != null) return cached;
    final hours = await _remoteApiService
        .request(GInvitationTtlReq())
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).invitationTtlHours);
    return _ttlHours = hours;
  }

  Future<InvitationsFetchResult> fetchMine({
    int pendingOffset = 0,
    int pendingLimit = kFetchWindowSize,
    int acceptedOffset = 0,
    int acceptedLimit = kFetchWindowSize,
  }) async {
    // The cutoff only trims stale rows, so an unanswered TTL lookup must not
    // keep the list from loading.
    final ttlHours = await fetchTtlHours().onError<Object>(
      (_, _) => kInvitationDefaultTTL,
    );
    final data = await _remoteApiService
        .request(
          GInvitationsFetchByUserIdReq(
            (b) => b.vars
              ..created_at_gt = DateTime.timestamp().subtract(
                Duration(hours: ttlHours),
              )
              ..pending_offset = pendingOffset
              ..pending_limit = pendingLimit
              ..accepted_offset = acceptedOffset
              ..accepted_limit = acceptedLimit,
          ),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label));
    return (
      pending: data.pending.map(_invitationFromRow).toList(),
      accepted: data.accepted.map(_invitationFromRow).toList(),
      pendingCount: data.pending_count.aggregate?.count ?? 0,
    );
  }

  InvitationEntity _invitationFromRow(GInvitationRow e) => InvitationEntity(
    id: e.id,
    beaconId: e.beacon_id,
    invitedId: e.invited_id,
    phantomId: e.phantom_id,
    addresseeName: e.addressee_name,
    inviteOrigin: e.invite_origin,
    acceptedAt: e.accepted_at,
    invitedName: e.invited?.display_name,
    invitedImageId: e.invited?.image_id,
    createdAt: e.created_at,
    updatedAt: e.updated_at,
    beaconTitle: e.beacon?.title,
  );

  Future<InvitationEntity> create({
    required String addresseeName,
    String? beaconId,
  }) async {
    final result = await _remoteApiService
        .request(
          GInvitationCreateReq(
            (b) => b.vars
              ..addresseeName = addresseeName
              ..beaconId = beaconId,
          ),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).invitationCreate);
    final entity = InvitationEntity(
      id: result.id,
      beaconId: result.beacon_id,
      invitedId: result.invited_id,
      addresseeName: result.addressee_name,
      createdAt: DateTime.parse(result.created_at),
      updatedAt: DateTime.parse(result.updated_at),
    );
    invalidate();
    return entity;
  }

  /// Renames the addressee of an own, still unconsumed invite.
  Future<InvitationEntity> update({
    required String id,
    required String addresseeName,
  }) async {
    final result = await _remoteApiService
        .request(
          GInvitationUpdateReq(
            (b) => b.vars
              ..id = id
              ..addresseeName = addresseeName,
          ),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).invitationUpdate);
    final entity = InvitationEntity(
      id: result.id,
      beaconId: result.beacon_id,
      invitedId: result.invited_id,
      addresseeName: result.addressee_name,
      createdAt: DateTime.parse(result.created_at),
      updatedAt: DateTime.parse(result.updated_at),
    );
    invalidate();
    return entity;
  }

  Future<void> deleteById(String id) async {
    final result = await _remoteApiService
        .request(GInvitationDeleteByIdReq((b) => b.vars.id = id))
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).invitationDelete);
    if (!result) {
      throw InvitationDeleteException(id);
    }
    invalidate();
  }

  Future<void> accept(String id) async {
    final result = await _remoteApiService
        .request(GInvitationAcceptReq((b) => b.vars.id = id))
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).invitationAccept);
    if (!result) {
      throw InvitationAcceptException(id);
    }
  }

  /// Caller-aware preview (`GET /api/v2/invite/:code/preview`).
  @override
  Future<InvitePreview> fetchInvitePreview(String code) =>
      _fetchInvitePreview(code, _remoteApiService.getAuthenticatedJson);

  @override
  Future<InvitePreview> fetchRequestInvitePreview(
    String code,
    String requestId,
  ) async {
    final preview = await _fetchInvitePreview(
      code,
      _remoteApiService.getAuthenticatedJson,
      requestId: requestId,
    );
    if (preview.codeStatus != InviteCodeStatus.blocked &&
        (preview.codeStatus != InviteCodeStatus.invalid ||
            preview.hasClosedRequest)) {
      return preview;
    }

    // Record the signed-in opening without attempting to claim the invite.
    return _fetchInvitePreview(
      code,
      _remoteApiService.postAuthenticatedJson,
      requestId: requestId,
    );
  }

  @override
  Future<void> recordClosedRequestOpened(
    String code, {
    String? requestId,
  }) => _fetchInvitePreview(
    code,
    _remoteApiService.postAuthenticatedJson,
    requestId: requestId,
  );

  Future<InvitePreview> fetchSignupInvitePreview(String code) =>
      _fetchInvitePreview(code, _remoteApiService.getPublicJson);

  Future<InvitePreview> _fetchInvitePreview(
    String code,
    Future<Map<String, dynamic>> Function(Uri) getJson, {
    String? requestId,
  }) async {
    try {
      final uri = _inviteApiUri(
        '/api/v2/invite/${Uri.encodeComponent(code)}/preview',
      );
      final json = await getJson(
        requestId == null
            ? uri
            : uri.replace(queryParameters: {'r': requestId}),
      );
      return InvitePreview.fromJson(json);
    } on ServerStatusException catch (e) {
      final mapped = mapPreviewAuthStatus(e.statusCode);
      if (mapped != null) {
        throw mapped;
      }
      rethrow;
    }
  }

  /// Accept an invitation for an existing account (V2 REST).
  ///
  /// An open Request invite grants admission, and a Post invite shares the
  /// Post. Only a plain invite can connect the account with the inviter.
  @override
  Future<ExistingInviteAcceptance> acceptExistingInvite(String code) async {
    try {
      final result = await _remoteApiService.postAuthenticatedJson(
        _inviteApiUri(
          '/api/v2/invite/${Uri.encodeComponent(code)}/accept-as-existing',
        ),
      );
      return switch (result) {
        {'ok': false} => throw const InvitationNoLongerValid(),
        {'requestLapsed': true} => ExistingInviteAcceptance.requestLapsed,
        _ => ExistingInviteAcceptance.accepted,
      };
    } on ServerStatusException catch (e) {
      throw mapAcceptExistingStatus(e.statusCode, code);
    }
  }

  Uri _inviteApiUri(String path) => Uri.parse(
    _remoteApiService.apiEndpointUrlV2,
  ).replace(path: path, query: '');

  @visibleForTesting
  static InvitationException mapAcceptExistingStatus(
    int statusCode,
    String code,
  ) => switch (statusCode) {
    404 => const InvitationNoLongerValid(),
    400 => const InvitationSelfOrInvalid(),
    401 || 403 => const InvitationAuthLost(),
    _ => InvitationAcceptException(code),
  };

  @visibleForTesting
  static InvitationException? mapPreviewAuthStatus(int statusCode) =>
      switch (statusCode) {
        401 || 403 => const InvitationAuthLost(),
        _ => null,
      };

  static const _label = 'Invitation';
}
