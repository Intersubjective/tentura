@Tags(['pg'])
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql_controller.dart';
import 'package:tentura_server/api/middleware/auth_middleware.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/session_database_di_harness.dart';

const _asker = 'U0123456789a0';
const _owner = 'U0123456789a1';
const _otherViewer = 'U0123456789a2';
const _email = 'anna@example.com';
const _oldVersion = 1;
const _newVersion = 2;
const _keys = {
  _oldVersion: 'contact-visibility-old-key',
  _newVersion: 'contact-visibility-new-key',
};
const _origin = 'http://127.0.0.1:2080';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CONTACT_VISIBILITY_TEST_DB',
    defaultNamePrefix: 'tentura_test_contact_visibility',
  );
  final skip = await pgSkipReason(target);

  group('Email matches against contacts saved by other people', () {
    late _ContactFixtures fixtures;
    late _ContactApi api;

    setUpAll(() async {
      final previousWarning =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      });
      final session = await setUpDisposablePgWriter(
        target: target,
        createPgmer2Extension: true,
      );
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });
      fixtures = _ContactFixtures(session.writer);

      final db = target.databaseEnv;
      await configureSessionDatabaseTestGraph(
        Env(
          environment: Environment.dev,
          serverUri: Uri.parse(_origin),
          publicOrigin: _origin,
          publicKey: Env.kJwtPublicKey,
          privateKey: Env.kJwtPrivateKey,
          pgHost: db.pgHost,
          pgPort: db.pgPort,
          pgDatabase: db.pgDatabase,
          pgUsername: db.pgUsername,
          pgPassword: db.pgPassword,
          maxConnectionCount: 1,
          workersCount: 1,
          printEnv: false,
          isDebugModeOn: false,
          contactMatchHmacKeys: _keys.entries
              .map((key) => '${key.key}:${key.value}')
              .join(','),
        ),
      );
      final auth = getIt<AuthCase>();
      api = _ContactApi(
        getIt<AuthMiddleware>().extractJwtClaims(
          getIt<GraphqlController>().handler,
        ),
        {
          for (final caller in [_asker, _otherViewer])
            caller: auth.issueAccessToken(caller).rawToken,
        },
      );
    });

    setUp(() => fixtures.reset());

    test('report a saved email when its owner is visible', () async {
      await fixtures.saveContact(_owner);
      await fixtures.cacheVisiblePeers(_asker, [_owner]);

      expect(await api.check(), isTrue);
    });

    test(
      'withhold the same match while its owner is outside the visible set',
      () async {
        await fixtures.saveContact(_owner);
        await fixtures.cacheVisiblePeers(_asker, []);
        expect(await api.check(), isFalse);

        await fixtures.cacheVisiblePeers(_asker, [_owner]);
        expect(await api.check(), isTrue);
      },
    );

    for (final (label, blocker, blocked) in [
      ('the asker blocks the owner', _asker, _owner),
      ('the owner blocks the asker', _owner, _asker),
    ]) {
      test('stop reporting the match when $label', () async {
        await fixtures.saveContact(_owner);
        await fixtures.cacheVisiblePeers(_asker, [_owner]);
        final beforeBlock = await api.check();

        await fixtures.block(blocker, blocked);
        // Keep the owner in the peer set so the block must suppress the match.
        await fixtures.cacheVisiblePeers(_asker, [_owner]);
        expect(await fixtures.visiblePeerIds(_asker), contains(_owner));
        expect(await api.check(), isFalse);
        expect(beforeBlock, isTrue, reason: 'Visible match before the block');
      });
    }

    test(
      'hiding a saved contact removes the match for that viewer only',
      () async {
        final contact = await fixtures.saveContact(_owner);
        await fixtures.cacheVisiblePeers(_asker, [_owner]);
        await fixtures.cacheVisiblePeers(_otherViewer, [_owner]);
        final askerBefore = await api.check();
        final otherViewerBefore = await api.check(caller: _otherViewer);

        await api.hide(contact);

        expect(
          {
            'asker before hide': askerBefore,
            'asker after hide': await api.check(),
            'other viewer before hide': otherViewerBefore,
            'other viewer after hide': await api.check(caller: _otherViewer),
          },
          {
            'asker before hide': true,
            'asker after hide': false,
            'other viewer before hide': true,
            'other viewer after hide': true,
          },
        );
      },
    );

    test(
      'linking a saved contact to an account without its email removes the match',
      () async {
        final contact = await fixtures.saveContact(_owner);
        await fixtures.cacheVisiblePeers(_asker, [_owner]);
        final beforeLink = await api.check();

        await fixtures.linkToAccount(contact);

        expect(await api.check(), isFalse);
        expect(beforeLink, isTrue, reason: 'Visible match before linking');
      },
    );

    test('the asker’s own saved email does not qualify as a match', () async {
      await fixtures.saveContact(_asker);
      await fixtures.cacheVisiblePeers(_asker, [_owner]);

      expect(await api.check(), isFalse);

      await fixtures.saveContact(_owner);
      expect(
        await api.check(),
        isTrue,
        reason: 'A visible owner also saved it',
      );
    });

    test(
      'match visible emails after trimming whitespace and folding case',
      () async {
        await fixtures.saveContact(_owner);
        await fixtures.cacheVisiblePeers(_asker, [_owner]);

        expect(await api.check(value: '  Anna@Example.COM '), isTrue);
      },
    );

    test('match a visible email saved before key rotation', () async {
      await fixtures.saveContact(_owner, keyVersion: _oldVersion);
      await fixtures.cacheVisiblePeers(_asker, [_owner]);

      expect(await api.check(), isTrue);
    });

    test(
      'the same single-row import matches only when the owner is visible',
      () async {
        await fixtures.saveContact(_owner);
        await fixtures.cacheVisiblePeers(_asker, []);
        await api.expectImportedEmail(matched: false);

        // Replay the same request with no contact left by the first import.
        await fixtures.reset();
        await fixtures.saveContact(_owner);
        await fixtures.cacheVisiblePeers(_asker, [_owner]);
        await api.expectImportedEmail(matched: true);
      },
    );
  }, skip: skip);
}

final class _ContactFixtures {
  const _ContactFixtures(this.writer);

  final Connection writer;

  Future<void> reset() async {
    await writer.execute(
      'TRUNCATE public."user", public.person_visible_set_cache CASCADE',
    );
    // No account has a verified email in these fixtures.
    await writer.execute(
      Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
SELECT id, id, 'key-' || id
FROM unnest(@ids::text[]) AS id
'''),
      parameters: {
        'ids': [_asker, _owner, _otherViewer],
      },
    );
  }

  // Seed the real Field cache without publishing to the shared MR service.
  Future<void> cacheVisiblePeers(String viewer, List<String> peers) =>
      writer.execute(
        Sql.named('''
INSERT INTO public.person_visible_set_cache
    (viewer_id, ctx, mr_epoch, trust_gen, peer_ids)
VALUES (
  @viewer, @context,
  coalesce((SELECT epoch FROM public.mr_publish_epoch WHERE id = true), 0),
  (SELECT generation FROM public.visibility_trust_generation WHERE id = true),
  @peers::text[])
ON CONFLICT (viewer_id, ctx) DO UPDATE
SET mr_epoch = EXCLUDED.mr_epoch,
    trust_gen = EXCLUDED.trust_gen,
    peer_ids = EXCLUDED.peer_ids
'''),
        parameters: {
          'viewer': viewer,
          'context': kConstellationContext,
          'peers': peers,
        },
      );

  Future<List<String>> visiblePeerIds(String viewer) async {
    final rows = await writer.execute(
      Sql.named('SELECT public.person_visible_peer_ids_tx(@viewer, @context)'),
      parameters: {'viewer': viewer, 'context': kConstellationContext},
    );
    return (rows.single.single! as List).cast<String>();
  }

  Future<String> saveContact(
    String owner, {
    int keyVersion = _newVersion,
  }) async {
    final id = generateId('PH');
    final digest = Hmac(
      sha256,
      utf8.encode(_keys[keyVersion]!),
    ).convert(utf8.encode(_email));
    await withPgOwnerScopes(writer, [owner], (tx) async {
      await tx.execute(
        Sql.named('''
INSERT INTO public.phantom (id, owner_id, display_name)
VALUES (@id, @owner, 'Anna')
'''),
        parameters: {'id': id, 'owner': owner},
      );
      await tx.execute(
        Sql.named('''
INSERT INTO public.phantom_contact_point
  (phantom_id, kind, match_hmac, hmac_key_version)
VALUES (@id, 'email', decode(@digest, 'hex'), @version)
'''),
        parameters: {
          'id': id,
          'digest': digest.toString(),
          'version': keyVersion,
        },
      );
    });
    return id;
  }

  Future<void> block(String blocker, String blocked) async {
    await writer.executeWithOwnerScopes(
      [blocker],
      Sql.named('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@blocker, @blocked, @blocker)
'''),
      parameters: {'blocker': blocker, 'blocked': blocked},
    );
  }

  Future<void> linkToAccount(String contact) =>
      withPgOwnerScopes(writer, [_owner], (tx) async {
        final parameters = {
          'merge': generateId('PM'),
          'contact': contact,
          'owner': _owner,
          'account': _otherViewer,
        };
        await tx.execute(
          Sql.named('''
INSERT INTO public.phantom_merge (id, phantom_id, owner_id, user_id, origin, undo)
VALUES (@merge, @contact, @owner, @account, 2, '{}'::jsonb)
'''),
          parameters: parameters,
        );
        await tx.execute(
          Sql.named('''
UPDATE public.phantom
SET merged_user_id = @account, merged_at = now(),
    merge_origin = 2, current_merge_id = @merge
WHERE id = @contact AND owner_id = @owner
'''),
          parameters: parameters,
        );
      });
}

final class _ContactApi {
  const _ContactApi(this._handler, this._tokens);

  final Handler _handler;
  final Map<String, String> _tokens;

  Future<bool> check({String value = _email, String caller = _asker}) async {
    final result = await _post(
      r'''
mutation CheckContact($value: String!) {
  contactCheck(kind: "email", value: $value) { alreadyOnTentura }
}
''',
      'contactCheck',
      {'value': value},
      caller: caller,
    );
    return (result! as Map<String, Object?>)['alreadyOnTentura']! as bool;
  }

  Future<void> hide(String id) async {
    expect(
      await _post(
        r'''
mutation HideSavedContact($id: String!) {
  phantomHide(id: $id)
}
''',
        'phantomHide',
        {'id': id},
      ),
      isTrue,
    );
  }

  Future<void> expectImportedEmail({required bool matched}) async {
    final result = await _post(
      r'''
mutation ImportContact($email: String!) {
  phantomCreateBatch(rows: [{name: "Anna", email: $email}], keepContacts: false) {
    created { rowIndex id alreadyOnTentura }
    refused { rowIndex message }
  }
}
''',
      'phantomCreateBatch',
      {'email': _email},
    );
    expect(result, {
      'refused': isEmpty,
      'created': [
        {'rowIndex': 0, 'id': isNotEmpty, 'alreadyOnTentura': matched},
      ],
    });
  }

  Future<Object?> _post(
    String operation,
    String field,
    Map<String, Object?> variables, {
    String caller = _asker,
  }) async {
    final response = await _handler(
      Request(
        'POST',
        Uri.parse('$_origin$kPathGraphQLEndpointV2'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer ${_tokens[caller]}',
        },
        body: jsonEncode({'query': operation, 'variables': variables}),
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    final decoded = jsonDecode(body) as Map<String, Object?>;
    expect(decoded['errors'], isNull, reason: body);
    expect(decoded['data'], contains(field), reason: body);
    return (decoded['data']! as Map<String, Object?>)[field];
  }
}
