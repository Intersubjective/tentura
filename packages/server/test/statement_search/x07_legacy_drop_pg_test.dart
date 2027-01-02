@Tags(['pg', 'mr', 'repo-files'])
@Timeout(Duration(minutes: 4))
library;

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift_postgres/drift_postgres.dart';
import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/env.dart';

import '../agent/authorize/oauth_authorize_pg_fixture.dart';
import '../agent/client/agent_client_pg_fixture.dart';
import '../agent/mcp/mcp_phantom_lifecycle_fixture.dart';
import '../support/disposable_pg_target.dart';
import '../support/field_content_fixture.dart';
import '../support/field_content_maintenance.dart';
import '../support/isolated_hasura_session.dart';
import 'statement_contract_fixture.dart';

const _legacy = [
  'person_capability_event',
  'capability_evidence_edge',
  'capability_evidence_generation',
  'capability_routing_mute',
  'ego_witness_window',
  'beacon_closure_acknowledgement',
  'phantom_capability_label',
];
const _columns = {
  'needs': 'beacon',
  'primary_need_slug': 'beacon',
  'help_type': 'beacon_help_offer',
};
const _kept = [
  'user',
  'beacon',
  'beacon_help_offer',
  'beacon_forward_edge',
  'beacon_room_message',
  'beacon_closure_result',
  'vote_user',
  'user_trust_edge',
  'trust_evidence',
  'user_contact',
  'person_note',
  'person_tag',
  'person_tag_member',
  'phantom',
  'phantom_merge',
  'invite_seed_prompt_state',
];
// Only obsolete values contain this prefix. It follows copied rows even if
// the destination schema, relation and every column have unrelated names.
const _marker = 'retireprobe';
const _owner = 'U000000000001';
const _helper = 'U000000000002';
const _blocked = 'U000000000003';
const _outsider = 'U000000000004';

DisposablePgTarget _target(String role) =>
    DisposablePgTarget.fromNamedEnvironment(
      envVarName: 'TENTURA_RETIREMENT_${role.toUpperCase()}_TEST_DB',
      defaultNamePrefix: 'tentura_test_retirement_$role',
    );

Future<DisposablePgWriterSession> _open(String role, {String? through}) =>
    setUpDisposablePgWriter(
      target: _target(role),
      lastInclusiveVersion: through,
      createPgmer2Extension: true,
    );

Future<List<String>> _values(Connection db, String sql) async =>
    (await db.execute(sql)).map((row) => row.single! as String).toList();

Future<List<String>> _versions(Connection db) =>
    _values(db, 'SELECT version FROM schema_version ORDER BY version');

Future<Map<String, int>> _counts(
  Connection db,
  Iterable<String> tables,
) async => {
  for (final row in await db.execute(
    tables
        .map((t) => '''SELECT '$t', count(*) FROM public."$t"''')
        .join(' UNION ALL '),
  ))
    row.first! as String: row.last! as int,
};

Future<String> _seed(Connection db, {bool scale = false}) async {
  expect((await _versions(db)).last, '0404');
  final estimate = (contract('rehearsal')['rowCounts']! as Json)
      .cast<String, int>();
  int size(String table, int minimum) =>
      scale && estimate[table]! > minimum ? estimate[table]! : minimum;
  await db.execute('''
    INSERT INTO "user"(id,display_name,public_key)
    SELECT 'U'||lpad(i::text,12,'0'),'Neighbour '||i,encode(sha256(convert_to('retirement'||i,'UTF8')),'base64')
    FROM generate_series(1,${size('user', 5)}) i''');
  final field = FieldContentFixture(db, _owner);
  final request = await field.request(
    'Saturday morning',
    title: 'Garden repair',
    discoverable: false,
  );
  final post = await field.post('A neighbourhood update');
  await db.execute("""SET tentura.owner_scopes = '["$_owner"]'""");
  for (final sql in [
    '''UPDATE beacon SET needs='pets,${_marker}need',primary_need_slug='${_marker}need',tags='garden' WHERE id IN ('$request','$post')''',
    '''INSERT INTO beacon(user_id,title,description,published_at)
       SELECT '$_owner','Repair '||i,'Tools',now() FROM generate_series(3,${size('beacon', 2)}) i''',
    '''INSERT INTO beacon_room_message(beacon_id,author_id,body)
       SELECT '$request','$_owner','Bring tools '||i FROM generate_series(2,${size('beacon_room_message', 2)}) i''',
    '''INSERT INTO vote_user(subject,object,amount) VALUES ('$_owner','$_helper',1),('$_helper','$_owner',1)''',
    '''INSERT INTO trust_evidence(id,subject_user_id,object_user_id,kind,count,source_key)
       VALUES ('garden','$_helper','$_owner',1,1,'garden')''',
    '''INSERT INTO user_trust_edge(subject,object,trust_w,target_w) VALUES ('$_helper','$_owner',0.5,0.5) ON CONFLICT DO NOTHING''',
    '''INSERT INTO beacon_forward_edge(beacon_id,sender_id,recipient_id,note)
       VALUES ('$request','$_owner','$_helper','Please help'),('$request','$_owner','$_blocked','Before block')''',
    '''INSERT INTO user_block(blocker_id,blocked_id,origin_id) VALUES ('$_owner','$_blocked','$_owner')''',
    '''INSERT INTO beacon_help_offer(beacon_id,user_id,message,help_type) VALUES ('$request','$_helper','Available','${_marker}offer')''',
    '''INSERT INTO beacon_closure(beacon_id,epoch,status,opened_at,closes_at) VALUES ('$request',1,0,now(),now()+interval '6 days')''',
    '''INSERT INTO beacon_closure_member(beacon_id,epoch,user_id,active_at_open) VALUES ('$request',1,'$_helper',true)''',
    '''INSERT INTO beacon_closure_result(beacon_id,epoch,user_id,outcome,band,helped) VALUES ('$request',1,'$_helper',1,1,1)''',
    '''INSERT INTO beacon_closure_acknowledgement(beacon_id,epoch,subject_id,evaluator_id,tag_slug)
       VALUES ('$request',1,'$_helper','$_owner','${_marker}ack')''',
    '''INSERT INTO user_contact(viewer_id,subject_id,contact_name) VALUES ('$_owner','$_helper','Garden helper')''',
    '''INSERT INTO person_note(owner_id,subject_user_id,body) VALUES ('$_owner','$_helper','Spare key')''',
    '''INSERT INTO person_tag(id,owner_id,name,glyph,color,ord) VALUES ('friends','$_owner','Friends','F',2,1)''',
    '''INSERT INTO person_tag_member(tag_id,owner_id,person_id,source) VALUES ('friends','$_owner','$_helper',0)''',
    '''INSERT INTO invite_seed_prompt_state(inviter_user_id,invitee_user_id) VALUES ('$_owner','$_helper')''',
    '''INSERT INTO phantom(id,owner_id,display_name) VALUES ('PH000000000001','$_owner','Visitor')''',
    '''INSERT INTO phantom_capability_label(owner_id,phantom_id,tag_slug) VALUES ('$_owner','PH000000000001','${_marker}label')''',
    '''INSERT INTO phantom_merge(id,phantom_id,owner_id,user_id,origin,undo)
       VALUES ('merge','PH000000000001','$_owner','$_helper',1,'{"copiedLabels":["pets"],"copiedTags":["friends"],"nested":{"ok":true}}')''',
    '''INSERT INTO person_capability_event(id,observer_user_id,subject_user_id,tag_slug,source_type,note)
       SELECT 'event'||i,'$_owner','$_helper',CASE WHEN i=1 THEN 'pets' ELSE '${_marker}label'||i END,0,'${_marker}event'
       FROM generate_series(1,${size('person_capability_event', 1)}) i''',
    '''INSERT INTO capability_evidence_edge(observer_user_id,subject_user_id,tag_slug,s_out) VALUES ('$_owner','$_helper','${_marker}edge',1) ON CONFLICT DO NOTHING''',
    '''INSERT INTO capability_evidence_generation(observer_user_id,subject_user_id,tag_slug,generation) VALUES ('$_owner','$_helper','${_marker}gen',1) ON CONFLICT DO NOTHING''',
    '''INSERT INTO capability_routing_mute(user_id,tag_slug) VALUES ('$_owner','${_marker}mute')''',
    '''INSERT INTO ego_witness_window(ego_user_id,context,witness_user_id,m,admitted,mr_epoch) VALUES ('$_owner','${_marker}witness','$_helper',1,true,1)''',
  ]) {
    await db.execute(sql);
  }
  await db.execute('RESET tentura.owner_scopes');
  final counts = await _counts(db, [..._legacy, ..._kept]);
  for (final entry in counts.entries) {
    expect(
      entry.value,
      greaterThanOrEqualTo(scale ? estimate[entry.key] ?? 1 : 1),
      reason: entry.key,
    );
  }
  expect(
    await _values(
      db,
      "SELECT id FROM beacon WHERE needs='pets,${_marker}need' AND primary_need_slug='${_marker}need'",
    ),
    unorderedEquals([request, post]),
  );
  expect(
    await _values(
      db,
      "SELECT beacon_id FROM beacon_help_offer WHERE help_type='${_marker}offer'",
    ),
    [request],
  );
  return request;
}

// Snapshot ordered multisets, not just totals. Never print private row contents.
Future<Json> _retained(Connection db, {bool before = false}) async {
  final result = <String, Object?>{'counts': await _counts(db, _kept)};
  for (final table in const [
    'beacon',
    'beacon_help_offer',
    'beacon_forward_edge',
    'beacon_room_message',
    'user_contact',
    'person_note',
    'person_tag',
    'person_tag_member',
    'user_trust_edge',
    'vote_user',
    'phantom_merge',
    'invite_seed_prompt_state',
  ]) {
    final projection = switch (table) {
      'beacon' =>
        'jsonb_build_array(id,user_id,kind,title,description,tags,status,created_at,updated_at,post_root_message_id)',
      'beacon_help_offer' =>
        'jsonb_build_array(beacon_id,user_id,message,status,created_at,updated_at)',
      'beacon_forward_edge' =>
        'jsonb_build_array(id,beacon_id,sender_id,recipient_id,note)',
      'beacon_room_message' => 'jsonb_build_array(id,beacon_id,author_id,body)',
      // m0455 adds an opaque lookup key; compare all original note columns.
      'person_note' => "to_jsonb(t) - 'search_id'",
      'phantom_merge' =>
        before
            ? "jsonb_build_array(id,undo - 'copiedLabels')"
            : 'jsonb_build_array(id,undo)',
      _ => 'to_jsonb(t)',
    };
    result[table] = await _values(
      db,
      'SELECT ($projection)::text FROM $table t ORDER BY 1',
    );
  }
  return result;
}

Future<void> _preserved(Connection db, Json expected) async {
  final actual = await _retained(db);
  expect(actual['counts'], expected['counts']);
  expect(
    (await db.execute(
      'SELECT count(*) FROM attributed_statement',
    )).single.single,
    0,
  );
  expect(
    await _values(
      db,
      "SELECT tgname FROM pg_trigger WHERE tgrelid='public.invite_seed_prompt_state'::regclass AND NOT tgisinternal AND tgenabled <> 'D'",
    ),
    contains('invite_seed_prompt_state_notify'),
  );
  expect(
    expected.keys.where((k) => !equals(expected[k]).matches(actual[k], {})),
    isEmpty,
    reason: 'Unexpected changes to retained rows or unsanitized merge undo',
  );
}

// A schema move or a prefix/suffix must not hide an obsolete object. Use
// literal substring matching, not LIKE (underscores are part of the names).
const _applicationRelations = """
  FROM pg_catalog.pg_class c
  JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname !~ '^pg_' AND n.nspname <> 'information_schema'
""";

Future<void> _noRetiredNames(Connection db) async {
  final names = [..._legacy, ..._columns.keys].map((s) => "'$s'").join(',');
  final found = await _values(db, """
    WITH relations AS (
      SELECT c.oid, n.nspname, c.relname $_applicationRelations
    ), objects AS (
      SELECT relname AS name, format('%I.%I', nspname, relname) AS path
      FROM relations
      UNION ALL
      SELECT a.attname, format('%I.%I.%I', r.nspname, r.relname, a.attname)
      FROM relations r JOIN pg_catalog.pg_attribute a ON a.attrelid=r.oid
      WHERE a.attnum>0 AND NOT a.attisdropped
    )
    SELECT DISTINCT path FROM objects, unnest(ARRAY[$names]) AS retired(token)
    WHERE strpos(lower(name), token)>0 ORDER BY path
  """);
  expect(
    found,
    isEmpty,
    reason: 'Obsolete relations or columns remain in the database',
  );
}

// Search the stored values, not the schema or the SQL definitions. Return only
// qualified names, never row content. Partition leaves are ordinary tables.
Future<List<String>> _markedRelations(Connection db) async {
  final tables = await _values(db, """
    SELECT format('%I.%I', n.nspname, c.relname) $_applicationRelations
    AND (c.relkind='r' OR (c.relkind='m' AND c.relispopulated))
  """);
  final found = <String>[];
  for (final table in tables) {
    final result = await db.execute("""
      SELECT EXISTS (SELECT FROM $table AS candidate
        WHERE strpos(to_jsonb(candidate.*)::text, '$_marker')>0)
    """);
    if (result.single.single == true) found.add(table);
  }
  return found;
}

Future<void> _absent(Connection db) async {
  expect(
    await _values(
      db,
      "SELECT name FROM unnest(ARRAY[${_legacy.map((t) => "'$t'").join(',')}]) name WHERE to_regclass('public.'||name) IS NOT NULL",
    ),
    isEmpty,
  );
}

Future<void> _noColumns(Connection db) async {
  expect(
    await _values(
      db,
      """SELECT table_name||'.'||column_name FROM information_schema.columns
      WHERE table_schema='public' AND ((table_name='beacon' AND column_name IN ('needs','primary_need_slug')) OR (table_name='beacon_help_offer' AND column_name='help_type'))""",
    ),
    isEmpty,
  );
}

void main() {
  group('Forward upgrade', () {
    late Connection db;
    setUpAll(() async {
      final old = await _open('forward', through: '0404');
      addTearDown(() => tearDownDisposablePgWriter(session: old));
      db = old.writer;
    });
    test('the first forward migration retires storage in one step', () async {
      final request = await _seed(db);
      await migrateDbSchemaThrough(db, '0439');
      await db.execute("SELECT ensure_dashboard_activation('$_owner')");
      await db.execute('''
        INSERT INTO dashboard_event_read(viewer_id, beacon_id, event_key, operation_id)
        VALUES ('$_owner', '$request', 'event', 'operation')''');
      await db.execute(
        '''
        INSERT INTO dashboard_event_snapshot_item(selection, position, beacon_id, created_at)
        SELECT reserve_dashboard_snapshot('$_owner', 600, 5), 1, '$request', now()''',
      );
      await db.execute('''
        INSERT INTO dashboard_read_operation(viewer_id, operation_id, revision)
        VALUES ('$_owner', 'operation', 1)''');
      Future<List<String>> dashboardRows() => _values(db, '''
        SELECT to_jsonb(a)::text FROM dashboard_activation a
        UNION ALL SELECT to_jsonb(r)::text FROM dashboard_event_read r
        UNION ALL SELECT to_jsonb(s)::text FROM dashboard_event_snapshot s
        UNION ALL SELECT to_jsonb(i)::text FROM dashboard_event_snapshot_item i
        UNION ALL SELECT to_jsonb(o)::text FROM dashboard_read_operation o
        ORDER BY 1''');
      final dashboard = await dashboardRows();
      expect(dashboard, hasLength(5));
      final before = await _retained(db, before: true);
      expect((await _counts(db, _legacy)).values, everyElement(greaterThan(0)));
      final next = migrationsForTesting.where(
        (m) => m.version.compareTo('0439') > 0,
      );
      expect(
        next,
        isNotEmpty,
        reason: 'Missing the forward retirement migration',
      );
      // Stop at this migration even when later releases append more versions.
      await migrateDbSchemaThrough(db, next.first.version);
      await _absent(db);
      await _noColumns(db);
      await _noDependencies(db);
      await _preserved(db, before);
      expect(await dashboardRows(), dashboard);

      // The deployed schema already has receipts, but no undo deadlines.
      expect((await _versions(db)).last, '0440');
      await migrateDbSchemaThrough(db, '0441');
      expect(
        await _values(db, '''
          SELECT operation_id FROM dashboard_read_operation
          WHERE viewer_id = '$_owner' AND revision = 1
            AND source_selection IS NULL AND undo_expires_at = '-infinity'
        '''),
        ['operation'],
      );
    });
  });
  _catalogTests();
  _artifactTests();
  _apiTests();
  _backupTests();
  group('Populated upgrade', () {
    late DisposablePgWriterSession source;
    late Connection db;
    late Json before;
    late String request;
    setUpAll(() async {
      source = await _open('upgrade', through: '0404');
      addTearDown(() => tearDownDisposablePgWriter(session: source));
      db = source.writer;
      request = await _seed(db, scale: true);
      expect(
        await _markedRelations(db),
        unorderedEquals([
          for (final table in {..._legacy, ..._columns.values}) 'public.$table',
        ]),
        reason: 'Verify the row probe detects all seeded legacy stores',
      );
      before = await _retained(db, before: true);
      final counts = await _counts(db, [..._kept, ..._legacy]);
      final timer = Stopwatch()..start();
      await migrateDbSchema(db);
      timer.stop();
      print('seeded=$counts upgrade_ms=${timer.elapsedMilliseconds}');
    });
    test('all seven populated stores disappear', () => _absent(db));
    test(
      'no renamed or relocated legacy relations or columns remain in any application schema',
      () => _noRetiredNames(db),
    );
    test('no table retains legacy values even under unrelated names', () async {
      expect(await _markedRelations(db), isEmpty);
    });
    test(
      'no dependent database objects or privileges survive the upgrade',
      () => _noDependencies(db),
    );
    test(
      'Requests, Posts and offers keep their content and timestamps without taxonomy fields',
      () async {
        final after = await _retained(db);
        for (final key in ['beacon', 'beacon_help_offer']) {
          expect(
            equals(before[key]).matches(after[key], {}),
            isTrue,
            reason: key,
          );
        }
        await _noColumns(db);
      },
    );
    test(
      'retained rows survive without new statements, notes, votes, trust or copied labels',
      () => _preserved(db, before),
    );
    test(
      'lexical backfill drains at rehearsal volume without losing retained data or keeping legacy tables',
      () async {
        final worker = FieldContentMaintenance(db);
        final timer = Stopwatch()..start();
        int batch;
        var total = 0;
        do {
          batch = await worker.batch(100);
          total += batch;
          expect(
            total,
            lessThanOrEqualTo((before['counts']! as Map)['beacon'] as int),
          );
        } while (batch != 0);
        timer.stop();
        print(
          'backfill_ms=${timer.elapsedMilliseconds} processed=$total final_batch=$batch',
        );
        expect(batch, 0);
        expect((await worker.indexed()).keys, contains(request));
        expect(await _counts(db, _kept), before['counts']);
        await _absent(db);
      },
    );
  });
}

// Reuse exactly the same JWT reads on the upgraded source and restored copy.
final class _Readers {
  _Readers(this.api, this.hasura, this.tokens);
  final McpPgFixture api;
  final IsolatedHasuraSession hasura;
  final Map<String, String> tokens;

  static Future<_Readers> start(
    DisposablePgTarget target,
    Connection db,
  ) async {
    final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(() {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning;
    });
    addTearDown(() => getIt.reset());
    await configureAgentClientTestDependencies(target.databaseEnv);
    final api = McpPgFixture(
      await OAuthAuthorizeFixture.start(target, setUpDatabase: (_) async => db),
      requestContext: const {},
    );
    final tokens = <String, String>{};
    for (final id in [_owner, _helper, _blocked, _outsider]) {
      tokens[id] = await api.humanJwt(user: id);
    }
    final hasura = await IsolatedHasuraSession.start(
      databaseEnv: target.databaseEnv,
      jwtPublicPem: Env.kJwtPublicKey.replaceAll(r'\n', '\n'),
    );
    addTearDown(hasura.stop);
    await hasura.applyRepoMetadata();
    await hasura.assertMetadataConsistent();
    return _Readers(api, hasura, tokens);
  }

  Future<Json> query(String user, String fields) async {
    final response = await http.post(
      Uri.parse('${hasura.baseUrl}/v1/graphql'),
      headers: {
        'content-type': 'application/json',
        'authorization': 'Bearer ${tokens[user]}',
      },
      body: jsonEncode({'query': '{ $fields }'}),
    );
    expect(response.statusCode, 200);
    return jsonDecode(response.body) as Json;
  }

  Future<Json> allowed(String user, String fields) async {
    final result = await query(user, fields);
    expect(result['errors'], isNull);
    return result['data']! as Json;
  }

  Future<void> checkAccess(String request) async {
    for (final id in [_owner, _helper, _blocked, _outsider]) {
      final result = await allowed(
        id,
        'beacon(where:{id:{_eq:"$request"}}) { id title }',
      );
      expect(result['beacon'], [
        if (id == _owner || id == _helper)
          {'id': request, 'title': 'Garden repair'},
      ], reason: id);
      final notes = await api.graphqlSuccess(
        tokens[id]!,
        '{ personNote(subjectUserId:"$_helper") {body} }',
        'personNote',
      );
      expect(notes, [
        if (id == _owner) {'body': 'Spare key'},
      ], reason: id);
    }
  }
}

void _apiTests() {
  group('Upgraded GraphQL and Hasura', () {
    late DisposablePgWriterSession source;
    late String request;
    late Connection db;
    late _Readers readers;
    setUpAll(() async {
      source = await _open('api', through: '0404');
      addTearDown(() => tearDownDisposablePgWriter(session: source));
      db = source.writer;
      request = await _seed(db);
      await migrateDbSchema(db);
      readers = await _Readers.start(source.target, db);
    });
    test(
      'forward recipients retain access except across a block, outsiders stay out and private notes stay owner-only without old columns',
      () async {
        await readers.checkAccess(request);
        await _noColumns(db);
      },
    );
    test(
      'consistent metadata serves permitted offers and Requests but rejects each removed field',
      () async {
        expect(
          await readers.allowed(
            _owner,
            'beacon(where:{id:{_eq:"$request"}}) {id title} beacon_help_offer(where:{beacon_id:{_eq:"$request"}}) {message}',
          ),
          {
            'beacon': [
              {'id': request, 'title': 'Garden repair'},
            ],
            'beacon_help_offer': [
              {'message': 'Available'},
            ],
          },
        );
        final refused = <String>[];
        for (final field in _columns.entries) {
          final result = await readers.query(
            _owner,
            '${field.value}(limit:1) {${field.key}}',
          );
          if (result['errors'] case final List<Object?> errors) {
            final error = errors.single! as Json;
            expect((error['extensions']! as Json)['code'], 'validation-failed');
            expect(
              error['message'],
              allOf(contains(field.key), contains('not found')),
            );
            refused.add(field.key);
          }
        }
        expect(refused, _columns.keys);
      },
    );
    test(
      'Request lifecycle, offer edits, forward provenance and account deletion operate without retired storage',
      () async {
        final api = readers.api;
        final tokens = readers.tokens;
        final owner = tokens[_owner]!;
        final helper = tokens[_helper]!;
        final created = graphqlObject(
          await api.graphqlSuccess(
            owner,
            'mutation {beaconCreate(title:"Garden work" description:"Plant trees" draft:false){id}}',
            'beaconCreate',
          ),
        );
        final id = created['id']! as String;
        expect(
          await api.graphqlSuccess(
            owner,
            'mutation {beaconUpdate(id:"$id" title:"New plan" description:"Plant trees" context:"" tags:"" isDiscoverable:true){id}}',
            'beaconUpdate',
          ),
          {'id': id},
        );
        expect(await _values(db, "SELECT title FROM beacon WHERE id='$id'"), [
          'New plan',
        ]);
        expect(
          await api.graphqlSuccess(
            owner,
            'mutation {beaconForward(id:"$id" recipientIds:["$_helper"] note:"Bring a ladder"){deliveredRecipientIds}}',
            'beaconForward',
          ),
          {
            'deliveredRecipientIds': [_helper],
          },
        );
        // Group delivered forwards in Activity, as in the other provenance tests.
        await db.execute(
          "UPDATE inbox_item SET status=1 WHERE user_id='$_helper' AND beacon_id='$id'",
        );
        final feed = graphqlObject(
          await api.graphqlSuccess(
            helper,
            '{ attentionFeed(view:"all",surface:"activity") { page {items {beaconId provenanceJson} } } }',
            'attentionFeed',
          ),
        );
        final provenance = jsonRows((feed['page']! as Json)['items'])
            .where((r) => r['beaconId'] == id && r['provenanceJson'] != null)
            .map((r) => jsonDecode(r['provenanceJson']! as String) as Json)
            .firstWhere((p) => p.containsKey('senders'));
        expect(jsonRows(provenance['senders']).single['id'], _owner);
        final latest = provenance['latestNoteForward']! as Json;
        expect(latest['senderId'], _owner);
        expect(latest['notePreview'], 'Bring a ladder');
        for (final message in ['Happy to help', 'After lunch']) {
          await api.expectMutationSuccess(
            helper,
            'mutation {beaconOfferHelp(id:"$id" message:"$message")}',
            'beaconOfferHelp',
          );
          final offer = graphqlObject(
            await api.graphqlSuccess(
              helper,
              '{ myHelpOffer(id:"$id"){message editedAt} }',
              'myHelpOffer',
            ),
          );
          expect(offer['message'], message);
          if (message == 'After lunch') expect(offer['editedAt'], isNotEmpty);
        }
        await api.expectMutationSuccess(
          owner,
          'mutation {beaconDeleteById(id:"$id")}',
          'beaconDeleteById',
        );
        expect(
          await _values(
            db,
            "SELECT id FROM beacon WHERE id='$id' AND status<>${BeaconStatus.deleted.smallintValue}",
          ),
          isEmpty,
        );
        const departing = 'U000000000005';
        await api.expectMutationSuccess(
          await api.humanJwt(user: departing),
          'mutation {userDelete}',
          'userDelete',
        );
        expect(
          await _values(db, '''SELECT id FROM "user" WHERE id='$departing' '''),
          isEmpty,
        );
        await _noColumns(db);
        await _absent(db);
      },
    );
  });
}

// Names, definitions and grants, never database-local OIDs. Physical attnum
// gaps from dropped columns don't affect the public column order.
Future<List<String>> _catalog(Connection db) => _values(db, r'''
WITH relations AS (
  SELECT * FROM pg_class WHERE relnamespace='public'::regnamespace
), routines AS (
  SELECT * FROM pg_proc WHERE pronamespace='public'::regnamespace
), objects AS (
  SELECT 'relation' AS kind, relname::text AS name, concat_ws('|',relkind,relrowsecurity,relacl) AS def
  FROM relations WHERE relkind IN ('r','p','v','m','S','f')
  UNION ALL SELECT 'column', c.relname||'.'||a.attname,
    concat_ws('|',row_number() OVER (PARTITION BY c.oid ORDER BY a.attnum),
      format_type(a.atttypid,a.atttypmod),a.attnotnull,a.attidentity,a.attgenerated,
      pg_get_expr(d.adbin,d.adrelid),a.attacl)
  FROM relations c JOIN pg_attribute a ON a.attrelid=c.oid
    LEFT JOIN pg_attrdef d ON d.adrelid=c.oid AND d.adnum=a.attnum
  WHERE c.relkind IN ('r','p','v','m','f') AND a.attnum>0 AND NOT a.attisdropped
  UNION ALL SELECT 'index',relname,pg_get_indexdef(oid) FROM relations WHERE relkind IN ('i','I')
  UNION ALL SELECT 'constraint',conrelid::regclass||'.'||conname,pg_get_constraintdef(oid)
    FROM pg_constraint WHERE connamespace='public'::regnamespace
  UNION ALL SELECT 'trigger',tgname,concat_ws('|',pg_get_triggerdef(oid),tgenabled)
    FROM pg_trigger WHERE tgrelid IN (SELECT oid FROM relations) AND NOT tgisinternal
  UNION ALL SELECT 'routine',oid::regprocedure::text,
    concat_ws('|',proacl,CASE WHEN prokind='a' THEN prosrc ELSE pg_get_functiondef(oid) END)
    FROM routines
  UNION ALL SELECT 'view',relname,pg_get_viewdef(oid) FROM relations WHERE relkind IN ('v','m')
  UNION ALL SELECT 'grant',table_name||'.'||column_name,concat_ws('|',grantor,grantee,privilege_type,is_grantable)
    FROM information_schema.column_privileges WHERE table_schema='public'
)
SELECT concat_ws(':',kind,name,def) FROM objects ORDER BY 1
''');

final _retiredReferences = RegExp(
  r'\b(?:' +
      [
        ..._legacy,
        'primary_need_slug',
        'help_type',
        'cap_cell_lock',
        'cap_cell_rebuild',
      ].join('|') +
      r'|beacon"?\s*\.\s*"?needs)\b',
  caseSensitive: false,
);

Future<void> _noDependencies(Connection db) async {
  final objects = await _catalog(db);
  final bodies = await _values(
    db,
    "SELECT 'function:'||proname||':'||prosrc FROM pg_proc WHERE pronamespace='public'::regnamespace",
  );
  final matches = <String>{};
  for (final entry in [...objects, ...bodies]) {
    final [kind, name, ...] = entry.split(':');
    // _noRetiredNames checks relations and columns across all application schemas.
    if (kind == 'column' || kind == 'relation') continue;
    if (_retiredReferences.hasMatch(entry) ||
        RegExp(r'\.\s*"?needs\b', caseSensitive: false).hasMatch(entry) ||
        (kind != 'routine' &&
            kind != 'function' &&
            RegExp(r'\bneeds\b').hasMatch(entry))) {
      matches.add('$kind:$name');
    }
  }
  expect(matches, isEmpty, reason: 'Obsolete database dependencies');
}

void _catalogTests() {
  group('Fresh installation', () {
    final versions = migrationsForTesting.map((m) => m.version).toList();
    late List<String> expected;
    late DisposablePgWriterSession fresh;
    setUpAll(() async {
      final old = await _open('compare', through: '0404');
      try {
        await _seed(old.writer);
        await migrateDbSchema(old.writer);
        expected = await _catalog(old.writer);
      } finally {
        await tearDownDisposablePgWriter(session: old);
      }
      // Explicit upper bound forces replay rather than a template clone.
      fresh = await _open('fresh', through: versions.last);
      addTearDown(() => tearDownDisposablePgWriter(session: fresh));
    });
    test(
      'baseline installation records every migration and converges on the upgraded schema without obsolete objects',
      () async {
        expect(await _versions(fresh.writer), versions);
        final actual = await _catalog(fresh.writer);
        expect(actual.length, expected.length);
        for (var i = 0; i < actual.length; i++) {
          expect(actual[i], expected[i]);
        }
        await _noRetiredNames(fresh.writer);
        await _noDependencies(fresh.writer);
        await _absent(fresh.writer);
        await _noColumns(fresh.writer);
      },
    );
  });
  group('Template installation', () {
    late DisposablePgWriterSession clone;
    setUpAll(() async {
      clone = await _open('clone');
      addTearDown(() => tearDownDisposablePgWriter(session: clone));
    });
    test('a disposable template clone has no retired tables', () async {
      await _absent(clone.writer);
    });
  });
}

void _artifactTests() {
  test(
    'Hasura metadata and the client schema no longer advertise removed fields',
    () {
      final metadata = artifact('hasura/metadata.json').readAsStringSync();
      final schema = artifact(
        'packages/client/lib/data/gql/schema.graphql',
      ).readAsStringSync();
      // Include the table's generated filter/order/select types, but not
      // unrelated types that may legitimately use the same field names.
      final definitions = RegExp(
        r'^(?:type|input|enum) (beacon(?:_help_offer)?)'
        r'(?:_(?:bool_exp|(?:max_|min_)?order_by|max_fields|min_fields|select_column|stream_cursor_value_input))?'
        r'\s*\{([\s\S]*?)^\}',
        multiLine: true,
      ).allMatches(schema);
      final stale = <String>[];
      for (final MapEntry(key: column, value: table) in _columns.entries) {
        if (metadata.contains('"$column"')) stale.add('metadata:$column');
        final field = RegExp('^\\s*$column\\s*(:|\\(|\$)', multiLine: true);
        if (definitions.any((d) => d[1] == table && field.hasMatch(d[2]!))) {
          stale.add('schema:$table.$column');
        }
      }
      expect(stale, isEmpty);
    },
  );
  test(
    'Drift bindings, trigger SQL and seed scripts no longer reference retired storage',
    () {
      final drift = TenturaDb.forTest(
        database: PgDatabase.opened(
          Pool<dynamic>.withEndpoints([
            Endpoint(host: 'localhost', database: 'unused'),
          ]),
        ),
      );
      addTearDown(drift.close);
      final tables = {
        for (final t in drift.allTables)
          t.actualTableName: t.$columns.map((c) => c.name).toSet(),
      };
      expect(
        tables.keys,
        containsAll([
          'beacon',
          'beacon_help_offer',
          'invite_seed_prompt_state',
        ]),
      );
      final stale = <String>[
        for (final table in _legacy)
          if (tables.containsKey(table)) 'Drift:$table',
        for (final field in _columns.entries)
          if (tables[field.value]!.contains(field.key)) 'Drift:${field.key}',
      ];
      final scripts = Directory('${repo.path}/scripts')
          .listSync(recursive: true, followLinks: false)
          .whereType<File>()
          .where(
            (f) => RegExp(
              r'/seed[^/]*(/.*)?\.(sql|dart|sh|py|js)$',
            ).hasMatch(f.path),
          );
      for (final file in [artifact('sql/triggers.sql'), ...scripts]) {
        final source = file.readAsStringSync();
        final sqlFile = file.path.endsWith('.sql');
        final text = sqlFile ? source.replaceAll(RegExp(r'--.*'), '') : source;
        // In non-SQL seeds, distinguish a SQL field from free-text JSON,
        // descriptions and comments containing the ordinary word "needs".
        final sqlNeeds = sqlFile
            ? RegExp(r'\bneeds\b', caseSensitive: false)
            : RegExp(
                r'\b(?:select\b[^;]*?\bneeds\b[^;]*?\bfrom\s+(?:public\.)?beacon\b|'
                r'(?:insert\s+into|update)\s+(?:public\.)?beacon\b[^;]*?\bneeds\b)',
                caseSensitive: false,
              );
        if (_retiredReferences.hasMatch(text) ||
            RegExp(r'\b(primaryNeedSlug|helpType)\b').hasMatch(text) ||
            sqlNeeds.hasMatch(text)) {
          stale.add(file.uri.pathSegments.last);
        }
      }
      expect(stale, isEmpty);
    },
  );
}

// Test binding for the restricted backup command. Both operations take the
// database name, then the absolute archive path; no credentials on argv.
Future<int> _archive(
  String action,
  Env env,
  File file, {
  int? refusalPort,
}) async {
  const command = 'scripts/statement_search/disposable_backup.sh';
  expect(
    File('${repo.path}/$command').existsSync(),
    isTrue,
    reason: 'No disposable-only backup and restore command is available',
  );
  final name = refusalPort == null ? env.pgDatabase : 'not_a_test_target';
  final result = await Process.run(
    'bash',
    [command, action, name, file.path],
    workingDirectory: repo.path,
    includeParentEnvironment: false,
    environment: {
      'PATH': Platform.environment['PATH']!,
      if (refusalPort != null) ...{
        'PGHOST': '127.0.0.1',
        'PGPORT': '$refusalPort',
      },
      'POSTGRES_HOST': refusalPort == null ? env.pgHost : '127.0.0.1',
      'POSTGRES_PORT': '${refusalPort ?? env.pgPort}',
      'POSTGRES_USERNAME': env.pgUsername,
      'POSTGRES_PASSWORD': refusalPort == null ? env.pgPassword : 'unused',
      'POSTGRES_DBNAME': name,
    },
    stdoutEncoding: null,
    stderrEncoding: null,
  );
  return result.exitCode;
}

Future<void> _refusesNonTestNames(Env env, File valid) async {
  // Never send an invalid name to Postgres. A real archive prevents a failed
  // file-open from masquerading as restore target validation.
  final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  var connections = 0;
  listener.listen((socket) {
    connections++;
    socket.destroy();
  });
  try {
    final refused = File('${valid.path}.refused');
    final original = await valid.readAsBytes();
    expect(
      await _archive('backup', env, refused, refusalPort: listener.port),
      isNot(0),
    );
    expect(refused.existsSync(), isFalse);
    expect(
      await _archive('restore', env, valid, refusalPort: listener.port),
      isNot(0),
    );
    expect(
      equals(original).matches(await valid.readAsBytes(), {}),
      isTrue,
      reason: 'Refused restore changed its input',
    );
    expect(
      connections,
      0,
      reason: 'Refuse non-disposable targets before any database connection',
    );
  } finally {
    await listener.close();
  }
}

void _backupTests() {
  group('Isolated restore', () {
    late DisposablePgWriterSession source;
    final copy = _target('restore');
    setUpAll(() async {
      source = await _open('archive', through: '0404');
      addTearDown(() => tearDownDisposablePgWriter(session: source));
      // The source holds the serial MR lock. Create a second *empty* database
      // under the lifecycle lock, without cloning head or reacquiring MR.
      expect(copy.databaseName, isNot(source.target.databaseName));
      await withDisposablePgLifecycleLock(copy.adminEnv, () async {
        final admin = await Connection.open(
          copy.adminEnv.pgEndpoint,
          settings: copy.adminEnv.pgEndpointSettings,
        );
        try {
          await admin.execute('CREATE DATABASE "${copy.databaseName}"');
          addTearDown(copy.drop);
        } finally {
          await admin.close();
        }
      });
    });
    test(
      'owner-only backup refuses non-test targets and restores a populated database that upgrades with identical data and ACLs',
      () async {
        final request = await _seed(source.writer);
        final before = await _retained(source.writer, before: true);
        final versions = await _versions(source.writer);
        final counts = await _counts(source.writer, [..._kept, ..._legacy]);
        final dir = await Directory.systemTemp.createTemp('tentura_rehearsal_');
        addTearDown(() => dir.delete(recursive: true));
        final archive = File('${dir.path}/legacy.dump');
        final env = source.target.databaseEnv;
        expect(await _archive('backup', env, archive), 0);
        expect(archive.lengthSync(), greaterThan(0));
        expect(
          archive.statSync().mode & 0xFFF,
          0x180,
          reason: 'Expected archive mode 0600',
        );
        await _refusesNonTestNames(env, archive);

        expect(await _archive('restore', copy.databaseEnv, archive), 0);
        final db = await Connection.open(
          copy.databaseEnv.pgEndpoint,
          settings: copy.databaseEnv.pgEndpointSettings,
        );
        addTearDown(db.close);
        expect(await _values(db, 'SELECT current_database()'), [
          copy.databaseName,
        ]);
        expect(await _versions(db), versions);
        expect(await _counts(db, counts.keys), counts);
        for (final table in const [
          'beacon',
          'beacon_help_offer',
          'phantom_merge',
        ]) {
          final sql = 'SELECT to_jsonb(t)::text FROM $table t ORDER BY 1';
          expect(
            equals(
              await _values(source.writer, sql),
            ).matches(await _values(db, sql), {}),
            isTrue,
            reason: 'Lost pre-upgrade data in $table',
          );
        }
        expect(
          await _values(
            db,
            "SELECT id FROM phantom_merge WHERE undo ? 'copiedLabels'",
          ),
          ['merge'],
        );
        // Match the writer session setting installed by setUpDisposablePgWriter.
        await db.execute('SET check_function_bodies = false');
        await migrateDbSchema(db);
        expect(await _versions(db), migrationsForTesting.map((m) => m.version));
        await _absent(db);
        await _noColumns(db);
        await _noRetiredNames(db);
        expect(await _markedRelations(db), isEmpty);
        await _preserved(db, before);
        final readers = await _Readers.start(copy, db);
        await readers.checkAccess(request);
        expect(await _versions(source.writer), versions);
        expect(await _counts(source.writer, counts.keys), counts);
      },
    );
  });
}
