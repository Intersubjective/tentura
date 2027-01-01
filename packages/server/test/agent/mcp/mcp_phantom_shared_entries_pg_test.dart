@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/utils/id.dart';

import 'mcp_phantom_lifecycle_fixture.dart';
import 'mcp_transport_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => McpPgFixture.register('shared_entries', (fixture) {
  setUpAll(() => fixture().installStatementSearchOnLegacyTaxonomy());
  late KnowledgeViewer owner;
  late KnowledgeViewer viewer;
  late String source;
  setUp(() async {
    owner = await actor(fixture(), 'Map owner');
    viewer = await actor(fixture(), 'Neighbour');
    source = await owner.people.createPhantom(owner.id, 'Market helper');
    await viewer.sees(owner.id);
  });

  const unavailable = ['not_found', 'phantom_unavailable'];

  test(
    'a visible owner’s entry cannot be read by id',
    () async {
      await _privateDetails(owner, source);
      expect(
        (await _counts(owner, source)).values,
        everyElement(greaterThan(0)),
      );
      await viewer.expectNotShared(source, visibleOwner: owner.id);

      Future<JsonObject> refused(String id) async => refusal(
        await viewer.call('tentura_person_get', {'person_id': id}),
      );
      final denied = await refused(source);
      expect(denied['code'], 'person_unavailable');
      expect(denied, await refused(generateId('PH')));
      expect(
        (await owner.person(source))['displayName'],
        readText('Market helper'),
      );
    },
  );

  test(
    'people and Field searches find an entry only for its owner',
    () async {
      const name = 'Anna K.';
      final anna = await owner.people.createPhantom(owner.id, name);
      final own = await viewer.people.createPhantom(viewer.id, 'Annabel');
      await viewer.expectNotShared(anna, visibleOwner: owner.id);

      const peopleList = 'tentura_people_list';
      const byName = {'query': 'anna'};
      const byKind = {'kind': 'phantom'};
      List<Object?> idsOf(JsonObject result) => [
        for (final person in jsonRows(result['people'])) person['id'],
      ];
      for (final filter in [byName, byKind]) {
        final mine = await viewer.read(peopleList, filter);
        expect(idsOf(mine), [own], reason: '$filter');
        expect(jsonEncode(mine), isNot(contains(name)), reason: '$filter');
      }
      final search = jsonEncode(
        await viewer.read('tentura_field_search', byName),
      );
      expect(search, isNot(contains(anna)));
      expect(search, isNot(contains(name)));

      expect(idsOf(await owner.read(peopleList, byName)), [anna]);
      expect(
        idsOf(await owner.read(peopleList, byKind)),
        unorderedEquals([source, anna]),
      );
    },
  );

  test('an owner’s new entry changes none of the viewer’s counts', () async {
    Future<JsonObject> counts() async {
      final overview = await viewer.read('tentura_overview');
      return {
        'counts': overview['counts'],
        'phantom capacity':
            (overview['remainingCapacity']! as JsonObject)['phantoms'],
      };
    }

    await viewer.people.createPhantom(viewer.id, 'My helper');
    final before = await counts();
    expect(before['counts'], containsPair('phantoms', 1));
    final added = await owner.people.createPhantom(owner.id, 'Anna K.');
    await viewer.expectNotShared(added, visibleOwner: owner.id);
    expect(await counts(), before);
  });

  Future<void> expectNothingHidden() async {
    final listed = await viewer.read(hiddenEntries);
    final app = await viewer.graph(
      'phantomHiddenEntries',
      'phantomHiddenEntries { id displayName ownerDisplayName }',
    );
    expect(app, isEmpty);
    expect(listed['entries'], isEmpty);
    final wire = jsonEncode([listed, app]);
    for (final text in [source, 'Market helper', 'Map owner']) {
      expect(wire, isNot(contains(text)));
    }
  }

  test(
    'an earlier hide lists no names and can be cleared once',
    () async {
      final args = {'phantom_id': source};
      final hides = [
        {'viewer_id': viewer.id, 'phantom_id': source},
      ];
      Future<List<JsonObject>> stored() => viewer.sql(
        'SELECT viewer_id, phantom_id FROM public.phantom_viewer_hide',
      );
      await viewer.storeHide(source);
      await expectNothingHidden();
      expect(await stored(), hides);

      await viewer.apply(unhide, 'show', args);
      expect(await stored(), isEmpty);
      await expectNothingHidden();
      await viewer.expectNotShared(source, visibleOwner: owner.id);
      expect(
        (await viewer.denied(unhide, 'already-cleared', args))['code'],
        'not_found',
      );
    },
  );

  for (final (tool, mutation) in [
    (hide, 'phantomHide'),
    (requestRemoval, 'phantomRequestRemoval'),
    (addToMap, 'phantomAddToMyMap'),
    (inviteFromShared, 'phantomInviteFromShared'),
  ]) {
    test(
      '$tool and $mutation refuse a visible owner’s entry and store nothing',
      () async {
        await _privateDetails(owner, source);
        final details = await _counts(owner, source);
        const tables = [
          ...claimTables,
          'phantom_viewer_hide',
          'phantom_removal_request',
          'phantom_removal_request_quota',
          'phantom_shared_copy',
          'phantom_tie',
        ];
        final before = await viewer.snapshot(tables);

        final denied = await viewer.denied(tool, 'foreign', {
          'phantom_id': source,
        });
        final missing = await viewer.denied(tool, 'missing', {
          'phantom_id': generateId('PH'),
        });
        final app = await fixture().graphqlBody(
          viewer.jwt,
          'mutation { $mutation(id: "$source") }',
        );

        expect(denied['code'], isIn(unavailable));
        expect(denied, missing);
        expect(app['errors'], [
          containsPair(
            'extensions',
            containsPair(
              'code',
              '${const IdNotFoundException().code.codeNumber}',
            ),
          ),
        ]);
        expect(await viewer.snapshot(tables), before);
        expect(await _counts(owner, source), details);
        final wire = jsonEncode([denied, app]);
        for (final secret in [
          'Market helper',
          'Private reminder',
          '+12025550123',
          'private@example.test',
          'private/avatar.webp',
          'Private tag',
          'pets',
        ]) {
          expect(wire, isNot(contains(secret)));
        }
      },
    );
  }

  test('dismissal records the same owner hint pair as the app', () async {
    Future<List<JsonObject>> dismissals() => owner.sql(
      'SELECT phantom_id, user_id FROM public.phantom_link_hint_dismissal',
    );
    expect(await dismissals(), isEmpty);
    await owner.apply(hintDismiss, 'dismiss', {
      'phantom_id': source,
      'user_id': viewer.id,
    });
    final viaMcp = await dismissals();
    expect(viaMcp, [
      {'phantom_id': source, 'user_id': viewer.id},
    ]);
    // Repeat the same pair on a clean ledger, not a second phantom whose
    // dismissal could hide a missing or misdirected MCP write.
    await owner.sql(
      'DELETE FROM public.phantom_link_hint_dismissal WHERE phantom_id = @id',
      {'id': source},
    );
    expect(await dismissals(), isEmpty);
    expect(
      await owner.mutate(
        'phantomHintDismiss',
        'phantomId: "$source", userId: "${viewer.id}"',
      ),
      isTrue,
    );
    expect(await dismissals(), viaMcp);
  });

  test(
    'remove me is destructive and awaits approval before removing a confirmed link',
    () async {
      Future<JsonObject> remove(
        KnowledgeViewer organizer,
        KnowledgeViewer account,
        String person, {
        required bool viaMcp,
      }) async {
        await organizer.people.voteFor(organizer.id, account.id);
        await organizer.sees(account.id);
        final proposal = await organizer.proposeThroughApp(person, account);
        expect(
          await account.mutate(
            'phantomLinkProposalAnswer',
            'id: "$proposal", confirm: true',
          ),
          isTrue,
        );
        final merged = await organizer.field();
        expect(
          jsonRows(merged['peers']),
          contains(equals({'id': account.id, 'mergedPhantomId': person})),
        );
        if (viaMcp) {
          final before = await account.snapshot(claimTables);
          const op = 'leave-maps';
          expect(
            refusal(await account.call(removeMe, {'operation_id': op}))['code'],
            'confirmation_required',
          );
          expect(await account.snapshot(claimTables), before);
          expect(await organizer.field(), merged);
          await account.apply(removeMe, op, {'confirm': true});
        } else {
          expect(
            await fixture().graphqlSuccess(
              account.jwt,
              'mutation PhantomLinkProposalRemoveMe { phantomLinkProposalRemoveMe }',
              'phantomLinkProposalRemoveMe',
            ),
            isTrue,
          );
        }
        final field =
            (await organizer.graph(
                  'constellationField',
                  'constellationField { phantoms { id pendingLinkUserId removalRequested } peers { mergedPhantomId } }',
                ))!
                as JsonObject;
        expect(
          jsonRows(field['peers']).map((peer) => peer['mergedPhantomId']),
          isNot(contains(person)),
        );
        final restored = jsonRows(
          field['phantoms'],
        ).singleWhere((entry) => entry['id'] == person);
        return {
          'pending': restored['pendingLinkUserId'],
          'removalRequested': restored['removalRequested'],
        };
      }

      final appOwner = await actor(fixture(), 'App owner');
      final appAccount = await actor(fixture(), 'App account');
      final appPerson = await appOwner.people.createPhantom(
        appOwner.id,
        'Market helper',
      );
      final expected = await remove(
        appOwner,
        appAccount,
        appPerson,
        viaMcp: false,
      );
      final member = await actor(fixture(), 'Member', allScopes: true);
      final tools = listedMcpTools(
        await listMcpTools(fixture().probe, member.token),
      );
      final matching = tools.where((tool) => tool['name'] == removeMe);
      expect(matching, hasLength(1), reason: 'Missing $removeMe');
      expect(
        matching.single['annotations'],
        allOf(
          containsPair('destructiveHint', true),
          containsPair('readOnlyHint', false),
        ),
      );
      expect(await remove(owner, member, source, viaMcp: true), expected);
    },
  );
}, lastInclusiveVersion: '0436');

Future<void> _privateDetails(KnowledgeViewer owner, String source) async {
  final tag = await owner.people.createTag(owner.id, 'Private tag');
  await owner.people.tagPhantom(owner.id, tag, source);
  for (final sql in [
    "UPDATE public.phantom SET emoji = '🌻' WHERE id = @id",
    "INSERT INTO public.person_note (owner_id, subject_phantom_id, body) VALUES (@owner, @id, 'Private reminder')",
    "INSERT INTO public.person_private_avatar (owner_id, subject_phantom_id, object_key, blurhash, width, height) VALUES (@owner, @id, 'private/avatar.webp', 'blurhash', 100, 100)",
    "INSERT INTO public.phantom_capability_label (owner_id, phantom_id, tag_slug) VALUES (@owner, @id, 'pets')",
    '''
INSERT INTO public.phantom_contact_point (phantom_id, kind, value, match_hmac, hmac_key_version)
       VALUES (@id, 'phone', '+12025550123', NULL, NULL),
              (@id, 'email', 'private@example.test', decode(repeat('ab', 32), 'hex'), 1)''',
  ]) {
    await owner.people.ownerWrite(owner.id, sql, {
      'id': source,
      if (sql.contains('@owner')) 'owner': owner.id,
    });
  }
  await owner.apply(tiesSet, 'source-tie', {
    'from_id': owner.id,
    'to_id': source,
    'kind': 'know_each_other',
  });
}

Future<JsonObject> _counts(KnowledgeViewer viewer, String id) async =>
    (await viewer.sql(
      '''
SELECT (SELECT count(*) FROM public.person_note WHERE subject_phantom_id = @id) AS notes,
 (SELECT count(*) FROM public.person_private_avatar WHERE subject_phantom_id = @id) AS avatars,
 (SELECT count(*) FROM public.phantom_contact_point WHERE phantom_id = @id AND kind = 'phone') AS phones,
 (SELECT count(*) FROM public.phantom_contact_point WHERE phantom_id = @id AND kind = 'email') AS emails,
 (SELECT count(*) FROM public.phantom_capability_label WHERE phantom_id = @id) AS labels,
 (SELECT count(*) FROM public.phantom_tag_member WHERE phantom_id = @id) AS tags,
 (SELECT count(*) FROM public.phantom_tie WHERE from_phantom_id = @id OR to_phantom_id = @id) AS ties
''',
      {'id': id},
    )).single;
