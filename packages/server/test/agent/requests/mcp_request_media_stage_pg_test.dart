@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';

import 'mcp_request_lifecycle_fixture.dart';

Future<void> main() => lifecycleTests('media_stage', (fixture) {
  test('inline PNG is stored privately until the author attaches it', () async {
    final f = fixture();
    final id = await f.seed();
    final reader = await f.reader(id);
    final photo = await f.stage(id);
    final staged = await f.api.oauth.query(
      'SELECT image_id::text FROM public.beacon_image_stage WHERE beacon_id=@id',
      {'id': id},
    );
    expect(staged.single.single, photo);
    expect(
      f.storage.objects.entries.singleWhere((e) => e.key.contains(photo)).value,
      base64Decode(picture()['base64']! as String),
    );
    expect((await f.app(id)).images, isEmpty);
    for (final viewer in [f.author, reader]) {
      final state = await f.state(id, expand: 'media', caller: viewer);
      expect(state['media'], containsPair('items', isEmpty));
      expect(jsonEncode(state), isNot(contains(photo)));
    }
  });

  // Wire assumptions for the two image-specific errors not yet named in
  // the inventory: distinguish invalid bytes from a missing inline upload.
  for (final (label, file, code) in <(String, JsonObject Function(), String)>[
    (
      'non-image content',
      () => picture(utf8.encode('not a picture')),
      'attachment_not_image',
    ),
    ('an empty image', () => picture([]), 'attachment_empty'),
    (
      'more than ten MiB',
      () => picture(Uint8List(10 * 1024 * 1024 + 1)),
      'attachment_too_large',
    ),
    (
      'a remote link instead of content',
      () => {
        'name': 'garden.png',
        'mime_type': 'image/png',
        'url': 'https://example.invalid/photo.png',
      },
      'attachment_inline_required',
    ),
  ]) {
    test('$label leaves no image row, stage or stored bytes', () async {
      final f = fixture();
      final denied = await f.denied(
        stageTool,
        await f.seed(),
        fields: {'file': file()},
      );
      // JSON-RPC invalid params (-32602) is not a media refusal. Even a
      // URL-only upload must be declined by the tool, without fetching it.
      expect(denied['code'], isNot(-32602));
      expect(denied['code'], code);
    });
  }
  test('a reader cannot stage an image on another author’s Request', () async {
    final f = fixture();
    final id = await f.seed();
    expect(
      await f.denied(
        stageTool,
        id,
        caller: await f.reader(id),
        fields: {'file': picture()},
      ),
      containsPair('code', 'request_unavailable'),
    );
  });
  test(
    'the ten-image limit counts both attached and still staged photos',
    () async {
      final f = fixture();
      final id = await f.seed();
      final first = await f.stage(id);
      await f.apply(mediaTool, id, fields: media([first], first));
      final ids = {first};
      for (var i = 1; i < 10; i++) {
        ids.add(await f.stage(id));
      }
      expect(ids, hasLength(10));
      final stored = f.storage.objects.keys.toSet();
      final writes = f.storage.writtenKeys.toList();
      // Assume the same attachment_limit_reached reason already documented
      // for MCP uploads to Posts and discussions.
      expect(
        await f.denied(stageTool, id, fields: {'file': picture()}),
        containsPair('code', 'attachment_limit_reached'),
      );
      expect(
        f.storage.writtenKeys,
        writes,
        reason: 'Rejected upload wrote bytes',
      );
      expect(f.storage.objects.keys, unorderedEquals(stored));
    },
  );
});
