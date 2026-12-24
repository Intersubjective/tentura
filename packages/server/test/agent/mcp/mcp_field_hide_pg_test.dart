@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_field_tags_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => fieldTests('field_visibility', actor, (owner) {
  test(
    'hide and unhide move a Request between active and hidden lists in the app and MCP',
    () async {
      final me = owner();
      final request = await me.people.createRequest(me.id, 'Plant trees');
      final input = {'target_kind': 0, 'target_id': request};
      Future<void> check({required bool hidden}) async {
        final active = hidden ? <String>[] : [request];
        final concealed = hidden ? [request] : <String>[];
        final app = appResult<JsonObject>(
          await me.graph(
            'personFieldItems',
            'personFieldItems(personId: "${me.id}", bucket: "active") { items { id } }',
          ),
        );
        expect(ids(app['items']), active);
        final page = await me.read(fieldItems, {
          'person_id': me.id,
          'bucket': 'active',
        });
        expect(ids(page['items']), active);
        expect(ids((await me.read(fieldGet))['nodes']), active);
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
    'a person can be hidden from my Field and restored from the hidden list',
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
      await me.apply(fieldHide, 'hide-person', input);
      await check(hidden: true);
      await me.apply(fieldUnhide, 'show-person', input);
      await check(hidden: false);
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
