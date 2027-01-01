@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_field_tags_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => fieldTests('field_visibility', actor, (owner) {
  Future<void> checkFlag(
    KnowledgeViewer me,
    String person,
    String bucket,
    String id,
    bool expected,
  ) async {
    final app = appResult<JsonObject>(
      await me.graph(
        'personFieldItems',
        'personFieldItems(personId: "$person", bucket: "$bucket") { items { id canHide } }',
      ),
    );
    final tool = await me.read(fieldItems, {
      'person_id': person,
      'bucket': bucket,
    });
    for (final page in [app, tool]) {
      final item = jsonRows(page['items']).singleWhere((r) => r['id'] == id);
      expect(item, containsPair('canHide', expected));
    }
  }

  Future<void> checkExpiry(KnowledgeViewer me, String id, int? hours) async {
    final app = (await me.appRows(
      'fieldHiddenItems',
      '{ targetId hiddenAt expiresAt }',
    )).single;
    final tool = jsonRows((await me.read(fieldHidden))['items']).single;
    for (final item in [app, tool]) {
      expect(item['targetId'], id);
      expect(item, contains('expiresAt'));
      if (hours == null) {
        expect(item['expiresAt'], isNull);
      } else {
        final start = DateTime.parse(item['hiddenAt']! as String);
        final end = DateTime.parse(item['expiresAt']! as String);
        expect(end.difference(start), Duration(hours: hours));
      }
    }
    expect(tool['expiresAt'], app['expiresAt']);
    final stored = await me.sql(
      'SELECT expires_at FROM public.field_hidden WHERE viewer_id = @viewer AND target_id = @id',
      {'viewer': me.id, 'id': id},
    );
    expect(
      stored.single['expires_at'],
      hours == null ? null : DateTime.parse(app['expiresAt']! as String),
    );
  }

  group('Field hide terms over MCP', () {
    test(
      'the optional duration advertises only the supported values and rejects invalid input',
      () async {
        final me = owner();
        final tools = listedMcpTools(
          await listMcpTools(me.mcp.probe, me.token),
        );
        final input =
            tools.singleWhere((t) => t['name'] == fieldHide)['inputSchema']!
                as JsonObject;
        final properties = input['properties']! as JsonObject;
        expect(properties, contains('duration'));
        expect(
          (properties['duration']! as JsonObject)['enum'],
          unorderedEquals(['DAY', 'WEEK', 'FOREVER']),
        );
        expect(input['required'], isNot(contains('duration')));
        final request = await me.discoverableRequest(
          await me.mutual('Author'),
          'Plant trees',
        );
        final before = await me.rows('field_hidden');
        for (final invalid in ['MONTH', 'day', '']) {
          expectMcpError(
            await me.call(fieldHide, {
              'target_kind': 0,
              'target_id': request,
              'operation_id': 'invalid-$invalid',
              'duration': invalid,
            }),
            -32602,
          );
          expect(await me.rows('field_hidden'), before);
        }
      },
    );

    for (final (duration, hours) in [
      ('DAY', 24),
      ('WEEK', 168),
      ('FOREVER', null),
      (null, null),
    ]) {
      test(
        '${duration ?? "default"} agrees with the app on expiry and the hidden Request permission',
        () async {
          final me = owner();
          final author = await me.mutual('Author');
          final request = await me.discoverableRequest(author, 'Plant trees');
          await me.apply(fieldHide, 'hide', {
            'target_kind': 0,
            'target_id': request,
            'duration': ?duration,
          });
          await checkExpiry(me, request, hours);
          await checkFlag(me, author, 'hidden', request, true);
        },
      );
    }

    for (final label in [
      'author',
      'steward',
      'admitted helper',
      'private Request',
    ]) {
      test(
        '$label is refused for every duration without writing any hide',
        () async {
          final me = owner();
          final author = label == 'author' ? me.id : await me.mutual('Author');
          final request = label == 'private Request'
              ? await me.people.createRequest(
                  await me.people.createUser('Stranger'),
                  'Private',
                )
              : await me.discoverableRequest(author, 'Plant trees');
          if (label == 'steward' || label == 'admitted helper') {
            await me.mcp.oauth.query(
              '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
VALUES (@request, @viewer, @role, 0, @access)
''',
              {
                'request': request,
                'viewer': me.id,
                'role': label == 'steward' ? 1 : 2,
                'access': label == 'steward' ? 0 : 3,
              },
            );
          }
          final before = await me.rows('field_hidden');
          for (final duration in ['DAY', 'WEEK', 'FOREVER', null]) {
            await me.denied(fieldHide, 'denied-$duration', {
              'target_kind': 0,
              'target_id': request,
              'duration': ?duration,
            });
            expect(await me.rows('field_hidden'), before);
          }
          if (label != 'private Request') {
            await checkFlag(me, author, 'active', request, false);
          }
        },
      );
    }

    test('a pending offer permits a DAY hide and the panel reports it', () async {
      final me = owner();
      final author = await me.mutual('Author');
      final request = await me.discoverableRequest(author, 'Plant trees');
      await me.mcp.oauth.query(
        'INSERT INTO public.beacon_help_offer (beacon_id, user_id, message, status) VALUES (@request, @viewer, @message, 0)',
        {'request': request, 'viewer': me.id, 'message': 'I can help'},
      );
      await checkFlag(me, author, 'active', request, true);
      await me.apply(fieldHide, 'offer-hide', {
        'target_kind': 0,
        'target_id': request,
        'duration': 'DAY',
      });
      await checkExpiry(me, request, 24);
    });
  });

  test(
    'Field hide terms: hide and unhide move a Request between active and hidden lists in the app and MCP',
    () async {
      final me = owner();
      final author = await me.mutual('Author');
      final request = await me.discoverableRequest(author, 'Plant trees');
      // Discoverable cards need a visible peer, not just a direct contact.
      await me.sees(author);
      final input = {'target_kind': 0, 'target_id': request};
      Future<void> check({required bool hidden}) async {
        final active = hidden ? <String>[] : [request];
        final concealed = hidden ? [request] : <String>[];
        final app = appResult<JsonObject>(
          await me.graph(
            'personFieldItems',
            'personFieldItems(personId: "$author", bucket: "active") { items { id } }',
          ),
        );
        expect(ids(app['items']), active);
        final page = await me.read(fieldItems, {
          'person_id': author,
          'bucket': 'active',
        });
        expect(ids(page['items']), active);
        expect(
          ids((await me.read(fieldGet))['nodes']),
          unorderedEquals([author, ...active]),
        );
        await checkFlag(
          me,
          author,
          hidden ? 'hidden' : 'active',
          request,
          true,
        );
        expect(
          ids(await me.appRows('fieldHiddenItems', '{ targetId }'), 'targetId'),
          concealed,
        );
        expect(
          ids((await me.read(fieldHidden))['items'], 'targetId'),
          concealed,
        );
      }

      await check(hidden: false);
      await me.apply(fieldHide, 'hide', input);
      await check(hidden: true);
      await me.apply(fieldUnhide, 'unhide', input);
      await check(hidden: false);
    },
  );

  test(
    'Field hide terms: a person stays hidden indefinitely with or without DAY and can be restored',
    () async {
      final me = owner();
      final peer = await me.mutual('Garden helper');
      final input = {'target_kind': 2, 'target_id': peer};
      Future<void> check({required bool hidden}) async {
        expect(
          ids((await me.read(fieldGet))['nodes']),
          hidden ? <String>[] : [peer],
        );
        final expected = hidden ? [peer] : <String>[];
        for (final items in [
          await me.appRows('fieldHiddenItems', '{ targetKind targetId }'),
          jsonRows((await me.read(fieldHidden))['items']),
        ]) {
          expect(ids(items, 'targetId'), expected);
          if (hidden) expect(items.single['targetKind'], 2);
        }
      }

      await check(hidden: false);
      for (final term in [null, 'DAY']) {
        await me.apply(fieldHide, 'hide-person-$term', {
          ...input,
          'duration': ?term,
        });
        await checkExpiry(me, peer, null);
        await check(hidden: true);
        await me.apply(fieldUnhide, 'show-person-$term', input);
        await check(hidden: false);
      }
    },
  );

  test(
    'a stale Field selection cannot hide a peer after they block the viewer',
    () async {
      final me = owner();
      final peer = await me.mutual('Garden helper');
      expect(ids((await me.read(fieldGet))['nodes']), [peer]);
      await me.blockedBy(peer);
      expect(ids((await me.read(fieldGet))['nodes']), isEmpty);
      final before = await me.rows('field_hidden');
      await me.denied(fieldHide, 'hide-after-block', {
        'target_kind': 2,
        'target_id': peer,
      });
      expect(await me.rows('field_hidden'), before);
      expect(await me.appRows('fieldHiddenItems', '{ targetId }'), isEmpty);
    },
  );

  for (final kind in ['phantom', 'peer']) {
    test(
      'a $kind found only on another owner’s Field cannot be hidden',
      () async {
        final me = owner();
        final other = await actor(me.mcp, 'Other owner', allScopes: true);
        final person = kind == 'phantom'
            ? await other.people.createPhantom(other.id, 'Private contact')
            : await other.mutual('Other owner’s peer');
        Future<void> checkFields() async {
          expect(ids((await other.read(fieldGet))['nodes']), [person]);
          expect(ids((await me.read(fieldGet))['nodes']), isEmpty);
          for (final viewer in [me, other]) {
            expect(
              await viewer.appRows('fieldHiddenItems', '{ targetId }'),
              isEmpty,
            );
          }
        }

        await checkFields();
        final before = await me.rows('field_hidden');
        await me.denied(fieldHide, 'hide-$person', {
          'target_kind': 2,
          'target_id': person,
        });
        expect(await me.rows('field_hidden'), before);
        await checkFields();
      },
    );
  }

  test('a private Request on another Field cannot be hidden', () async {
    final me = owner();
    final other = await me.people.createUser('Other');
    final request = await me.people.createRequest(other, 'Only mine');
    final before = await me.rows('field_hidden');
    await me.denied(fieldHide, 'hide', {
      'target_kind': 0,
      'target_id': request,
    });
    expect(await me.rows('field_hidden'), before);
  });
});
