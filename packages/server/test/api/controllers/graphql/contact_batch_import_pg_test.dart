@Tags(['pg', 'multi-connection', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:injectable/injectable.dart' show Environment;
import 'package:mockito/mockito.dart' show Fake;
import 'package:postgres/postgres.dart';
import 'package:sentry/sentry.dart';
import 'package:shelf_plus/shelf_plus.dart' show Request;
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/mutation/mutation_phantom.dart';
import 'package:tentura_server/api/controllers/graphql_controller.dart';
import 'package:tentura_server/api/controllers/graphql/unmapped_graphql_error.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/app/sentry/sentry_event_scrub.dart';
import 'package:tentura_server/app/sentry/sentry_request_tracing.dart';
import 'package:tentura_server/consts.dart' show kContextJwtKey;
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/phantom_repository_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/task_worker_case.dart'
    as task_worker;
import 'package:tentura_server/env.dart' show Env;

import '../../../../tool/mcp_conformance/probe.dart';
import '../../../agent/authorize/oauth_authorize_pg_fixture.dart';
import '../../../agent/mcp/mcp_transport_fixture.dart';
import '../../../agent/token/oauth_token_pg_fixture.dart';
import '../../../support/account_limit_override_fixture.dart';
import '../../../support/disposable_pg_target.dart';
import '../../../support/session_database_di_harness.dart';

const _owner = 'Uimportown001';
const _other = 'Uimportoth001';
const _newestKeyVersion = 7;
const _newestKey = 'contact-import-new-key';
const _normalizedEmail = 'anna@example.com';
const _phone = '+31 6 12345678';
const _batch = 'phantomCreateBatch';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CONTACT_BATCH_IMPORT_TEST_DB',
    defaultNamePrefix: 'tentura_test_contact_batch_import',
  );
  final skip = await pgSkipReason(target);

  group('', () {
    late final OAuthAuthorizeFixture oauth;
    setUpAll(() async {
      oauth = await startTokenFixture(
        target,
        contactMatchHmacKeys: '$_newestKeyVersion:$_newestKey',
      );
    });

    test(
      'a fresh GraphQL import reuses ten checked email answers without another debit',
      () async {
        const owner = 'U0123456789ab';
        final db = _ImportDatabase(oauth.writer);
        await db.addAccount(owner);
        await db.addAccount(_other);
        await db.verifyOtherEmail(_normalizedEmail);
        final contacts = [
          _contact('Verified contact', email: _normalizedEmail),
          ..._numberedContacts(9),
        ];
        final emails = contacts
            .map((contact) => contact.emails.single)
            .toList();
        final probe = createMcpProbe(
          oauth.api,
          Uri.parse(oauth.origin),
          requestContext: const {},
        );
        final code = await oauth.approveCode(
          browserSession: await oauth.session(user: owner),
          scopes: ['tentura.read'],
        );
        final agentToken = (await expectIssuedTokens(
          await oauth.redeem(code),
        )).access;
        expect(await db.contactCheckUsage(owner: owner), isEmpty);
        final checked = requireResult(
          await probe.post(
            'tools/call',
            token: agentToken,
            revision: '2025-11-25',
            params: {
              'name': 'tentura_contacts_check',
              'arguments': {'emails': emails},
            },
          ),
        );
        final expectedResults = [
          for (final (index, email) in emails.indexed)
            {'email': email, 'result': index == 0 ? 'on_tentura' : 'not_found'},
        ];
        expect(checked['isError'], isNot(true));
        expect(
          checked['structuredContent'],
          containsPair('results', expectedResults),
        );
        expect(await db.contactCheckUsage(owner: owner), [10]);
        expect(await db.ownerPhantomCount(owner: owner), 0);

        final appToken = getIt<AuthCase>().issueAccessToken(owner).rawToken;
        final response = await oauth.api(
          Request(
            'POST',
            Uri.parse(oauth.origin).resolve('/api/v2/graphql'),
            headers: {
              'content-type': 'application/json',
              'authorization': 'Bearer $appToken',
            },
            body: jsonEncode({
              'query':
                  '''
mutation ImportCheckedContacts(\$rows: [v2_PhantomImportContactInput!]!) {
  phantomCreateBatch(rows: \$rows, keepContacts: true) { $_outcome }
}
''',
              'variables': {
                'rows': [
                  for (final contact in contacts)
                    {'name': contact.name, 'emails': contact.emails},
                ],
              },
            }),
          ),
        );
        final body = await response.readAsString();
        expect(response.statusCode, 200, reason: body);
        final imported = _expectImported(
          jsonDecode(body) as Map<String, Object?>,
        );
        expect(imported['refused'], isEmpty);
        expect(
          imported['created'],
          unorderedEquals([
            for (final (index, checked) in expectedResults.indexed)
              {
                'rowIndex': index,
                'id': isA<String>(),
                'alreadyOnTentura': checked['result'] == 'on_tentura',
              },
          ]),
        );
        expect(await db.ownerPhantomCount(owner: owner), 10);
        expect(await db.contactCheckUsage(owner: owner), [10]);
      },
    );
  }, skip: skip);

  group('Importing people not on Tentura yet', () {
    late _ImportDatabase db;
    late _ImportApi api;
    late task_worker.TaskWorkerCase worker;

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
      db = _ImportDatabase(session.writer);
      final settings = target.databaseEnv;
      final env = Env(
        environment: Environment.dev,
        serverUri: Uri.parse('http://127.0.0.1:2080'),
        publicOrigin: 'http://127.0.0.1:2080',
        publicKey: Env.kJwtPublicKey,
        privateKey: Env.kJwtPrivateKey,
        pgHost: settings.pgHost,
        pgPort: settings.pgPort,
        pgDatabase: settings.pgDatabase,
        pgUsername: settings.pgUsername,
        pgPassword: settings.pgPassword,
        maxConnectionCount: 8,
        workersCount: 1,
        printEnv: false,
        isDebugModeOn: false,
        contactMatchHmacKeys: '$_newestKeyVersion:$_newestKey,2:older-key',
      );
      await configureSessionDatabaseTestGraph(env);
      worker = await getIt.getAsync<task_worker.TaskWorkerCase>();
      api = _ImportApi(GraphqlController(env));
    });

    setUp(() => db.reset());

    group('Contact import GraphQL input', () {
      test(
        'advertises the same plural fields on the server and client',
        () async {
          final response = await api._post('''
query ContactImportInput {
  __type(name: "PhantomImportContactInput") {
    inputFields { name }
  }
}
''');
          expect(response['errors'], isNull, reason: jsonEncode(response));
          final data = response['data']! as Map<String, Object?>;
          final type = data['__type']! as Map<String, Object?>;
          final serverFields = (type['inputFields']! as List<Object?>)
              .cast<Map<String, Object?>>()
              .map((field) => field['name']);

          final serverLib = await Isolate.resolvePackageUri(
            Uri.parse('package:tentura_server/'),
          );
          final schema = await File.fromUri(
            serverLib!.resolve('../../client/lib/data/gql/schema.graphql'),
          ).readAsString();
          final clientType = RegExp(
            r'\binput\s+v2_PhantomImportContactInput\s*\{([^}]*)\}',
          ).firstMatch(schema);
          expect(clientType, isNotNull);
          final clientFields = RegExp(
            r'^\s*(\w+)\s*:',
            multiLine: true,
          ).allMatches(clientType![1]!).map((field) => field[1]);

          const fields = [
            'name',
            'emails',
            'phones',
            'tagIds',
            'capabilities',
            'emoji',
            'note',
          ];
          expect(
            {'server': serverFields, 'client': clientFields},
            {
              'server': unorderedEquals(fields),
              'client': unorderedEquals(fields),
            },
          );
        },
      );

      test('keeps one email and one phone supplied as lists', () async {
        final result = _expectImported(
          await api.importRows(
            [
              {
                'name': 'Anna',
                'emails': [_normalizedEmail],
                'phones': [_phone],
              },
            ],
            keepContacts: true,
          ),
        );

        final person = (await db.people()).single;
        final id = person['id']! as String;
        expect(person['display_name'], 'Anna');
        expect(result['created'], [
          allOf(containsPair('rowIndex', 0), containsPair('id', id)),
        ]);
        expect(result['refused'], isEmpty);
        expect(
          await db.contactPoints(id),
          unorderedEquals([
            _expectedEmailPoint(_normalizedEmail, keep: true),
            _expectedPhonePoint(_phone),
          ]),
        );
      });

      for (final (field, detail) in [
        ('email', _normalizedEmail),
        ('phone', _phone),
      ]) {
        test(
          'rejects the singular $field field without saving a person',
          () async {
            final response = await api.importRows(
              [
                {'name': 'Anna', field: detail},
              ],
              keepContacts: true,
            );
            expect(
              {
                'errors': response['errors'] ?? const <Object?>[],
                'people': await db.people(),
              },
              {'errors': isNotEmpty, 'people': isEmpty},
            );
          },
        );
      }

      for (final field in ['emails', 'phones']) {
        for (final (form, detail) in [
          ('a scalar', 'not a list'),
          ('a list with a non-string value', [42]),
        ]) {
          test(
            'the resolver rejects $field supplied as $form without saving a person',
            () async {
              final rows = [
                <String, Object?>{'name': 'Anna', field: detail},
              ];
              if (detail is List<int>) {
                final response = await api.importRows(rows, keepContacts: true);
                expect(
                  response['errors'],
                  isNotEmpty,
                  reason: jsonEncode(response),
                );
              }

              // GraphQL may coerce a scalar to a list. Pass the original
              // input to the resolver to exercise its validation.
              final mutation = const MutationPhantom().all.singleWhere(
                (mutation) => mutation.name == _batch,
              );
              await expectLater(
                () => mutation.resolve!(null, {
                  kContextJwtKey: const JwtEntity(sub: _owner),
                  'rows': rows,
                  'keepContacts': true,
                }),
                throwsA(
                  isA<IdWrongException>()
                      .having(
                        (error) => error.code.codeNumber,
                        'error code',
                        const GeneralExceptionCodes(
                          GeneralExceptionCode.idWrongException,
                        ).codeNumber,
                      )
                      .having(
                        (error) => error.description,
                        'description',
                        'Invalid contact detail',
                      ),
                ),
              );
              expect(await db.people(), isEmpty);
            },
          );
        }
      }
    });

    group('Contact import error privacy', () {
      const dsn = 'https://public@example.invalid/1';
      const name = 'Alice Example';
      const email = 'alice@example.com';
      const phone = '+15551234567';
      const operation = 'PhantomCreateBatch';
      late List<SentryEvent> events;
      late int captureAttempts;

      setUp(() async {
        events = [];
        captureAttempts = 0;
        addTearDown(Sentry.close);
        await Sentry.init((options) {
          options
            ..dsn = dsn
            ..beforeSend = (event, hint) {
              captureAttempts++;
              final scrubbed = scrubAndFilterSentryEvent(event, hint);
              if (scrubbed != null) events.add(scrubbed);
              return null; // Capture the result locally without sending it.
            };
        });
      });

      Future<String> submit(
        String displayName, {
        String owner = _owner,
        String? email,
        String? phone,
      }) async {
        final handler = sentryRequestTracing(
          env: Env(sentryDsn: dsn, printEnv: false),
        )(api._controller.handler);
        final response = await handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v2/graphql'),
            headers: {'content-type': 'application/json'},
            context: {kContextJwtKey: JwtEntity(sub: owner)},
            body: jsonEncode({
              'operationName': operation,
              'query': r'''
mutation PhantomCreateBatch($rows: [v2_PhantomImportContactInput!]!) {
  phantomCreateBatch(rows: $rows, keepContacts: true) {
    created { id }
    refused { rowIndex message }
  }
}
''',
              'variables': {
                'rows': [
                  {
                    'name': displayName,
                    if (email != null) 'emails': [email],
                    if (phone != null) 'phones': [phone],
                  },
                ],
              },
            }),
          ),
        );
        expect(response.statusCode, HttpStatus.ok);
        return response.readAsString();
      }

      void expectPrivateFailure(
        String response, {
        required String sqlState,
        required String table,
        required String constraint,
        required String exceptionType,
      }) {
        expect(jsonDecode(response), {
          'errors': [
            const UnspecifiedException(
              description: kUnmappedDatabaseErrorMessage,
            ).toMap,
          ],
        });
        final event = events.single;
        expect(event.tags, containsPair('graphql.operation', operation));
        expect(
          event.exceptions,
          contains(
            isA<SentryException>().having(
              (e) => e.type,
              'exception type',
              exceptionType,
            ),
          ),
        );
        final serialized = jsonEncode(event.toJson());
        for (final value in [name, email, phone]) {
          expect(response, isNot(contains(value)));
        }
        expect(
          [name, email, phone].where(serialized.contains),
          isEmpty,
          reason: 'No imported contact value may occur anywhere in the event',
        );
        for (final fact in [sqlState, 'public', table, constraint]) {
          expect(serialized, matches(RegExp('\\b${RegExp.escape(fact)}\\b')));
        }
      }

      test('an invalid trimmed name returns a length error without saving '
          'a person or reporting an exception', () async {
        final response = await submit('  ab  ');
        expect(await db.people(), isEmpty);
        expect(captureAttempts, 0);
        expect(jsonDecode(response), {
          'errors': [const IdWrongException.contactNameLength().toMap],
        });
      });

      test('an unexpected name constraint failure keeps diagnostics and '
          'omits the rejected name', () async {
        const constraint = 'contact_import_probe_name_check';
        await db.connection.execute('''
ALTER TABLE public.phantom ADD CONSTRAINT $constraint
CHECK (display_name <> '$name')
''');
        addTearDown(
          () => db.connection.execute(
            'ALTER TABLE public.phantom DROP CONSTRAINT $constraint',
          ),
        );

        final response = await submit(name, email: email, phone: phone);
        expect(await db.people(), isEmpty);
        expectPrivateFailure(
          response,
          sqlState: '23514',
          table: 'phantom',
          constraint: constraint,
          exceptionType: 'ServerException',
        );
      });

      test('a database error message omits the rejected name and keeps '
          'diagnostics', () async {
        const constraint = 'contact_import_probe_message_check';
        await db.connection.execute(r'''
CREATE FUNCTION public.contact_import_probe_reject_name() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION USING
    MESSAGE = format('Cannot import %s', NEW.display_name),
    ERRCODE = '23514',
    SCHEMA = 'public',
    TABLE = 'phantom',
    CONSTRAINT = 'contact_import_probe_message_check';
END;
$$
''');
        addTearDown(
          () => db.connection.execute(
            'DROP FUNCTION public.contact_import_probe_reject_name() CASCADE',
          ),
        );
        await db.connection.execute('''
CREATE TRIGGER contact_import_probe_reject_name
BEFORE INSERT ON public.phantom
FOR EACH ROW EXECUTE FUNCTION public.contact_import_probe_reject_name()
''');

        final response = await submit(name, email: email, phone: phone);
        expect(await db.people(), isEmpty);
        expectPrivateFailure(
          response,
          sqlState: '23514',
          table: 'phantom',
          constraint: constraint,
          exceptionType: 'ServerException',
        );
      });

      for (final (kind, details) in [
        ('email', (email: email, phone: null)),
        ('phone', (email: null, phone: phone)),
      ]) {
        test('a duplicate $kind failure keeps diagnostics and omits the '
            'rejected contact details', () async {
          const constraint = 'contact_import_probe_kind_value_key';
          await db.connection.execute('''
ALTER TABLE public.phantom_contact_point ADD CONSTRAINT $constraint
UNIQUE (kind, value)
''');
          addTearDown(
            () => db.connection.execute(
              'ALTER TABLE public.phantom_contact_point DROP CONSTRAINT $constraint',
            ),
          );
          const existingName = 'Existing contact';
          final seed = await submit(
            existingName,
            // Same-owner emails now match before the unique constraint fires.
            owner: _other,
            email: details.email,
            phone: details.phone,
          );
          expect(
            _expectImported(
              jsonDecode(seed) as Map<String, Object?>,
            )['created'],
            hasLength(1),
          );
          final response = await submit(name, email: email, phone: phone);
          expect(
            (await db.people()).map((row) => row['display_name']),
            [existingName],
          );
          expectPrivateFailure(
            response,
            sqlState: '23505',
            table: 'phantom_contact_point',
            constraint: constraint,
            exceptionType: 'UniqueViolationException',
          );
        });
      }
    });

    group('Replaying a contact import', () {
      const op = 'op-A';
      final contacts = [
        _contact('Anna', email: _normalizedEmail, phone: _phone),
        _contact('Boris', email: 'boris@example.com'),
      ];

      Future<Map<String, Object?>> submit(
        List<_Contact> rows, {
        bool keep = false,
      }) => api.importContacts(
        rows,
        keepContacts: keep,
        clientOpId: op,
        selection: _outcome,
      );

      Future<List<Map<String, Object?>>> importCreated(
        List<_Contact> rows, {
        bool keep = false,
      }) async {
        final result = _expectImported(await submit(rows, keep: keep));
        expect(result['refused'], isEmpty);
        return (result['created']! as List<Object?>)
            .cast<Map<String, Object?>>();
      }

      test('the same selection replays without saving extra contact details '
          'and changing privacy is rejected', () async {
        await db.verifyOtherEmail(_normalizedEmail);
        final created = await importCreated(contacts);
        final people = await db.people();
        expect(people, hasLength(2));
        expect(created, [
          {
            'rowIndex': 0,
            'id': people[0]['id'],
            'alreadyOnTentura': true,
          },
          {
            'rowIndex': 1,
            'id': people[1]['id'],
            'alreadyOnTentura': false,
          },
        ]);
        final points = await db.importedContactPoints();
        expect(points, hasLength(2));
        expect(points.map((row) => row[2]), everyElement(isNull));

        expect(await importCreated(contacts), created);
        expect(await db.people(), people);
        expect(await db.importedContactPoints(), points);

        final changedPrivacy = await submit(contacts, keep: true);
        expect(await db.people(), people);
        expect(await db.importedContactPoints(), points);
        _expectReplayRejected(changedPrivacy);
      });

      group('Contact import replay after a block', () {
        const thirdAccount = 'Uimportoth002';
        const thirdEmail = 'clara@example.com';

        for (final (label, blocker, blocked, rows, flags) in [
          (
            'the importer blocks the matched account',
            _owner,
            _other,
            [...contacts, _contact('Clara')],
            [true, false, null],
          ),
          (
            'the matched account blocks the importer',
            _other,
            _owner,
            [contacts.first, _contact('Clara', email: thirdEmail)],
            [true, true],
          ),
        ]) {
          test('only the blocked match is hidden when $label', () async {
            await db.addAccount(thirdAccount);
            await db.verifyOtherEmail(_normalizedEmail);
            await db.verifyEmail(thirdAccount, thirdEmail);

            final first = _expectImported(await submit(rows));
            final people = await db.people();
            final points = await db.importedContactPoints();
            expect(people, hasLength(rows.length));
            expect(points, hasLength(2));
            final created = [
              for (final (index, flag) in flags.indexed)
                {
                  'rowIndex': index,
                  'id': people[index]['id'],
                  'alreadyOnTentura': flag,
                },
            ];
            expect(first, {'created': created, 'refused': isEmpty});
            expect(_expectImported(await submit(rows)), first);

            await db.block(blocker, blocked);

            final replay = _expectImported(await submit(rows));
            expect(await db.people(), people);
            expect(await db.importedContactPoints(), points);
            expect(replay, {
              'created': [
                {
                  ...created.first,
                  'alreadyOnTentura': anyOf(isFalse, isNull),
                },
                ...created.skip(1),
              ],
              'refused': isEmpty,
            });
          });
        }
      });

      group('Contact match visibility when replaying an import', () {
        const secondAccount = 'Uimportoth002';
        final rows = [
          _contact('Anna', emails: ['a@example.com', 'b@example.com']),
        ];

        setUp(() async {
          await db.addAccount(secondAccount);
          await db.verifyOtherEmail('a@example.com');
          await db.verifyEmail(secondAccount, 'b@example.com');
        });

        Future<Map<String, Object?>> submitAndExpectMatch() async {
          final response = _expectImported(await submit(rows));
          expect(response, {
            'created': [
              {'rowIndex': 0, 'id': isA<String>(), 'alreadyOnTentura': true},
            ],
            'refused': isEmpty,
          });
          return response;
        }

        for (final (label, hideMatch) in <(String, Future<void> Function())>[
          (
            'the importer blocks the match',
            () => db.block(_owner, _other),
          ),
          (
            'the matched account blocks the importer',
            () => db.block(_other, _owner),
          ),
          (
            'the matched account disables email discoverability',
            () => db.disableEmailDiscoverability(_other),
          ),
        ]) {
          test(
            'a match skipped at the daily limit stays hidden when $label',
            () async {
              await db.seedContactChecks(199);
              expect(await db.contactCheckUsage(), [199]);
              final first = await submitAndExpectMatch();
              expect(await db.contactCheckUsage(), [200]);
              final people = await db.people();
              final points = await db.importedContactPoints();
              final id = people.single['id'];
              expect(first['created'], [containsPair('id', id)]);

              await hideMatch();

              final replay = _expectImported(await submit(rows));
              expect(await db.people(), people);
              expect(await db.importedContactPoints(), points);
              expect(await db.contactCheckUsage(), [200]);
              expect(replay, {
                'created': [
                  {
                    'rowIndex': 0,
                    'id': id,
                    'alreadyOnTentura': anyOf(isFalse, isNull),
                  },
                ],
                'refused': isEmpty,
              });
            },
          );
        }

        test(
          'a match still visible at the daily limit replays unchanged',
          () async {
            await db.seedContactChecks(199);
            final first = await submitAndExpectMatch();
            expect(await db.contactCheckUsage(), [200]);

            expect(_expectImported(await submit(rows)), first);
            expect(await db.contactCheckUsage(), [200]);
          },
        );

        test(
          'a second checked email still matches after the first is blocked',
          () async {
            expect(await db.contactCheckUsage(), isEmpty);
            final first = await submitAndExpectMatch();
            expect(await db.contactCheckUsage(), [2]);

            await db.block(_owner, _other);

            expect(_expectImported(await submit(rows)), first);
            expect(await db.contactCheckUsage(), [2]);
          },
        );
      });

      final changedSelections = {
        'adding a row': [...contacts, _contact('Clara')],
        'reordering rows': contacts.reversed.toList(),
        'changing a name': [
          _contact('Anita', email: _normalizedEmail, phone: _phone),
          contacts.last,
        ],
        'changing an email': [
          _contact('Anna', email: 'anita@example.com', phone: _phone),
          contacts.last,
        ],
        'changing a phone without keeping details': [
          _contact('Anna', email: _normalizedEmail, phone: '+31 6 12345679'),
          contacts.last,
        ],
      };

      for (final MapEntry(key: change, value: selection)
          in changedSelections.entries) {
        test('$change invalidates the saved operation ID', () async {
          expect(await importCreated(contacts), hasLength(2));
          final people = await db.people();
          final points = await db.importedContactPoints();

          final replay = await submit(selection);
          expect(await db.people(), people);
          expect(await db.importedContactPoints(), points);
          _expectReplayRejected(replay);
        });
      }

      test('removing either a saved row or a refused row invalidates '
          'the operation ID', () async {
        final submitted = [...contacts, _contact('Al')];
        final original = _expectImported(await submit(submitted));
        expect(original['created'], hasLength(2));
        expect(original['refused'], [containsPair('rowIndex', 2)]);
        final people = await db.people();
        final points = await db.importedContactPoints();

        _expectReplayRejected(await submit([contacts.first, submitted.last]));
        final replay = await submit(contacts);
        expect(await db.people(), people);
        expect(await db.importedContactPoints(), points);
        _expectReplayRejected(replay);
      });

      for (final merge in [false, true]) {
        test(
          'a ${merge ? 'merged' : 'deleted'} person invalidates the replay',
          () async {
            final original = await importCreated(contacts);
            expect(original, hasLength(2));
            final id = original.first['id']! as String;
            if (merge) {
              await db.markMerged(id);
              expect(
                await db.people(),
                contains(
                  allOf(
                    containsPair('id', id),
                    containsPair('merged_at', isNotNull),
                  ),
                ),
              );
            } else {
              final deleted = await api.delete(id);
              expect(deleted['errors'], isNull, reason: jsonEncode(deleted));
              expect(deleted['data'], containsPair('phantomDelete', true));
              expect(
                (await db.people()).map((row) => row['id']),
                isNot(contains(id)),
              );
            }
            final people = await db.people();
            final points = await db.importedContactPoints();

            final replay = await submit(contacts);
            expect(await db.people(), people);
            expect(await db.importedContactPoints(), points);
            _expectReplayRejected(replay);
          },
        );
      }

      test('a first chunk failure rolls back and a later failure reports saved '
          'rows for replay with the original selection', () async {
        await db.failOnContact(5);
        final firstChunkFailure = await api.importContacts(
          _numberedContacts(25),
          clientOpId: 'first-chunk-failure',
          selection: _outcome,
        );
        expect(await db.failedInsertAttempted(), isTrue);
        expect(firstChunkFailure['errors'], isNotEmpty);
        expect(await db.people(), isEmpty);

        await db.refuseContact(25);
        final selection = _numberedContacts(45);
        final pending = selection.skip(20).map((row) => row.name).toList();
        final partialReply = await submit(selection);
        expect(
          await db.failedInsertAttempted(),
          isTrue,
          reason: jsonEncode(partialReply),
        );
        final firstChunk = await db.people();
        final firstChunkIds = firstChunk.map((row) => row['id']).toSet();
        final firstChunkPoints = await db.importedContactPoints();
        expect(
          firstChunk.map((row) => row['display_name']),
          selection.take(20).map((row) => row.name),
        );
        expect(firstChunkPoints, hasLength(20));
        expect(firstChunkPoints.map((row) => row.first).toSet(), firstChunkIds);
        final chunkRecords = await db.importChunks();
        expect(chunkRecords.keys, [(op, 0)]);
        expect(chunkRecords[(op, 0)], firstChunkIds);

        // Keep the fault active so even an incorrectly accepted retry rolls
        // back and leaves the original selection available for the next call.
        final changedTail = await submit([
          ...selection.take(20),
          _contact('Replacement contact'),
          ...selection.skip(21),
        ]);
        expect(await db.people(), firstChunk);
        expect(await db.importedContactPoints(), firstChunkPoints);
        await db.connection.execute(
          'DROP TRIGGER refuse_contact_import ON public.phantom',
        );

        final resumed = await importCreated(selection);
        final people = await db.people();
        expect(
          people.map((row) => row['display_name']),
          selection.map((row) => row.name),
        );
        expect(people.map((row) => row['merged_at']), everyElement(isNull));
        expect(
          resumed.map((row) => row['rowIndex']),
          List.generate(45, (i) => i),
        );
        expect(resumed.map((row) => row['id']), people.map((row) => row['id']));
        expect(
          resumed.take(20).map((row) => row['id']),
          firstChunk.map((row) => row['id']),
        );
        final added = people.where((row) => !firstChunkIds.contains(row['id']));
        expect(added.map((row) => row['display_name']), pending);
        expect(
          added.map((row) => row['id']),
          resumed.skip(20).map((row) => row['id']),
        );
        final points = await db.importedContactPoints();
        expect(
          points.where((row) => firstChunkIds.contains(row.first)),
          firstChunkPoints,
        );
        expect(
          points
              .where((row) => !firstChunkIds.contains(row.first))
              .map((row) => row.first),
          unorderedEquals(added.map((row) => row['id'])),
        );

        _expectReplayRejected(changedTail);

        final partial = _expectImported(partialReply);
        expect(
          partial['created'],
          unorderedEquals([
            for (final (index, row) in firstChunk.indexed)
              allOf(
                containsPair('rowIndex', index),
                containsPair('id', row['id']),
              ),
          ]),
        );
        const otherRefusals = [
          'Remove someone not on Tentura yet first.',
          'Contact name must be at least 3 characters long',
          'Email must be at most 254 characters long',
          'Phone must be at most 64 characters long',
        ];
        expect(
          partial['refused'],
          unorderedEquals([
            for (var index = 20; index < selection.length; index++)
              allOf(
                containsPair('rowIndex', index),
                containsPair(
                  'message',
                  allOf(
                    matches(RegExp('try again', caseSensitive: false)),
                    isNot(isIn(otherRefusals)),
                  ),
                ),
              ),
          ]),
        );
      });

      // Exercise operation expiry independently of email deduplication.
      final phoneContacts = [
        _contact('Anna', phone: _phone),
        _contact('Boris', phone: '+123456789'),
      ];

      test('replays a 23-hour-old chunk and creates new IDs for a '
          '25-hour-old chunk', () async {
        const recent = 'recent-import';
        final original = await importCreated(phoneContacts);
        final recentBody = await api.importContacts(
          phoneContacts,
          clientOpId: recent,
          selection: _outcome,
        );
        final recentCreated = _expectImported(recentBody)['created'];
        expect(recentCreated, hasLength(2));
        expect(await db.people(), hasLength(4));
        await db.backdateImportChunk(op, hours: 25);
        await db.backdateImportChunk(recent, hours: 23);

        final replay = _expectImported(
          await api.importContacts(
            phoneContacts,
            clientOpId: recent,
            selection: _outcome,
          ),
        );
        expect(replay['created'], recentCreated);
        expect(await db.people(), hasLength(4));

        final fresh = await importCreated(phoneContacts);
        final previousIds = original.map((row) => row['id']).toSet();
        expect(fresh, hasLength(2));
        expect(fresh.map((row) => row['rowIndex']), [0, 1]);
        expect(
          fresh.map((row) => row['id']).toSet().intersection(previousIds),
          isEmpty,
        );
        expect(await db.people(), hasLength(6));
      });

      test(
        'a new import removes only expired records for earlier imports',
        () async {
          const recent = 'recent-import';
          const next = 'next-import';
          expect(await importCreated(phoneContacts), hasLength(2));
          _expectImported(
            await api.importContacts(phoneContacts, clientOpId: recent),
          );
          final before = await db.importChunks();
          expect(before.keys, unorderedEquals([(op, 0), (recent, 0)]));
          await db.backdateImportChunk(op, hours: 25);
          await db.backdateImportChunk(recent, hours: 23);

          _expectImported(
            await api.importContacts(phoneContacts, clientOpId: next),
          );
          final after = await db.importChunks();
          expect(after.keys, unorderedEquals([(recent, 0), (next, 0)]));
          expect(after[(recent, 0)], before[(recent, 0)]);
          expect(after[(next, 0)], hasLength(2));
          expect(await db.people(), hasLength(6));
        },
      );

      test(
        'scheduled cleanup preserves recent chunks and imported people',
        () async {
          const recent = 'recent-import';
          expect(await importCreated(phoneContacts), hasLength(2));
          _expectImported(
            await api.importContacts(phoneContacts, clientOpId: recent),
          );
          final before = await db.importChunks();
          final people = await db.people();
          expect(before.keys, unorderedEquals([(op, 0), (recent, 0)]));
          expect(people, hasLength(4));
          await db.backdateImportChunk(op, hours: 25);
          await db.backdateImportChunk(recent, hours: 23);

          await worker.tick().timeout(const Duration(seconds: 12));

          expect(await db.importChunks(), {(recent, 0): before[(recent, 0)]});
          expect(await db.people(), people);
        },
      );
    });

    group('45 contacts are committed in three groups of 20, 20 and 5', () {
      for (final keepContacts in [false, true]) {
        test(
          keepContacts
              ? 'every email has its own hash and normalized address'
              : 'every email has its own hash and a null address',
          () async {
            await db.recordInsertTransactions();
            final contacts = _numberedContacts(45);
            final names = contacts.map((row) => row.name).toList();
            final input = [
              for (final row in contacts)
                _contact(
                  row.name,
                  email: '  ${row.emails.single.toUpperCase()} ',
                ),
            ];

            _expectImported(
              await api.importContacts(input, keepContacts: keepContacts),
            );

            final people = await db.people();
            expect(people.map((row) => row['display_name']), names);
            expect(people.map((row) => row['owner_id']), everyElement(_owner));
            expect(people.map((row) => row['merged_at']), everyElement(isNull));
            expect(await db.committedNamesByTransaction(), [
              names.sublist(0, 20),
              names.sublist(20, 40),
              names.sublist(40),
            ]);
            for (final (index, person) in people.indexed) {
              final id = person['id']! as String;
              expect(await db.contactPoints(id), [
                _expectedEmailPoint(
                  contacts[index].emails.single,
                  keep: keepContacts,
                ),
              ], reason: 'Saved email for ${names[index]}');
            }
          },
        );
      }
    });

    group('Contact import limits and multiple details', () {
      test('accepts 1000 rows and rejects 1001 before saving any', () async {
        List<_Contact> rows(int count) => [
          for (var i = 0; i < count; i++) _contact('Imported person ${i + 1}'),
        ];
        final atLimit = rows(1000);

        // Isolate the per-import bound from the owner's active-map quota.
        // All writes still go through the production PostgreSQL repository.
        final repository = getIt<PhantomRepositoryPort>();
        await getIt.resetLazySingleton<PhantomCase>();
        getIt.pushNewScope(
          init: (scope) => scope.registerSingleton<PhantomRepositoryPort>(
            _RepositoryWithAvailableCapacity(repository),
          ),
        );
        late final Map<String, Object?> result;
        try {
          result = _expectImported(
            await api.importContacts(atLimit, selection: _outcome),
          );
        } finally {
          await getIt.popScope();
          await getIt.resetLazySingleton<PhantomCase>();
        }

        final created = (result['created']! as List<Object?>)
            .cast<Map<String, Object?>>();
        expect(created, hasLength(1000));
        expect(result['refused'], isEmpty);
        expect(
          created.map((row) => row['rowIndex']),
          unorderedEquals(List.generate(1000, (index) => index)),
        );
        expect(
          (await db.people()).map((row) => (row['id'], row['display_name'])),
          unorderedEquals([
            for (final row in created)
              (row['id'], atLimit[row['rowIndex']! as int].name),
          ]),
        );

        await db.reset();
        await db.seedActivePeople(1);
        final before = await db.ownerPhantomCount();
        final overLimit = await api.importContacts(rows(1001));
        expect(
          {
            'errors': overLimit['errors'],
            'count': await db.ownerPhantomCount(),
          },
          {
            'errors': contains(
              containsPair(
                'message',
                allOf(
                  matches(RegExp(r'\b1[,.\s]?000\b')),
                  matches(RegExp(r'\bcontacts?\b', caseSensitive: false)),
                  matches(RegExp(r'\bimport\b', caseSensitive: false)),
                ),
              ),
            ),
            'count': before,
          },
        );
      });

      for (final field in ['email', 'phone']) {
        test('refuses only the row with an overlong $field', () async {
          final isEmail = field == 'email';
          final maxEmail = '${'a' * 242}@example.com';
          final maxPhone = '+${'5' * 63}';
          final result = _expectImported(
            await api.importContacts(
              [
                _contact('First Valid', email: maxEmail, phone: maxPhone),
                _contact(
                  'Overlong Detail',
                  email: isEmail ? 'b$maxEmail' : 'rejected@example.com',
                  phone: isEmail ? _phone : '${maxPhone}6',
                ),
                _contact('Last Valid'),
              ],
              keepContacts: true,
              selection: _outcome,
            ),
          );
          final people = await db.people();
          final points = await db.connection.execute('''
SELECT p.display_name, c.kind, c.value
FROM public.phantom_contact_point AS c
JOIN public.phantom AS p ON p.id = c.phantom_id
ORDER BY p.display_name, c.kind
''');
          expect(
            {
              'refused': result['refused'],
              'created': result['created'],
              'names': people.map((person) => person['display_name']).toList(),
              'points': points.map((row) => row.toList()).toList(),
            },
            {
              'refused': [
                {
                  'rowIndex': 1,
                  'message': isEmail
                      ? 'Email must be at most 254 characters long'
                      : 'Phone must be at most 64 characters long',
                },
              ],
              'created': unorderedEquals([
                allOf(
                  containsPair('rowIndex', 0),
                  containsPair('id', isNotEmpty),
                ),
                allOf(
                  containsPair('rowIndex', 2),
                  containsPair('id', isNotEmpty),
                ),
              ]),
              'names': ['First Valid', 'Last Valid'],
              'points': [
                ['First Valid', 'email', maxEmail],
                ['First Valid', 'phone', maxPhone],
              ],
            },
          );
        });
      }

      for (final keep in [true, false]) {
        test(
          keep
              ? 'keeps both email addresses and both phone numbers for one person'
              : 'keeps both email hashes without addresses and discards phones',
          () async {
            const emails = ['home@example.com', 'work@example.com'];
            const phones = ['+3155550101', '+3155550102'];
            final result = _expectImported(
              await api.importDetails(emails, phones, keepContacts: keep),
            );
            expect(result['refused'], isEmpty);
            final id = (await db.people()).single['id']! as String;
            expect(result['created'], [
              allOf(containsPair('rowIndex', 0), containsPair('id', id)),
            ]);
            expect(
              await db.contactPoints(id),
              unorderedEquals([
                for (final email in emails)
                  _expectedEmailPoint(email, keep: keep),
                if (keep)
                  for (final phone in phones) _expectedPhonePoint(phone),
              ]),
            );
          },
        );
      }

      test('keeps the first ten distinct details of each kind', () async {
        final emails = List.generate(
          12,
          (index) => 'address$index@example.com',
        );
        final phones = List.generate(12, (index) => '+31555501$index');
        final result = _expectImported(
          await api.importDetails(
            [
              emails.first,
              '  ${emails.first.toUpperCase()} ',
              ...emails.skip(1),
            ],
            phones,
            keepContacts: true,
          ),
        );
        expect(result['refused'], isEmpty);
        final id = (await db.people()).single['id']! as String;
        expect(result['created'], [containsPair('id', id)]);
        expect(
          await db.contactPoints(id),
          unorderedEquals([
            for (final email in emails.take(10))
              _expectedEmailPoint(email, keep: true),
            for (final phone in phones.take(10)) _expectedPhonePoint(phone),
          ]),
        );
      });

      test(
        'reports an existing Tentura account matched by a second email',
        () async {
          const email = 'registered@example.com';
          await db.verifyOtherEmail(email);
          final result = _expectImported(
            await api.importDetails(
              ['unregistered@example.com', email],
              const [],
              keepContacts: false,
            ),
          );
          expect(result['refused'], isEmpty);
          final id = (await db.people()).single['id']! as String;
          expect(result['created'], [
            allOf(
              containsPair('rowIndex', 0),
              containsPair('id', id),
              containsPair('alreadyOnTentura', true),
            ),
          ]);
        },
      );
    });

    test(
      'repeat imports add people to the same private Imported tag',
      () async {
        expect(await db.importedTags(_owner), isEmpty);
        // The importer's tag is independent of another person's same-named tag.
        await db.seedOtherImportedTag();

        _expectImported(
          await api.importContacts([
            _contact('Anna'),
            _contact('Boris'),
            _contact('Clara'),
          ]),
        );

        final tags = await db.importedTags(_owner);
        expect(tags, hasLength(1));
        final tag = tags.single;
        expect(await db.tagMemberNames(tag), ['Anna', 'Boris', 'Clara']);

        _expectImported(
          await api.importContacts([
            _contact('Diana'),
            _contact('Elena'),
          ]),
        );

        expect(await db.importedTags(_owner), [tag]);
        expect(await db.tagMemberNames(tag), [
          'Anna',
          'Boris',
          'Clara',
          'Diana',
          'Elena',
        ]);
        expect(
          await db.tagMemberNames((await db.importedTags(_other)).single),
          isEmpty,
        );
      },
    );

    Future<void> expectNoPinsOrInvitations() async {
      final attachments = await db.connection.execute('''
SELECT 'pin', p.id
FROM public.phantom AS p
JOIN public.constellation_anchor AS a
  ON a.phantom_id = p.id OR a.target_id = p.id
UNION ALL
SELECT 'invite', p.id
FROM public.phantom AS p
JOIN public.invitation AS i ON i.phantom_id = p.id
''');
      expect(attachments, isEmpty);
    }

    test('imported people start without pins or invitations', () async {
      _expectImported(await api.importContacts(_numberedContacts(3)));

      expect(await db.people(), hasLength(3));
      await expectNoPinsOrInvitations();
    });

    group('Extended contact imports', () {
      const op = 'contacts-with-details';
      const tags = ['PT000000000001', 'PT000000000002'];
      const foreign = 'PT000000000003';
      const outcome = 'created { rowIndex id } refused { rowIndex message }';
      const withExisting = '$outcome existing { rowIndex id }';

      Future<void> seedTag(String owner, String id) async {
        await db.connection.executeWithOwnerScopes(
          [owner],
          Sql.named('''
INSERT INTO public.person_tag (id, owner_id, name, glyph, color, ord)
VALUES (@id, @owner, @id, 'T', 0, 0)
'''),
          parameters: {'owner': owner, 'id': id},
        );
      }

      List<Map<String, Object?>> rows(int count) => [
        for (final contact in _numberedContacts(count))
          {
            'name': contact.name,
            'emails': contact.emails,
            'note': 'Note for ${contact.name}',
            'tagIds': tags,
            'capabilities': ['translation'],
          },
      ];

      Future<Map<String, Object?>> submit(int count) => api.importRows(
        rows(count),
        keepContacts: false,
        clientOpId: op,
        selection: outcome,
      );

      // Compare all saved rows, not just those joined to surviving phantoms.
      Future<List<String>> expectSavedRows(int count) async {
        final people = await db.people();
        final contacts = _numberedContacts(count);
        expect(
          people.map((p) => p['display_name']),
          contacts.map((c) => c.name),
        );
        expect(people.map((p) => p['owner_id']), everyElement(_owner));
        final ids = people.map((p) => p['id']! as String).toList();
        final imported = (await db.importedTags(_owner)).single;
        final details = await db.connection.execute('''
SELECT 'note', owner_id, subject_phantom_id, body FROM public.person_note
UNION ALL
SELECT 'tag', owner_id, phantom_id, tag_id FROM public.phantom_tag_member
UNION ALL
SELECT 'capability', owner_id, phantom_id, tag_slug FROM public.phantom_capability_label
''');
        expect(
          details,
          unorderedEquals([
            for (final (index, id) in ids.indexed) ...[
              ['note', _owner, id, 'Note for ${contacts[index].name}'],
              for (final tag in [...tags, imported]) ['tag', _owner, id, tag],
              ['capability', _owner, id, 'translation'],
            ],
          ]),
        );
        expect(
          await db.importedContactPoints(),
          unorderedEquals([
            for (final (index, id) in ids.indexed)
              [
                id,
                'email',
                null,
                _expectedEmailPoint(contacts[index].emails.single)['hash'],
                _newestKeyVersion,
              ],
          ]),
        );
        return ids;
      }

      group('Notes, tags and capabilities', () {
        setUp(() async {
          for (final id in tags) {
            await seedTag(_owner, id);
          }
        });

        test(
          'one chunk saves a note, two tags and a capability for the returned id',
          () async {
            final result = _expectImported(await submit(1));
            final [id] = await expectSavedRows(1);
            expect(result['created'], [
              {'rowIndex': 0, 'id': id},
            ]);
            expect(await db.importChunks(), {
              (op, 0): {id},
            });
          },
        );

        test(
          'people with private details start without pins, invitations or photos',
          () async {
            final result = _expectImported(await submit(3));
            expect(result['created'], hasLength(3));
            await expectSavedRows(3);
            await expectNoPinsOrInvitations();
            expect(
              await db.connection.execute(
                'SELECT subject_phantom_id FROM public.person_private_avatar '
                'WHERE subject_phantom_id IS NOT NULL',
              ),
              isEmpty,
            );
          },
        );

        test(
          'a foreign tag rejects the whole selection before any chunk is saved',
          () async {
            await seedTag(_other, foreign);
            // A schema that rejects every tagIds input must not satisfy this test.
            final control = _expectImported(
              await api.importRows([
                {'name': 'Tagged person', 'tagIds': tags},
              ], keepContacts: false),
            );
            expect(control['created'], hasLength(1));
            expect(await db.tagMemberNames(tags.first), ['Tagged person']);
            final before = await db.people();
            final selection = [
              for (final contact in _numberedContacts(20))
                {'name': contact.name, 'tagIds': tags},
              {
                'name': 'Foreign tag',
                'tagIds': [foreign],
              },
            ];
            final reply = await api.importRows(
              selection,
              keepContacts: false,
              clientOpId: op,
            );
            // A foreign tag is absent from the caller's private tag list.
            final code = const PeopleTagsExceptionCodes(
              PeopleTagsExceptionCode.tagNotFound,
            ).codeNumber;
            expect(
              reply['errors'],
              contains(
                containsPair('extensions', containsPair('code', '$code')),
              ),
              reason: jsonEncode(reply),
            );
            expect(await db.people(), before);
            expect(await db.importChunks(), isEmpty);
            expect(await db.tagMemberNames(foreign), isEmpty);
          },
        );

        Future<List<String>> interruptImport() async {
          await db.failOnContact(25);
          final reply = await submit(25);
          expect(
            await db.failedInsertAttempted(),
            isTrue,
            reason: (reply['errors'] as List<Object?>?)?.first.toString(),
          );
          final partial = _expectImported(reply);
          expect(partial['refused'], [
            for (var i = 20; i < 25; i++) containsPair('rowIndex', i),
          ]);
          final ids = await expectSavedRows(20);
          expect(await db.importChunks(), {(op, 0): ids.toSet()});
          return ids;
        }

        test(
          'a failed chunk rolls back its people and details but keeps earlier ones',
          () async {
            await interruptImport();
          },
        );

        test(
          'resuming a failed import replays committed ids and saves each detail once',
          () async {
            final first = await interruptImport();
            await db.connection.execute(
              'DROP TRIGGER refuse_contact_import ON public.phantom',
            );
            final result = _expectImported(await submit(25));
            final ids = await expectSavedRows(25);
            expect(ids.take(20), first);
            expect(result['created'], [
              for (final (index, id) in ids.indexed)
                {'rowIndex': index, 'id': id},
            ]);
            expect(result['refused'], isEmpty);
            expect(await db.importChunks(), {
              (op, 0): first.toSet(),
              (op, 1): ids.skip(20).toSet(),
            });
          },
        );
      });

      test('emoji is stored only for the row that supplies it', () async {
        final result = _expectImported(
          await api.importRows([
            {'name': 'Fox', 'emoji': '🦊'},
            {'name': 'Hare'},
          ], keepContacts: false),
        );
        expect(result['created'], hasLength(2));
        expect(
          await db.connection.execute(
            'SELECT display_name, emoji FROM public.phantom ORDER BY display_name',
          ),
          [
            ['Fox', '🦊'],
            ['Hare', null],
          ],
        );
      });

      Future<Map<String, Object?>> importEmail(
        String email, {
        String owner = _owner,
        bool first = false,
      }) async => _expectImported(
        await api.importRows(
          [
            {
              'name': first ? 'Original' : 'Different name',
              'emails': [email],
            },
          ],
          owner: owner,
          keepContacts: false,
          clientOpId: first ? 'first' : 'second',
          selection: first ? outcome : withExisting,
        ),
      );

      Future<String> firstImport(String email) async {
        final result = await importEmail(email, first: true);
        final id = (await db.people()).single['id']! as String;
        expect(result['created'], [
          {'rowIndex': 0, 'id': id},
        ]);
        expect(await db.contactPoints(id), [_expectedEmailPoint(email)]);
        return id;
      }

      for (final (label, original, repeated) in [
        ('the same email', 'a@example.com', 'a@example.com'),
        (
          'a case variant of the email',
          'alice@example.com',
          'Alice@Example.COM',
        ),
      ]) {
        test('$label returns the existing id under a new operation', () async {
          final id = await firstImport(original);
          final before = await db.people();
          final result = await importEmail(repeated);
          expect(result, {
            'created': isEmpty,
            'refused': isEmpty,
            'existing': [
              {'rowIndex': 0, 'id': id},
            ],
          });
          expect(await db.people(), before);
          expect(await db.ownerPhantomCount(), 1);
        });
      }

      test(
        'another owner creates a different person for the same email',
        () async {
          const email = 'x@example.com';
          final id = await firstImport(email);
          final original = (await db.people()).single;
          final result = await importEmail(email, owner: _other);
          final people = await db.people();
          expect(people.where((p) => p['owner_id'] == _owner), [original]);
          final otherId =
              people.singleWhere((p) => p['owner_id'] == _other)['id']!
                  as String;
          expect(otherId, isNot(id));
          expect(result, {
            'created': [
              {'rowIndex': 0, 'id': otherId},
            ],
            'refused': isEmpty,
            'existing': isEmpty,
          });
          expect(await db.contactPoints(id), [_expectedEmailPoint(email)]);
          expect(await db.contactPoints(otherId), [_expectedEmailPoint(email)]);
        },
      );
    });

    test('names are trimmed before being cut to 32 characters', () async {
      const name = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmn';

      _expectImported(
        await api.importContacts([
          _contact('  Anna Karenina  '),
          _contact('  $name  '),
        ]),
      );

      expect(
        (await db.people()).map((row) => row['display_name']),
        unorderedEquals(['Anna Karenina', name.substring(0, 32)]),
      );
    });

    test(
      'a short trimmed name is reported and uses no available place',
      () async {
        await db.seedActivePeople(198);
        final body = await api.importContacts(
          [
            _contact('Ana'),
            _contact(' Al '),
            _contact('Boris'),
          ],
          selection: 'refused { message }',
        );

        final result = _expectImported(body);
        expect(result['refused'], [
          containsPair(
            'message',
            allOf(
              matches(RegExp(r'\S')),
              isNot(matches(RegExp('phantom', caseSensitive: false))),
            ),
          ),
        ]);
        final people = await db.people();
        expect(people.where((row) => row['merged_at'] == null), hasLength(200));
        expect(
          people
              .map((row) => row['display_name'])
              .where((name) => name != 'Existing'),
          ['Ana', 'Boris'],
        );
      },
    );

    test(
      'the first contacts fill the remaining places and a full map gains none',
      () async {
        await db.seedActivePeople(195);
        final contacts = _numberedContacts(10);

        _expectImported(await api.importContacts(contacts));

        final after = await db.people();
        expect(after.where((row) => row['merged_at'] == null), hasLength(200));
        expect(
          after
              .map((row) => row['display_name'])
              .where((name) => name != 'Existing'),
          contacts.take(5).map((row) => row.name),
        );
        expect(after.map((row) => row['owner_id']), everyElement(_owner));

        final fullReply = await api.importContacts(
          _numberedContacts(3, startAt: 11),
        );
        if (fullReply['errors'] == null) {
          _expectImported(fullReply);
        } else {
          expect(fullReply['errors'], [
            anyOf(
              containsPair('message', 'phantom_cap_reached'),
              containsPair(
                'extensions',
                anyOf(
                  containsPair('code', 'phantom_cap_reached'),
                  containsPair('reason', 'phantom_cap_reached'),
                ),
              ),
            ),
          ], reason: jsonEncode(fullReply));
        }
        expect(await db.people(), after);
      },
    );

    test(
      'batch import fills the last five places at the default and raised caps',
      () async {
        final contacts = _numberedContacts(10);
        for (final cap in [200, 300]) {
          if (cap == 300) {
            await db.reset();
            await insertAccountLimitOverride(
              db.connection,
              _owner,
              phantomActiveCap: cap,
            );
          }
          await db.seedActivePeople(cap - 5);

          final result = _expectImported(
            await api.importContacts(contacts, selection: _outcome),
          );

          expect(
            result['created'],
            unorderedEquals([
              for (var index = 0; index < 5; index++)
                containsPair('rowIndex', index),
            ]),
            reason: 'Places filled at the cap of $cap',
          );
          expect(
            result['refused'],
            unorderedEquals([
              for (var index = 5; index < 10; index++)
                containsPair('rowIndex', index),
            ]),
            reason: 'Rows refused at the cap of $cap',
          );
          final active = (await db.people()).where(
            (row) => row['merged_at'] == null,
          );
          expect(active, hasLength(cap));
          expect(
            active
                .map((row) => row['display_name'])
                .where((name) => name != 'Existing'),
            unorderedEquals(contacts.take(5).map((contact) => contact.name)),
          );
        }
      },
    );

    for (final keepContacts in [false, true]) {
      test(
        keepContacts
            ? 'keeping details retains normalized email and unhashed phone'
            : 'discarding details leaves only the newest-version email hash',
        () async {
          _expectImported(
            await api.importContacts(
              [
                _contact('Anna', email: '  Anna@Example.COM ', phone: _phone),
              ],
              keepContacts: keepContacts,
            ),
          );

          final id = (await db.people()).single['id']! as String;
          expect(await db.contactPoints(id), [
            _expectedEmailPoint(_normalizedEmail, keep: keepContacts),
            if (keepContacts)
              {
                'kind': 'phone',
                'value': _phone,
                'hash': null,
                'hmac_key_version': null,
              },
          ]);
        },
      );
    }

    test(
      'the Field returns retained contact details only to the importing owner',
      () async {
        final saved = _expectImported(
          await api.importContacts(
            [
              _contact(
                'Anna Lane',
                email: '  Anna@Example.COM ',
                phone: _phone,
              ),
            ],
            keepContacts: true,
            clientOpId: 'original',
            selection: _outcome,
          ),
        );
        expect(saved['refused'], isEmpty);
        final id = (saved['created']! as List<Object?>).single! as Map;
        final personId = id['id'];
        expect(personId, isA<String>());

        // A separate submission (not an idempotency replay) must still refer
        // to the same person even if the client submits the repeated row.
        final repeated = _expectImported(
          await api.importRows(
            [
              {
                'name': 'Anna Lane',
                'emails': [_normalizedEmail],
                'phones': [_phone],
              },
            ],
            keepContacts: true,
            clientOpId: 'repeat',
            selection: '$_outcome existing { rowIndex id }',
          ),
        );
        expect(repeated, {
          'created': isEmpty,
          'refused': isEmpty,
          'existing': [
            {'rowIndex': 0, 'id': personId},
          ],
        });
        expect(await db.ownerPhantomCount(), 1);

        const discardedEmail = 'discarded@example.test';
        const discardedPhone = '+15555550199';
        final discarded = _expectImported(
          await api.importContacts(
            [
              _contact(
                'Boris Lane',
                email: discardedEmail,
                phone: discardedPhone,
              ),
            ],
            clientOpId: 'without-private-details',
            selection: _outcome,
          ),
        );
        expect(discarded['refused'], isEmpty);
        final discardedPerson =
            (discarded['created']! as List<Object?>).single!
                as Map<String, Object?>;
        final discardedId = discardedPerson['id'];
        expect(discardedId, isA<String>());

        await db.stubEmptyMeritRankScores();
        // Connect both accounts through the same public action people use.
        for (final (viewer, peer) in [(_owner, _other), (_other, _owner)]) {
          final reply = await api._post(
            'mutation Connect { userSubscribe(objectId: ${jsonEncode(peer)}) }',
            owner: viewer,
          );
          expect(reply['errors'], isNull, reason: jsonEncode(reply));
          expect(reply['data'], {'userSubscribe': 1});
        }

        Future<Map<String, Object?>> readField(
          String viewer,
          String query,
        ) async {
          final reply = await api._post(query, owner: viewer);
          expect(reply['errors'], isNull, reason: jsonEncode(reply));
          final data = reply['data']! as Map<String, Object?>;
          return data['constellationField']! as Map<String, Object?>;
        }

        final sharedRows = unorderedEquals([
          {'id': personId, 'displayName': 'Anna Lane'},
          {'id': discardedId, 'displayName': 'Boris Lane'},
        ]);
        // Verify the trust setup even before the details fields exist.
        final sharedField = await readField(_other, '''
query SharedImportedPeople {
  constellationField(projection: FULL) {
    foreignPhantoms { id displayName }
  }
}
''');
        expect(sharedField['foreignPhantoms'], sharedRows);

        const details = '''
query ImportedPersonDetails {
  constellationField(projection: FULL) {
    phantoms { id displayName emails phones }
    foreignPhantoms { id displayName }
  }
}
''';
        final ownerField = await readField(_owner, details);
        expect(
          ownerField['phantoms'],
          unorderedEquals([
            {
              'id': personId,
              'displayName': 'Anna Lane',
              'emails': [_normalizedEmail],
              'phones': [_phone],
            },
            {
              'id': discardedId,
              'displayName': 'Boris Lane',
              'emails': anyOf(isNull, isEmpty),
              'phones': anyOf(isNull, isEmpty),
            },
          ]),
        );
        for (final detail in [discardedEmail, discardedPhone]) {
          expect(jsonEncode(ownerField), isNot(contains(detail)));
        }
        final otherField = await readField(_other, details);
        expect(otherField['phantoms'], isEmpty);
        expect(otherField['foreignPhantoms'], sharedRows);
        for (final detail in [
          _normalizedEmail,
          _phone,
          discardedEmail,
          discardedPhone,
        ]) {
          expect(jsonEncode(otherField), isNot(contains(detail)));
        }
      },
    );

    test('a first import initializes the owner’s first-seen state', () async {
      expect(await db.initializedViewers(), isEmpty);

      _expectImported(await api.importContacts(_numberedContacts(1)));

      expect(await db.people(), hasLength(1));
      expect(await db.initializedViewers(), [_owner]);
    });

    test(
      'deleting an imported person removes all of their saved contact points',
      () async {
        _expectImported(
          await api.importContacts(
            [
              _contact('Anna', email: _normalizedEmail, phone: _phone),
              _contact('Boris', email: 'boris@example.com'),
            ],
            keepContacts: true,
          ),
        );
        final [anna, boris] = (await db.people())
            .map((row) => row['id']! as String)
            .toList();
        expect(
          (await db.contactPoints(anna)).map((point) => point['kind']),
          ['email', 'phone'],
        );
        final untouched = await db.contactPoints(boris);
        expect(untouched, hasLength(1));

        final body = await api.delete(anna);
        expect(body['errors'], isNull, reason: jsonEncode(body));
        expect(body['data'], containsPair('phantomDelete', true));

        expect((await db.people()).map((row) => row['id']), [boris]);
        expect(await db.contactPoints(anna), isEmpty);
        expect(await db.contactPoints(boris), untouched);
        final cascade = await db.connection.execute('''
SELECT EXISTS (
  SELECT 1
  FROM pg_catalog.pg_constraint
  WHERE conrelid = 'public.phantom_contact_point'::regclass
    AND confrelid = 'public.phantom'::regclass
    AND contype = 'f' AND confdeltype = 'c' AND convalidated
)
''');
        expect(cascade.single.single, isTrue);
      },
    );

    test('saved contact details stay outside the Hasura API', () async {
      final storage = await db.connection.execute(
        "SELECT to_regclass('public.phantom_contact_point') IS NOT NULL",
      );
      expect(
        storage.single.single,
        isTrue,
        reason: 'The migrated database must have private contact storage.',
      );
      final document =
          jsonDecode(
                File('../../hasura/metadata.json').readAsStringSync(),
              )
              as Map<String, Object?>;
      final metadata = document['metadata']! as Map<String, Object?>;
      expect(metadata['sources'], isNotEmpty);
      expect(jsonEncode(metadata), isNot(contains('phantom_contact_point')));
    });

    test('stored email hashes have an index for matching lookups', () async {
      final indexes = await db.connection.execute('''
SELECT idx.indexrelid
FROM pg_catalog.pg_index AS idx
JOIN pg_catalog.pg_attribute AS attr
  ON attr.attrelid = idx.indrelid AND attr.attnum = idx.indkey[0]
WHERE idx.indrelid = to_regclass('public.phantom_contact_point')
  AND attr.attname = 'match_hmac'
  AND idx.indisvalid AND idx.indisready
''');
      expect(
        indexes,
        isNotEmpty,
        reason: 'Contact storage must index match_hmac as a lookup key.',
      );
    });

    test(
      'a failure within the second chunk preserves only the first chunk',
      () async {
        await db.failOnContact(25);
        final contacts = _numberedContacts(45);

        final reply = await api.importContacts(contacts);

        expect(
          await db.failedInsertAttempted(),
          isTrue,
          reason: jsonEncode(reply),
        );
        final people = await db.people();
        final savedNames = contacts.take(20).map((row) => row.name).toList();
        expect(people.map((row) => row['display_name']), savedNames);
        expect(people.map((row) => row['owner_id']), everyElement(_owner));
        expect(
          await db.tagMemberNames((await db.importedTags(_owner)).single),
          savedNames,
        );
        for (final (index, person) in people.indexed) {
          final id = person['id']! as String;
          expect(await db.contactPoints(id), [
            _expectedEmailPoint(contacts[index].emails.single),
          ], reason: 'Saved contact details for ${savedNames[index]}');
        }
      },
    );
  }, skip: skip);
}

typedef _Contact = ({
  String name,
  List<String> emails,
  List<String> phones,
});

_Contact _contact(
  String name, {
  String? email,
  List<String>? emails,
  String? phone,
}) => (
  name: name,
  emails: emails ?? [?email],
  phones: [?phone],
);

Map<String, Object?> _expectedEmailPoint(String email, {bool keep = false}) => {
  'kind': 'email',
  'value': keep ? email : null,
  'hash': Hmac(
    sha256,
    utf8.encode(_newestKey),
  ).convert(utf8.encode(email)).toString(),
  'hmac_key_version': _newestKeyVersion,
};

const _outcome =
    'created { rowIndex id alreadyOnTentura } refused { rowIndex message }';

Map<String, Object?> _expectedPhonePoint(String phone) => {
  'kind': 'phone',
  'value': phone,
  'hash': null,
  'hmac_key_version': null,
};

List<_Contact> _numberedContacts(int count, {int startAt = 1}) => [
  for (var i = startAt; i < startAt + count; i++)
    _contact(
      'Import contact ${i.toString().padLeft(2, '0')}',
      email: 'contact$i@example.com',
    ),
];

Map<String, Object?> _expectImported(Map<String, Object?> body) {
  expect(body['errors'], isNull, reason: jsonEncode(body));
  final data = body['data'];
  expect(data, containsPair(_batch, isA<Map<String, Object?>>()));
  return (data! as Map<String, Object?>)[_batch]! as Map<String, Object?>;
}

void _expectReplayRejected(Map<String, Object?> reply) {
  final code = const GeneralExceptionCodes(
    GeneralExceptionCode.idWrongException,
  ).codeNumber;
  expect(
    reply['errors'],
    contains(containsPair('extensions', containsPair('code', '$code'))),
    reason: jsonEncode(reply),
  );
  expect(reply['data'], isNull, reason: jsonEncode(reply));
}

final class _ImportApi {
  const _ImportApi(this._controller);

  final GraphqlController _controller;

  Future<Map<String, Object?>> importContacts(
    List<_Contact> contacts, {
    bool keepContacts = false,
    String? clientOpId,
    String selection = '__typename',
  }) {
    final rows = [
      for (final contact in contacts)
        [
          'name: ${jsonEncode(contact.name)}',
          if (contact.emails.isNotEmpty)
            'emails: ${jsonEncode(contact.emails)}',
          if (contact.phones.isNotEmpty)
            'phones: ${jsonEncode(contact.phones)}',
        ].join(', '),
    ].map((row) => '{$row}').join(', ');
    final operation = clientOpId == null
        ? ''
        : ', clientOpId: ${jsonEncode(clientOpId)}';
    return _post('''
mutation ImportContacts {
  $_batch(rows: [$rows], keepContacts: $keepContacts$operation) { $selection }
}
''');
  }

  Future<Map<String, Object?>> importDetails(
    List<String> emails,
    List<String> phones, {
    required bool keepContacts,
  }) => importRows(
    [
      {'name': 'Imported Person', 'emails': emails, 'phones': phones},
    ],
    keepContacts: keepContacts,
  );

  Future<Map<String, Object?>> importRows(
    List<Map<String, Object?>> rows, {
    required bool keepContacts,
    String? clientOpId,
    String owner = _owner,
    String selection = _outcome,
  }) {
    final operation = clientOpId == null
        ? ''
        : ', clientOpId: ${jsonEncode(clientOpId)}';
    return _post(
      '''
mutation ImportContacts(\$rows: [v2_PhantomImportContactInput!]!, \$keep: Boolean!) {
  phantomCreateBatch(rows: \$rows, keepContacts: \$keep$operation) { $selection }
}
''',
      variables: {'rows': rows, 'keep': keepContacts},
      owner: owner,
    );
  }

  Future<Map<String, Object?>> delete(String id) => _post(
    'mutation RemoveContact { phantomDelete(id: ${jsonEncode(id)}) }',
  );

  Future<Map<String, Object?>> _post(
    String query, {
    Map<String, Object?>? variables,
    String owner = _owner,
  }) async {
    final response = await _controller.handler(
      Request(
        'POST',
        Uri.parse('http://localhost/api/v2/graphql'),
        headers: {'content-type': 'application/json'},
        context: {kContextJwtKey: JwtEntity(sub: owner)},
        body: jsonEncode({
          'query': query,
          'variables': ?variables,
        }),
      ),
    );
    expect(response.statusCode, 200);
    return jsonDecode(await response.readAsString()) as Map<String, Object?>;
  }
}

final class _RepositoryWithAvailableCapacity extends Fake
    implements PhantomRepositoryPort {
  _RepositoryWithAvailableCapacity(this._repository);

  final PhantomRepositoryPort _repository;

  @override
  Future<int> countActive(OwnerGraphScope scope, String ownerId) async => 0;

  @override
  Future<void> insert(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
    required String name,
    required String? emoji,
    ConstellationAnchorPosition? position,
  }) => _repository.insert(
    scope,
    ownerId: ownerId,
    id: id,
    name: name,
    emoji: emoji,
    position: position,
  );

  @override
  Future<void> saveImportedContactPoints(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
    required ({String normalized, bool keep})? email,
    required String? keptPhone,
  }) => _repository.saveImportedContactPoints(
    scope,
    ownerId: ownerId,
    id: id,
    email: email,
    keptPhone: keptPhone,
  );
}

final class _ImportDatabase {
  const _ImportDatabase(this.connection);

  final Connection connection;

  Future<void> reset() async {
    await connection.execute('TRUNCATE TABLE public."user" CASCADE');
    for (final id in [_owner, _other]) {
      await addAccount(id);
    }
  }

  Future<void> addAccount(String id) async {
    await connection.execute(
      Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
      parameters: {'id': id, 'key': 'pk-$id'},
    );
  }

  // The disposable database has no external MeritRank service. Supply no
  // scores so visibility must come from the public reciprocal subscriptions.
  Future<void> stubEmptyMeritRankScores() async {
    await connection.execute("""
CREATE FUNCTION public.mr_mutual_scores(text, text) RETURNS TABLE (
  src text, dst text, score_value_of_src double precision,
  score_value_of_dst double precision
) LANGUAGE sql STABLE AS
  'SELECT NULL::text, NULL::text, 0::double precision, 0::double precision WHERE false'
""");
    await connection.execute("""
CREATE FUNCTION public.mr_node_score(text, text, text)
RETURNS TABLE (score_value_of_src double precision) LANGUAGE sql STABLE AS
  'SELECT 0::double precision WHERE false'
""");
  }

  Future<void> verifyOtherEmail(String email) => verifyEmail(_other, email);

  Future<void> verifyEmail(String account, String email) async {
    await connection.execute(
      Sql.named('''
INSERT INTO public.account_verified_contact
  (id, account_id, kind, value, last_source, match_hmac, hmac_key_version)
VALUES (@id, @account, 'email', @email, 'email',
        decode(@hash, 'hex'), @version)
'''),
      parameters: {
        'id': 'V${account.substring(1)}',
        'account': account,
        'email': email,
        'hash': _expectedEmailPoint(email)['hash'],
        'version': _newestKeyVersion,
      },
    );
    await connection.execute(
      Sql.named('''
INSERT INTO public.user_privacy_setting (user_id, enabled)
VALUES (@account, true)
'''),
      parameters: {'account': account},
    );
  }

  Future<void> seedContactChecks(int count) async {
    await connection.execute(
      Sql.named('''
INSERT INTO public.contact_check_usage (user_id, day, count)
VALUES (@owner, public.utc_today(), @count)
'''),
      parameters: {'owner': _owner, 'count': count},
    );
  }

  Future<List<Object?>> contactCheckUsage({String owner = _owner}) async {
    final rows = await connection.execute(
      Sql.named('''
SELECT count FROM public.contact_check_usage
WHERE user_id = @owner AND day = public.utc_today()
'''),
      parameters: {'owner': owner},
    );
    return rows.map((row) => row.single).toList();
  }

  Future<void> disableEmailDiscoverability(String account) async {
    await connection.execute(
      Sql.named('''
UPDATE public.user_privacy_setting SET enabled = false WHERE user_id = @account
'''),
      parameters: {'account': account},
    );
  }

  Future<void> block(String blocker, String blocked) async {
    await connection.executeWithOwnerScopes(
      [blocker],
      Sql.named('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@blocker, @blocked, @blocker)
'''),
      parameters: {'blocker': blocker, 'blocked': blocked},
    );
  }

  Future<List<Map<String, Object?>>> people() async {
    final rows = await connection.execute('''
SELECT id, owner_id, display_name, merged_at
FROM public.phantom
ORDER BY display_name COLLATE "C", id
''');
    return rows.map((row) => row.toColumnMap()).toList();
  }

  Future<List<List<Object?>>> importedContactPoints() async {
    final rows = await connection.execute('''
SELECT phantom_id, kind, value, encode(match_hmac, 'hex'), hmac_key_version
FROM public.phantom_contact_point
ORDER BY phantom_id, kind, value, match_hmac
''');
    return rows.map((row) => row.toList()).toList();
  }

  Future<Map<(String, int), Set<String>>> importChunks() async {
    final rows = await connection.execute(
      Sql.named('''
SELECT client_op_id, chunk_index, created_ids
FROM public.phantom_import_chunk
WHERE owner_id = @owner
'''),
      parameters: {'owner': _owner},
    );
    return {
      for (final row in rows)
        (row[0]! as String, row[1]! as int): (row[2]! as List)
            .cast<String>()
            .toSet(),
    };
  }

  Future<void> backdateImportChunk(String op, {required int hours}) async {
    final columns = await connection.execute('''
SELECT attname::text
FROM pg_attribute
WHERE attrelid = 'public.phantom_import_chunk'::regclass
  AND NOT attisdropped
  AND attname IN ('created_at', 'committed_at', 'expires_at')
''');
    // Pre-expiry schemas cannot represent age. Keep the real chunk in place
    // so the replay and retention assertions still run against that baseline.
    for (final row in columns) {
      final column = row.single! as String;
      final offset = column == 'expires_at' ? hours - 24 : hours;
      final updated = await connection.executeWithOwnerScopes(
        [_owner],
        Sql.named('''
UPDATE public.phantom_import_chunk
SET $column = now() - make_interval(hours => @offset)
WHERE owner_id = @owner AND client_op_id = @op
RETURNING chunk_index
'''),
        parameters: {'owner': _owner, 'op': op, 'offset': offset},
      );
      expect(updated.map((row) => row.single), [0]);
    }
  }

  Future<void> markMerged(String id) async {
    await connection.executeWithOwnerScopes(
      [_owner],
      Sql.named('''
UPDATE public.phantom
SET merged_at = now(), merged_user_id = @other, merge_origin = 2
WHERE id = @id
'''),
      parameters: {'id': id, 'other': _other},
    );
  }

  Future<int> ownerPhantomCount({String owner = _owner}) async {
    final result = await connection.execute(
      Sql.named('SELECT count(*) FROM public.phantom WHERE owner_id = @owner'),
      parameters: {'owner': owner},
    );
    return result.single.single! as int;
  }

  Future<void> seedActivePeople(int count) async {
    await connection.executeWithOwnerScopes(
      [_owner],
      Sql.named('''
INSERT INTO public.phantom (id, owner_id, display_name)
SELECT 'PH' || lpad(to_hex(n), 12, '0'), @owner, 'Existing'
FROM generate_series(1, @count::int) AS n
'''),
      parameters: {'owner': _owner, 'count': count},
    );
  }

  Future<void> seedOtherImportedTag() async {
    await connection.executeWithOwnerScopes(
      [_other],
      Sql.named('''
INSERT INTO public.person_tag (id, owner_id, name, glyph, color, ord)
VALUES ('PTimportother', @owner, 'Imported', 'I', 0, 0)
'''),
      parameters: {'owner': _other},
    );
  }

  Future<Iterable<String>> importedTags(String owner) async {
    final rows = await connection.execute(
      Sql.named('''
SELECT id FROM public.person_tag WHERE owner_id = @owner AND name = 'Imported'
'''),
      parameters: {'owner': owner},
    );
    return rows.map((row) => row.single! as String);
  }

  Future<Iterable<String>> tagMemberNames(String tagId) async {
    final rows = await connection.execute(
      Sql.named('''
SELECT p.display_name
FROM public.phantom_tag_member AS m
JOIN public.phantom AS p ON p.id = m.phantom_id
WHERE m.tag_id = @tag
ORDER BY p.display_name COLLATE "C"
'''),
      parameters: {'tag': tagId},
    );
    return rows.map((row) => row.single! as String);
  }

  Future<Iterable<String>> initializedViewers() async {
    final rows = await connection.execute(
      'SELECT viewer_id FROM public.person_field_first_seen_init',
    );
    return rows.map((row) => row.single! as String);
  }

  Future<List<Map<String, Object?>>> contactPoints(String id) async {
    final rows = await connection.execute(
      Sql.named('''
SELECT kind, value, encode(match_hmac, 'hex') AS hash, hmac_key_version
FROM public.phantom_contact_point
WHERE phantom_id = @id
ORDER BY kind
'''),
      parameters: {'id': id},
    );
    return rows.map((row) => row.toColumnMap()).toList();
  }

  Future<void> _createProbeSchema() async {
    await connection.execute('CREATE SCHEMA contact_import_probe');
    addTearDown(
      () => connection.execute('DROP SCHEMA contact_import_probe CASCADE'),
    );
  }

  Future<void> recordInsertTransactions() async {
    await _createProbeSchema();
    await connection.execute('''
CREATE TABLE contact_import_probe.insertions (
  ordinal bigint GENERATED ALWAYS AS IDENTITY,
  transaction_id text NOT NULL,
  display_name text NOT NULL
)
''');
    // The top-level transaction ID is shared by all savepoints of one commit.
    await connection.execute(r'''
CREATE FUNCTION contact_import_probe.record_insertion() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO contact_import_probe.insertions (transaction_id, display_name)
    VALUES (pg_current_xact_id()::text, NEW.display_name);
  RETURN NEW;
END;
$$
''');
    await connection.execute('''
CREATE TRIGGER record_contact_import
AFTER INSERT ON public.phantom
FOR EACH ROW EXECUTE FUNCTION contact_import_probe.record_insertion()
''');
  }

  Future<List<Object?>> committedNamesByTransaction() async {
    final rows = await connection.execute('''
SELECT array_agg(display_name ORDER BY display_name COLLATE "C")
FROM contact_import_probe.insertions
GROUP BY transaction_id
ORDER BY min(ordinal)
''');
    return rows.map((row) => row.single).toList();
  }

  Future<void> failOnContact(int ordinal) async {
    await _createProbeSchema();
    await connection.execute(
      'CREATE SEQUENCE contact_import_probe.failed_insert',
    );
    await connection.execute(r'''
CREATE FUNCTION contact_import_probe.refuse_insertion() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.display_name = TG_ARGV[0] THEN
    -- Sequence state survives the rollback so the test can confirm the fault ran.
    PERFORM nextval('contact_import_probe.failed_insert');
    RAISE EXCEPTION 'Contact import test fault';
  END IF;
  RETURN NEW;
END;
$$
''');
    await refuseContact(ordinal);
  }

  Future<void> refuseContact(int ordinal) async {
    final name = 'Import contact ${ordinal.toString().padLeft(2, '0')}';
    await connection.execute(
      'DROP TRIGGER IF EXISTS refuse_contact_import ON public.phantom',
    );
    await connection.execute(
      'ALTER SEQUENCE contact_import_probe.failed_insert RESTART WITH 1',
    );
    await connection.execute('''
CREATE TRIGGER refuse_contact_import
BEFORE INSERT ON public.phantom
FOR EACH ROW EXECUTE FUNCTION contact_import_probe.refuse_insertion('$name')
''');
  }

  Future<bool> failedInsertAttempted() async {
    final rows = await connection.execute(
      'SELECT is_called FROM contact_import_probe.failed_insert',
    );
    return rows.single.single! as bool;
  }
}
