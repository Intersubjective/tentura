@Tags(['pg', 'mr', 'repo-files'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:graphql_server2/graphql_server2.dart' show GraphQL;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/field_content_backfill.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/field_search_reader.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';
import 'package:tentura_server/domain/use_case/post_expiry_sweep_case.dart';

import '../support/constellation_anchor_batch_fixture.dart';
import '../support/deny_direct_grants.dart';
import '../support/disposable_pg_target.dart';
import '../support/field_content_fixture.dart';
import '../support/field_content_maintenance.dart';
import '../support/session_database_di_harness.dart';

const _viewer = 'Ufieldviewer1';
const _peer = 'Ufieldauthor1';
const _term = 'Marigold';
const _noItemHits = <List<String>>[[], []];
typedef _Row = Map<String, dynamic>;

List<_Row> _rows(_Row data, String group) => (data[group] as List).cast<_Row>();
List<String> _ids(_Row data, String group) => [
  for (final row in _rows(data, group)) row['id'] as String,
];
List<List<String>> _items(_Row data) => [
  _ids(data, 'requests'),
  _ids(data, 'posts'),
];

void main() {
  late Connection db;
  late GraphQL graph;
  late FieldContentFixture seed;
  late DisposablePgTarget target;
  const lateRoot = FieldContentFixture.lateRoot;

  Future<void> start({bool legacy = false}) async {
    target = DisposablePgTarget.fromNamedEnvironment(
      envVarName: 'TENTURA_FIELD_CONTENT_TEST_DB',
      defaultNamePrefix: 'tentura_test_field_content',
      useDevBindings: true,
    );
    final session = await setUpDisposablePgWriter(
      target: target,
      createPgmer2Extension: true,
      lastInclusiveVersion: legacy ? '0408' : null,
    );
    addTearDown(() async {
      await getIt.reset();
      await tearDownDisposablePgWriter(session: session);
    });
    db = session.writer;
    seed = FieldContentFixture(db, _viewer);
  }

  Future<void> connectApp() async {
    await configureSessionDatabaseTestGraph(target.databaseEnv);
    graph = graphqlSchema;
  }

  Future<void> people() async {
    await db.execute('TRUNCATE public."user" CASCADE');
    await db.execute('''
INSERT INTO public."user" (id, display_name, handle, public_key) VALUES
  ('$_viewer', 'Viewer', NULL, encode(repeat('v',32)::bytea, 'base64')),
  ('$_peer', 'Ёлка', 'forest_keeper', encode(repeat('p',32)::bytea, 'base64'))
''');
    await db.execute('''
INSERT INTO public.vote_user (subject, object, amount) VALUES ('$_viewer','$_peer',1), ('$_peer','$_viewer',1)
''');
  }

  Future<_Row> run(String document, [_Row variables = const {}]) async =>
      await graph.parseAndExecute(
            document,
            variableValues: variables,
            globalVariables: {
              kGlobalInputQueryJwt: const JwtEntity(sub: _viewer),
            },
          )
          as _Row;

  Future<_Row> search(String query) async {
    final data = await run(
      r'''
query FieldSearch($query: String!, $context: String!) {
  fieldSearch(query: $query, context: $context) {
    people { id displayName handle }
    requests { id title status hidden }
    posts { id rootExcerpt status hidden expiresAt }
  }
}
''',
      {'query': query, 'context': ''},
    );
    return data['fieldSearch'] as _Row;
  }

  group('Field text matches', () {
    setUpAll(() async {
      await start();
      await connectApp();
    });
    setUp(people);

    for (final query in ['leent', 'boek']) {
      test(
        'Dutch description matches $query without replacing the Request title',
        () async {
          final id = await seed.request('Zij leent boeken', author: _peer);
          expect(_rows(await search(query), 'requests'), [
            {'id': id, 'title': 'Weekend plan', 'status': 0, 'hidden': false},
          ]);
        },
      );
    }

    test(
      'a term beyond the Post preview returns the original 140 characters',
      () async {
        final id = await seed.post(lateRoot(_term), author: _peer);
        final hits = _rows(await search(_term), 'posts');
        expect(hits, hasLength(1));
        expect(hits.single['id'], id);
        expect(hits.single['rootExcerpt'], FieldContentFixture.excerpt);
      },
    );

    for (final (query, text) in [
      ('running', 'Maria can run'),
      ('велосипед', 'Ремонт велосипедов'),
      ('настройка PostgreSQL', 'Помог с настройкой PostgreSQL'),
      ('hulp met PostgreSQL', 'Maria kent PostgreSQL'),
    ]) {
      test(
        'word forms and partial coverage: $query across titles, descriptions and full roots',
        () async {
          final title = await seed.request('', title: text);
          final description = await seed.request(text);
          final root = await seed.post(lateRoot(text));
          final result = await search(query);
          expect(
            _ids(result, 'requests'),
            unorderedEquals([title, description]),
          );
          expect(_ids(result, 'posts'), [root]);
        },
      );
    }

    for (final (query, title) in [
      (_term, _term),
      ('running', 'Maria can run'),
      ('велосипед', 'Ремонт велосипедов'),
      ('настройка PostgreSQL', 'Помог с настройкой PostgreSQL'),
    ]) {
      test(
        'stored Post title matches $query independently of the root and preserves its preview',
        () async {
          final id = await seed.post(lateRoot('Sunrise'));
          await seed.storedPost(id, title: title);
          final posts = _rows(await search(query), 'posts');
          expect(posts, hasLength(1));
          expect(posts.single['id'], id);
          expect(posts.single['rootExcerpt'], FieldContentFixture.excerpt);
        },
      );
    }

    for (final (query, yes, no) in [
      ('C++', 'C++', 'C#'),
      ('net', 'net', '.NET'),
      ('Post%', 'Post%', 'PostgreSQL'),
    ]) {
      test('description search distinguishes $query from $no', () async {
        await seed.request(no);
        expect(_ids(await search(query), 'requests'), isEmpty);
        final id = await seed.request(yes);
        expect(_ids(await search(query), 'requests'), [id]);
      });
    }

    test(
      'names, handles, contact aliases and literal substrings retain their ids and precedence',
      () async {
        await db.execute(
          "INSERT INTO public.user_contact (viewer_id, subject_id, contact_name) VALUES ('$_viewer','$_peer','Gardener')",
        );
        final baseline = await search('елка');
        expect(_ids(baseline, 'people'), [_peer]);
        final old = await seed.request('', title: 'Ёлка');
        final tied = await seed.tieOrder([
          await seed.request('', title: 'Метёлка'),
          await seed.request('Ёлка', title: 'Ёлка'),
        ]);
        final literal = await seed.post('Метёлка');
        final description = await seed.request('Елка');
        final late = await seed.post(lateRoot('Елка'));
        await seed.activity(old, 1);
        for (final id in [...tied, literal]) {
          await seed.activity(id, 2);
        }
        await seed.activity(description, 3);
        await seed.activity(late, 3);
        for (final term in ['@forest_keeper', 'Gardener']) {
          expect(_ids(await search(term), 'people'), [_peer]);
        }
        for (final term in ['C', '@ё']) {
          expect((await search(term)).values, everyElement(isEmpty));
        }
        final result = await search('елка');
        expect(result['people'], baseline['people']);
        expect(_items(result), [
          [...tied, old, description],
          [literal, late],
        ]);
      },
    );

    for (final (kind, groupName) in [(0, 'requests'), (1, 'posts')]) {
      for (final state in ['hidden', 'closed', if (kind == 1) 'expired']) {
        test(
          '$state $groupName remain discoverable with their current flags',
          () async {
            final id = kind == 0
                ? await seed.request(_term, author: _peer)
                : await seed.post(lateRoot(_term), author: _peer);
            if (state == 'hidden') {
              expect(
                await run(
                  'mutation { fieldHide(targetKind: $kind, targetId: "$id") }',
                ),
                {'fieldHide': true},
              );
            } else if (state == 'closed') {
              if (kind == 0) {
                await db.execute(
                  "INSERT INTO public.beacon_participant (beacon_id,user_id,role,status,room_access) VALUES ('$id','$_viewer',6,0,3)",
                );
              }
              await db.execute(
                "UPDATE public.beacon SET status = 6 WHERE id = '$id'",
              );
            } else {
              await db.execute(
                "UPDATE public.beacon SET expires_at = now() - interval '1 hour' WHERE id = '$id'",
              );
            }
            final result = _rows(await search(_term), groupName);
            expect(result, hasLength(1));
            expect(result.single['id'], id);
            expect(result.single['hidden'], state == 'hidden');
            expect(result.single['status'], state == 'closed' ? 6 : 0);
            if (state == 'expired') {
              expect(
                DateTime.parse(
                  result.single['expiresAt'] as String,
                ).isBefore(DateTime.now()),
                isTrue,
              );
            }
          },
        );
      }
    }

    test(
      'private, unadmitted, draft, cancelled, deleted and blocked matches cannot displace readable results',
      () async {
        final ids = <String>[];
        for (var i = 0; i < 20; i++) {
          final id = await seed.request(_term);
          await seed.activity(id, i);
          ids.insert(0, id);
        }
        final post = await seed.post(lateRoot(_term));
        final baseline = _items(await search(_term));
        await seed.checkExclusions(_term, _peer, (state) async {
          expect(_items(await search(_term)), baseline, reason: state);
        });
        // Equal matches beyond the title are ordered by ID, not by activity.
        expect(baseline, [
          await seed.tieOrder(ids),
          [post],
        ]);
      },
    );

    test(
      'only descriptions and roots qualify, never replies, discussion or Questions',
      () async {
        final request = await seed.request(_term);
        final post = await seed.post(lateRoot(_term));
        await db.execute('''
INSERT INTO public.coordination_item (id, beacon_id, kind, status, title, body,
 creator_id, published, published_at, source, ordering)
VALUES ('Q$request','$request',7,0,'Questions','','$_viewer',true,now(),0,0)
''');
        await db.execute('''
INSERT INTO public.beacon_room_message (beacon_id, author_id, body, thread_item_id) VALUES
 ('$post','$_viewer','Replyonly',NULL), ('$request','$_viewer','Discussiononly',NULL),
 ('$request','$_viewer','Questiononly','Q$request')
''');
        for (final word in ['Replyonly', 'Discussiononly', 'Questiononly']) {
          expect(_items(await search(word)), _noItemHits, reason: word);
        }
        expect(_items(await search(_term)), [
          [request],
          [post],
        ]);
      },
    );

    test(
      'moving a map anchor never filters near, far or unlocated description matches',
      () async {
        final info = await run(
          '{ __schema { queryType { fields { name args { name } } } } }',
        );
        final schema = fieldValue<_Row>(info['__schema']);
        final queryType = fieldValue<_Row>(schema['queryType']);
        final field = _rows(queryType, 'fields').singleWhere(
          (field) => field['name'] == 'fieldSearch',
        );
        expect(
          _rows(field, 'args').map((arg) => arg['name']),
          // A page cursor may be added, but nothing about the map.
          allOf(
            containsAll(['query', 'context']),
            everyElement(isIn(['query', 'context', 'cursor'])),
          ),
        );
        final near = await seed.request(_term, lat: 52.1, long: 5.1);
        final far = await seed.request(_term, lat: -33.9, long: 151.2);
        final other = await seed.request(_term);
        final baseline = await search(_term);
        for (final x in [1.0, 30.0]) {
          await constellationAnchorRepositoryFor(
            getIt<TenturaDb>(),
          ).applyAnchorUpsert(
            viewerId: _viewer,
            context: '',
            target: ConstellationAnchorTarget.beacon(near),
            position: ConstellationAnchorPosition(
              xUnits: x,
              yUnits: 2,
              coordinateSpaceVersion: 1,
            ),
          );
          expect(await search(_term), baseline);
        }
        expect(_ids(baseline, 'requests'), unorderedEquals([near, far, other]));
      },
    );
  });

  Future<String> draft({bool post = false}) async {
    final item = await getIt<BeaconCase>().create(
      userId: _viewer,
      title: post ? '' : 'Originaltitle',
      description: post ? null : 'Greenhouse',
      draft: true,
      isDiscoverable: !post,
      kind: post ? BeaconKind.post : BeaconKind.request,
    );
    return item.id;
  }

  Future<String> publishPost(String id) async {
    final result = await getIt<PostCase>().publish(
      authorId: _viewer,
      beaconId: id,
      body: lateRoot('Greenhouse'),
      mentionUserIds: const [],
      mentionOffsets: const [],
      mentionLengths: const [],
      recipientIds: const [],
      notes: const {},
    );
    return result.rootMessageId;
  }

  Future<void> changeRoot(String id, String message) async {
    expect(
      await getIt<BeaconRoomCase>().editMessage(
        beaconId: id,
        messageId: message,
        userId: _viewer,
        newBody: lateRoot('Sunflowers'),
      ),
      isTrue,
    );
  }

  Future<void> update(String id, String title, String description) async {
    await getIt<BeaconCase>().update(
      userId: _viewer,
      beaconId: id,
      title: title,
      description: description,
    );
  }

  group('Field publication and edits', () {
    setUpAll(() async {
      await start();
      await connectApp();
    });
    setUp(people);

    test(
      'publishing a Request and editing its title and description replaces the hits at each commit',
      () async {
        final id = await draft();
        expect(_items(await search('Greenhouse')), _noItemHits);
        await getIt<BeaconCase>().publishDraft(userId: _viewer, beaconId: id);
        final published = _ids(await search('Greenhouse'), 'requests');
        await update(id, 'Maria can run', 'Greenhouse');
        expect(_ids(await search('Originaltitle'), 'requests'), isEmpty);
        final title = _ids(await search('running'), 'requests');
        await update(id, 'Maria can run', 'Sunflowers');
        expect(_ids(await search('Greenhouse'), 'requests'), isEmpty);
        final description = _ids(await search('Sunflowers'), 'requests');
        expect(
          [published, title, description],
          [
            [id],
            [id],
            [id],
          ],
        );
      },
    );

    test(
      'Post publication and a room root edit immediately replace late-root hits',
      () async {
        final id = await draft(post: true);
        final message = await publishPost(id);
        final published = _ids(await search('Greenhouse'), 'posts');
        await changeRoot(id, message);
        expect(_ids(await search('Greenhouse'), 'posts'), isEmpty);
        expect(
          [published, _ids(await search('Sunflowers'), 'posts')],
          [
            [id],
            [id],
          ],
        );
      },
    );

    test(
      'uncommitted and rolled-back edits never replace the visible wording',
      () async {
        final request = await seed.request('Greenhouse');
        final post = await seed.post(lateRoot('Greenhouse'));
        final application = getIt<TenturaDb>();
        final observer = openDisposablePgDatabase(target);
        addTearDown(observer.close);
        final outside = Zone.current;
        Future<List<List<String>>> observe(String word) =>
            outside.run(() async {
              final hits = await FieldSearchReader(
                observer,
              ).read(viewerId: _viewer, context: '', words: [word]);
              return [
                hits.requests.map((r) => r.id).toList(),
                hits.posts.map((p) => p.id).toList(),
              ];
            });
        late List<List<String>> during;
        final abort = StateError('abort complete application edits');
        await expectLater(
          application.withTransaction<void>(() async {
            await update(request, 'Weekend plan', 'Sunflowers');
            await changeRoot(post, 'M$post');
            final written = await application.customSelect('''
SELECT b.description, m.body FROM public.beacon b, public.beacon_room_message m
WHERE b.id='$request' AND m.id='M$post'
''').getSingle();
            expect(written.read<String>('description'), 'Sunflowers');
            expect(written.read<String>('body'), lateRoot('Sunflowers'));
            during = await observe('greenhouse');
            expect(await observe('sunflowers'), _noItemHits);
            throw abort;
          }),
          throwsA(same(abort)),
        );
        final restored = (await db.execute('''
SELECT b.description, m.body FROM public.beacon b, public.beacon_room_message m
WHERE b.id='$request' AND m.id='M$post'
''')).single;
        expect(restored, ['Greenhouse', lateRoot('Greenhouse')]);
        expect(_items(await search('Sunflowers')), _noItemHits);
        expect(
          [during, _items(await search('Greenhouse'))],
          everyElement(
            equals([
              [request],
              [post],
            ]),
          ),
        );
      },
    );

    for (final post in [false, true]) {
      test(
        '${post ? 'Post publication, root edit and expiry' : 'Request publication, title edit and description edit'} advance the stored revision; deletion removes the hit and index row',
        () async {
          final id = await draft(post: post);
          final maintenance = FieldContentMaintenance(db);
          final revisions = <int>[];
          Future<void> record() async {
            revisions.add(await maintenance.revision(id, post: post));
          }

          await record();
          int? beforeSweep;
          if (post) {
            final message = await publishPost(id);
            await record();
            await changeRoot(id, message);
            await record();
            await db.execute(
              "UPDATE public.beacon SET published_at = now() - interval '3 days', expires_at = now() - interval '1 day' WHERE id = '$id'",
            );
            await record();
            // Setting a due date is fixture setup, not the expiry event.
            beforeSweep = revisions.removeLast();
            await getIt<PostExpirySweepCase>().runDue();
          } else {
            await getIt<BeaconCase>().publishDraft(
              userId: _viewer,
              beaconId: id,
            );
            await record();
            await update(id, 'Newtitle', 'Greenhouse');
            await record();
            await update(id, 'Newtitle', 'Sunflowers');
          }
          await record();
          final group = post ? 'posts' : 'requests';
          final current = _rows(await search('Sunflowers'), group);
          final source = (await db.execute(
            "SELECT status,expires_at FROM public.beacon WHERE id = '$id'",
          )).single;
          if (post) expect(source.first, 6);
          for (var i = 1; i < revisions.length; i++) {
            expect(
              revisions[i],
              greaterThan(revisions[i - 1]),
              reason: 'transition $i',
            );
          }
          expect(current, hasLength(1));
          expect(current.single['id'], id);
          if (post) {
            expect(revisions.last, greaterThan(beforeSweep!));
            expect(current.single['status'], 6);
            expect(
              DateTime.parse(current.single['expiresAt'] as String).toUtc(),
              fieldValue<DateTime>(source.last).toUtc(),
            );
          }
          expect(await maintenance.indexed(), contains(id));
          expect(
            await getIt<BeaconCase>().deleteById(beaconId: id, userId: _viewer),
            isTrue,
          );
          expect(_items(await search('Sunflowers')), _noItemHits);
          expect(await maintenance.indexed(), isNot(contains(id)));
        },
      );
    }
  });

  Future<Set<String>> tables() async => {
    for (final row in await db.execute(
      "SELECT tablename FROM pg_tables WHERE schemaname = 'public'",
    ))
      fieldValue<String>(row.single),
  };

  group('Field content upgrade', () {
    late List<String> added;
    late String request;
    late String post;
    setUpAll(() async {
      await start(legacy: true);
      await people();
      request = await seed.request('Zij leent boeken', title: 'Orchard');
      post = await seed.post('Orchard ${lateRoot('Greenhouse')}');
      final previous = await tables();
      await migrateDbSchema(db);
      added = (await tables()).difference(previous).toList();
      await connectApp();
    });

    test(
      'lexical and progress tables deny PUBLIC and Hasura direct access',
      () async {
        expect(
          added,
          isNotEmpty,
          reason: 'The upgrade added no protected Field lexical storage',
        );
        await expectNoDirectGrants(db, added);
      },
    );

    test(
      'literal fallback survives a bounded stop, resume skips completed items and replay writes nothing',
      () async {
        final literal = [
          [request],
          [post],
        ];
        expect(_items(await search('Orchard')), literal);
        expect(await FieldContentMaintenance(db).batch(1), 1);
        final first = await FieldContentMaintenance(db).indexed();
        expect(first, hasLength(1));
        expect(_items(await search('Orchard')), literal);
        // A fresh worker has no local state from the bounded run.
        final worker = await Connection.open(
          target.databaseEnv.pgEndpoint,
          settings: target.databaseEnv.pgEndpointSettings,
        );
        addTearDown(worker.close);
        expect(await FieldContentMaintenance(worker).batch(20), 1);
        final complete = await FieldContentMaintenance(db).indexed();
        expect(complete.keys, unorderedEquals([request, post]));
        expect(complete[first.keys.single], first.values.single);
        expect(_ids(await search('boek'), 'requests'), [request]);
        expect(_ids(await search('Greenhouse'), 'posts'), [post]);
        expect(await FieldContentMaintenance(worker).batch(20), 0);
        expect(await FieldContentMaintenance(db).indexed(), complete);
      },
    );
  });

  group('Field content recovery', () {
    setUpAll(() => start(legacy: true));
    test(
      'edits and deletions between and during backfill transactions cannot resurrect stale words',
      () async {
        await people();
        final requests = [
          for (var i = 0; i < 4; i++) await seed.request('Greenhouse'),
        ];
        final posts = [
          for (var i = 0; i < 4; i++) await seed.post(lateRoot('Greenhouse')),
        ];
        await migrateDbSchema(db);
        await connectApp();
        final editor = await Connection.open(
          target.databaseEnv.pgEndpoint,
          settings: target.databaseEnv.pgEndpointSettings,
        );
        addTearDown(editor.close);
        await editor.execute("SET lock_timeout = '10s'");
        final changed = <String>{};
        Future<void> change(String id) async {
          changed.add(id);
          if (requests.contains(id)) {
            await editor.execute(
              "UPDATE public.beacon SET description = 'Sunflowers' WHERE id = '$id'",
            );
          } else {
            await editor.execute(
              "UPDATE public.beacon_room_message SET body = '${lateRoot('Sunflowers')}' WHERE id = 'M$id'",
            );
          }
        }

        Future<void> remove(String id) async {
          await editor.execute(
            "UPDATE public.beacon SET status = 2 WHERE id = '$id'",
          );
          requests.remove(id);
          posts.remove(id);
        }

        expect(await FieldContentMaintenance(db).batch(2), 2);
        final first = await FieldContentMaintenance(db).indexed();
        expect(first, hasLength(2));
        await change(first.keys.first);
        await remove(first.keys.last);
        // Hold the next bounded batch open. Another session commits changes to
        // pending rows before this backfill transaction may publish its work.
        await db.runTx((tx) async {
          expect(await FieldContentMaintenance(tx).batch(1), 1);
          final done = await FieldContentMaintenance(tx).indexed();
          final pending = [
            ...requests,
            ...posts,
          ].where((id) => !done.containsKey(id)).toList();
          await change(pending.first);
          await remove(pending.last);
        });
        await FieldContentMaintenance(db).batch(20);
        expect(await FieldContentMaintenance(db).batch(20), 0);
        expect(
          (await FieldContentMaintenance(db).indexed()).keys,
          unorderedEquals([...requests, ...posts]),
        );
        // A stale document cannot hide behind an edit to its source. Compare
        // both changed and untouched controls without any further writes.
        final sources = await editor.execute('''
SELECT b.id, CASE WHEN b.kind=0 THEN b.description ELSE m.body END
FROM public.beacon b LEFT JOIN public.beacon_room_message m ON m.id=b.post_root_message_id
WHERE b.status=0
''');
        expect(
          sources.map((r) => r.first),
          unorderedEquals([...requests, ...posts]),
        );
        for (final row in sources) {
          final id = fieldValue<String>(row.first);
          final word = changed.contains(id) ? 'Sunflowers' : 'Greenhouse';
          expect(row.last, requests.contains(id) ? word : lateRoot(word));
        }
        expect(changed, hasLength(2));
        for (final word in ['Sunflowers', 'Greenhouse']) {
          final hits = await search(word);
          bool matches(String id) =>
              changed.contains(id) == (word == 'Sunflowers');
          expect(
            _ids(hits, 'requests'),
            unorderedEquals(requests.where(matches)),
          );
          expect(_ids(hits, 'posts'), unorderedEquals(posts.where(matches)));
        }
      },
    );
  });

  group('Field backfill rehearsal', () {
    setUpAll(() => start(legacy: true));
    test(
      'reports count and elapsed time without disclosing any seeded text',
      () async {
        final config =
            jsonDecode(
                  await File(
                    '../../docs/plans/statement-search/rehearsal.json',
                  ).readAsString(),
                )
                as _Row;
        final counts = (config['rowCounts'] as _Row).cast<String, int>();
        final items = counts['beacon']!;
        const marker = 'Canarytext';
        await seed.rehearsal(counts, marker);
        final eligible = (await db.execute('''
SELECT b.id FROM public.beacon b
LEFT JOIN public.beacon_room_message m ON m.id=b.post_root_message_id AND m.beacon_id=b.id
WHERE b.published_at IS NOT NULL AND b.status IN (0,6)
  AND public.beacon_can_read_content(b.id,b.user_id)
  AND (b.kind=0 OR (b.kind=1 AND m.body IS NOT NULL))
''')).map((r) => fieldValue<String>(r.single)).toSet();
        expect(eligible, containsAll(['B3', 'B4']));
        expect(eligible.length, lessThan(items));
        await migrateDbSchema(db);
        final output = <String>[];
        final worker = await Connection.open(
          target.databaseEnv.pgEndpoint,
          settings: ConnectionSettings(
            sslMode: SslMode.disable,
            transformer: fieldBackfillNotices(output),
          ),
        );
        addTearDown(worker.close);
        final captured = FieldBackfillOutput();
        final total = await IOOverrides.runZoned(
          () => runZoned(
            () => backfillFieldContent(worker),
            zoneSpecification: ZoneSpecification(
              print: (_, _, _, line) => output.add(line),
            ),
          ),
          stdout: () => captured,
          stderr: () => captured,
        );
        final report = captured.text.toString();
        final leaked = [
          ...output,
          report,
        ].any((line) => line.toLowerCase().contains(marker.toLowerCase()));
        expect(
          leaked,
          isFalse,
          reason: 'Backfill output included private content',
        );
        expect(
          report.trim(),
          matches(
            RegExp('^Field backfill processed=$total elapsed_ms=[0-9]+\$'),
          ),
        );
        stdout.write(report);
        expect(total, eligible.length);
        final ids = await FieldContentMaintenance(db).indexed();
        expect(ids.keys, unorderedEquals(eligible));
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });
}
