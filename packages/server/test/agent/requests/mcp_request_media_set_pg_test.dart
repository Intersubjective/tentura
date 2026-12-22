@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';

import 'mcp_request_lifecycle_fixture.dart';

Future<void> main() async {
  final skip = await knowledgeHasuraSkipReason();
  await lifecycleTests('media_set', (fixture) {
    for (final graphql in [false, true]) {
      test(
        'ordered photos, replacement, symbol cover and removal converge in Request state and ${graphql ? 'BeaconFetchById' : 'the app repository'}',
        () async {
          final f = fixture();
          final id = await f.seed();
          final reader = await f.reader(id);
          final graph = graphql ? await startKnowledgeHasura(f.api) : null;
          Future<void> check(
            List<String> ids,
            String? cover, {
            String source = 'photo',
          }) async {
            final app = await f.app(id);
            expect(app.images.map((image) => image.id), ids);
            expect(app.coverImageId, cover);
            expect(app.coverSource.name, source);
            expect(app.coverThumbImageId, isNull);
            for (final viewer in [f.author, reader]) {
              final page =
                  (await f.state(id, caller: viewer, expand: 'media'))['media']!
                      as JsonObject;
              expect(jsonRows(page['items']).map((item) => item['id']), ids);
              expect(page['coverImageId'] ?? page['cover_image_id'], cover);
              if (ids.isNotEmpty) {
                expect(page['coverSource'] ?? page['cover_source'], source);
              }
            }
            if (graph != null) {
              final row =
                  (await graph(f.author, '''{ beacon_by_pk(id:"$id") {
              cover_image_id cover_source cover_thumb_image_id
              beacon_images(order_by:{position:asc}) { image { id } }
            }}'''))['beacon_by_pk']!
                      as JsonObject;
              expect(row['cover_image_id'], cover);
              expect(row['cover_source'], app.coverSource.wireValue);
              expect(row['cover_thumb_image_id'], isNull);
              expect(
                jsonRows(
                  row['beacon_images'],
                ).map((r) => (r['image']! as JsonObject)['id']),
                ids,
              );
            }
          }

          final a = await f.stage(id);
          await f.apply(mediaTool, id, fields: media([a], a));
          await check([a], a);
          final b = await f.stage(id);
          await f.apply(mediaTool, id, fields: media([a, b], a));
          await check([a, b], a);
          await f.apply(
            mediaTool,
            id,
            fields: media([b, a], a, source: 'symbol'),
          );
          await check([b, a], a, source: 'symbol');
          // App-only cropped thumbnail must not survive replacement of A.
          final thumb = await f.stage(id);
          final fromApp = await getIt<BeaconCase>().setMedia(
            beaconId: id,
            userId: f.author.id,
            imageIds: [b, a],
            coverImageId: a,
            coverSource: BeaconCoverSource.photo.wireValue,
            coverThumbImageId: thumb,
            coverThumbImageIdPresent: true,
          );
          expect(fromApp.coverThumbImageId, thumb);
          await f.apply(mediaTool, id, fields: media([b], b));
          await check([b], b);
          Future<List<Object?>> queued() async => [
            for (final row in await f.api.oauth.query(
              'SELECT image_id::text FROM public.image_object_gc WHERE author_id=@owner',
              {'owner': f.author.id},
            ))
              row.single,
          ];
          expect(await queued(), contains(a));
          expect(await queued(), isNot(contains(b)));
          await f.apply(mediaTool, id, fields: media([], null));
          await check([], null);
          expect(await queued(), containsAll([a, b]));
        },
        skip: graphql ? skip : null,
      );
    }
    test(
      'invalid sets and a foreign editor preserve order, cover and staged ownership',
      () async {
        final f = fixture();
        final id = await f.seed();
        final a = await f.stage(id);
        await f.apply(mediaTool, id, fields: media([a], a));
        final b = await f.stage(id);
        final other = await f.stage(await f.seed());
        for (final fields in [
          media([a, a], a),
          media([a, const Uuid().v4()], a),
          media([a, other], a),
          media([a], b),
          media([a], null),
          media([], a),
        ]) {
          await f.denied(mediaTool, id, fields: fields);
        }
        await f.denied(
          mediaTool,
          id,
          fields: media([b], b),
          caller: await f.reader(id),
        );
      },
    );
  });
}
