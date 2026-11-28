@Tags(['pg'])
library;

import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request;
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/env.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/pg_test_public_keys.dart';
import '../../../support/session_database_di_harness.dart';

const _author = 'U71e000000001';
const _peer = 'U71e000000002';
const _outsider = 'U71e000000003';
const _ownEntry = 'PH71e000000001';
const _otherOwnEntry = 'PH71e000000002';
const _peerEntry = 'PH71e000000003';
const _outsiderEntry = 'PH71e000000004';
const _knowEachOther = 'know_each_other';
const _fromVouchesTo = 'from_vouches_to';
const _toVouchesFrom = 'to_vouches_from';
const _origin = 'http://127.0.0.1:2080';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_SUGGESTED_TIES_TEST_DB',
    defaultNamePrefix: 'tentura_test_suggested_ties',
  );
  final skip = await pgSkipReason(target);

  group('Private suggested ties through V2 GraphQL', () {
    late _TieFixtures fixtures;
    late _TieApi api;

    setUpAll(() async {
      final previousWarning =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      });
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });
      fixtures = _TieFixtures(session.writer);
      final pg = target.databaseEnv;
      await configureSessionDatabaseTestGraph(
        Env(
          environment: Environment.dev,
          serverUri: Uri.parse(_origin),
          publicOrigin: _origin,
          publicKey: Env.kJwtPublicKey,
          privateKey: Env.kJwtPrivateKey,
          pgHost: pg.pgHost,
          pgPort: pg.pgPort,
          pgDatabase: pg.pgDatabase,
          pgUsername: pg.pgUsername,
          pgPassword: pg.pgPassword,
          workersCount: 1,
          printEnv: false,
          isDebugModeOn: false,
        ),
      );
      api = _TieApi((await getIt.getAsync<RootRouter>()).routeHandler());
    });

    setUp(() => fixtures.reset());

    test(
      'the author can store and read all three kinds of suggested tie',
      () async {
        final trustBefore = await fixtures.trustCounts();
        final stored = <Map<String, Object?>>[];
        final listed = <Map<String, Object?>>[];
        for (final kind in [_knowEachOther, _fromVouchesTo, _toVouchesFrom]) {
          final id = await api.create(_author, _ownEntry, kind: kind);

          stored.add(
            _storedTie(id, fromUser: _author, toEntry: _ownEntry, kind: kind),
          );
          listed.add(_listedTie(id, _author, _ownEntry, kind: kind));
          expect(await fixtures.ties(), unorderedEquals(stored));
          expect(await fixtures.trustCounts(), trustBefore);
        }

        expect(listed.map((row) => row['id']).toSet(), hasLength(3));
        expect(await api.list(), unorderedEquals(listed));
        expect(await fixtures.trustCounts(), trustBefore);
      },
    );

    test(
      'a tie can go from the author’s own map entry to a visible account',
      () async {
        expect(await fixtures.visiblePeers(_author), contains(_peer));

        final id = await api.create(_ownEntry, _peer);

        expect(await fixtures.ties(), [
          _storedTie(id, fromEntry: _ownEntry, toUser: _peer),
        ]);
        expect(await api.list(), [_listedTie(id, _ownEntry, _peer)]);
      },
    );

    test('a visible peer’s active map entry can be the destination', () async {
      expect(await fixtures.visiblePeers(_author), contains(_peer));
      expect(await fixtures.blockHides(_author, _peer), isFalse);

      final id = await api.create(_author, _peerEntry);

      expect(await fixtures.ties(), [
        _storedTie(id, fromUser: _author, toEntry: _peerEntry),
      ]);
      expect(await api.list(), [_listedTie(id, _author, _peerEntry)]);
    });

    Future<void> expectCreateRefused(
      String from,
      String to, {
      String kind = _knowEachOther,
    }) async {
      _expectRefusal(
        await api.createResponse(from, to, kind: kind),
        'phantomTieCreate',
      );
      expect(await fixtures.ties(), isEmpty);
    }

    test('two visible registered accounts cannot be tied together', () async {
      expect(await fixtures.visiblePeers(_author), contains(_peer));

      await expectCreateRefused(_author, _peer);
    });

    test(
      'another account cannot be the source even when it is visible',
      () async {
        expect(await fixtures.visiblePeers(_author), contains(_peer));

        await expectCreateRefused(_peer, _ownEntry);
      },
    );

    test(
      'another owner’s map entry cannot be the source even when it is visible',
      () async {
        expect(await fixtures.visiblePeers(_author), contains(_peer));
        expect(await fixtures.blockHides(_author, _peer), isFalse);

        await expectCreateRefused(_peerEntry, _ownEntry);
      },
    );

    test(
      'a registered account outside the author’s visibility cannot be the destination',
      () async {
        expect(
          await fixtures.visiblePeers(_author),
          isNot(contains(_outsider)),
        );

        await expectCreateRefused(_ownEntry, _outsider);
      },
    );

    test(
      'a map entry owned by someone outside the author’s visibility cannot be the destination',
      () async {
        expect(
          await fixtures.visiblePeers(_author),
          isNot(contains(_outsider)),
        );
        expect(await fixtures.blockHides(_author, _outsider), isFalse);

        await expectCreateRefused(_author, _outsiderEntry);
      },
    );

    test(
      'blocking a visible owner prevents ties to their map entries',
      () async {
        await fixtures.blockPeer();
        expect(await fixtures.visiblePeers(_author), contains(_peer));
        expect(await fixtures.blockHides(_author, _peer), isTrue);

        await expectCreateRefused(_author, _peerEntry);
      },
    );

    test(
      'a map entry already linked to an account cannot be the source',
      () async {
        await api.linkEntry(_ownEntry, _peer);

        await expectCreateRefused(_ownEntry, _otherOwnEntry);
      },
    );

    test(
      'a map entry already linked to an account cannot be the destination',
      () async {
        await api.linkEntry(_ownEntry, _peer);

        await expectCreateRefused(_author, _ownEntry);
      },
    );

    test('a deleted map entry cannot be the destination', () async {
      await api.deleteEntry(_ownEntry);

      await expectCreateRefused(_author, _ownEntry);
    });

    test(
      'an entry whose linked account was erased cannot be the destination',
      () async {
        await api.linkEntry(_ownEntry, _peer);
        await fixtures.erasePeer();
        expect(await fixtures.entryLink(_ownEntry), {
          'linked': true,
          'merged_user_id': null,
        });

        await expectCreateRefused(_author, _ownEntry);
      },
    );

    test('an unsupported kind is refused without storing a tie', () async {
      await expectCreateRefused(_author, _ownEntry, kind: 'follows');
    });

    test(
      'the author can delete a tie and it disappears from storage and reads',
      () async {
        final id = await api.create(_author, _ownEntry);
        final otherId = await api.create(_author, _otherOwnEntry);
        expect(
          await api.list(),
          unorderedEquals([
            _listedTie(id, _author, _ownEntry),
            _listedTie(otherId, _author, _otherOwnEntry),
          ]),
        );

        expect(_success(await api.delete(id), 'phantomTieDelete'), isTrue);

        expect(await fixtures.ties(), [
          _storedTie(otherId, fromUser: _author, toEntry: _otherOwnEntry),
        ]);
        expect(await api.list(), [
          _listedTie(otherId, _author, _otherOwnEntry),
        ]);
      },
    );

    test('another user cannot delete the author’s tie', () async {
      final id = await api.create(_author, _ownEntry);

      _expectRefusal(await api.delete(id, actor: _peer), 'phantomTieDelete');

      expect(await fixtures.ties(), [
        _storedTie(id, fromUser: _author, toEntry: _ownEntry),
      ]);
      expect(await api.list(), [_listedTie(id, _author, _ownEntry)]);
    });

    test(
      'another viewer cannot read the tie even if they can see both ends',
      () async {
        expect(await fixtures.visiblePeers(_peer), contains(_author));
        expect(await fixtures.blockHides(_peer, _author), isFalse);
        final id = await api.create(_author, _ownEntry);

        expect(await api.list(actor: _peer), isEmpty);
        expect(await api.list(), [_listedTie(id, _author, _ownEntry)]);
      },
    );

    for (final (end, from, to, resolvedFrom, resolvedTo) in [
      ('source', _ownEntry, _otherOwnEntry, _peer, _otherOwnEntry),
      ('destination', _otherOwnEntry, _ownEntry, _otherOwnEntry, _peer),
    ]) {
      test(
        'reads resolve a linked $end and omit the tie after account erasure',
        () async {
          final id = await api.create(from, to);
          final otherId = await api.create(_author, _otherOwnEntry);
          final storedTies = unorderedEquals([
            _storedTie(id, fromEntry: from, toEntry: to),
            _storedTie(otherId, fromUser: _author, toEntry: _otherOwnEntry),
          ]);
          final unaffected = _listedTie(otherId, _author, _otherOwnEntry);
          expect(
            await api.list(),
            unorderedEquals([
              _listedTie(id, from, to),
              unaffected,
            ]),
          );

          await api.linkEntry(_ownEntry, _peer);

          expect(await fixtures.ties(), storedTies);
          expect(
            await api.list(),
            unorderedEquals([
              _listedTie(id, resolvedFrom, resolvedTo),
              unaffected,
            ]),
          );

          await fixtures.erasePeer();

          expect(await fixtures.entryLink(_ownEntry), {
            'linked': true,
            'merged_user_id': null,
          });
          expect(await fixtures.ties(), storedTies);
          expect(await api.list(), [unaffected]);
        },
      );
    }

    test(
      'creating, reading, linking and deleting a tie leaves trust tables unchanged',
      () async {
        final trustBefore = await fixtures.trustCounts();
        final id = await api.create(
          _ownEntry,
          _otherOwnEntry,
          kind: _fromVouchesTo,
        );
        expect(await fixtures.trustCounts(), trustBefore);

        expect(await api.list(), [
          _listedTie(id, _ownEntry, _otherOwnEntry, kind: _fromVouchesTo),
        ]);
        expect(await fixtures.trustCounts(), trustBefore);

        await api.linkEntry(_otherOwnEntry, _peer);
        expect(await fixtures.trustCounts(), trustBefore);
        expect(await api.list(), [
          _listedTie(id, _ownEntry, _peer, kind: _fromVouchesTo),
        ]);
        expect(await fixtures.trustCounts(), trustBefore);

        expect(_success(await api.delete(id), 'phantomTieDelete'), isTrue);
        expect(await fixtures.trustCounts(), trustBefore);
        expect(await api.list(), isEmpty);
        expect(await fixtures.ties(), isEmpty);
        expect(await fixtures.trustCounts(), trustBefore);
      },
    );
  }, skip: skip);
}

Map<String, Object?> _storedTie(
  String id, {
  String? fromUser,
  String? fromEntry,
  String? toUser,
  String? toEntry,
  String kind = _knowEachOther,
}) => {
  'id': id,
  'author_id': _author,
  'from_user_id': fromUser,
  'from_phantom_id': fromEntry,
  'to_user_id': toUser,
  'to_phantom_id': toEntry,
  'kind': kind,
};

Map<String, Object?> _listedTie(
  String id,
  String from,
  String to, {
  String kind = _knowEachOther,
}) => {'id': id, 'fromId': from, 'toId': to, 'kind': kind};

Object? _field(Map<String, Object?> reply, String operation) =>
    (reply['data'] as Map<String, Object?>?)?[operation];

Object? _success(Map<String, Object?> reply, String operation) {
  expect(reply['errors'], isNull, reason: jsonEncode(reply));
  return _field(reply, operation);
}

void _expectRefusal(Map<String, Object?> reply, String operation) {
  // Schema validation and internal errors cannot satisfy a policy refusal.
  expect(reply['errors'], [
    containsPair(
      'extensions',
      containsPair('code', allOf(matches(RegExp(r'^\d+$')), isNot('1000'))),
    ),
  ], reason: jsonEncode(reply));
  expect(_field(reply, operation), isNull);
}

final class _TieApi {
  const _TieApi(this._handler);

  final Handler _handler;

  Future<Map<String, Object?>> createResponse(
    String from,
    String to, {
    required String kind,
  }) => _post(
    r'mutation CreateTie($from: String!, $to: String!, $kind: String!) {'
    r' phantomTieCreate(fromId: $from, toId: $to, kind: $kind) }',
    {'from': from, 'to': to, 'kind': kind},
  );

  Future<String> create(
    String from,
    String to, {
    String kind = _knowEachOther,
  }) async {
    final id = _success(
      await createResponse(from, to, kind: kind),
      'phantomTieCreate',
    );
    expect(id, allOf(isA<String>(), isNotEmpty));
    return id! as String;
  }

  Future<Map<String, Object?>> delete(String id, {String actor = _author}) =>
      _post(
        r'mutation DeleteTie($id: String!) { phantomTieDelete(id: $id) }',
        {'id': id},
        actor: actor,
      );

  Future<Object?> list({String actor = _author}) async => _success(
    await _post(
      '{ phantomTies { id fromId toId kind } }',
      const {},
      actor: actor,
    ),
    'phantomTies',
  );

  Future<void> linkEntry(String id, String user) async {
    final reply = await _post(
      r'mutation LinkEntry($id: String!, $user: String!) {'
      r' phantomLink(phantomId: $id, userId: $user) }',
      {'id': id, 'user': user},
    );
    expect(_success(reply, 'phantomLink'), isTrue);
  }

  Future<void> deleteEntry(String id) async {
    final reply = await _post(
      r'mutation DeleteEntry($id: String!) { phantomDelete(id: $id) }',
      {'id': id},
    );
    expect(_success(reply, 'phantomDelete'), isTrue);
  }

  Future<Map<String, Object?>> _post(
    String query,
    Map<String, Object?> variables, {
    String actor = _author,
  }) async {
    final token = getIt<AuthCase>().issueAccessToken(actor).rawToken;
    final response = await _handler(
      Request(
        'POST',
        Uri.parse('$_origin/api/v2/graphql'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $token',
        },
        body: jsonEncode({'query': query, 'variables': variables}),
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return jsonDecode(body) as Map<String, Object?>;
  }
}

final class _TieFixtures {
  const _TieFixtures(this._writer);

  final Connection _writer;

  Future<void> reset() async {
    await _writer.execute(
      'TRUNCATE public."user", public.person_visible_set_cache CASCADE',
    );
    for (final (index, id) in [_author, _peer, _outsider].indexed) {
      await _writer.execute(
        Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
        parameters: {
          'id': id,
          'key': pgTestPublicKey('suggested-ties', index + 1),
        },
      );
    }
    for (final (owner, id) in [
      (_author, _ownEntry),
      (_author, _otherOwnEntry),
      (_peer, _peerEntry),
      (_outsider, _outsiderEntry),
    ]) {
      await _writer.executeWithOwnerScopes(
        [owner],
        Sql.named('''
INSERT INTO public.phantom (id, owner_id, display_name)
VALUES (@id, @owner, 'Acquaintance')
'''),
        parameters: {'id': id, 'owner': owner},
      );
    }
    await _cacheVisiblePeer(_author, _peer);
    await _cacheVisiblePeer(_peer, _author);
  }

  // Seed the production cache at its current generation so the visibility
  // policy uses real PostgreSQL reads without involving the shared MR service.
  Future<void> _cacheVisiblePeer(String viewer, String peer) => _writer.execute(
    Sql.named('''
INSERT INTO public.person_visible_set_cache
    (viewer_id, ctx, mr_epoch, trust_gen, peer_ids)
VALUES (
  @viewer, '',
  coalesce((SELECT epoch FROM public.mr_publish_epoch WHERE id = true), 0),
  (SELECT generation FROM public.visibility_trust_generation WHERE id = true),
  ARRAY[@peer::text]
)
ON CONFLICT (viewer_id, ctx) DO UPDATE
SET mr_epoch = EXCLUDED.mr_epoch,
    trust_gen = EXCLUDED.trust_gen,
    peer_ids = EXCLUDED.peer_ids
'''),
    parameters: {'viewer': viewer, 'peer': peer},
  );

  Future<Iterable<Object?>> visiblePeers(String viewer) async =>
      (await _writer.execute(
        Sql.named(
          "SELECT unnest(public.person_visible_peer_ids_tx(@viewer, ''))",
        ),
        parameters: {'viewer': viewer},
      )).map((row) => row.single);

  Future<Object?> blockHides(String viewer, String peer) async =>
      (await _writer.execute(
        Sql.named('SELECT public.block_hides(@viewer, @peer)'),
        parameters: {'viewer': viewer, 'peer': peer},
      )).single.single;

  Future<void> blockPeer() async {
    await _writer.execute(
      Sql.named('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@author, @peer, @author)
'''),
      parameters: {'author': _author, 'peer': _peer},
    );
    // A block advances the generation. Keep the peer in the cached visible
    // set so this case exercises the explicit D2 block check.
    await _cacheVisiblePeer(_author, _peer);
  }

  Future<void> erasePeer() async {
    final result = await _writer.execute(
      Sql.named('DELETE FROM public."user" WHERE id = @id RETURNING id'),
      parameters: {'id': _peer},
    );
    expect(result.single.single, _peer);
  }

  Future<Map<String, Object?>> entryLink(String id) async =>
      (await _writer.execute(
        Sql.named('''
SELECT merged_at IS NOT NULL AS linked, merged_user_id
FROM public.phantom WHERE id = @id
'''),
        parameters: {'id': id},
      )).single.toColumnMap();

  Future<List<Map<String, Object?>>> ties() async => [
    for (final row in await _writer.execute('''
SELECT id::text AS id, author_id, from_user_id, from_phantom_id,
       to_user_id, to_phantom_id, kind
FROM public.phantom_tie
'''))
      row.toColumnMap(),
  ];

  Future<Map<String, Object?>> trustCounts() async => (await _writer.execute('''
SELECT (SELECT count(*) FROM public.vote_user) AS votes,
       (SELECT count(*) FROM public.user_trust_edge) AS edges,
       (SELECT count(*) FROM public.trust_evidence) AS evidence
''')).single.toColumnMap();
}
