@Tags(['pg', 'repo-files'])
library;

import 'package:image/image.dart' as image;
import 'package:test/test.dart';

import 'package:tentura_server/domain/port/image_repository_port.dart';

import 'mcp_request_reuse_fixture.dart';

Future<void> main() => lifecycleTests('request_reuse_media', (fixture) {
  late Lifecycle f;
  late String source;
  late List<String> photos;

  /// Two different pictures; the cover is not the first one.
  setUp(() async {
    f = fixture();
    source = await f.seed();
    photos = [];
    for (final width in [8, 12]) {
      final staged = await f.apply(
        stageTool,
        source,
        fields: {
          'file': picture(
            image.encodePng(image.Image(width: width, height: 6)),
          ),
        },
      );
      photos.add(staged['image_id']! as String);
    }
    await f.apply(mediaTool, source, fields: media(photos, photos.last));
    final app = await f.app(source);
    expect(app.images.map((i) => i.id), photos);
    expect(app.coverImageId, photos.last);
  });

  Future<List<Object?>> bytes(Iterable<String> ids) async => [
    for (final id in ids) await getIt<ImageRepositoryPort>().get(id: id),
  ];

  test(
    'someone else’s photos and cover never reach the reader’s draft or the response',
    () async {
      final reader = await f.reader(source);
      final images = await reader.rows('image');
      String? body;
      reader.onToolResponse = (_, response) => body = response.body;
      final reused = await reader.reuse(source);
      final draft = await reader.childInApp(reused.id);
      expect(draft.images, isEmpty);
      expect(draft.coverImageId, isNull);
      expect(draft.coverThumbImageId, isNull);
      for (final photo in photos) {
        expect(body, isNot(contains(photo)));
      }
      expect(await reader.rows('image'), images);
    },
  );

  test(
    'the author’s own reuse stores every photo again in order with the matching cover',
    () async {
      final reused = await f.author.reuse(source);
      final draft = await f.app(reused.id);
      final copies = [for (final i in draft.images) i.id];
      expect(copies, hasLength(2));
      expect(copies.toSet().intersection(photos.toSet()), isEmpty);
      final original = await bytes(photos);
      expect(original.first, isNot(original.last));
      expect(await bytes(copies), original);
      expect(draft.coverImageId, copies.last);
      expect((await f.app(source)).images.map((i) => i.id), photos);
    },
  );
});
