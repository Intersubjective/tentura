@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_request_lifecycle_fixture.dart';

Future<void> main() => lifecycleTests('cover', (fixture) {
  test('only the visible photo cover can be downloaded', () async {
    final f = fixture();
    final id = await f.seed();
    final reader = await f.reader(id);
    final outsider = await f.reader(await f.seed());
    const tool = 'tentura_request_cover';
    final args = {'request_id': id};
    final ownerMedia = (await f.state(id, expand: 'media'))['media'];
    expect(ownerMedia, containsPair('canAppendPhotos', true));
    final readerMedia = (await f.state(
      id,
      caller: reader,
      expand: 'media',
    ))['media'];
    expect(readerMedia, isNot(contains('canAppendPhotos')));
    final photo = await f.stage(id);
    expect((await reader.read(tool, args))['base64'], '');
    await f.apply(mediaTool, id, fields: media([photo], photo));
    expect(await reader.read(tool, args), {
      'request_id': id,
      'base64': picture()['base64'],
    });
    expect(
      (await outsider.call(tool, args)).body,
      isNot(contains(picture()['base64'])),
    );
    expect(
      (await reader.call(tool, {...args, 'image_id': photo})).body,
      isNot(contains(picture()['base64'])),
    );
    await f.apply(
      mediaTool,
      id,
      fields: media([photo], photo, source: 'symbol'),
    );
    expect((await reader.read(tool, args))['base64'], '');
  });
});
