import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/data/service/remote_api_service.dart';

import '../../domain/entity/post_participant_preview.dart';
import '../../domain/entity/post_summary.dart';
import '../../domain/port/posts_repository_port.dart';
import '../gql/_g/my_posts.req.gql.dart';
import '../gql/_g/post_summary.req.gql.dart';
import '../gql/_g/post_summary_fields.data.gql.dart';

@Singleton(as: PostsRepositoryPort, env: [Environment.dev, Environment.prod])
class PostsRepository implements PostsRepositoryPort {
  const PostsRepository(this._remoteApiService);

  final RemoteRequestClient _remoteApiService;

  @override
  Future<List<PostSummary>> myPosts() async {
    final rows = await _remoteApiService
        .request(GMyPostsReq())
        .firstLinkResponse(label: 'MyPosts')
        .then((r) => r.dataOrThrow(label: 'MyPosts').myPosts);
    return [for (final row in rows) _toEntity(row)];
  }

  @override
  Future<PostSummary?> postSummary(String id) async {
    final row = await _remoteApiService
        .request(GPostSummaryReq((b) => b.vars.id = id))
        .firstLinkResponse(label: 'PostSummary')
        .then((r) => r.dataOrThrow(label: 'PostSummary').postSummary);
    return row == null ? null : _toEntity(row);
  }

  static PostSummary _toEntity(GPostSummaryFields row) => PostSummary(
    id: row.id,
    authorId: row.authorId,
    authorName: row.authorName,
    authorAvatar: row.authorAvatar,
    forwardedByName: row.forwardedByName,
    rootImageUrl: row.rootImageUrl,
    rootImageUrls: row.rootImageUrls.asList(),
    rootImageCount: row.rootImageCount,
    rootExcerpt: row.rootExcerpt ?? '',
    lastMessageExcerpt: row.lastMessageExcerpt,
    lastMessageIsRoot: row.lastMessageIsRoot,
    lastActivityAt:
        _parse(row.lastActivityAt) ??
        _parse(row.lastMessageAt) ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    pinnedAt: _parse(row.pinnedAt),
    mutedUntil: _parse(row.mutedUntil),
    mutedForever: row.mutedForever,
    unreadCount: row.unreadCount,
    replyCount: row.replyCount ?? 0,
    participantCount: row.participantCount,
    notOpenedCount: row.notOpenedCount,
    myDeclinedForwardCount: row.myDeclinedForwardCount,
    previewParticipants: [
      for (final peer in row.previewParticipants)
        PostParticipantPreview(
          id: peer.id,
          displayName: peer.displayName,
          avatar: peer.avatar,
        ),
    ],
    isAuthor: row.isAuthor,
    status: BeaconStatus.fromSmallint(row.status),
    expiresAt: _parse(row.expiresAt),
  );

  static DateTime? _parse(String? raw) =>
      raw == null ? null : DateTime.tryParse(raw)?.toUtc();
}
