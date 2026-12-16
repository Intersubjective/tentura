// Plan D0: `PostSummary.status` maps the wire smallint (0 open, 6 closed by
// budding) through the real `PostsRepository` and Ferry link chain.

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/features/inbox/data/repository/posts_repository.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';

import '../../support/remote_wire_harness.dart';

Map<String, dynamic> _row(String id, int status) => {
  '__typename': 'v2_PostSummary',
  'id': id,
  'authorId': 'Uauthor000001',
  'authorName': 'Author',
  'authorAvatar': '',
  'rootImageUrl': null,
  'rootImageUrls': <String>[],
  'rootImageCount': 0,
  'rootExcerpt': 'Who has a ladder?',
  'lastMessageExcerpt': null,
  'lastMessageIsRoot': status == 0,
  'lastMessageAt': null,
  'lastActivityAt': '2026-10-11T08:00:00.000Z',
  'pinnedAt': null,
  'mutedUntil': null,
  'mutedForever': false,
  'unreadCount': 0,
  'participantCount': 0,
  'notOpenedCount': 0,
  'myDeclinedForwardCount': 0,
  'previewParticipants': <Object>[],
  'isAuthor': false,
  'status': status,
};

void main() {
  group('PostsRepository keeps the photo total separate from preview URLs', () {
    const previews = [
      'https://images.example/cover.jpg',
      'https://images.example/b.jpg',
      'https://images.example/a.jpg',
    ];
    for (final (urls, count) in [(previews, 4), (const <String>[], 0)]) {
      test(
        'myPosts maps ${urls.length} ordered URLs and a total of $count',
        () async {
          final row = _row('Bpost00000001', 0)
            ..['rootImageUrl'] = urls.firstOrNull
            ..['rootImageUrls'] = urls
            ..['rootImageCount'] = count;
          await withRemoteWire(
            {
              'MyPosts': {
                '__typename': 'query_root',
                'myPosts': [row],
              },
            },
            <WireSent>[],
            (remote) async {
              final PostSummary post = (await PostsRepository(
                remote,
              ).myPosts()).single;
              expect(post.id, row['id']);
              expect(post.rootImageUrl, urls.firstOrNull);
              final List<String> previewUrls = post.rootImageUrls;
              final int total = post.rootImageCount;
              expect(previewUrls, orderedEquals(urls));
              expect(total, count);
            },
          );
        },
      );
    }
  });

  test('myPosts maps open and closed Post status', () async {
    late List<PostSummary> posts;
    await withRemoteWire(
      {
        'MyPosts': {
          '__typename': 'query_root',
          'myPosts': [_row('Bpost00000001', 0), _row('Bpost00000002', 6)],
        },
      },
      <WireSent>[],
      (remote) async {
        posts = await PostsRepository(remote).myPosts();
      },
    );
    expect(posts.first.lastMessageIsRoot, isTrue);
    expect(posts.last.lastMessageIsRoot, isFalse);
    expect(posts.first.status, BeaconStatus.open);
    expect(posts.first.isClosed, isFalse);
    expect(posts.last.status, BeaconStatus.closed);
    expect(posts.last.isClosed, isTrue);
  });

  test('postSummary maps a closed Post', () async {
    late PostSummary? post;
    await withRemoteWire(
      {
        'PostSummary': {
          '__typename': 'query_root',
          'postSummary': _row('Bpost00000002', 6),
        },
      },
      <WireSent>[],
      (remote) async {
        post = await PostsRepository(remote).postSummary('Bpost00000002');
      },
    );
    expect(post?.isClosed, isTrue);
    expect(post?.lastMessageIsRoot, isFalse);
  });
}
