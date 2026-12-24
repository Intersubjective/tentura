@Tags(['pg'])
library;

import 'dart:convert';
import 'dart:io';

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
const _registeredEmail = 'boris@example.com';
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
  final responseDirectory =
      Platform.environment['TENTURA_TEST_CONTACT_IMPORT_RESPONSES'];

  group('Account discovery by contact email', () {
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

    test('a visible shared contact alone consumes one check without '
        'reporting an account', () async {
      await fixtures.saveContact(_owner);
      await fixtures.cacheVisiblePeers(_asker, [_owner]);

      final sharedContactAnswer = await api.check();
      expect(await fixtures.checkUsage(_asker), [1]);
      expect(
        await api.check(value: 'unknown@example.com', caller: _otherViewer),
        isFalse,
      );
      expect(await fixtures.checkUsage(_otherViewer), [1]);
      expect(sharedContactAnswer, isFalse);
    });

    test(
      'a saved email alone reports no account whether its owner is visible',
      () async {
        await fixtures.saveContact(_owner);
        await fixtures.cacheVisiblePeers(_asker, []);
        expect(await api.check(), isFalse);

        await fixtures.cacheVisiblePeers(_asker, [_owner]);
        expect(await api.check(), isFalse);
      },
    );

    for (final (label, blocker, blocked) in [
      ('the asker blocks the owner', _asker, _owner),
      ('the owner blocks the asker', _owner, _asker),
    ]) {
      test('a saved email reports no account before or after $label', () async {
        await fixtures.saveContact(_owner);
        await fixtures.cacheVisiblePeers(_asker, [_owner]);
        final beforeBlock = await api.check();

        await fixtures.block(blocker, blocked);
        // Keep the owner in the cached set after the block.
        await fixtures.cacheVisiblePeers(_asker, [_owner]);
        expect(await fixtures.visiblePeerIds(_asker), contains(_owner));
        expect(await api.check(), isFalse);
        expect(beforeBlock, isFalse, reason: 'Answer before the block');
      });

      test('a fresh check hides a verified email when $label', () async {
        await fixtures.verifyEmail(account: _owner);
        expect(await api.check(), isTrue);

        await fixtures.block(blocker, blocked);

        expect(await api.check(), isFalse);
        expect(await api.check(caller: _otherViewer), isTrue);
      });

      test('a fresh import hides a verified email when $label', () async {
        await fixtures.verifyEmail(account: _owner);
        await api.expectImportedEmail(matched: true);

        // A fresh creation runs account discovery; a duplicate only returns its id.
        await fixtures.writer.execute(
          Sql.named('DELETE FROM public.phantom WHERE owner_id = @asker'),
          parameters: {'asker': _asker},
        );
        await fixtures.block(blocker, blocked);

        await api.expectImportedEmail(matched: false);
      });
    }

    test(
      'a stored hide for a saved contact leaves both viewers without a match',
      () async {
        final contact = await fixtures.saveContact(_owner);
        await fixtures.cacheVisiblePeers(_asker, [_owner]);
        await fixtures.cacheVisiblePeers(_otherViewer, [_owner]);
        final askerBefore = await api.check();
        final otherViewerBefore = await api.check(caller: _otherViewer);

        await fixtures.storeHide(_asker, contact);

        expect(
          {
            'asker before hide': askerBefore,
            'asker after hide': await api.check(),
            'other viewer before hide': otherViewerBefore,
            'other viewer after hide': await api.check(caller: _otherViewer),
          },
          {
            'asker before hide': false,
            'asker after hide': false,
            'other viewer before hide': false,
            'other viewer after hide': false,
          },
        );
      },
    );

    test(
      'linking a shared contact to an account without its email does not report an account',
      () async {
        final contact = await fixtures.saveContact(_owner);
        await fixtures.cacheVisiblePeers(_asker, [_owner]);
        final beforeLink = await api.check();

        await fixtures.linkToAccount(contact);

        expect(await api.check(), isFalse);
        expect(beforeLink, isFalse, reason: 'Answer before linking');
      },
    );

    test('the asker’s own saved email does not qualify as a match', () async {
      await fixtures.saveContact(_asker);
      await fixtures.cacheVisiblePeers(_asker, [_owner]);

      expect(await api.check(), isFalse);

      await fixtures.saveContact(_owner);
      expect(
        await api.check(),
        isFalse,
        reason: 'A visible owner also saved it',
      );
    });

    test(
      'a normalized email must be verified to report an account',
      () async {
        await fixtures.saveContact(_owner);
        await fixtures.cacheVisiblePeers(_asker, [_owner]);

        final savedOnly = await api.check(value: '  Anna@Example.COM ');
        await fixtures.verifyEmail();
        expect(await api.check(value: '  Anna@Example.COM '), isTrue);
        expect(savedOnly, isFalse);
      },
    );

    test(
      'a shared contact saved before key rotation does not report an account',
      () async {
        await fixtures.saveContact(_owner, keyVersion: _oldVersion);
        await fixtures.cacheVisiblePeers(_asker, [_owner]);

        expect(await api.check(), isFalse);
      },
    );

    test(
      'importing a saved email alone reports no account whether its owner is visible',
      () async {
        await fixtures.saveContact(_owner);
        await fixtures.cacheVisiblePeers(_asker, []);
        await api.expectImportedEmail(matched: false);

        // Replay the same request with no contact left by the first import.
        await fixtures.reset();
        await fixtures.saveContact(_owner);
        await fixtures.cacheVisiblePeers(_asker, [_owner]);
        await api.expectImportedEmail(
          matched: false,
          responseFile: responseDirectory == null
              ? null
              : File('$responseDirectory/placeholder.json'),
        );
      },
    );

    test(
      'a verified email reports an account by default and with '
      'discoverability enabled even when a shared contact has the same email',
      () async {
        await fixtures.saveContact(_owner);
        await fixtures.cacheVisiblePeers(_asker, [_owner]);
        final savedOnly = await api.check();

        await fixtures.reset();
        await fixtures.verifyEmail();
        expect(await api.check(), isTrue, reason: 'Default discoverability');
        await fixtures.saveContact(_owner);
        await fixtures.cacheVisiblePeers(_asker, [_owner]);
        await fixtures.setDiscoverability(enabled: true);
        expect(
          await api.check(),
          isTrue,
          reason: 'Enabled with a shared contact',
        );
        expect(
          savedOnly,
          isFalse,
          reason: 'Shared contact without a verified email',
        );
      },
    );

    test('an import reports an account with discoverability enabled '
        'for the verified email', () async {
      await fixtures.verifyEmail(email: _registeredEmail);
      await fixtures.setDiscoverability(enabled: true);
      await api.expectImportedEmail(
        email: _registeredEmail,
        matched: true,
        responseFile: responseDirectory == null
            ? null
            : File('$responseDirectory/registered.json'),
      );

      await fixtures.reset();
      await fixtures.saveContact(_owner);
      await fixtures.cacheVisiblePeers(_asker, [_owner]);
      await api.expectImportedEmail(matched: false);
    });

    test('a checked email stays undiscoverable with discoverability disabled '
        'even when a shared contact has it', () async {
      await fixtures.verifyEmail();
      await fixtures.setDiscoverability(enabled: false);
      expect(await api.check(), isFalse);

      await fixtures.saveContact(_owner);
      await fixtures.cacheVisiblePeers(_asker, [_owner]);
      expect(await api.check(), isFalse);
    });

    test('an imported email stays undiscoverable with discoverability disabled '
        'even when a shared contact has it', () async {
      await fixtures.verifyEmail();
      await fixtures.setDiscoverability(enabled: false);
      await api.expectImportedEmail(matched: false);

      await fixtures.reset();
      await fixtures.verifyEmail();
      await fixtures.setDiscoverability(enabled: false);
      await fixtures.saveContact(_owner);
      await fixtures.cacheVisiblePeers(_asker, [_owner]);
      await api.expectImportedEmail(matched: false);
    });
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

  Future<List<Object?>> checkUsage(String caller) async {
    final rows = await writer.execute(
      Sql.named('''
SELECT count FROM public.contact_check_usage
WHERE user_id = @caller AND day = public.utc_today()
'''),
      parameters: {'caller': caller},
    );
    return rows.map((row) => row.single).toList();
  }

  Future<void> verifyEmail({
    String account = _otherViewer,
    String email = _email,
  }) async {
    await writer.execute(
      Sql.named('''
INSERT INTO public.account_verified_contact
  (id, account_id, kind, value, last_source, match_hmac, hmac_key_version)
VALUES (@id, @account, 'email', @email, 'email', decode(@digest, 'hex'), @version)
'''),
      parameters: {
        'id': 'V${account.substring(1)}',
        'account': account,
        'email': email,
        'digest': _emailDigest(_newVersion, email: email),
        'version': _newVersion,
      },
    );
  }

  Future<void> setDiscoverability({required bool enabled}) async {
    await writer.execute(
      Sql.named('''
INSERT INTO public.user_privacy_setting (user_id, enabled)
VALUES (@account, @enabled)
'''),
      parameters: {'account': _otherViewer, 'enabled': enabled},
    );
  }

  String _emailDigest(int keyVersion, {String email = _email}) => Hmac(
    sha256,
    utf8.encode(_keys[keyVersion]!),
  ).convert(utf8.encode(email)).toString();

  Future<String> saveContact(
    String owner, {
    int keyVersion = _newVersion,
  }) async {
    final id = generateId('PH');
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
          'digest': _emailDigest(keyVersion),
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

  Future<void> storeHide(String viewer, String contact) =>
      writer.executeWithOwnerScopes(
        [viewer],
        Sql.named('''
INSERT INTO public.phantom_viewer_hide (viewer_id, phantom_id)
VALUES (@viewer, @contact)
'''),
        parameters: {'viewer': viewer, 'contact': contact},
      );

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

  Future<void> expectImportedEmail({
    required bool matched,
    String email = _email,
    File? responseFile,
  }) async {
    final result = await _post(
      r'''
mutation ImportContact($email: String!) {
  phantomCreateBatch(rows: [{name: "Anna", emails: [$email]}], keepContacts: false) {
    __typename
    created { __typename rowIndex id alreadyOnTentura }
    refused { __typename rowIndex message }
  }
}
''',
      'phantomCreateBatch',
      {'email': email},
    );
    // Let the widget baseline replay the real response even when it fails here.
    await responseFile?.writeAsString(jsonEncode(result));
    expect(result, {
      '__typename': 'PhantomImportResult',
      'refused': isEmpty,
      'created': [
        {
          '__typename': 'PhantomImportCreated',
          'rowIndex': 0,
          'id': isNotEmpty,
          'alreadyOnTentura': matched,
        },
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
