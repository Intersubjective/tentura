@Tags(['pg', 'repo-files', 'multi-connection'])
library;

import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';

import '../../support/pg_wait.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart' show expectMcpScopeDenial;
import '../mcp/mcp_refusal_fixture.dart';
import 'mcp_request_lifecycle_fixture.dart';

const _append = 'tentura_request_media_append';

// Lifecycle.attempt deliberately has a closed set of destructive tools. Keep
// approval explicit here until the shared inventory/fixture gains this tool.
Future<http.Response> _attempt(
  Lifecycle f,
  String id,
  JsonObject fields, {
  KnowledgeViewer? caller,
  String? operation,
}) async {
  final key = operation ?? 'append-${f.sequence++}';
  expect(
    expectConfirmationRequired(
      await f.send(_append, id, fields: fields, caller: caller, key: key),
    ),
    key,
  );
  return f.send(
    _append,
    id,
    fields: fields,
    caller: caller,
    key: key,
    confirm: true,
  );
}

Future<JsonObject> _apply(
  Lifecycle f,
  String id,
  List<String> photos, {
  String? cover,
  KnowledgeViewer? caller,
}) async =>
    expectApplied(
          await _attempt(f, id, {
            'image_ids': photos,
            'cover_image_id': ?cover,
          }, caller: caller),
        )['structuredContent']!
        as JsonObject;

Future<void> _invalid(Lifecycle f, String id, JsonObject fields) async {
  final before = await f.effects();
  expectMcpRefusal(await _attempt(f, id, fields), 'invalid_request_media');
  expect(await f.effects(), before);
}

// The fixture shares this queue between tests. Each test has its own author.
Future<List<Object?>> _queuedImages(Lifecycle f) async => [
  for (final row in await f.api.oauth.query(
    'SELECT image_id::text FROM public.image_object_gc WHERE author_id=@owner',
    {'owner': f.author.id},
  ))
    row.single,
];

/// Force both confirmed calls to contend on distinct database connections,
/// rather than relying on HTTP scheduling to produce an actual overlap.
Future<List<http.Response>> _contendedAppends(
  Lifecycle f,
  String id,
  List<Future<http.Response> Function()> actions,
) async {
  final databaseEnv = f.api.oauth.target.databaseEnv;
  final gate = await Connection.open(
    databaseEnv.pgEndpoint,
    settings: databaseEnv.pgEndpointSettings,
  );
  addTearDown(gate.close);
  late Future<List<http.Response>> pending;
  var overlap = false;
  var finished = false;
  await gate.runTx((tx) async {
    await tx.execute(
      Sql.named('SELECT id FROM public.beacon WHERE id=@id FOR UPDATE'),
      parameters: {'id': id},
    );
    pending = Future.wait([
      for (final act in actions) act().whenComplete(() => finished = true),
    ])..ignore();
    final clock = Stopwatch()..start();
    while (!finished && clock.elapsed < kStableStateWait) {
      final blockers = await f.api.oauth.query('''
SELECT count(DISTINCT pid) FROM pg_stat_activity
WHERE datname=current_database() AND wait_event_type='Lock' AND state='active'
''');
      if ((blockers.single.single! as int) >= actions.length) {
        overlap = true;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  });
  final responses = await pending.timeout(kCompletionWait);
  expect(overlap, isTrue, reason: 'Both append writers must overlap');
  return responses;
}

Future<void> main() => lifecycleTests('media_append', (fixture) {
  test(
    'first append selects the first new photo and keeps unused stages',
    () async {
      final f = fixture();
      final id = await f.seed();
      await f.apply(mediaTool, id, fields: media([], null, source: 'symbol'));
      final a = await f.stage(id);
      final b = await f.stage(id);
      final later = await f.stage(id);
      expect(await _apply(f, id, [a, b]), {'request_id': id});
      final app = await f.app(id);
      expect(app.images.map((image) => image.id), [a, b]);
      expect(app.coverImageId, a);
      expect(app.coverSource, BeaconCoverSource.photo);
      expect(app.coverThumbImageId, isNull);
      expect(
        await f.api.oauth
            .query(
              'SELECT image_id::text FROM public.beacon_image_stage WHERE beacon_id=@id',
              {'id': id},
            )
            .then((rows) => rows.map((row) => row.single)),
        [later],
      );
      final reader = await f.reader(id);
      final page =
          (await f.state(id, caller: reader, expand: 'media'))['media']!
              as JsonObject;
      expect(jsonRows(page['items']).map((item) => item['id']), [a, b]);
      await _apply(f, id, [later]);
      expect((await f.app(id)).images.map((image) => image.id), [a, b, later]);
    },
  );

  for (final source in BeaconCoverSource.values) {
    test(
      'append preserves the existing ${source.name} cover and cropped thumbnail',
      () async {
        final f = fixture();
        final id = await f.seed();
        final a = await f.stage(id);
        final b = await f.stage(id);
        await f.apply(mediaTool, id, fields: media([a, b], b));
        final thumb = await f.stage(id);
        await getIt<BeaconCase>().setMedia(
          beaconId: id,
          userId: f.author.id,
          imageIds: [a, b],
          coverImageId: b,
          coverSource: source.wireValue,
          coverThumbImageId: thumb,
          coverThumbImageIdPresent: true,
        );
        final c = await f.stage(id);
        await _apply(f, id, [c]);
        final app = await f.app(id);
        expect(app.images.map((image) => image.id), [a, b, c]);
        expect(app.coverImageId, b);
        expect(app.coverSource, source);
        expect(app.coverThumbImageId, thumb);
        expect(await _queuedImages(f), isEmpty);
      },
    );
  }

  test(
    'an explicit new cover uses photo source without deleting old photos',
    () async {
      final f = fixture();
      final id = await f.seed();
      final a = await f.stage(id);
      await f.apply(mediaTool, id, fields: media([a], a, source: 'symbol'));
      final thumb = await f.stage(id);
      await getIt<BeaconCase>().setMedia(
        beaconId: id,
        userId: f.author.id,
        imageIds: [a],
        coverImageId: a,
        coverSource: BeaconCoverSource.symbol.wireValue,
        coverThumbImageId: thumb,
        coverThumbImageIdPresent: true,
      );
      final b = await f.stage(id);
      final c = await f.stage(id);
      await _apply(f, id, [b, c], cover: c);
      final app = await f.app(id);
      expect(app.images.map((image) => image.id), [a, b, c]);
      expect(app.coverImageId, c);
      expect(app.coverSource, BeaconCoverSource.photo);
      expect(app.coverThumbImageId, isNull);
      expect(await _queuedImages(f), [thumb]);
    },
  );

  test(
    'only nonempty distinct new stages and a cover in that batch are accepted',
    () async {
      final f = fixture();
      final id = await f.seed();
      final a = await f.stage(id);
      await f.apply(mediaTool, id, fields: media([a], a));
      final b = await f.stage(id);
      final other = await f.stage(await f.seed());
      for (final fields in <JsonObject>[
        {'image_ids': <String>[]},
        {
          'image_ids': [b, b],
        },
        {
          'image_ids': [a],
        },
        {
          'image_ids': [b, a],
        },
        {
          'image_ids': [other],
        },
        {
          'image_ids': [const Uuid().v4()],
        },
        {
          'image_ids': [b],
          'cover_image_id': a,
        },
        {
          'image_ids': [b],
          'cover_image_id': other,
        },
      ]) {
        await _invalid(f, id, fields);
      }
      await _apply(f, id, [b]);
      expect((await f.app(id)).images.map((image) => image.id), [a, b]);
    },
  );

  test(
    'confirmation and replay match media_set and do not append twice',
    () async {
      final f = fixture();
      final id = await f.seed();
      final a = await f.stage(id);
      final before = await f.effects();
      const key = 'append-once';
      final fields = {
        'image_ids': [a],
      };
      expectConfirmationRequired(
        await f.send(_append, id, fields: fields, key: key),
      );
      expect(await f.effects(), before);
      final result = expectApplied(
        await f.send(
          _append,
          id,
          fields: fields,
          key: key,
          confirm: true,
        ),
      );
      expect(result['structuredContent'], {'request_id': id});
      final after = await f.effects();
      expect(
        expectApplied(
          await f.send(
            _append,
            id,
            fields: fields,
            key: key,
            confirm: true,
          ),
        ),
        result,
      );
      expect(await f.effects(), after);
      expectMcpRefusal(
        await f.send(
          _append,
          id,
          fields: {'image_ids': <String>[]},
          key: key,
          confirm: true,
        ),
        'operation_id_reused',
      );
      expect(await f.effects(), after);
    },
  );

  test('a reader and a read-only author cannot append', () async {
    final f = fixture();
    final id = await f.seed();
    final a = await f.stage(id);
    final reader = await f.reader(id);
    final before = await f.effects();
    expectMcpRefusal(
      await _attempt(f, id, {
        'image_ids': [a],
      }, caller: reader),
      'request_unavailable',
    );
    final readOnly = await writer(f.api, f.author.id, scopes: ['tentura.read']);
    expectMcpScopeDenial(
      await f.send(
        _append,
        id,
        fields: {
          'image_ids': [a],
        },
        caller: readOnly,
      ),
      'requests.write',
    );
    expect(await f.effects(), before);
  });

  test(
    'concurrent appends from separate grants retain every photo at the limit',
    () async {
      final f = fixture();
      final id = await f.seed();
      final original = <String>[];
      for (var i = 0; i < kMaxImagesPerBeacon - 2; i++) {
        original.add(await f.stage(id));
      }
      await f.apply(mediaTool, id, fields: media(original, original.last));
      final a = await f.stage(id);
      final b = await f.stage(id);
      final second = await writer(f.api, f.author.id);
      expect(second.grant, isNot(f.author.grant));
      final actions = <Future<http.Response> Function()>[];
      for (final (caller, photo, key, cover) in [
        (f.author, a, 'append-race-a', a),
        (second, b, 'append-race-b', null),
      ]) {
        final fields = {
          'image_ids': [photo],
          'cover_image_id': ?cover,
        };
        expectConfirmationRequired(
          await f.send(
            _append,
            id,
            fields: fields,
            caller: caller,
            key: key,
          ),
        );
        actions.add(
          () => f.send(
            _append,
            id,
            fields: fields,
            caller: caller,
            key: key,
            confirm: true,
          ),
        );
      }
      for (final response in await _contendedAppends(f, id, actions)) {
        expect(expectApplied(response)['structuredContent'], {
          'request_id': id,
        });
      }
      final app = await f.app(id);
      final ids = app.images.map((image) => image.id).toList();
      expect(ids.take(original.length), original);
      expect(ids.skip(original.length), unorderedEquals([a, b]));
      expect(ids, hasLength(kMaxImagesPerBeacon));
      expect(app.coverImageId, a);
      expect(await _queuedImages(f), isEmpty);
      expectMcpRefusal(
        await f.attempt(stageTool, id, fields: {'file': picture()}),
        'attachment_limit_reached',
      );
    },
  );

  test(
    'append retains photo order after a legacy removal leaves a gap',
    () async {
      final f = fixture();
      final id = await f.seed();
      final a = await f.stage(id);
      final b = await f.stage(id);
      final c = await f.stage(id);
      await f.apply(mediaTool, id, fields: media([a, b, c], c));
      await getIt<BeaconCase>().removeImage(
        beaconId: id,
        userId: f.author.id,
        imageId: b,
      );
      final d = await f.stage(id);
      await _apply(f, id, [d]);
      final app = await f.app(id);
      expect(app.images.map((image) => image.id), [a, c, d]);
      expect(app.coverImageId, c);
    },
  );

  test('append checks the combined count inside the media transaction', () async {
    final f = fixture();
    final id = await f.seed();
    final photos = <String>[];
    for (var i = 0; i < kMaxImagesPerBeacon; i++) {
      photos.add(await f.stage(id));
    }
    await f.apply(mediaTool, id, fields: media(photos, photos.first));
    // Simulate an already-staged upload from an older writer that exceeded
    // the cap. The append boundary must still refuse it atomically.
    final extra = await f.stage(await f.seed());
    await f.api.oauth.query(
      'UPDATE public.beacon_image_stage SET beacon_id=@id WHERE image_id=@image::uuid',
      {'id': id, 'image': extra},
    );
    await _invalid(f, id, {
      'image_ids': [extra],
    });
  });
}, connections: 4);
