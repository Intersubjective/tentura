part of 'x04_retired_tools_pg_test.dart';

// Collect violations so that an accepted obsolete input doesn't hide an
// untested second spelling. Exercise the clean path in the same fixture.
Future<void> _reject(
  KnowledgeViewer actor,
  String tool,
  JsonObject args,
  List<String> tables,
  List<String> failures, {
  bool coded = false,
}) async {
  for (final revision in _revisions) {
    final before = await _rows(actor, tables);
    // Use fresh operation IDs so a replay cannot mask a revision-specific write.
    final response = await actor.mcp.probe.post(
      'tools/call',
      token: actor.token,
      revision: revision,
      params: {
        'name': tool,
        'arguments': {
          ...args,
          if (args['operation_id'] case final String id)
            'operation_id': '$id-$revision',
        },
      },
    );
    expect(response.statusCode, 200);
    final body = jsonDecode(response.body) as JsonObject;
    if (coded) {
      if (body['result'] case final JsonObject result
          when result['isError'] == true) {
        expect(toolErrorDetails(result)['code'], isNotEmpty);
      } else {
        failures.add('$revision $tool did not return a coded refusal');
      }
      // Unknown tool also uses -32602; these are still registered operations.
    } else if (body['error'] case {
      'code': -32602,
      'message': 'Invalid params',
    }) {
      expect(body, isNot(contains('result')));
    } else {
      failures.add(
        '$revision $tool accepted ${args.keys} or gave the wrong error: ${body['error']}',
      );
    }
    final after = await _rows(actor, tables);
    for (final key in tables) {
      if (!equals(before[key]).matches(after[key], {})) {
        failures.add('$revision $tool changed $key');
      }
    }
  }
}

JsonObject _ok(http.Response response) {
  final result = requireResult(response);
  expect(result['isError'], isNot(true), reason: response.body);
  return result['structuredContent']! as JsonObject;
}

Future<void> _journeys() async {
  await life.lifecycleTests('clean_requests', (fixture) {
    test(
      'to-do grading publishes clean drafts with no taxonomy fields in the payload or advertised inputs',
      () async {
        final f = fixture();
        final todos = readEvalTodos();
        final failures = <String>[];
        final rows = <({String title, bool published})>[];
        for (final (index, todo) in todos.where((todo) => todo.fits).indexed) {
          final args = {
            'operation_id': 'todo-$index',
            ...todoDraftInput(todo.title.toLowerCase()),
          };
          final draft = await _apply(f.author, 'tentura_request_draft', args);
          failures.addAll(args.keys.where({'needs', 'primary_need'}.contains));
          final id = draft['request_id']! as String;
          final saved = await storedRequest(f.data, id);
          expect(saved['published_at'], isNull);
          rows.add((title: saved['title']! as String, published: false));
          await _apply(f.author, 'tentura_request_publish', {
            'operation_id': 'publish-$index',
            'request_id': id,
          });
          final live = await storedRequest(f.data, id);
          expect(live['published_at'], isNotNull);
        }
        expectFailingGrade(gradeTodoDatabase(rows, todos), 'missing');
        final published = [
          for (final row in rows) (title: row.title, published: true),
        ];
        expectPassingGrade(gradeTodoDatabase(published, todos));
        expectFailingGrade(
          gradeTodoDatabase([...published, published.first], todos),
          'duplicate',
        );
        expectFailingGrade(
          gradeTodoDatabase([
            ...published,
            (title: todos.firstWhere((t) => !t.fits).title, published: true),
          ], todos),
          'private',
        );
        final tools = await _list(f.api, f.author.token, currentRevision);
        final schema =
            tools.singleWhere(
                  (t) => t['name'] == 'tentura_request_draft',
                )['inputSchema']!
                as JsonObject;
        final advertised = schema['properties']! as JsonObject;
        expect(advertised, contains('title'));
        failures.addAll(
          advertised.keys.where({'needs', 'primary_need'}.contains),
        );
        expect(failures, isEmpty);
      },
    );
    for (final name in _requestWrites) {
      test(
        '$name rejects each need field without a write and saves clean text and timing',
        () async {
          final f = fixture();
          final actor = f.author;
          final args = <String, Object?>{
            if (name == 'request_edit') 'request_id': await f.seed(),
            if (name == 'request_create_child')
              'parent_request_id': await f.seed(),
            if (name == 'post_create_request') ...{
              'post_id': (await PostCircle.create(f)).id,
            },
            'title': 'Garden benches',
            'description': 'Carry two wooden benches.',
            ...windowTiming,
          };
          final tool = 'tentura_$name';
          final failures = <String>[];
          final taxonomy = await _rows(actor, _taxonomy);
          final clean = await _apply(actor, tool, {
            'operation_id': 'clean',
            ...args,
          });
          final id =
              (args['request_id'] ??
                      clean['request_id'] ??
                      clean['child_request_id'])!
                  as String;
          final stored = await storedRequest(f.data, id);
          expect(stored['title'], args['title']);
          expect(stored['description'], args['description']);
          expectStoredTiming(stored, windowTiming);
          expect(await _rows(actor, _taxonomy), taxonomy);
          for (final field in ['needs', 'primary_need']) {
            await _reject(
              actor,
              tool,
              {
                ...args,
                'title': 'Unwanted $field',
                'operation_id': 'bad-$field',
                field: field == 'needs' ? ['pets'] : 'pets',
              },
              ['beacon', ..._taxonomy],
              failures,
            );
          }
          expect(failures, isEmpty);
        },
      );
    }
    test(
      'review acknowledgement accepts attribution without tags and rejects tag ballots',
      () async {
        final r = await Review.open(fixture());
        final failures = <String>[];
        final args = {
          'action': 'acknowledge',
          'request_id': r.id,
          'expected_epoch': r.epoch,
          'user_id': r.a.id,
          'attribution': 'anonymous',
        };
        const tool = 'tentura_request_review_act';
        await _reject(
          r.author,
          tool,
          {
            ...args,
            'operation_id': 'tagged',
            'tags': ['transport'],
          },
          ['beacon_closure_acknowledgement', ..._taxonomy],
          failures,
          coded: true,
        );
        for (final action in ['outcome', 'story', 'split', 'mark', 'support']) {
          expect(await r.act(action), containsPair('request_id', r.id));
        }
        final clean = await _apply(r.author, tool, {
          ...args,
          'operation_id': 'anonymous',
        });
        for (final action in ['done', 'skip']) {
          expect(await r.act(action), containsPair('request_id', r.id));
        }
        expect(clean, containsPair('request_id', r.id));
        expect(failures, isEmpty);
      },
    );
    test(
      'legacy child and descendant reads retain the child and title without needs',
      () async {
        final f = fixture();
        final parent = await f.seed();
        final child = await appChild(parent, f.author.id);
        final preview = await f.author.read('tentura_request_child_preview', {
          'request_id': child,
        });
        final descendants = await f.author.read('tentura_request_descendants', {
          'request_id': parent,
        });
        final item = jsonRows(descendants['items']).single;
        for (final row in [preview, item]) {
          expect(jsonEncode(row), contains(child));
          expect(jsonEncode(row), contains('Book collection'));
        }
        expect([preview, item], everyElement(isNot(contains('needs'))));
      },
    );
    test(
      'request state omits requirements and rejects its expansion and paging controls',
      () async {
        final f = fixture();
        final id = await f.seed();
        await f.api.oauth.query(
          "UPDATE public.beacon SET needs='transport', primary_need_slug='transport' WHERE id=@id",
          {'id': id},
        );
        final state = await f.state(id);
        expect(jsonEncode(state), contains(id));
        final failures = <String>[];
        for (final extra in [
          {
            'expand': ['requirements'],
          },
          {'requirements_limit': 1},
          {'requirements_cursor': '1'},
        ]) {
          await _reject(
            f.author,
            'tentura_request_state',
            {'request_id': id, ...extra},
            ['beacon'],
            failures,
          );
        }
        expect(jsonEncode(state), isNot(contains('"requirements"')));
        expect(failures, isEmpty);
      },
    );
    _people(fixture);
  }, admission: true, lastInclusiveVersion: '0436');
  await forwardTests('clean_forwards', (fixture) {
    test(
      'forward tree and inbound forwards retain the note but reveal no seeded capability reasons',
      () async {
        final g = fixture();
        final tree = await g.read(g.anna, treeTool);
        final inbound = await g.read(g.boris, inboundTool);
        final rows = [
          jsonRows(tree['items']).singleWhere((r) => r['id'] == g.ab),
          jsonRows(inbound['items']).singleWhere((r) => r['edgeId'] == g.ab),
        ];
        for (final row in rows) {
          expect(jsonEncode(row), contains(vanNote));
        }
        expect(rows, everyElement(isNot(contains('reasons'))));
      },
    );
    test(
      'requests.write still marks read, updates just the note and cancels while reasons are refused',
      () async {
        final g = fixture();
        final sender = await KnowledgeViewer.create(
          g.api,
          g.anna,
          scopes: ['requests.write'],
        );
        final recipient = await KnowledgeViewer.create(
          g.api,
          g.boris,
          scopes: ['requests.write'],
        );
        Future<JsonObject> edge() async => (await g.api.oauth.query(
          'SELECT * FROM public.beacon_forward_edge WHERE id=@id',
          {'id': g.ab},
        )).single.toColumnMap();
        final fresh = await g.edge(g.anna, g.olga, 11);
        final args = {'request_id': g.id, 'recipient_id': g.olga};
        await _existingGrant(sender);
        await _existingGrant(recipient);
        expect((await edge())['recipient_read_at'], isNull);
        await _apply(recipient, 'tentura_forward_mark_read', {
          'request_id': g.id,
          'operation_id': 'read',
        });
        expect((await edge())['recipient_read_at'], isNotNull);
        const update = 'tentura_share_update';
        final failures = <String>[];
        for (final confirmed in [false, true]) {
          await _reject(
            sender,
            update,
            {
              ...args,
              'operation_id': 'bad-$confirmed',
              'note': 'Rejected',
              'reasons': ['pets'],
              if (confirmed) 'confirm': true,
            },
            ['beacon_forward_edge', ..._taxonomy],
            failures,
          );
        }
        final edit = {
          ...args,
          'operation_id': 'note',
          'note': 'Remember the trolley',
        };
        final challenge = requireResult(await sender.call(update, edit));
        expect(toolErrorDetails(challenge)['code'], 'confirmation_required');
        _ok(await sender.call(update, {...edit, 'confirm': true}));
        Future<JsonObject> edited() async => (await g.api.oauth.query(
          'SELECT * FROM public.beacon_forward_edge WHERE id=@id',
          {'id': fresh},
        )).single.toColumnMap();
        expect((await edited())['note'], 'Remember the trolley');
        await _apply(sender, 'tentura_share_cancel', {
          ...args,
          'operation_id': 'cancel',
        });
        expect((await edited())['cancelled_at'], isNotNull);
        for (final actor in [sender, recipient]) {
          await _sameGrant(actor, 'requests.write');
        }
        expect(failures, isEmpty);
      },
    );
  });
  await McpPgFixture.register('clean_search', (fixture) {
    setUpAll(() => PeopleReadPgFixture(fixture()).installForwardGraph());
    test(
      'people.write offers statements instead of labels and only subject approval makes them searchable',
      () async {
        final f = await StatementMcpFixture.create(fixture());
        expect({f.viewer, f.author, f.subject}, hasLength(3));
        final search = SearchMcpFixture(f);
        Future<JsonObject> taxonomy() async => {
          for (final table in _taxonomy)
            table: [
              for (final row in await f.mcp.oauth.query(
                'SELECT to_jsonb(t)::text FROM public.$table t ORDER BY 1',
              ))
                row.single,
            ],
        };
        final before = await taxonomy();
        const text = 'Repaired the azurite mosaic.';
        final args = {
          'subject_id': f.subject,
          'text': text,
          'operation_id': 'mosaic',
        };
        const write = ['people.write'];
        final tools = await f.tools(f.author, write);
        expect(tools, contains(submitTool));
        final preview = requireResult(
          await f.send(f.author, submitTool, args, scopes: write),
        );
        expect(toolErrorDetails(preview)['code'], 'confirmation_required');
        expect(await taxonomy(), before);
        _ok(
          await f.send(f.author, submitTool, {
            ...args,
            'confirm': true,
          }, scopes: write),
        );
        expect(await taxonomy(), before);
        final pending = (await f.appReviews()).single;
        expect((await f.appReview(pending))['decision'], isNull);
        Future<JsonObject> profile() => f.read(
          f.viewer,
          personStatementsTool,
          known: {'person_id': f.subject},
        );
        final hidden = jsonEncode(await profile());
        expect(hidden, isNot(contains(text)));
        expect(hidden, isNot(contains(revisionOf(pending))));
        expect(hits(await search.search('azurite'), peopleGroup), isEmpty);
        expect(await taxonomy(), before);
        // This pre-retirement schema still requires text on a response.
        await f.appDecide(pending, note: 'Thanks for the help.');
        expect(await taxonomy(), before);
        final visible = jsonEncode(await profile());
        expect(visible, contains(text));
        expect(visible, contains(revisionOf(pending)));
        final quote =
            hits(await search.search('azurite'), peopleGroup).single['quote']!
                as JsonObject;
        expect(quote['revisionId'], revisionOf(pending));
        expect(quote['authorId'], f.author);
        expect(jsonEncode(quote), contains(text));
        expect(await taxonomy(), before);
        expect(tools.keys.where(_removed.contains), isEmpty);
      },
    );
  }, lastInclusiveVersion: '0436');
}

Future<JsonObject> _apply(
  KnowledgeViewer actor,
  String tool,
  JsonObject args,
) async {
  final first = await actor.call(tool, args);
  final result = requireResult(first);
  if (result['isError'] == true &&
      toolErrorDetails(result)['code'] == 'confirmation_required') {
    return _ok(await actor.call(tool, {...args, 'confirm': true}));
  }
  return _ok(first);
}

// Agent access tokens are opaque and carry no issuance timestamp. Keep the
// original access token live against an older, persisted consent row.
Future<void> _existingGrant(KnowledgeViewer actor) async {
  final rows = await actor.mcp.oauth.query(
    "UPDATE public.agent_grant SET created_at=now()-interval '30 days' WHERE id=@id::uuid RETURNING id",
    {'id': actor.grant},
  );
  expect(rows, hasLength(1));
}

Future<void> _sameGrant(KnowledgeViewer actor, String scope) async {
  final consent = (await actor.mcp.oauth.lookupAccess(
    actor.token,
  ))!.grant.consent;
  expect(consent.id, actor.grant);
  expect(consent.scopes, [scope]);
  final tools = await _list(actor.mcp, actor.token, currentRevision);
  expect(tools.map((e) => e['name']).where(_removed.contains), isEmpty);
}

void _people(life.Lifecycle Function() fixture) {
  var installed = false;
  setUp(() async {
    if (!installed) {
      await PeopleReadPgFixture(fixture().api).installForwardGraph();
      installed = true;
    }
  });
  test(
    'people.write imports ordinary details and edits both kinds of note but cannot attach labels',
    () async {
      final f = fixture();
      final people = PeopleReadPgFixture(f.api);
      final me = await KnowledgeViewer.create(
        f.api,
        f.author.id,
        scopes: ['people.write'],
      );
      final tag = await people.createTag(me.id, 'Neighbours');
      final peer = await people.createUser('Pat');
      await people.voteFor(me.id, peer);
      await people.voteFor(peer, me.id);
      final row = {
        'name': 'Dana',
        'note': 'Library helper',
        'emails': ['dana@example.com'],
        'tagIds': [tag],
      };
      const add = 'tentura_people_add';
      final failures = <String>[];
      const tables = [
        'phantom',
        'person_note',
        'phantom_tag_member',
        'phantom_contact_point',
        ..._taxonomy,
      ];
      await _reject(
        me,
        add,
        {
          'operation_id': 'import-label',
          'rows': [
            {
              ...row,
              'name': 'Unwanted',
              'emails': ['bad@example.com'],
              'capabilities': ['pets'],
            },
          ],
        },
        tables,
        failures,
      );
      final labels = await _rows(me, _taxonomy);
      await _apply(me, add, {
        'operation_id': 'import',
        'rows': [row],
      });
      final id =
          (await f.api.oauth.query(
                "SELECT phantom_id FROM public.phantom_contact_point WHERE value='dana@example.com'",
              )).single.single!
              as String;
      final reader = await KnowledgeViewer.create(
        f.api,
        me.id,
        scopes: ['tentura.read'],
      );
      final person = await reader.person(id);
      expect(person['displayName'], readText('Dana'));
      expect(person['note'], readText('Library helper', by: 'self'));
      expect(person['tagIds'], [tag]);
      for (final who in [id, peer]) {
        await _reject(
          me,
          'tentura_person_update',
          {
            'operation_id': 'update-$who',
            'person_id': who,
            'note': 'Do not store',
            'capabilities': ['pets'],
          },
          tables,
          failures,
          coded: true,
        );
        await me.update(who, 'note-$who', {'note': 'Meet on Tuesday'});
        expect(
          (await reader.person(who))['note'],
          readText('Meet on Tuesday', by: 'self'),
        );
      }
      expect(await _rows(me, _taxonomy), labels);
      expect(failures, isEmpty);
    },
  );
  test(
    'an existing people.write grant keeps note, contact, photo, context, personal tag and invitation controls without label writes',
    () async {
      final f = fixture();
      final people = PeopleReadPgFixture(f.api);
      final peer = await people.createUser('Colleague');
      await people.voteFor(f.author.id, peer);
      await people.voteFor(peer, f.author.id);
      final me = await KnowledgeViewer.create(
        f.api,
        f.author.id,
        scopes: ['people.write'],
      );
      final reader = await KnowledgeViewer.create(
        f.api,
        me.id,
        scopes: ['tentura.read'],
      );
      await _existingGrant(me);
      final originalTools = await _list(f.api, me.token, legacyRevision);
      final before = await _rows(me, _taxonomy);
      await me.update(peer, 'name', {'contact_name': 'My colleague'});
      await me.update(peer, 'note', {'note': 'Shares seeds'});
      await me.update(peer, 'portrait', {
        'photo': {
          'base64': base64Encode(
            image.encodePng(image.Image(width: 32, height: 24)),
          ),
        },
      });
      Future<JsonObject> dossier() => reader.person(peer);
      expect((await dossier())['hasPrivateAvatar'], isTrue);
      expect(await me.rows('user_contact'), isNotEmpty);
      for (final name in [
        'person_photo_delete',
        'contact_delete',
        'person_note_delete',
      ]) {
        expect((await dossier())['note'], readText('Shares seeds', by: 'self'));
        await _apply(me, 'tentura_$name', {
          'operation_id': name,
          'person_id': peer,
        });
      }
      expect((await dossier())['hasPrivateAvatar'], isFalse);
      expect((await dossier())['note'], isNull);
      expect(await me.rows('user_contact'), isEmpty);
      for (final name in ['context_add', 'context_delete']) {
        await _apply(me, 'tentura_$name', {
          'operation_id': name,
          'name': 'gardening',
        });
        expect(
          jsonEncode(await reader.read(contextsList)).contains('gardening'),
          name == 'context_add',
        );
      }
      final tags = await _apply(me, 'tentura_tags_apply', {
        'operation_id': 'tag',
        'tags': [
          {
            'name': 'Garden',
            'ops': [
              {'personId': peer, 'op': 'add', 'source': 0},
            ],
          },
        ],
      });
      expect(tags['tag_ids'], hasLength(1));
      expect((await dossier())['tagIds'], tags['tag_ids']);
      await _apply(me, 'tentura_invitation_create', {
        'operation_id': 'invite',
        'addressee_name': 'Avery',
      });
      expect((await me.rows('invitation')).join(), contains('Avery'));
      expect(await _rows(me, _taxonomy), before);
      await _sameGrant(me, 'people.write');
      expect(
        originalTools.map((t) => t['name']).where(_removed.contains),
        isEmpty,
      );
    },
  );
  test(
    'seeded people reads retain notes, tags, ties, trust and explanations but not help taxonomy',
    () async {
      final f = fixture();
      final people = PeopleReadPgFixture(f.api);
      final me = await KnowledgeViewer.create(
        f.api,
        f.author.id,
        scopes: authorizeScopes,
      );
      final peer = await people.createUser('Taylor');
      await people.voteFor(me.id, peer);
      await people.voteFor(peer, me.id);
      final phantom = await people.createPhantom(me.id, 'Neighbour');
      final tie = await getIt<PhantomTieCase>().create(
        author: me.id,
        from: PersonSubject.user(me.id),
        to: PersonSubject.phantom(phantom),
        kind: PhantomTieKind.knowEachOther,
      );
      final tag = await people.createTag(me.id, 'Garden');
      await people.tagUser(me.id, tag, peer);
      await me.update(peer, 'note', {'note': 'Knows the orchard'});
      final request = await people.createRequest(me.id, 'Tend the orchard');
      await f.api.oauth.query(
        '''INSERT INTO public.beacon_help_offer (beacon_id,user_id,message,help_type,status,offer_kind) VALUES (@id,@peer,'Bring a ladder','["tools"]',0,0)''',
        {'id': request, 'peer': peer},
      );
      await f.api.oauth.query(
        '''INSERT INTO public.person_capability_event (id,subject_user_id,observer_user_id,tag_slug,source_type) VALUES (@event,@peer,@owner,'pets',0)''',
        {'peer': peer, 'owner': me.id, 'event': life.generateId('CE')},
      );
      await people.ownerWrite(
        me.id,
        "INSERT INTO public.phantom_capability_label (owner_id,phantom_id,tag_slug) VALUES (@owner,@phantom,'pets')",
        {'owner': me.id, 'phantom': phantom},
      );
      await f.api.oauth.query(
        "INSERT INTO public.capability_evidence_edge (observer_user_id,subject_user_id,tag_slug,s_out,s_seed) VALUES (@owner,@peer,'pets',2,1)",
        {'owner': me.id, 'peer': peer},
      );
      final dossier = await me.person(peer);
      expect(dossier['note'], readText('Knows the orchard', by: 'self'));
      expect(dossier['tagIds'], [tag]);
      expect(dossier['trustSignals'], containsPair('myVote', 1));
      final neighbour = await me.person(phantom);
      expect(jsonRows(neighbour['ties']).single['id'], tie);
      final contexts = <JsonObject>[];
      for (final include in [false, true]) {
        final item = jsonRows(
          (await me.read('tentura_people_context', {
            'person_ids': [peer],
            if (include) 'include_profile': true,
          }))['items'],
        ).single;
        expect(item['id'], peer);
        expect(item['myVote'], 1);
        expect(item['displayName'], readText('Taylor'));
        expect(item['sharedContexts'], isEmpty);
        expect(item['sharedRequests'], isEmpty);
        if (include) expect(item['createdAt'], isNotEmpty);
        contexts.add(item);
      }
      final assessment = await me.read('tentura_candidate_assess', {
        'user_id': peer,
        'request_id': request,
      });
      expect(
        jsonRows(assessment['reasons']),
        contains(containsPair('kind', 'my_note')),
      );
      expect(
        jsonRows(assessment['reasons']),
        contains(
          allOf(
            containsPair('kind', 'my_tags'),
            containsPair('ids', [tag]),
          ),
        ),
      );
      expect(assessment['familiarity'], 'known');
      expect(
        jsonRows(assessment['reasons']),
        contains(containsPair('kind', 'mutual_connection')),
      );
      final offer = assessment['offer']! as JsonObject;
      expect(offer['message'], readText('Bring a ladder', by: 'other'));
      expect(offer['kind'], 'regular');
      final why = await me.read('tentura_person_explain_reachability', {
        'person_id': peer,
      });
      expect(
        jsonRows(why['reasons']),
        contains(containsPair('kind', 'mutual_visibility')),
      );
      expect(
        jsonEncode([dossier, neighbour, contexts, offer]),
        isNot(matches(RegExp('"(help_tags|capabilityCues|help_types)"'))),
      );
    },
  );
}
