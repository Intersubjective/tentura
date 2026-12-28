@Tags(['pg', 'repo-files'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:crypto/crypto.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart'
    show EdDSAPrivateKey, EdDSAPublicKey, JWT, JWTAlgorithm;
import 'package:pub_semver/pub_semver.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_plus/shelf_plus.dart' show Request;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/env.dart';

import '../../tool/mcp_conformance/probe.dart'
    show currentRevision, legacyRevision, requireResult;
import '../agent/mcp/mcp_field_tags_fixture.dart';
import '../agent/mcp/mcp_knowledge_pg_fixture.dart' show startKnowledgeHasura;
import '../support/isolated_hasura_session.dart';
import 'statement_contract_fixture.dart';

const _frameTimeout = Duration(seconds: 5);

Future<void> main() async {
  final noHasura = await IsolatedHasuraSession.evidenceSkipReason(
    'startup replay of UserFetchById and ContextFetch',
  );
  await fieldTests('statement_contract', LifecycleActors(), (owner) {
    // Only credit operations after their real response and shape assertions.
    // Deleting, commenting out or skipping a test leaves its citations unmet.
    final completed = <String, String>{};
    void replay(
      String description,
      Future<void> Function(void Function(String) checked) exercise, {
      Timeout? timeout,
      String? skip,
    }) {
      test(
        description,
        () async {
          final verified = <String>{};
          await exercise(verified.add);
          expect(verified, isNotEmpty, reason: description);
          for (final name in verified) {
            expect(
              completed,
              isNot(contains(name)),
              reason: 'duplicate replay: $name',
            );
            completed[name] = description;
          }
        },
        timeout: timeout,
        skip: skip,
      );
    }

    tearDownAll(() {
      // Only the replay skipped for want of Hasura is excused, never another.
      final excused = {
        if (noHasura != null)
          for (final MapEntry(:key, :value) in liveReplays.entries)
            if (value == profileReplay) key,
      };
      expect(
        completed.keys,
        containsAll(liveReplays.keys.toSet().difference(excused)),
        reason: 'Missing successful transport replays',
      );
      final entries = rows(
        contract('operations'),
        'fixtures',
      ).where((entry) => !excused.contains(entry['name'])).toList();
      expect(completed.keys, unorderedEquals(entries.map((r) => r['name'])));
      for (final entry in entries) {
        expect(
          completed[entry['name']],
          entry['replayName'],
          reason: '${entry['name']} not replayed',
        );
      }
    });
    replay(
      discoveryReplay,
      (checked) async {
        final viewer = owner();
        final listings = {
          for (final revision in [legacyRevision, currentRevision])
            revision: requireResult(
              await listMcpTools(
                viewer.mcp.probe,
                viewer.token,
                revision: revision,
              ),
            ),
        };
        final fixture = liveOperation('tools/list');
        final request = fixture['request']! as Json;
        expect(request['method'], 'tools/list');
        final revisions = (request['revisions']! as List<Object?>)
            .cast<String>();
        expect(revisions, unorderedEquals([legacyRevision, currentRevision]));
        final shape = fixture['responseShape']! as Json;
        expect(shape.keys, unorderedEquals(revisions));
        final planned = plannedOperationNames();
        // A preserve row with an owner is an explicit exemption from
        // removal. Never infer exemptions from a tool's spelling or schema.
        final recorded = rows(
          contract('inventory'),
          'rows',
        ).where((r) => r['category'] == 'mcpTools' && r['hits'] != 0);
        final owners = RegExp(r'^### ([A-Z]\d\d) ·', multiLine: true)
            .allMatches(
              artifact('docs/plans/capability-alloy.md').readAsStringSync(),
            )
            .map((m) => m[1]!)
            .toSet();
        final accounted = <Object?>{};
        for (final row in recorded) {
          expect(row['owner'], isIn(owners), reason: '${row['symbol']}');
          expect(row['decision'], isIn(['remove', 'preserve']));
          accounted.add(row['tool'] ?? row['symbol']);
        }
        for (final revision in revisions) {
          final result = listings[revision]!;
          final tools = jsonRows(result['tools']);
          expect(
            tools.map((tool) => tool['name']),
            containsAll([
              'tentura_capability_set_viewer_visible',
              'tentura_person_private_labels_set',
              'tentura_person_private_labels',
              'tentura_person_tag_evidence',
              'tentura_seed_routing_attestation',
            ]),
          );
          final listing = <String, String>{};
          for (final tool in tools) {
            final name = tool['name']! as String;
            expect(
              planned,
              isNot(contains(name)),
              reason: '$revision $name is advertised',
            );
            expect(listing, isNot(contains(name)), reason: 'duplicate $name');
            listing[name] = _descriptorDigest(tool);
            expect(tool['scopes'], isA<List<Object?>>());
            expect(tool['inputSchema'], isA<Json>());
            expect(tool['outputSchema'], isA<Json>());
            expect(
              accounted,
              contains(name),
              reason: 'Unowned $revision tool: $name',
            );
          }
          // Exact name set and complete descriptors, not just required keys.
          expect(
            {...result, 'tools': listing},
            shape[revision],
            reason: revision,
          );
        }
        checked('tools/list');
        planned.forEach(checked);
      },
    );

    replay(
      fieldReplay,
      (checked) async {
        final viewer = owner();
        final fixture = liveOperation('FieldSearch');
        final request = fixture['request']! as Json;
        final variables = request['variables']! as Json;
        final term = variables['query']! as String;
        expect(term.trim(), isNotEmpty);
        final peer = await viewer.mutual('$term helper');
        final card = await viewer.people.createRequest(
          viewer.id,
          '$term request',
        );
        final hidden = await viewer.people.createUser('$term outsider');
        await viewer.people.createRequest(hidden, '$term invisible');
        const post = 'Bsearchpost01';
        final db = viewer.mcp.oauth;
        await db.query(
          '''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, is_discoverable, published_at, expires_at)
VALUES (@post, @author, '', '', 0, 1, false, now(), now() + interval '1 day')
''',
          {'post': post, 'author': viewer.id},
        );
        await db.query(
          '''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES (@root, @post, @author, @body)
''',
          {
            'root': 'M$post',
            'post': post,
            'author': viewer.id,
            'body': '$term post',
          },
        );
        await db.query(
          'UPDATE public.beacon SET post_root_message_id = @root WHERE id = @post',
          {'root': 'M$post', 'post': post},
        );
        final response = await _graphql(viewer, request, bearer: viewer.jwt);
        final data = response['fieldSearch']! as Json;
        expect(ids(data['people']), [peer]);
        expect(ids(data['requests']), [card]);
        expect(ids(data['posts']), [post]);
        final shape = fixture['responseShape']! as Json;
        const groups = ['people', 'requests', 'posts'];
        expect(
          shape.keys,
          unorderedEquals([
            ...groups,
            'availability',
            'emptyReason',
            'nextCursor',
          ]),
        );
        expect(data.keys, unorderedEquals(shape.keys));
        expect(
          data['availability'],
          isIn(['disabled', 'unavailable', 'degraded', 'ready']),
        );
        expect(data['emptyReason'], isNull, reason: 'There are hits');
        expect(data['nextCursor'], isNull, reason: 'One page holds them all');
        for (final group in groups) {
          final fields = shape[group]! as List<Object?>;
          expect(fields, contains('id'));
          for (final row in jsonRows(data[group])) {
            expect(row.keys, unorderedEquals(fields), reason: group);
          }
        }
        checked('FieldSearch');
      },
    );

    replay(
      signInReplay,
      (checked) async {
        final viewer = owner();
        final fixture = liveOperation('SignIn');
        // Same self-consistent disposable device pair as auth_case_test.dart.
        final public = EdDSAPublicKey.fromPEM(
          Env.kJwtPublicKey.replaceAll(r'\n', '\n'),
        );
        final private = EdDSAPrivateKey.fromPEM(
          Env.kJwtPrivateKey.replaceAll(r'\n', '\n'),
        );
        final identifier = base64UrlEncode(public.bytes);
        await viewer.mcp.oauth.query(
          'INSERT INTO public.account_credential (id, account_id, type, identifier) '
          "VALUES ('Csearchseed01', @owner, 'ed25519_device', @identifier)",
          {'owner': viewer.id, 'identifier': identifier},
        );
        final token = JWT({'pk': identifier}).sign(
          private,
          algorithm: JWTAlgorithm.EdDSA,
          expiresIn: const Duration(minutes: 5),
        );
        final result = await _graphql(viewer, {
          ...fixture['request']! as Json,
          'variables': {'authRequestToken': token},
        });
        final credentials = result['signIn']! as Json;
        final shape = fixture['responseShape']! as Json;
        expect(
          credentials.keys,
          unorderedEquals(shape['signIn']! as List<Object?>),
        );
        expect(credentials['subject'], viewer.id);
        expect(credentials['expires_in'], greaterThan(0));
        expect((credentials['access_token']! as String).isNotEmpty, isTrue);
        checked('SignIn');
      },
    );

    replay(
      profileReplay,
      (checked) async {
        final viewer = owner();
        final fixtures = [
          liveOperation('UserFetchById'),
          liveOperation('ContextFetch'),
        ];
        // UserModel selects scores even for a brand new user. As in the
        // FriendsFetch transport suite, the disposable DB has no MR extension;
        // supply an empty external feed, not a replacement for user_get_scores.
        await viewer.mcp.oauth.query('''
CREATE FUNCTION public.mr_mutual_scores(text, text)
RETURNS TABLE (src text, dst text, score_cluster_of_src double precision,
               score_cluster_of_dst double precision)
LANGUAGE sql STABLE AS
  'SELECT NULL::text, NULL::text, 0::double precision, 0::double precision WHERE false'
''');
        final graph = await startKnowledgeHasura(viewer.mcp);
        await graph(
          viewer,
          'mutation { insert_user_context_one(object: {context_name:"garden"}) {context_name} }',
        );
        for (final fixture in fixtures) {
          final name = fixture['name']! as String;
          final request = fixture['request']! as Json;
          final result = await graph(
            viewer,
            request['query']! as String,
            variables: {
              ...?request['variables'] as Json?,
              if (name == 'UserFetchById') 'id': viewer.id,
            },
          );
          final shape = fixture['responseShape']! as Json;
          expect(result.keys, unorderedEquals(shape.keys));
          if (name == 'UserFetchById') {
            final profile = result['user_by_pk']! as Json;
            expect(profile['id'], viewer.id);
            expect(
              profile.keys,
              unorderedEquals(shape['user_by_pk']! as List<Object?>),
            );
          } else {
            final contexts = jsonRows(result['user_context']);
            expect(
              contexts.map((row) => row['context_name']),
              contains('garden'),
            );
            expect(
              contexts.first.keys,
              unorderedEquals(shape['user_context']! as List<Object?>),
            );
          }
          checked(name);
        }
      },
      skip: noHasura,
      timeout: const Timeout(Duration(minutes: 2)),
    );

    replay(
      socketReplay,
      (checked) async {
        final viewer = owner();
        final fixture = liveOperation('WebSocketSignIn');
        const template = {
          'type': 'auth',
          'intent': 'sign_in',
          'token': '{token}',
          'client_version': '{client_version}',
        };
        final auth = fixture['request']! as Json;
        expect(auth, template);
        final floor = getIt<Env>().minClientVersion;
        final server = await shelf_io.serve(
          viewer.mcp.oauth.api,
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => server.close(force: true));
        final minimum = Version.parse(floor);
        final newer = minimum.nextPatch;
        expect(newer > minimum, isTrue);
        expect(Version.parse('0.0.1') < minimum, isTrue);
        for (final (version, allowed) in [
          (floor, true),
          (newer.toString(), true),
          ('0.0.1', false),
        ]) {
          final socket = await WebSocket.connect(
            'ws://127.0.0.1:${server.port}$kPathWebSocketEndpoint',
          ).timeout(_frameTimeout);
          addTearDown(socket.close);
          final frames = StreamIterator(
            socket.map((frame) => jsonDecode(frame as String) as Json),
          );
          addTearDown(frames.cancel);
          socket.add(
            jsonEncode({
              ...auth,
              'token': viewer.jwt,
              'client_version': version,
            }),
          );
          expect(await frames.moveNext().timeout(_frameTimeout), isTrue);
          expect(frames.current, {
            'type': 'auth',
            'intent': 'sign_in',
            'result': allowed ? 'success' : 'upgrade_required',
          });
          if (allowed) socket.add(jsonEncode({'type': 'ping'}));
          expect(await frames.moveNext().timeout(_frameTimeout), isTrue);
          expect(frames.current, {'type': 'pong', 'min_client_version': floor});
          if (allowed) {
            expect(socket.closeCode, isNull);
          } else {
            expect(await frames.moveNext().timeout(_frameTimeout), isFalse);
            expect(socket.closeCode, 4406);
          }
        }
        final shape = fixture['responseShape']! as Json;
        expect(shape['accepted'], 'success');
        expect(shape['rejected'], 'upgrade_required');
        expect(shape['closeCode'], 4406);
        checked('WebSocketSignIn');
      },
    );

    replay(
      statementReplay,
      (checked) async {
        final viewer = owner();
        final fixture = liveOperation('statementSubmit');
        final request = fixture['request']! as Json;
        expect(request['query'], isA<String>(), reason: 'No recorded document');
        final variables = request['variables']! as Json;
        expect(
          variables.keys,
          unorderedEquals(['subjectId', 'submissionKey', 'text']),
        );
        // The recorded account exists only in the fixture.
        final subject = await viewer.people.createUser('Archive helper');
        final result = await _graphql(viewer, {
          ...request,
          'variables': {...variables, 'subjectId': subject},
        }, bearer: viewer.jwt);
        final receipt = result['statementSubmit']! as Json;
        final shape = fixture['responseShape']! as Json;
        expect(receipt.keys, unorderedEquals(shape.keys));
        expect(receipt['receipt'], 'submitted');
        expect(receipt['receipt'], shape['receipt']);
        final saved = await viewer.mcp.oauth.query(
          '''
SELECT s.author_id, s.subject_id, r.submission_key, r.body
FROM public.attributed_statement s
JOIN public.statement_revision r ON r.id = s.current_revision_id
WHERE s.id = @statement
''',
          {'statement': receipt['statementId']},
        );
        expect(saved.map((row) => row.toList()), [
          [viewer.id, subject, variables['submissionKey'], variables['text']],
        ]);
        checked('statementSubmit');
      },
    );

    test(
      'a submission gives the recorded receipt, retry, cooldown and expiry whatever the subject sees or decides',
      () async {
        final viewer = owner();
        final recorded =
            (contract('contracts')['submission']! as Json)['cases']! as Json;
        final prepare = <String, Future<String> Function()>{
          'visible': () => viewer.mutual('visible'),
          'invisible': () => viewer.people.createUser('invisible'),
          'blocked': () async {
            final peer = await viewer.mutual('blocked');
            await viewer.blockedBy(peer);
            return peer;
          },
          'silentlyDeclined': () => viewer.mutual('silentlyDeclined'),
          'undecided': () => viewer.mutual('undecided'),
        };
        expect(recorded.keys, unorderedEquals(prepare.keys));
        // The server's limits and tokens follow this clock.
        var elapsed = Duration.zero;
        Future<T> later<T>(Future<T> Function() body) =>
            withClock(Clock(() => DateTime.now().add(elapsed)), body);
        Future<String> signIn(String person) async {
          final browser = await viewer.mcp.oauth.session(user: person);
          final response = await viewer.mcp.oauth.api(
            Request(
              'POST',
              Uri.parse('http://127.0.0.1:2080/api/v2/session/access-token'),
              headers: {'cookie': browser.cookie},
            ),
          );
          final body = await response.readAsString();
          expect(response.statusCode, 200, reason: body);
          return (jsonDecode(body) as Json)['access_token']! as String;
        }

        Future<Json> post(String subject, String key) => later(
          () async => _response(viewer, {
            'query': r'''
mutation($subjectId: String!, $submissionKey: String!, $text: String!) {
  statementSubmit(subjectId: $subjectId, submissionKey: $submissionKey, text: $text) {
    statementId revisionId receipt submittedAt expiresAt
  }
}''',
            'variables': {
              'subjectId': subject,
              'submissionKey': key,
              'text': 'Restored the archive.',
            },
          }, bearer: await signIn(viewer.id)),
        );
        Future<Json> decline(String subject, String revision) => later(
          () async => _graphql(viewer, {
            'query': r'''
mutation($revisionId: String!, $decision: String!) {
  statementDecide(revisionId: $revisionId, decision: $decision)
}''',
            'variables': {'revisionId': revision, 'decision': 'declined'},
          }, bearer: await signIn(subject)),
        );
        Json receiptOf(Json body, String name) {
          expect(body['errors'], isNull, reason: name);
          return (body['data']! as Json)['statementSubmit']! as Json;
        }

        for (final MapEntry(key: name, value: start) in prepare.entries) {
          // Sessions do not outlive the cooldowns of all five subjects.
          elapsed = Duration.zero;
          final example = recorded[name]! as Json;
          final subject = await start();
          final first = receiptOf(await post(subject, name), name);
          if (name == 'silentlyDeclined') {
            expect(await decline(subject, first['revisionId']! as String), {
              'statementDecide': true,
            });
          }
          final retry = receiptOf(await post(subject, name), name);
          expect(retry, first, reason: name);
          final submitted = DateTime.parse(first['submittedAt']! as String);
          final expires = DateTime.parse(first['expiresAt']! as String);
          // A minute short of the recorded cooldown, then a minute past it.
          final cooldown = Duration(days: example['cooldownDays']! as int);
          elapsed += cooldown - const Duration(minutes: 1);
          final early = await post(subject, '$name again');
          final error = (early['errors']! as List<Object?>).single! as Json;
          expect(
            (error['extensions']! as Json)['code'],
            '1005',
            reason: '$name: $early',
          );
          elapsed += const Duration(minutes: 2);
          final next = receiptOf(await post(subject, '$name again'), name);
          expect(next['revisionId'], isNot(first['revisionId']));
          expect(
            {
              'receipt': first['receipt'],
              'retry': retry['receipt'],
              'cooldownDays': cooldown.inDays,
              'expiryDays': expires.difference(submitted).inDays,
            },
            example,
            reason: name,
          );
        }
      },
    );
  });
}

// Freeze each tool separately so a schema or scope change identifies its
// owner without copying both full tools/list payloads into a minimal example.
String _descriptorDigest(Json tool) {
  Object? sorted(Object? value) => switch (value) {
    final Json map => {
      for (final key in map.keys.toList()..sort()) key: sorted(map[key]),
    },
    final List<Object?> items => items.map(sorted).toList(),
    _ => value,
  };
  return sha256.convert(utf8.encode(jsonEncode(sorted(tool)))).toString();
}

Future<Json> _graphql(
  KnowledgeViewer viewer,
  Json request, {
  String? bearer,
}) async {
  final body = await _response(viewer, request, bearer: bearer);
  expect(body['errors'], isNull);
  return body['data']! as Json;
}

Future<Json> _response(
  KnowledgeViewer viewer,
  Json request, {
  String? bearer,
}) async {
  final response = await viewer.mcp.oauth.api(
    Request(
      'POST',
      viewer.mcp.probe.baseUrl.resolve('/api/v2/graphql'),
      headers: {
        if (bearer != null) 'authorization': 'Bearer $bearer',
        'content-type': 'application/json',
      },
      body: jsonEncode(request),
    ),
  );
  expect(response.statusCode, 200);
  return jsonDecode(await response.readAsString()) as Json;
}
