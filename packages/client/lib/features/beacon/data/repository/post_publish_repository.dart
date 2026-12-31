import 'dart:convert';

import 'package:built_collection/built_collection.dart';
import 'package:injectable/injectable.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/port/post_publish_port.dart';

import '../gql/_g/post_publish.req.gql.dart';

@Singleton(as: PostPublishPort, env: [Environment.dev, Environment.prod])
class PostPublishRepository implements PostPublishPort {
  const PostPublishRepository(this._remoteApiService);

  final RemoteRequestClient _remoteApiService;

  static const _label = 'PostPublish';

  @override
  Future<PostPublishResult> postPublish({
    required String beaconId,
    required String body,
    required List<String> mentionUserIds,
    required List<int> mentionOffsets,
    required List<int> mentionLengths,
    required List<String> recipientIds,
    required Map<String, String> notes,
    required BeaconForwardPolicyValue forwardPolicy,
    List<String> phantomRecipientIds = const [],
    Duration? lifetime,
  }) async {
    final result = await _remoteApiService
        .request(
          GPostPublishReq(
            (b) => b.vars
              ..id = beaconId
              ..body = body
              ..mentionUserIds = ListBuilder(mentionUserIds)
              ..mentionOffsets = ListBuilder(mentionOffsets)
              ..mentionLengths = ListBuilder(mentionLengths)
              ..recipientIds = ListBuilder(recipientIds)
              ..phantomRecipientIds = phantomRecipientIds.isEmpty
                  ? null
                  : ListBuilder(phantomRecipientIds)
              ..notes = notes.isEmpty ? null : jsonEncode(notes)
              ..forwardPolicy = forwardPolicy.value
              ..lifetimeHours = lifetime?.inHours,
          ),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).postPublish);
    final handoverLinks = <PhantomHandoverLink>[];
    for (final row in result.phantomHandoverLinks) {
      if (row.phantomId.trim().isEmpty) continue;
      final link = _parseInviteLink(row.inviteUrl);
      if (link != null) {
        handoverLinks.add((phantomId: row.phantomId, link: link));
      }
    }
    return PostPublishResult(
      beaconId: result.beaconId,
      rootMessageId: result.rootMessageId,
      handoverLinks: List.unmodifiable(handoverLinks),
      expiresAt: result.expiresAt == null || result.expiresAt!.isEmpty
          ? null
          : DateTime.parse(result.expiresAt!).toUtc(),
    );
  }
}

// A malformed handover must not become a shareable link or hide valid links
// for other recipients of the same, already-published Post.
Uri? _parseInviteLink(String value) {
  if (value.trim().isEmpty) return null;
  try {
    final link = serverAbsoluteUri(value);
    if ((link.scheme != 'https' && link.scheme != 'http') ||
        link.host.isEmpty) {
      return null;
    }
    return switch (link.pathSegments) {
      ['invite', final code] when code.trim().isNotEmpty => link,
      _ => null,
    };
  } on FormatException {
    return null;
  }
}
