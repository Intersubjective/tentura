import 'dart:async';

import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/inbox/data/repository/inbox_repository.dart';
import 'package:tentura/features/inbox/domain/port/posts_repository_port.dart';
import 'package:tentura/features/my_work/data/repository/my_work_repository.dart';

enum CopySourceGroup { myActive, drafts, fromOthers, archive }

typedef CopySource = ({String id, String text, CopySourceGroup group});

/// Loads picker candidates from the viewer's existing lists, not by source ID.
final class CopySourcePickerCase {
  const CopySourcePickerCase(this._myWork, this._inbox, this._posts);

  final MyWorkRepository _myWork;
  final InboxRepository _inbox;
  final PostsRepositoryPort _posts;

  Future<List<CopySource>> load(BeaconKind kind, {required String viewerId}) =>
      switch (kind) {
        BeaconKind.request => _requests(viewerId),
        BeaconKind.post => _postSources(),
      };

  Future<List<CopySource>> _requests(String viewerId) async {
    final (work, archive, inbox) = await (
      _myWork.fetchInit(userId: viewerId),
      _myWork.fetchArchived(userId: viewerId),
      _inbox.fetch(userId: viewerId),
    ).wait;
    final sources = <String, CopySource>{};

    void add(Beacon beacon, {bool viewerArchived = false}) {
      if (!beacon.isRequest || !beacon.canReadContent) return;
      final group = _group(
        status: beacon.status,
        isAuthor: beacon.author.id == viewerId,
        archived: viewerArchived || beacon.isFinished,
      );
      if (group == null) return;
      final row = (id: beacon.id, text: beacon.title, group: group);
      // An archive occurrence wins even if a different list also returned it.
      if (group == CopySourceGroup.archive) {
        sources[beacon.id] = row;
      } else {
        sources.putIfAbsent(beacon.id, () => row);
      }
    }

    [
      ...work.authoredNonArchived,
      for (final row in work.helpOfferedNonArchived) row.beacon,
      for (final item in inbox) ?item.beacon,
    ].forEach(add);
    for (final beacon in [
      ...archive.authoredArchived,
      for (final row in archive.helpOfferedArchived) row.beacon,
    ]) {
      add(beacon, viewerArchived: true);
    }
    return sources.values.toList();
  }

  Future<List<CopySource>> _postSources() async {
    final posts = await _posts.myPosts();
    final now = DateTime.now();
    return [
      for (final post in posts)
        if (_group(
              status: post.status,
              isAuthor: post.isAuthor,
              archived: post.isArchivedAt(now),
            )
            case final group?)
          (id: post.id, text: post.rootExcerpt, group: group),
    ];
  }

  static CopySourceGroup? _group({
    required BeaconStatus status,
    required bool isAuthor,
    required bool archived,
  }) => switch (status) {
    BeaconStatus.deleted => null,
    BeaconStatus.draft when !isAuthor => null,
    _ when archived => CopySourceGroup.archive,
    BeaconStatus.draft => CopySourceGroup.drafts,
    _ => isAuthor ? CopySourceGroup.myActive : CopySourceGroup.fromOthers,
  };
}
