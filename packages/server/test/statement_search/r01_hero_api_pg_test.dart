@Tags(['pg', 'repo-files'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:image/image.dart' as image;
import 'package:postgres/postgres.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/utils/id.dart';

import '../../tool/mcp_conformance/probe.dart';
import '../agent/authorize/oauth_authorize_pg_fixture.dart';
import '../agent/client/agent_client_pg_fixture.dart';
import '../agent/mcp/mcp_phantom_lifecycle_fixture.dart';
import '../agent/mcp/mcp_tool_error_fixture.dart';
import '../agent/mcp/mcp_transport_fixture.dart';
import '../agent/requests/mcp_request_draft_pg_fixture.dart' show refusalOf;
import '../support/disposable_pg_target.dart';
import '../support/room_message_storage_fixture.dart';

const _icons = ['gear', 'sparkle', 'sun', 'heart', 'music'];
const _colors = ['blue', 'green', 'orange', 'purple', 'yellow'];
const _walk = 'title:"Walk the dog" description:"In the garden"';
const _gear = 'heroIconId:"gear" heroColorId:"blue"';
const _heart = 'heroIconId:"heart" heroColorId:"green"';
const _sun = 'heroIconId:"sun" heroColorId:"yellow"';
const _body = 'body:"Meet in the garden" forwardPolicy:1';
const _selection = '{ id heroIconId heroColorId }';
const _cover =
    '{ id heroIconId heroColorId coverImageId coverThumbImageId coverSource }';
const _oldOwner = 'Uabcbeeadd111';
const _parent = 'Baabbeeadd113';
const _child = 'Baabbeeadd114';
const _post = 'Baabbeeadd115';
const _photo = '7d9eae43-25ff-4b13-8551-19b0d1ea26ce';
const _edits = ['beaconUpdate', 'beaconUpdateDraft', 'postUpdateDraft'];

// Exercise an actual upgrade, then serve these very rows through the app and
// isolated Hasura. Force replay rather than cloning an already migrated DB.
Future<Connection> _upgrade(DisposablePgTarget target) async {
  final session = await setUpDisposablePgWriter(
    target: target,
    lastInclusiveVersion: '0435',
  );
  addTearDown(() async {
    await getIt.reset();
    await tearDownDisposablePgWriter(session: session);
  });
  final pg = session.writer;
  await pg.execute(
    '''INSERT INTO public."user" (id,display_name,public_key)
    VALUES ('$_oldOwner','Garden','${base64Encode(utf8.encode(_oldOwner.padRight(32, '0')))}')''',
  );
  await pg.execute(
    "INSERT INTO image (id,author_id) VALUES ('$_photo','$_oldOwner')",
  );
  await pg.execute(
    '''INSERT INTO beacon
    (id,user_id,title,description,needs,primary_need_slug,cover_source,cover_image_id,published_at)
    VALUES ('$_parent','$_oldOwner','Garden','Paths','pets','pets',0,NULL,now())''',
  );
  await pg.execute(
    "INSERT INTO beacon_image (beacon_id,image_id) VALUES ('$_parent','$_photo')",
  );
  await pg.execute(
    "UPDATE beacon SET cover_image_id='$_photo' WHERE id='$_parent'",
  );
  await pg.execute(
    '''INSERT INTO beacon
    (id,user_id,title,description,parent_beacon_id,needs,primary_need_slug,cover_source,published_at)
    VALUES ('$_child','$_oldOwner','Weeding','Paths','$_parent','pets','pets',1,now())''',
  );
  await pg.execute('''INSERT INTO beacon
    (id,user_id,title,description,kind,forward_policy,is_discoverable,published_at)
    VALUES ('$_post','$_oldOwner','','',1,1,false,now())''');
  await migrateDbSchema(pg);
  // BeaconCase captures image storage at construction, before the first call.
  getIt
    ..skipDoubleRegistration = true
    ..registerSingleton<RemoteStoragePort>(RoomMediaMemoryStorage());
  try {
    await configureAgentClientTestDependencies(
      target.databaseEnv,
      maxConnectionCount: 1,
      oauthPreloadEnabled: false,
    );
  } finally {
    getIt.skipDoubleRegistration = false;
  }
  return pg;
}

String _id(JsonObject data) => data['id']! as String;

void _pair(JsonObject row, String? icon, String? color, {bool snake = false}) {
  expect(row, containsPair(snake ? 'hero_icon_id' : 'heroIconId', icon));
  expect(row, containsPair(snake ? 'hero_color_id' : 'heroColorId', color));
}

String _edit(String op, String id) =>
    'id:"$id" ${op == 'postUpdateDraft' ? _body : 'title:"Garden walk" description:"Near the gate" context:"Garden" tags:"" isDiscoverable:true'}';

Future<JsonObject> _mutate(
  KnowledgeViewer actor,
  String op,
  String args, [
  String fields = _selection,
]) async => (await actor.mutate(op, args, fields))! as JsonObject;

Future<String> _stage(KnowledgeViewer actor, String id) async {
  final server = await shelf_io.serve(
    actor.mcp.oauth.api,
    InternetAddress.loopbackIPv4,
    0,
  );
  addTearDown(() => server.close(force: true));
  final upload =
      http.MultipartRequest(
          'POST',
          Uri.http('127.0.0.1:${server.port}', '/api/v2/graphql'),
        )
        ..headers['authorization'] = 'Bearer ${actor.jwt}'
        ..fields['operations'] = jsonEncode({
          'query':
              r'mutation BeaconStageImage($id:String!, $image:Upload){beaconStageImage(id:$id,image:$image){imageId}}',
          'variables': {
            'id': id,
            'image': {'filename': 'path.jpg', 'type': 'image/jpeg'},
          },
        })
        ..fields['map'] = jsonEncode({
          '0': ['variables.image'],
        })
        ..files.add(
          http.MultipartFile.fromBytes(
            '0',
            image.encodeJpg(image.Image(width: 64, height: 64)),
            filename: 'path.jpg',
            contentType: http.MediaType('image', 'jpeg'),
          ),
        );
  final response = await http.Response.fromStream(await upload.send());
  final raw = response.body;
  expect(response.statusCode, 200, reason: raw);
  final result = jsonDecode(raw) as JsonObject;
  expect(result['errors'], isNull, reason: raw);
  return ((result['data']! as JsonObject)['beaconStageImage']!
          as JsonObject)['imageId']!
      as String;
}

void main() {
  late McpPgFixture api;
  late KnowledgeViewer author;
  final actors = LifecycleActors();
  Future<KnowledgeViewer> actor(String name) =>
      actors(api, name, allScopes: true);
  setUpAll(() async {
    final target = DisposablePgTarget.fromNamedEnvironment(
      envVarName: 'TENTURA_HERO_TEST_DB',
      defaultNamePrefix: 'tentura_test_hero',
    );
    api = McpPgFixture(
      await OAuthAuthorizeFixture.start(target, setUpDatabase: _upgrade),
      requestContext: const {},
    );
  });
  setUp(() async {
    await api.oauth.reset();
    author = await actor('Gardener');
  });

  Future<JsonObject> row(String id) async => (await author.sql(
    'SELECT * FROM beacon WHERE id=@id',
    {'id': id},
  )).single;
  Future<JsonObject> stored(String id, String? icon, String? color) async {
    final data = await row(id);
    _pair(data, icon, color, snake: true);
    return data;
  }

  Future<JsonObject> create({
    bool post = false,
    bool draft = false,
    String args = '',
    String fields = _selection,
  }) => _mutate(
    author,
    'beaconCreate',
    '${post ? 'kind:1' : '$_walk draft:$draft'} $args',
    fields,
  );
  Future<String> plain({
    bool post = false,
    bool draft = false,
    String args = '',
  }) async =>
      _id(await create(post: post, draft: draft, args: args, fields: '{id}'));
  final roots = <String, String>{};
  Future<JsonObject> publish(String id) async {
    final result = await _mutate(
      author,
      'postPublish',
      'id:"$id" $_body recipientIds:[]',
      '{beaconId rootMessageId}',
    );
    roots[id] = result['rootMessageId']! as String;
    return result;
  }

  Future<String> target(String op) =>
      plain(post: op == 'postUpdateDraft', draft: op == 'beaconUpdateDraft');
  Future<KnowledgeViewer> peer() async {
    final viewer = await actor('Neighbour');
    await author.people.voteFor(author.id, viewer.id);
    await author.people.voteFor(viewer.id, author.id);
    return viewer;
  }

  String nestedArgs(String id, {bool draft = false, bool post = false}) {
    final source = post
        ? 'postId:"$id" sourceMessageId:"${roots[id]!}"'
        : 'parentBeaconId:"$id" draft:$draft';
    return '$_walk clientCommandId:"${generateId('C')}" $source';
  }

  Future<String> nested(
    String id, {
    bool draft = false,
    bool post = false,
    String style = '',
  }) async {
    final key = post ? 'childBeaconId' : 'beaconId';
    final result = await _mutate(
      author,
      post ? 'beaconBudFromPost' : 'beaconChildCreate',
      '${nestedArgs(id, draft: draft, post: post)} $style',
      '{$key}',
    );
    return result[key]! as String;
  }

  Future<JsonObject> preview(
    KnowledgeViewer who,
    String parent,
    String id,
  ) async {
    final page =
        (await who.graph(
              'beaconChildren',
              'beaconChildren(parentBeaconId:"$parent" group:"active"){summaries{beaconId heroIconId heroColorId}}',
            ))!
            as JsonObject;
    return jsonRows(page['summaries']).singleWhere((r) => r['beaconId'] == id);
  }

  for (final draft in [false, true]) {
    test(
      'tag-free Request creation stores both IDs ${draft ? 'through draft publication' : 'when published directly'}',
      () async {
        final result = await create(draft: draft, args: _gear);
        _pair(result, 'gear', 'blue');
        final id = _id(result);
        final data = await stored(id, 'gear', 'blue');
        expect(data['needs'], '');
        expect(data['primary_need_slug'], isNull);
        expect(data['published_at'], draft ? isNull : isNotNull);
        if (draft) {
          _pair(
            await _mutate(author, 'beaconPublish', 'id:"$id"'),
            'gear',
            'blue',
          );
          expect((await stored(id, 'gear', 'blue'))['published_at'], isNotNull);
        }
      },
    );
  }
  test(
    'each icon and color can be chosen alone without a default counterpart',
    () async {
      for (final icon in _icons) {
        final result = await create(args: 'heroIconId:"$icon"', draft: true);
        _pair(result, icon, null);
        await stored(_id(result), icon, null);
      }
      for (final color in _colors) {
        final result = await create(args: 'heroColorId:"$color"', draft: true);
        _pair(result, null, color);
        await stored(_id(result), null, color);
      }
    },
  );
  for (final op in _edits) {
    test(
      '$op replaces, retains and clears choices independently${op == 'postUpdateDraft' ? ' through publication' : ''}',
      () async {
        final post = op == 'postUpdateDraft';
        final start = await create(
          post: post,
          draft: op == 'beaconUpdateDraft',
          args: post ? _sun : _gear,
        );
        final id = _id(start);
        final icon = post ? 'music' : 'heart';
        final color = post ? 'purple' : 'green';
        _pair(start, post ? 'sun' : 'gear', post ? 'yellow' : 'blue');
        final before = await stored(
          id,
          post ? 'sun' : 'gear',
          post ? 'yellow' : 'blue',
        );
        expect(before['kind'], post ? 1 : 0);
        expect(
          before['published_at'],
          op == 'beaconUpdate' ? isNotNull : isNull,
        );
        Future<void> change(String args, String? i, String? c) async {
          final result = await _mutate(author, op, '${_edit(op, id)} $args');
          expect(_id(result), id);
          _pair(result, i, c);
          await stored(id, i, c);
        }

        final both = 'heroIconId:"$icon" heroColorId:"$color"';
        await change(both, icon, color);
        await change('', icon, color);
        await change('heroIconId:null', null, color);
        await change('heroIconId:"$icon"', icon, color);
        await change('heroColorId:null', icon, null);
        await change('heroColorId:"$color"', icon, color);
        if (post) {
          expect((await publish(id))['beaconId'], id);
          expect((await stored(id, icon, color))['published_at'], isNotNull);
        }
      },
    );
    test(
      '$op rejects a signed-in non-author without changing any column',
      () async {
        final stranger = await actor('Visitor');
        final id = await target(op);
        final before = await row(id);
        final args = '${_edit(op, id)} $_heart';
        final result = await api.graphqlBody(
          stranger.jwt,
          'mutation { $op($args){id} }',
        );
        expect(result['errors'], isNotEmpty);
        expect(await row(id), before);
        // A schema error or an invalid request is not an authorization check.
        _pair(await _mutate(author, op, args), 'heart', 'green');
        await stored(id, 'heart', 'green');
      },
    );
  }
  Future<JsonObject> readBack(String id) async {
    final graph = await startKnowledgeHasura(api);
    final data = await graph(
      author,
      '{beacon_by_pk(id:"$id"){id hero_icon_id hero_color_id cover_image_id}}',
    );
    final record = data['beacon_by_pk']! as JsonObject;
    expect(_id(record), id);
    return record;
  }

  for (final viaApi in [true, false]) {
    test(
      '${viaApi ? 'An edit ignoring legacy needs' : 'Clearing legacy needs in storage'} preserves the chosen pair',
      () async {
        final id = _id(await create(args: _gear));
        await author.sql(
          "UPDATE beacon SET needs='pets',primary_need_slug='pets' WHERE id=@id",
          {'id': id},
        );
        final original = await stored(id, 'gear', 'blue');
        expect(original['needs'], 'pets');
        expect(original['primary_need_slug'], 'pets');
        if (viaApi) {
          _pair(
            await _mutate(
              author,
              'beaconUpdate',
              '${_edit('beaconUpdate', id)} needs:""',
            ),
            'gear',
            'blue',
          );
        } else {
          await author.sql(
            "UPDATE beacon SET needs='',primary_need_slug=NULL WHERE id=@id",
            {'id': id},
          );
        }
        final data = await stored(id, 'gear', 'blue');
        expect(data['needs'], viaApi ? 'pets' : '');
        expect(data['primary_need_slug'], viaApi ? 'pets' : null);
        _pair(await readBack(id), 'gear', 'blue', snake: true);
      },
    );
  }
  for (final op in [
    'beaconCreate',
    ..._edits,
    'beaconChildCreate',
    'beaconBudFromPost',
  ]) {
    test(
      '$op rejects unknown, slug, blank and wrong-case IDs atomically',
      () async {
        final post = op == 'beaconBudFromPost';
        final child = op == 'beaconChildCreate';
        final id = op == 'beaconCreate'
            ? null
            : post
            ? await plain(post: true)
            : await target(op);
        if (post) await publish(id!);
        String args() => post || child
            ? nestedArgs(id!, post: post)
            : id == null
            ? _walk
            : _edit(op, id);
        final key = post
            ? 'childBeaconId'
            : child
            ? 'beaconId'
            : 'id';
        final before = await author.rows('beacon');
        for (final icon in [true, false]) {
          for (final bad in [
            'unknown',
            'pets',
            '',
            'Gear',
            icon ? 'blue' : 'gear',
            icon ? 'GEAR' : 'Blue',
            'none',
          ]) {
            final style = icon
                ? 'heroIconId:"$bad" heroColorId:"blue"'
                : 'heroIconId:"gear" heroColorId:"$bad"';
            final reply = await api.graphqlBody(
              author.jwt,
              'mutation { $op(${args()} $style){$key} }',
            );
            expect(await author.rows('beacon'), before, reason: style);
            expect(reply['errors'], hasLength(1), reason: '$style: $reply');
            final error =
                (reply['errors']! as List<Object?>).single as JsonObject;
            final code = (error['extensions'] as JsonObject?)?['code'];
            expect(
              code,
              allOf(isNotNull, isNot(1000), isNot('1000')),
              reason: '$style: $reply',
            );
          }
        }
        final good = await _mutate(author, op, '${args()} $_gear', '{$key}');
        await stored(good[key]! as String, 'gear', 'blue');
      },
    );
  }
  for (final (post, draft) in [(false, true), (false, false), (true, false)]) {
    test(
      '${post
          ? 'Post-derived'
          : draft
          ? 'Draft child'
          : 'Published child'} Requests take explicit choices but inherit neither ID',
      () async {
        final source = _id(await create(post: post, args: _gear));
        if (post) await publish(source);
        await stored(source, 'gear', 'blue');
        for (final set in [false, true]) {
          final id = await nested(
            source,
            post: post,
            draft: draft,
            style: set ? _heart : '',
          );
          final data = await stored(
            id,
            set ? 'heart' : null,
            set ? 'green' : null,
          );
          expect(data['kind'], 0);
          if (!post) expect(data['published_at'], draft ? isNull : isNotNull);
          if (!post && !draft) {
            _pair(
              await preview(author, source, id),
              set ? 'heart' : null,
              set ? 'green' : null,
            );
          }
        }
      },
    );
  }
  test(
    'upgrade preserves legacy slugs, photo and symbol covers and leaves both choices null',
    () async {
      for (final id in [_parent, _child, _post]) {
        final data = await stored(id, null, null);
        expect(data['needs'], id == _post ? '' : 'pets');
        expect(data['primary_need_slug'], id == _post ? null : 'pets');
        expect(data['cover_image_id'], id == _parent ? _photo : null);
        expect(data['cover_source'], id == _child ? 1 : 0);
      }
    },
  );
  test(
    'upgraded and new Requests, Posts and child previews expose nullable IDs to readers',
    () async {
      final old = await KnowledgeViewer.create(
        api,
        _oldOwner,
        scopes: authorizeScopes,
      );
      final graph = await startKnowledgeHasura(api);
      Future<void> check(
        KnowledgeViewer who,
        String id,
        String? icon,
        String? color,
      ) async {
        final data = await graph(
          who,
          '{beacon_by_pk(id:"$id"){id hero_icon_id hero_color_id}}',
        );
        final result = data['beacon_by_pk']! as JsonObject;
        expect(_id(result), id);
        _pair(result, icon, color, snake: true);
      }

      for (final id in [_parent, _post, _child]) {
        await check(old, id, null, null);
      }
      _pair(await preview(old, _parent, _child), null, null);
      final id = _id(await create(args: _gear));
      final post = _id(await create(post: true, args: _sun));
      await publish(post);
      await check(author, id, 'gear', 'blue');
      await check(author, post, 'sun', 'yellow');
      final child = await nested(id, style: _heart);
      _pair(await preview(author, id, child), 'heart', 'green');
    },
  );
  Future<String> photo(String id, {bool styled = true}) async {
    final image = await _stage(author, id);
    final result = await _mutate(
      author,
      'beaconSetMedia',
      'id:"$id" imageIds:["$image"] coverImageId:"$image" coverSource:0',
      styled ? _cover : '{id coverImageId coverSource}',
    );
    expect(result['coverImageId'], image);
    expect(result['coverSource'], 0);
    if (styled) _pair(result, 'gear', 'blue');
    return image;
  }

  test(
    'a chosen photo stays the cover across edits and removal reveals the saved choices',
    () async {
      final id = _id(await create(args: _gear));
      final image = await photo(id);
      final initial = await stored(id, 'gear', 'blue');
      expect(initial['cover_image_id'], image);
      expect(initial['cover_source'], 0);
      for (final (style, icon, color) in [
        (_heart, 'heart', 'green'),
        (_gear, 'gear', 'blue'),
      ]) {
        final result = await _mutate(
          author,
          'beaconUpdate',
          '${_edit('beaconUpdate', id)} $style',
          _cover,
        );
        _pair(result, icon, color);
        expect(result['coverImageId'], image);
        expect(
          result,
          containsPair('coverThumbImageId', initial['cover_thumb_image_id']),
        );
        expect(result['coverSource'], 0);
        final current = await stored(id, icon, color);
        for (final key in [
          'cover_image_id',
          'cover_thumb_image_id',
          'cover_source',
        ]) {
          expect(current[key], initial[key]);
        }
      }
      expect(
        await author.mutate(
          'beaconRemoveImage',
          'beaconId:"$id" imageId:"$image"',
        ),
        isTrue,
      );
      expect((await stored(id, 'gear', 'blue'))['cover_image_id'], isNull);
      final after = await readBack(id);
      expect(after, containsPair('cover_image_id', null));
      _pair(after, 'gear', 'blue', snake: true);
    },
  );
  for (final (post, own) in [(false, true), (false, false), (true, true)]) {
    test(
      '${own ? 'Author' : 'Visible non-author'} forks a styled ${post ? 'Post' : 'Request'} into an independently editable draft',
      () async {
        final who = own ? author : await peer();
        final source = await plain(post: post);
        if (!post) await photo(source, styled: false);
        final edit = post ? 'postUpdateDraft' : 'beaconUpdate';
        await _mutate(
          author,
          edit,
          '${_edit(edit, source)} ${post ? _sun : _gear}',
        );
        if (post) await publish(source);
        final icon = post ? 'sun' : 'gear';
        final color = post ? 'yellow' : 'blue';
        final result = await _mutate(who, 'beaconFork', 'id:"$source"');
        _pair(result, icon, color);
        final copy = _id(result);
        expect(copy, isNot(source));
        final data = await stored(copy, icon, color);
        expect(data['user_id'], who.id);
        expect(data['kind'], post ? 1 : 0);
        expect(data['status'], 3);
        if (!post) {
          final photos = await author.sql(
            'SELECT * FROM beacon_image WHERE beacon_id=@id',
            {'id': copy},
          );
          expect(photos, own ? hasLength(1) : isEmpty);
          if (!own) expect(data['cover_image_id'], isNull);
        }
        final op = post ? 'postUpdateDraft' : 'beaconUpdateDraft';
        await _mutate(who, op, '${_edit(op, copy)} $_heart');
        await stored(copy, 'heart', 'green');
        await stored(source, icon, color);
      },
    );
  }
  const requestDraft = 'tentura_request_draft';
  const requestEdit = 'tentura_request_edit';
  const createChild = 'tentura_request_create_child';
  const fromPost = 'tentura_post_create_request';
  const postDraft = 'tentura_post_draft';
  const reuse = 'tentura_request_reuse';
  const tools = [requestDraft, requestEdit, createChild, fromPost, postDraft];
  const style = {'hero_icon_id': 'gear', 'hero_color_id': 'blue'};
  JsonObject input(String tool, {String? id}) => {
    'operation_id': generateId('O'),
    if (tool == postDraft)
      'body': 'Garden meeting'
    else if (tool != reuse) ...{
      'title': 'Garden gate',
      'description': 'Meet in the afternoon',
    },
    if (id != null)
      switch (tool) {
        postDraft || fromPost => 'post_id',
        createChild => 'parent_request_id',
        reuse => 'source_request_id',
        _ => 'request_id',
      }: id,
  };
  Future<JsonObject> write(String tool, JsonObject args) async {
    var result = requireResult(await author.call(tool, args));
    if (asksConfirmation(result)) {
      result = requireResult(
        await author.call(tool, {...args, 'confirm': true}),
      );
    }
    expect(result['isError'], isNot(true), reason: '$tool: $result');
    return result['structuredContent']! as JsonObject;
  }

  Future<String?> source(String tool, {bool existing = false}) async {
    if (tool == requestDraft || tool == postDraft) {
      return existing ? plain(post: tool == postDraft, draft: true) : null;
    }
    final id = await plain(post: tool == fromPost);
    if (tool == fromPost) await publish(id);
    return id;
  }

  Future<void> refused(
    KnowledgeViewer caller,
    String tool,
    JsonObject args,
  ) async {
    var response = await caller.call(tool, args);
    final envelope = jsonDecode(response.body) as JsonObject;
    if (asksConfirmation(envelope['result'] as JsonObject?)) {
      response = await caller.call(tool, {...args, 'confirm': true});
    }
    refusalOf(response);
  }

  for (final tool in tools) {
    final edits = [requestEdit, requestDraft, postDraft].contains(tool);
    test(
      '$tool advertises optional closed visual enums over tools/list',
      () async {
        final listed = listedMcpTools(
          await listMcpTools(api.probe, author.token),
        );
        final schema =
            listed.singleWhere((t) => t['name'] == tool)['inputSchema']!
                as JsonObject;
        final fields = schema['properties']! as JsonObject;
        final frozen =
            jsonDecode(
                  File(
                    '../../docs/plans/mcp-legacy-schemas.json',
                  ).readAsStringSync(),
                )
                as JsonObject;
        final reviewed = (frozen['tools']! as JsonObject)[tool]! as JsonObject;
        for (final (field, values) in [
          ('hero_icon_id', _icons),
          ('hero_color_id', _colors),
        ]) {
          expect(schema['required'], isNot(contains(field)));
          expect(fields, contains(field));
          final spec = fields[field]! as JsonObject;
          expect(spec['type'], 'string');
          expect(spec['enum'], unorderedEquals([...values, if (edits) 'none']));
        }
        expect(
          reviewed['inputSchema'],
          schema,
          reason: 'reviewed MCP inputs for $tool',
        );
      },
    );
    test(
      '$tool saves GraphQL-compatible choices${edits ? ' and distinguishes omission from none' : ''}',
      () async {
        final initial = await source(tool);
        final result = await write(tool, {
          ...input(tool, id: initial),
          ...style,
        });
        final key = tool == postDraft ? 'post_id' : 'request_id';
        final id = result[key]! as String;
        if (tool == requestEdit) expect(id, initial);
        if (!edits) expect(id, isNot(initial));
        await stored(id, 'gear', 'blue');
        if (edits) {
          Future<void> change(
            JsonObject values,
            String? icon,
            String? color,
          ) async {
            final data = await write(tool, {
              ...input(tool, id: id),
              if (tool == postDraft)
                'body': 'New plan'
              else
                'description': 'New plan',
              ...values,
            });
            expect(data[key], id);
            await stored(id, icon, color);
          }

          await change({}, 'gear', 'blue');
          await change({'hero_icon_id': 'none'}, null, 'blue');
          await change({'hero_icon_id': 'heart'}, 'heart', 'blue');
          await change({'hero_color_id': 'none'}, 'heart', null);
        }
      },
    );
    test(
      '$tool refuses invalid IDs, read-only credentials and a foreign record without writing',
      () async {
        final id = await source(tool, existing: true);
        final outsider = await actor('Outsider');
        final reader = await KnowledgeViewer.create(
          api,
          author.id,
          scopes: const ['tentura.read'],
        );
        final before = await author.rows('beacon');
        JsonObject valid() => {
          ...input(tool, id: id),
          'hero_icon_id': 'sparkle',
          'hero_color_id': 'orange',
        };
        for (final field in style.keys) {
          await refused(author, tool, {...valid(), field: 'pets'});
          expect(await author.rows('beacon'), before);
        }
        expectMcpScopeDenial(
          await reader.call(tool, valid()),
          'requests.write',
        );
        expect(await author.rows('beacon'), before);
        await refused(outsider, tool, valid());
        expect(await author.rows('beacon'), before);
        // Prove the same target and input are valid with the owner's grant.
        final result = await write(tool, valid());
        await stored(
          result[tool == postDraft ? 'post_id' : 'request_id']! as String,
          'sparkle',
          'orange',
        );
      },
    );
  }
  test(
    'MCP Request reuse copies the chosen pair to a separate draft',
    () async {
      final id = _id(await create(args: _gear));
      final reader = await KnowledgeViewer.create(
        api,
        author.id,
        scopes: const ['tentura.read'],
      );
      final before = await author.rows('beacon');
      expectMcpScopeDenial(
        await reader.call(reuse, input(reuse, id: id)),
        'requests.write',
      );
      expect(await author.rows('beacon'), before);
      final result = await write(reuse, input(reuse, id: id));
      final copy = result['request_id']! as String;
      expect(copy, isNot(id));
      expect((await stored(copy, 'gear', 'blue'))['status'], 3);
    },
  );
  for (final post in [false, true]) {
    final tool = post ? 'tentura_post_get' : 'tentura_request_state';
    test(
      '$tool matches the GraphQL pair including nulls and conceals it from outsiders',
      () async {
        final stranger = await actor('Outsider');
        Object? unavailable;
        for (final set in [false, true]) {
          final result = await create(post: post, args: set ? _gear : '');
          final id = _id(result);
          if (post) await publish(id);
          _pair(result, set ? 'gear' : null, set ? 'blue' : null);
          final args = post
              ? {'post_id': id}
              : <String, Object?>{
                  'request_id': id,
                  'expand': ['media'],
                };
          final data = await author.read(tool, args);
          _pair(
            post ? data : data['media']! as JsonObject,
            result['heroIconId'] as String?,
            result['heroColorId'] as String?,
          );
          final denied = await stranger.call(tool, args);
          final missing = refusalOf(denied);
          unavailable ??= refusalOf(
            await stranger.call(tool, {
              ...args,
              post ? 'post_id' : 'request_id': generateId('B'),
            }),
          );
          expect(missing, unavailable);
          for (final hidden in [
            'heroIconId',
            'heroColorId',
            'hero_icon_id',
            'hero_color_id',
            'gear',
            'blue',
          ]) {
            expect(denied.body, isNot(contains(hidden)));
          }
        }
      },
    );
  }
}
