@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/domain/use_case/phantom_case.dart'
    show kPhantomRemovalRequestLimit;

import 'mcp_phantom_lifecycle_fixture.dart';
import 'mcp_transport_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => McpPgFixture.register('shared_entries', (fixture) {
  late KnowledgeViewer owner;
  late KnowledgeViewer viewer;
  late String source;
  setUp(() async {
    owner = await actor(fixture(), 'Map owner');
    viewer = await actor(fixture(), 'Neighbour');
    source = await owner.people.createPhantom(owner.id, 'Market helper');
    await viewer.sees(owner.id);
    await viewer.expectShared(source, visible: true);
  });

  void expectPublicEntry(JsonObject entry) {
    expect(
      entry.keys,
      unorderedEquals(['id', 'displayName', 'ownerDisplayName']),
    );
    expect(entry['id'], source);
    expect(entry['displayName'], readText('Market helper'));
    expect(entry['ownerDisplayName'], readText('Map owner'));
  }

  test(
    'a visible shared person reveals only the entry id and the two public names',
    () async {
      await _privateDetails(owner, source);
      expect(
        (await _counts(owner, source)).values,
        everyElement(greaterThan(0)),
      );
      expectPublicEntry(await viewer.person(source));
    },
  );

  Future<void> checkHidden({required bool hidden}) async {
    final listed = await viewer.read(hiddenEntries);
    final app = await viewer.graph(
      'phantomHiddenEntries',
      'phantomHiddenEntries { id displayName ownerDisplayName }',
    );
    expect(app, [
      if (hidden)
        {
          'id': source,
          'displayName': 'Market helper',
          'ownerDisplayName': 'Map owner',
        },
    ]);
    final entries = jsonRows(listed['entries']);
    expect(entries, hasLength(hidden ? 1 : 0));
    if (hidden) expectPublicEntry(entries.single);
  }

  test(
    'hide and unhide agree with the viewer’s app list; a second unhide is not found',
    () async {
      final args = {'phantom_id': source};
      await viewer.apply(hide, 'hide', args);
      await checkHidden(hidden: true);
      await viewer.apply(unhide, 'show', args);
      await checkHidden(hidden: false);
      expect(
        (await viewer.denied(unhide, 'already-visible', args))['code'],
        'not_found',
      );
      await checkHidden(hidden: false);
    },
  );

  test(
    'removal requests deduplicate across transports and share the viewer quota',
    () async {
      Future<List<String>> requested() async => [
        for (final row in await viewer.sql(
          'SELECT phantom_id FROM public.phantom_removal_request WHERE asker_id = @viewer',
          {'viewer': viewer.id},
        ))
          row['phantom_id']! as String,
      ];
      await viewer.apply(requestRemoval, 'ask', {'phantom_id': source});
      expect(await requested(), [source]);
      expect(
        await viewer.mutate('phantomRequestRemoval', 'id: "$source"'),
        isTrue,
      );
      expect(await requested(), [source]);
      for (var i = 1; i < kPhantomRemovalRequestLimit; i++) {
        final id = await owner.people.createPhantom(owner.id, 'Helper $i');
        expect(
          await viewer.mutate('phantomRequestRemoval', 'id: "$id"'),
          isTrue,
        );
      }
      final limit = await requested();
      expect(limit, hasLength(kPhantomRemovalRequestLimit));
      final extra = await owner.people.createPhantom(
        owner.id,
        'Another helper',
      );
      await viewer.denied(requestRemoval, 'over-limit', {'phantom_id': extra});
      expect(await requested(), unorderedEquals(limit));
    },
  );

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

  for (final tool in [addToMap, inviteFromShared]) {
    test(
      '$tool copies only the name and discloses no private source data',
      () async {
        await _privateDetails(owner, source);
        final original = await _counts(owner, source);
        expect(original.values, everyElement(greaterThan(0)));
        final result = await viewer.apply(tool, 'copy', {'phantom_id': source});
        final copy = (await viewer.sql(
          'SELECT id, display_name, emoji, merged_user_id FROM public.phantom WHERE owner_id = @owner',
          {'owner': viewer.id},
        )).single;
        final id = copy['id']! as String;
        expect(id, isNot(source));
        expect(copy, {
          'id': id,
          'display_name': 'Market helper',
          'emoji': null,
          'merged_user_id': null,
        });
        expect(await _counts(owner, source), original);
        expect((await _counts(viewer, id)).values, everyElement(0));
        final links = await viewer.sql(
          'SELECT phantom_id FROM public.invitation WHERE user_id = @owner AND invited_id IS NULL',
          {'owner': viewer.id},
        );
        if (tool == inviteFromShared) {
          expect(links.single['phantom_id'], id);
          final code = await viewer.personalCode(id);
          expect(jsonEncode(result), contains(code));
        } else {
          expect(links, isEmpty);
          expect(result.values, contains(id));
        }
        final dossier = await viewer.person(id);
        expect(dossier['displayName'], readText('Market helper'));
        expect(dossier['hasPrivateAvatar'], isNot(true));
        for (final field in [
          'note',
          'contacts',
          'emails',
          'tagIds',
          'ties',
          'capabilities',
          'privateLabels',
        ]) {
          expect(dossier[field], anyOf(isNull, isEmpty), reason: field);
        }
        await viewer.apply(hide, 'hide-original', {'phantom_id': source});
        await checkHidden(hidden: true);
        final wire = jsonEncode([
          result,
          dossier,
          await viewer.read(hiddenEntries),
        ]);
        for (final secret in [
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
});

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
