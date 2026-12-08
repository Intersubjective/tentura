@Tags(['pg', 'multi-connection'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:sentry/sentry.dart';
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request;
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql_controller.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/app/sentry/sentry_event_scrub.dart';
import 'package:tentura_server/app/sentry/sentry_request_tracing.dart';
import 'package:tentura_server/consts.dart' show kContextJwtKey;
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/env.dart' show Env;
import 'package:tentura_server/utils/id.dart';

import '../../../support/account_limit_override_fixture.dart';
import '../../../support/disposable_pg_target.dart';
import '../../../support/session_database_di_harness.dart';

const _owner = 'Uphantomown01';
const _other = 'Uphantomoth01';
const _phantom = 'PHfedcba987654';
const _unknown = 'PHfedcba987655';
const _shortName = ' ab ';
const _longName = 'abcdefghijklmnopqrstuvwxyzABCDEFG';
const _maxName = 'abcdefghijklmnopqrstuvwxyzABCDEF';
const _displayNameCheck = 'phantom_display_name_check';
const _refusedDisplayName = 'Лея😀';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_PHANTOM_MUTATIONS_TEST_DB',
    defaultNamePrefix: 'tentura_test_phantom_mutations',
  );
  final skip = await pgSkipReason(target);

  group('V2 mutations for people not on Tentura yet', () {
    late _PhantomFixtures fixtures;
    late _PhantomApi api;
    late Env env;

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
      fixtures = _PhantomFixtures(session.writer);

      final db = target.databaseEnv;
      env = Env(
        environment: Environment.dev,
        serverUri: Uri.parse('http://127.0.0.1:2080'),
        publicOrigin: 'http://127.0.0.1:2080',
        publicKey: Env.kJwtPublicKey,
        privateKey: Env.kJwtPrivateKey,
        pgHost: db.pgHost,
        pgPort: db.pgPort,
        pgDatabase: db.pgDatabase,
        pgUsername: db.pgUsername,
        pgPassword: db.pgPassword,
        maxConnectionCount: 8,
        workersCount: 1,
        printEnv: false,
        isDebugModeOn: false,
        sentryDsn: 'https://public@example.invalid/1',
      );
      await configureSessionDatabaseTestGraph(env);
      api = _PhantomApi(GraphqlController(env).handler);
      await api.readMutationResultKinds();
    });

    setUp(() async {
      await fixtures.reset();
    });

    group('Display names with astral characters', () {
      final validNames = ['АБ😀', '${'А' * 31}😀'];
      final invalidNames = ['${'А' * 32}😀', 'А😀'];

      for (final mutation in ['phantomCreate', 'phantomUpdate']) {
        group(mutation, () {
          final creating = mutation == 'phantomCreate';

          Future<Map<String, Object?>> submit(
            _PhantomApi client,
            String name,
          ) => creating ? client.create(name) : client.update(_phantom, name);

          setUp(() async {
            if (!creating) await fixtures.seedPhantom();
          });

          test('stores trimmed names of 3 and 32 Unicode code points', () async {
            for (final name in validNames) {
              if (creating) {
                // Exercise the installed CHECK directly as well as through Dart.
                await fixtures.insertDisplayName(name);
                expect(
                  await fixtures.phantom(_phantom),
                  containsPair('display_name', name),
                );
                await fixtures.removeDisplayNameProbe();
              }

              final body = await submit(api, '  $name  ');
              expect(body['errors'], isNull, reason: jsonEncode(body));
              final result = _dataField(body, mutation);
              expect(result, creating ? matches(r'^PH[0-9a-f]{12}$') : isTrue);
              final id = creating ? result! as String : _phantom;
              expect(
                await fixtures.phantom(id),
                containsPair('display_name', name),
              );
            }
          });

          test('rejects names of 2 and 33 code points before writing', () async {
            if (creating) {
              for (final name in invalidNames) {
                await expectLater(
                  fixtures.insertDisplayName(name),
                  _throwsDisplayNameCheck,
                );
              }
            }

            final before = await fixtures.phantom(_phantom);
            final count = await fixtures.phantomCount();
            await fixtures.observePhantomWrites();
            for (final name in invalidNames) {
              final body = await submit(api, '  $name  ');
              expect(await fixtures.phantomCount(), count);
              expect(await fixtures.phantom(_phantom), before);
              expect(
                await fixtures.phantomWriteAttempts(),
                0,
                reason:
                    '${name.runes.length} code points must be rejected before SQL',
              );
              _expectNameError(body);
            }
          });

          group('when PostgreSQL rejects an otherwise valid display name', () {
            setUp(() async {
              await fixtures.forceDisplayNameRejection();
              await expectLater(
                fixtures.insertDisplayName(_refusedDisplayName, id: _unknown),
                _throwsDisplayNameCheck,
              );
              await fixtures.observePhantomWrites();
            });

            Future<Map<String, Object?>> submitRejectedName(
              _PhantomApi client,
            ) async {
              final before = await fixtures.phantom(_phantom);
              final count = await fixtures.phantomCount();
              final body = await submit(client, _refusedDisplayName);
              expect(
                await fixtures.phantomWriteAttempts(),
                greaterThan(0),
                reason:
                    'the otherwise valid name must reach the installed CHECK',
              );
              expect(await fixtures.phantomCount(), count);
              expect(await fixtures.phantom(_phantom), before);
              return body;
            }

            test(
              'returns a name validation error without database details',
              () async {
                final body = await submitRejectedName(api);
                _expectNameError(body);
                expect(
                  jsonEncode(body),
                  isNot(
                    contains(
                      RegExp(
                        '23514|check constraint|Failing row contains|$_displayNameCheck',
                        caseSensitive: false,
                      ),
                    ),
                  ),
                );
              },
            );

            test(
              'keeps the name, owner and failing row out of Sentry',
              () async {
                final payloads = <String>[];
                final tracedApi = _PhantomApi(
                  sentryRequestTracing(env: env)(
                    GraphqlController(env).handler,
                  ),
                );
                await tracedApi.readMutationResultKinds();
                await Sentry.init((options) {
                  options
                    ..dsn = env.sentryDsn
                    ..sendClientReports = false
                    ..beforeBreadcrumb = scrubPrivatePersonBreadcrumb
                    ..beforeSend = (event, hint) {
                      final filtered = scrubAndFilterSentryEvent(event, hint);
                      if (filtered != null) {
                        payloads.add(jsonEncode(filtered.toJson()));
                      }
                      return null;
                    }
                    ..beforeSendTransaction = (transaction, hint) => null;
                });
                addTearDown(Sentry.close);
                await Sentry.captureMessage('Sentry capture probe');
                expect(payloads.single, contains('Sentry capture probe'));
                payloads.clear();

                final body = await submitRejectedName(tracedApi);
                expect(body['errors'], hasLength(1));
                expect({
                  for (final payload in payloads)
                    for (final (label, value) in [
                      ('submitted name', _refusedDisplayName),
                      ('owner ID', _owner),
                      ('PostgreSQL row detail', 'Failing row contains'),
                    ])
                      if (payload.contains(value)) label,
                }, isEmpty);
              },
            );
          });
        });
      }
    });

    group('adding someone', () {
      test(
        'returns a 14-character id and stores the owner, trimmed name, and emoji',
        () async {
          final id = _createdId(await api.create('  Anna K.  ', emoji: '🌻'));

          expect(
            await fixtures.phantom(id),
            allOf(
              containsPair('owner_id', _owner),
              containsPair('display_name', 'Anna K.'),
              containsPair('emoji', '🌻'),
              containsPair('merged_at', null),
            ),
          );
        },
      );

      test(
        'omitting a Field position and emoji leaves the person unpinned and emoji unset',
        () async {
          final id = _createdId(await api.create('Anna K.'));

          expect(await fixtures.phantom(id), containsPair('emoji', null));
          expect(await fixtures.pins(id), isEmpty);
        },
      );

      test(
        'adding at a Field position pins that person at the supplied coordinates',
        () async {
          final id = _createdId(
            await api.create('Anna K.', withPosition: true),
          );

          expect(await fixtures.pins(id), [
            {
              'viewer_id': _owner,
              'target_kind': 'PHANTOM',
              'phantom_id': id,
              'x_units': 3.5,
              'y_units': -4.25,
              'coordinate_space_version': 1,
              'tombstone_at': null,
            },
          ]);
        },
      );

      for (final (length, invalidName) in [(2, _shortName), (33, _longName)]) {
        test(
          'a name of $length characters after trimming is rejected without a new person',
          () async {
            _expectNameError(await api.create(invalidName));
            expect(await fixtures.phantomCount(), 0);
          },
        );
      }

      test('names of exactly 3 and 32 characters are accepted', () async {
        for (final name in ['Ana', _maxName]) {
          final id = _createdId(await api.create(name));
          expect(
            await fixtures.phantom(id),
            containsPair('display_name', name),
          );
        }
      });

      test(
        'an emoji over eight characters is rejected without adding a person',
        () async {
          final body = await api.create('Anna K.', emoji: '☀☀☀☀☀☀☀☀☀');

          expect(body['errors'], isNotEmpty, reason: jsonEncode(body));
          expect(_dataField(body, 'phantomCreate'), isNull);
          expect(await fixtures.phantomCount(), 0);

          // The same request with a valid length is accepted.
          const validEmoji = '☀☀☀☀☀☀☀☀';
          final id = _createdId(await api.create('Anna K.', emoji: validEmoji));
          expect(await fixtures.phantom(id), containsPair('emoji', validEmoji));
        },
      );

      test(
        'the first add creates a pending first-seen marker for the owner',
        () async {
          expect(await fixtures.initMarkers(_owner), isEmpty);

          _createdId(await api.create('Anna K.'));

          final marker = (await fixtures.initMarkers(_owner)).single;
          expect(marker['backfill_pending'], isTrue);
          expect(await fixtures.initMarkers(_other), isEmpty);
        },
      );

      for (final pending in [true, false]) {
        final state = pending ? 'pending' : 'completed';
        test(
          'adding someone preserves an existing $state first-seen marker',
          () async {
            await fixtures.seedInitMarker(pending: pending);
            final before = (await fixtures.initMarkers(_owner)).single;

            _createdId(await api.create('Anna K.'));

            expect(await fixtures.initMarkers(_owner), [before]);
          },
        );
      }
    });

    group('Account limit overrides', () {
      test(
        'allows a 250th private entry for an owner with a 300-place override',
        () async {
          await fixtures.seedActive(_other, 200);
          _expectCapError(await api.create('One too many', as: _other));
          expect(await fixtures.activeCount(_other), 200);

          await fixtures.overrideLimits(_owner, phantomActiveCap: 300);
          await fixtures.seedActive(_owner, 249);

          final id = _createdId(await api.create('Another person'));
          expect(await fixtures.phantom(id), containsPair('merged_at', null));
          expect(await fixtures.activeCount(_owner), 250);
        },
      );

      test(
        'clearing a raised cap keeps existing entries and refuses another add',
        () async {
          await fixtures.overrideLimits(_owner, phantomActiveCap: 300);
          await fixtures.seedActive(_owner, 249);
          _createdId(await api.create('Another person'));
          final before = await fixtures.phantomStatuses(_owner);
          expect(before, hasLength(250));
          expect(before.values, everyElement(isNull));

          expect(await fixtures.clearLimitOverride(_owner), 1);
          expect(await fixtures.phantomStatuses(_owner), before);
          _expectCapError(await api.create('One too many'));
          expect(await fixtures.phantomStatuses(_owner), before);
        },
      );

      test('PostgreSQL accepts a cap of 350 and rejects 351', () async {
        await fixtures.overrideLimits(_owner, phantomActiveCap: 350);
        expect(await fixtures.limitOverrides(_owner), [
          [350, null],
        ]);
        await expectLater(
          fixtures.overrideLimits(_other, phantomActiveCap: 351),
          throwsA(
            isA<ServerException>().having(
              (error) => error.code,
              'SQLSTATE',
              '23514',
            ),
          ),
        );
        expect(await fixtures.limitOverrides(_other), isEmpty);
      });

      test(
        'myEffectiveLimits returns each signed-in account its own limits',
        () async {
          await api.expectLimits(_other, phantomActiveCap: 200, daily: 200);
          await fixtures.overrideLimits(
            _owner,
            phantomActiveCap: 300,
            contactCheckDaily: 250,
          );
          await api.expectLimits(_owner, phantomActiveCap: 300, daily: 250);
          await api.expectLimits(_other, phantomActiveCap: 200, daily: 200);
        },
      );

      test(
        'myEffectiveLimits falls back independently for each unset limit',
        () async {
          await api.expectLimits(_owner, phantomActiveCap: 200, daily: 200);
          await fixtures.overrideLimits(_owner, contactCheckDaily: 250);
          await fixtures.overrideLimits(_other, phantomActiveCap: 300);

          await api.expectLimits(_owner, phantomActiveCap: 200, daily: 250);
          await api.expectLimits(_other, phantomActiveCap: 300, daily: 200);
        },
      );

      test(
        'the operator can set a map cap and an out-of-range cap is refused',
        () async {
          final accepted = await _runLimitCommand(env, [
            'set',
            '--user-id',
            _owner,
            '--phantom-active-cap',
            '300',
          ]);
          expect(accepted.exitCode, 0, reason: accepted.output);
          expect(await fixtures.limitOverrides(_owner), [
            [300, null],
          ]);
          await fixtures.seedActive(_owner, 249);
          _createdId(await api.create('Another person'));
          expect(await fixtures.activeCount(_owner), 250);

          final rejected = await _runLimitCommand(env, [
            'set',
            '--user-id',
            _other,
            '--phantom-active-cap',
            '351',
          ]);
          expect(rejected.exitCode, isNot(0), reason: rejected.output);
          expect(await fixtures.limitOverrides(_other), isEmpty);
          expect(await fixtures.limitOverrides(_owner), [
            [300, null],
          ]);
        },
      );

      test(
        'the operator can clear limits and keep every existing private entry',
        () async {
          final configured = await _runLimitCommand(env, [
            'set',
            '--user-id',
            _owner,
            '--phantom-active-cap',
            '300',
            '--contact-check-daily',
            '250',
          ]);
          expect(configured.exitCode, 0, reason: configured.output);
          expect(await fixtures.limitOverrides(_owner), [
            [300, 250],
          ]);
          await api.expectLimits(_owner, phantomActiveCap: 300, daily: 250);
          await fixtures.seedActive(_owner, 249);
          _createdId(await api.create('Another person'));
          final before = await fixtures.phantomStatuses(_owner);
          expect(before, hasLength(250));
          expect(before.values, everyElement(isNull));

          final cleared = await _runLimitCommand(env, [
            'clear',
            '--user-id',
            _owner,
          ]);
          expect(cleared.exitCode, 0, reason: cleared.output);
          expect(await fixtures.limitOverrides(_owner), isEmpty);
          await api.expectLimits(_owner, phantomActiveCap: 200, daily: 200);
          expect(await fixtures.phantomStatuses(_owner), before);
        },
      );
    });

    group('active places available to each owner', () {
      test('an owner with 200 active people cannot add a 201st', () async {
        await fixtures.seedActive(_owner, 200);

        _expectCapError(await api.create('One too many'));

        expect(await fixtures.activeCount(_owner), 200);
      });

      test(
        'two simultaneous adds compete for the last available place',
        () async {
          await fixtures.seedActive(_owner, 199);

          final replies = await Future.wait([
            api.create('First contender'),
            api.create('Second contender'),
          ]).timeout(const Duration(seconds: 30));

          final accepted = replies.where((body) => body['errors'] == null);
          final rejected = replies.where((body) => body['errors'] != null);
          expect(accepted, hasLength(1), reason: jsonEncode(replies));
          expect(rejected, hasLength(1), reason: jsonEncode(replies));
          final id = _createdId(accepted.single);
          expect(await fixtures.phantom(id), containsPair('owner_id', _owner));
          _expectCapError(rejected.single);
          expect(await fixtures.activeCount(_owner), 200);
        },
      );

      test(
        'a person already linked to an account does not use an active place',
        () async {
          await fixtures.seedActive(_owner, 199);
          await fixtures.seedPhantom(merged: true);

          final id = _createdId(await api.create('One more person'));

          expect(await fixtures.phantom(id), containsPair('merged_at', null));
          expect(await fixtures.activeCount(_owner), 200);
          expect(
            (await fixtures.phantom(_phantom))?['merged_at'],
            isNotNull,
          );
        },
      );

      test(
        'another owner with 200 active people does not use my places',
        () async {
          await fixtures.seedActive(_other, 200);

          final id = _createdId(await api.create('My first person'));

          expect(await fixtures.phantom(id), containsPair('owner_id', _owner));
          expect(await fixtures.activeCount(_owner), 1);
          expect(await fixtures.activeCount(_other), 200);
        },
      );

      test('deleting someone frees a place for another person', () async {
        await fixtures.seedActive(_owner, 199);
        await fixtures.seedPhantom();
        expect(await fixtures.activeCount(_owner), 200);

        _expectSuccess(await api.delete(_phantom), 'phantomDelete');
        expect(await fixtures.activeCount(_owner), 199);

        final id = _createdId(await api.create('Replacement'));

        expect(await fixtures.phantom(id), containsPair('owner_id', _owner));
        expect(await fixtures.activeCount(_owner), 200);
      });
    });

    group('renaming someone', () {
      setUp(() async {
        await fixtures.seedPhantom();
      });

      test(
        'the owner can use a 14-character id to change name and emoji',
        () async {
          final before = (await fixtures.phantom(_phantom))!;

          _expectSuccess(
            await api.update(_phantom, 'Anna Karenina'),
            'phantomUpdate',
          );

          final after = (await fixtures.phantom(_phantom))!;
          expect(after['display_name'], 'Anna Karenina');
          expect(after['emoji'], '🎻');
          expect(after['revision'], greaterThan(before['revision']!));
        },
      );

      for (final (length, invalidName) in [(2, _shortName), (33, _longName)]) {
        test(
          'a rename to $length characters after trimming leaves the person unchanged',
          () async {
            final before = await fixtures.phantom(_phantom);

            _expectNameError(await api.update(_phantom, invalidName));

            expect(await fixtures.phantom(_phantom), before);
          },
        );
      }

      test('a rename accepts names of exactly 3 and 32 characters', () async {
        for (final name in ['Ana', _maxName]) {
          _expectSuccess(await api.update(_phantom, name), 'phantomUpdate');
          expect(
            await fixtures.phantom(_phantom),
            containsPair('display_name', name),
          );
        }
      });

      test(
        'renaming someone on another owner’s map returns not-found',
        () async {
          final before = (await fixtures.phantom(_phantom))!;

          _expectNotFound(
            await api.update(_phantom, 'Another name', as: _other),
          );

          expect(await fixtures.phantom(_phantom), before);
        },
      );

      test('renaming an unknown id returns not-found', () async {
        _expectNotFound(await api.update(_unknown, 'Another name'));
      });
    });

    group('deleting someone', () {
      setUp(() async {
        await fixtures.seedPhantom();
      });

      test(
        'deleting a 14-character id removes the person and their Field pin',
        () async {
          await fixtures.seedPin();
          expect(await fixtures.pins(_phantom), hasLength(1));

          _expectSuccess(await api.delete(_phantom), 'phantomDelete');

          expect(await fixtures.phantom(_phantom), isNull);
          expect(await fixtures.pins(_phantom), isEmpty);
          _expectNotFound(await api.delete(_phantom));
          _expectNotFound(await api.update(_phantom, 'Another name'));
        },
      );

      test(
        'deleting a person removes their Field pin, tag membership, and invite',
        () async {
          final id = _createdId(
            await api.create('Anna K.', withPosition: true),
          );
          expect(await fixtures.pins(id), hasLength(1));
          await fixtures.requireDeleteRelations();
          final membership = await fixtures.seedTagMembership(id);
          final invitation = await fixtures.seedInvitation(id);
          expect((await fixtures.tagMemberships(membership)).single.single, id);
          expect((await fixtures.invitations(invitation)).single.single, id);

          _expectSuccess(await api.delete(id), 'phantomDelete');

          expect(await fixtures.phantom(id), isNull);
          expect(await fixtures.pins(id), isEmpty);
          expect(await fixtures.tagMemberships(membership), isEmpty);
          expect(await fixtures.invitations(invitation), isEmpty);
        },
      );

      test(
        'deleting someone on another owner’s map returns not-found',
        () async {
          final before = (await fixtures.phantom(_phantom))!;

          _expectNotFound(await api.delete(_phantom, as: _other));

          expect(await fixtures.phantom(_phantom), before);
        },
      );

      test('deleting an unknown id returns not-found', () async {
        _expectNotFound(await api.delete(_unknown));
      });
    });
  }, skip: skip);
}

final _throwsDisplayNameCheck = throwsA(
  isA<ServerException>()
      .having((error) => error.code, 'SQLSTATE', '23514')
      .having((error) => error.constraintName, 'constraint', _displayNameCheck),
);

Future<({int exitCode, String output})> _runLimitCommand(
  Env env,
  List<String> args,
) async {
  const command = 'tool/account_limit_override.dart';
  expect(
    File(command).existsSync(),
    isTrue,
    reason: 'Operators need an account limit override command at $command.',
  );
  final process = await Process.start(
    Platform.resolvedExecutable,
    [command, ...args],
    includeParentEnvironment: false,
    environment: {
      'POSTGRES_HOST': env.pgHost,
      'POSTGRES_PORT': '${env.pgPort}',
      'POSTGRES_DBNAME': env.pgDatabase,
      'POSTGRES_USERNAME': env.pgUsername,
      'POSTGRES_PASSWORD': env.pgPassword,
    },
  );
  final output = Future.wait([
    process.stdout.transform(utf8.decoder).join(),
    process.stderr.transform(utf8.decoder).join(),
  ]);
  try {
    final exitCode = await process.exitCode.timeout(
      const Duration(seconds: 20),
    );
    return (exitCode: exitCode, output: (await output).join('\n'));
  } finally {
    process.kill(ProcessSignal.sigkill);
    await process.exitCode.timeout(const Duration(seconds: 5));
  }
}

Object? _dataField(Map<String, Object?> body, String mutation) =>
    (body['data'] as Map<String, dynamic>?)?[mutation];

void _expectSuccess(Map<String, Object?> body, String mutation) {
  expect(body['errors'], isNull, reason: jsonEncode(body));
  expect(_dataField(body, mutation), allOf(isNotNull, isNot(false)));
}

String _createdId(Map<String, Object?> body) {
  _expectSuccess(body, 'phantomCreate');
  final value = _dataField(body, 'phantomCreate');
  final id = value is Map<String, dynamic> ? value['id'] : value;
  expect(id, matches(RegExp(r'^PH[0-9a-f]{12}$')));
  return id! as String;
}

void _expectNameError(Map<String, Object?> body) {
  expect(body['errors'], [
    allOf(
      containsPair('extensions', containsPair('code', '1001')),
      containsPair('message', 'Contact name must be 3–32 characters long'),
    ),
  ], reason: jsonEncode(body));
}

void _expectNotFound(Map<String, Object?> body) {
  expect(body['errors'], [
    containsPair('extensions', containsPair('code', '1002')),
  ], reason: jsonEncode(body));
}

void _expectCapError(Map<String, Object?> body) {
  const reason = 'phantom_cap_reached';
  expect(body['errors'], [
    anyOf(
      containsPair('message', reason),
      containsPair(
        'extensions',
        anyOf(containsPair('code', reason), containsPair('reason', reason)),
      ),
    ),
  ], reason: jsonEncode(body));
}

final class _PhantomApi {
  _PhantomApi(this._handler);

  final Handler _handler;
  late final Map<String, String> _resultKinds;

  Future<void> readMutationResultKinds() async {
    final body = await _post('''
{
  __type(name: "Mutation") {
    fields { name type { kind ofType { kind } } }
  }
}
''', const {});
    expect(body['errors'], isNull, reason: jsonEncode(body));
    final type = _dataField(body, '__type')! as Map<String, dynamic>;
    final fields = type['fields']! as List<dynamic>;
    _resultKinds = {
      for (final field in fields.cast<Map<String, dynamic>>())
        field['name']! as String: _kind(field['type'] as Map<String, dynamic>),
    };
  }

  static String _kind(Map<String, dynamic> type) =>
      (type['kind'] == 'NON_NULL'
              ? (type['ofType'] as Map<String, dynamic>)['kind']
              : type['kind'])
          as String;

  // The create contract includes an id. Accept the id directly or as the id
  // field of a record. Update and delete are verified by their persisted effects.
  String _selection(String mutation) => switch (_resultKinds[mutation]) {
    'OBJECT' when mutation == 'phantomCreate' => ' { id }',
    'OBJECT' => ' { __typename }',
    _ => '',
  };

  Future<Map<String, Object?>> create(
    String name, {
    String? emoji,
    bool withPosition = false,
    String as = _owner,
  }) {
    final emojiVariable = emoji == null ? '' : r', $emoji: String!';
    final emojiArgument = emoji == null ? '' : r', emoji: $emoji';
    const position =
        ', position: {xUnits: 3.5, yUnits: -4.25, coordinateSpaceVersion: 1}';
    return _post(
      r'mutation AddPerson($name: String!'
      '$emojiVariable) { '
      r'phantomCreate(name: $name'
      '$emojiArgument${withPosition ? position : ''})'
      '${_selection('phantomCreate')} }',
      {'name': name, 'emoji': ?emoji},
      as: as,
    );
  }

  Future<void> expectLimits(
    String actor, {
    required int phantomActiveCap,
    required int daily,
  }) async {
    final body = await _post(
      '{ myEffectiveLimits { activePhantomCap contactCheckDaily } }',
      const {},
      as: actor,
    );
    expect(body['errors'], isNull, reason: jsonEncode(body));
    expect(_dataField(body, 'myEffectiveLimits'), {
      'activePhantomCap': phantomActiveCap,
      'contactCheckDaily': daily,
    });
  }

  Future<Map<String, Object?>> update(
    String id,
    String name, {
    String as = _owner,
  }) => _post(
    r'mutation RenamePerson($id: String!, $name: String!, $emoji: String!) {'
    r' phantomUpdate(id: $id, name: $name, emoji: $emoji)'
    '${_selection('phantomUpdate')} }',
    {'id': id, 'name': name, 'emoji': '🎻'},
    as: as,
  );

  Future<Map<String, Object?>> delete(String id, {String as = _owner}) => _post(
    r'mutation RemovePerson($id: String!) { phantomDelete(id: $id)'
    '${_selection('phantomDelete')} }',
    {'id': id},
    as: as,
  );

  Future<Map<String, Object?>> _post(
    String query,
    Map<String, Object?> variables, {
    String as = _owner,
  }) async {
    final response = await _handler(
      Request(
        'POST',
        Uri.parse('http://localhost/api/v2/graphql'),
        headers: {'content-type': 'application/json'},
        context: {kContextJwtKey: JwtEntity(sub: as)},
        body: jsonEncode({'query': query, 'variables': variables}),
      ),
    );
    expect(response.statusCode, 200);
    return jsonDecode(await response.readAsString()) as Map<String, Object?>;
  }
}

final class _PhantomFixtures {
  const _PhantomFixtures(this._writer);

  final Connection _writer;

  Future<Result> overrideLimits(
    String owner, {
    int? phantomActiveCap,
    int? contactCheckDaily,
  }) => insertAccountLimitOverride(
    _writer,
    owner,
    phantomActiveCap: phantomActiveCap,
    contactCheckDaily: contactCheckDaily,
  );

  Future<List<List<Object?>>> limitOverrides(String owner) async {
    final rows = await _writer.execute(
      Sql.named('''
SELECT phantom_active_cap, contact_check_daily
FROM public.account_limit_override WHERE user_id = @owner
'''),
      parameters: {'owner': owner},
    );
    return [for (final row in rows) row.toList()];
  }

  Future<int> clearLimitOverride(String owner) async {
    final result = await _writer.execute(
      Sql.named(
        'DELETE FROM public.account_limit_override WHERE user_id = @owner',
      ),
      parameters: {'owner': owner},
    );
    return result.affectedRows;
  }

  Future<Map<Object?, Object?>> phantomStatuses(String owner) async {
    final rows = await _writer.execute(
      Sql.named(
        'SELECT id, merged_at FROM public.phantom WHERE owner_id = @owner',
      ),
      parameters: {'owner': owner},
    );
    return {for (final row in rows) row[0]: row[1]};
  }

  Future<Result> insertDisplayName(String name, {String id = _phantom}) =>
      _writer.executeWithOwnerScopes(
        [_owner],
        Sql.named('''
INSERT INTO public.phantom (id, owner_id, display_name)
VALUES (@id, @owner, @name)
'''),
        parameters: {'id': id, 'owner': _owner, 'name': name},
      );

  Future<void> removeDisplayNameProbe() async {
    await _writer.executeWithOwnerScopes(
      [_owner],
      Sql.named('DELETE FROM public.phantom WHERE id = @id'),
      parameters: {'id': _phantom},
    );
  }

  Future<void> forceDisplayNameRejection() async {
    const original = 'original_phantom_display_name_check';
    await _writer.execute('''
ALTER TABLE public.phantom RENAME CONSTRAINT $_displayNameCheck TO $original
''');
    addTearDown(
      () => _writer.execute('''
ALTER TABLE public.phantom RENAME CONSTRAINT $original TO $_displayNameCheck
'''),
    );
    await _writer.execute('''
ALTER TABLE public.phantom ADD CONSTRAINT $_displayNameCheck
CHECK (display_name <> '$_refusedDisplayName')
''');
    addTearDown(
      () => _writer.execute('''
ALTER TABLE public.phantom DROP CONSTRAINT $_displayNameCheck
'''),
    );
  }

  Future<void> observePhantomWrites() async {
    // PostgreSQL rolls back failed writes, but does not roll back nextval().
    await _writer.execute('CREATE SEQUENCE public.phantom_write_attempts');
    addTearDown(
      () => _writer.execute('DROP SEQUENCE public.phantom_write_attempts'),
    );
    await _writer.execute(r'''
CREATE FUNCTION public.count_phantom_write() RETURNS trigger LANGUAGE plpgsql
AS $$
BEGIN
  PERFORM nextval('public.phantom_write_attempts');
  RETURN NEW;
END;
$$
''');
    addTearDown(
      () => _writer.execute('DROP FUNCTION public.count_phantom_write()'),
    );
    await _writer.execute('''
CREATE TRIGGER count_phantom_write BEFORE INSERT OR UPDATE ON public.phantom
FOR EACH ROW EXECUTE FUNCTION public.count_phantom_write()
''');
    addTearDown(
      () =>
          _writer.execute('DROP TRIGGER count_phantom_write ON public.phantom'),
    );
  }

  Future<int> phantomWriteAttempts() async {
    final rows = await _writer.execute('''
SELECT CASE WHEN is_called THEN last_value ELSE 0 END
FROM public.phantom_write_attempts
''');
    return rows.single.single! as int;
  }

  Future<void> reset() async {
    await _writer.execute('TRUNCATE TABLE public."user" CASCADE');
    for (final id in [_owner, _other]) {
      await _writer.execute(
        Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
        parameters: {'id': id, 'key': 'pk-$id'},
      );
    }
  }

  Future<void> seedActive(String owner, int count) async {
    await _writer.executeWithOwnerScopes(
      [owner],
      Sql.named('''
INSERT INTO public.phantom (id, owner_id, display_name)
SELECT 'PH' || @prefix::text || lpad(to_hex(n), 11, '0'), @owner, 'Existing'
FROM generate_series(1, @count::int) AS n
'''),
      parameters: {
        'owner': owner,
        'count': count,
        'prefix': owner == _owner ? 'a' : 'b',
      },
    );
  }

  Future<void> seedPhantom({bool merged = false}) async {
    await _writer.executeWithOwnerScopes(
      [_owner],
      Sql.named('''
INSERT INTO public.phantom
  (id, owner_id, display_name, emoji, merged_at, merged_user_id, merge_origin)
VALUES (
  @id, @owner, 'Anna K.', '🌻',
  CASE WHEN @merged::bool THEN now() END,
  CASE WHEN @merged THEN @other::text END,
  CASE WHEN @merged THEN 2 END
)
'''),
      parameters: {
        'id': _phantom,
        'owner': _owner,
        'merged': merged,
        'other': _other,
      },
    );
  }

  Future<void> seedPin() async {
    await _writer.executeWithOwnerScopes(
      [_owner],
      Sql.named('''
INSERT INTO public.constellation_anchor_cursor (viewer_id) VALUES (@owner)
'''),
      parameters: {'owner': _owner},
    );
    await _writer.executeWithOwnerScopes(
      [_owner],
      Sql.named('''
INSERT INTO public.constellation_anchor
  (id, viewer_id, phantom_id, x_units, y_units, coordinate_space_version, revision, placed_at)
VALUES (@id, @owner, @phantom, 1.25, 2.5, 1, 0, 'epoch')
'''),
      parameters: {
        'id': generateId('CA'),
        'owner': _owner,
        'phantom': _phantom,
      },
    );
  }

  Future<void> requireDeleteRelations() async {
    final rows = await _writer.execute('''
SELECT
  to_regclass('public.phantom_tag_member') IS NOT NULL AS tag_memberships,
  EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'invitation'
      AND column_name = 'phantom_id'
  ) AS phantom_invites
''');
    expect(
      rows.single.toColumnMap(),
      {'tag_memberships': true, 'phantom_invites': true},
      reason:
          'The delete cascade requires phantom_tag_member and invitation.phantom_id.',
    );
  }

  Future<String> seedTagMembership(String phantom) async {
    final tag = generateId('PT');
    return withPgOwnerScopes(_writer, [_owner], (tx) async {
      await tx.execute(
        Sql.named('''
INSERT INTO public.person_tag (id, owner_id, name, glyph, color, ord)
VALUES (@tag, @owner, 'Friends', 'F', 0, 0)
'''),
        parameters: {'tag': tag, 'owner': _owner},
      );
      final rows = await tx.execute(
        Sql.named('''
INSERT INTO public.phantom_tag_member
  (tag_id, owner_id, phantom_id, source, added_at)
VALUES (@tag, @owner, @phantom, 0, now())
RETURNING membership_id::text
'''),
        parameters: {'tag': tag, 'owner': _owner, 'phantom': phantom},
      );
      return rows.single.single! as String;
    });
  }

  Future<Result> tagMemberships(String id) => _writer.execute(
    Sql.named('''
SELECT phantom_id FROM public.phantom_tag_member WHERE membership_id = @id::uuid
'''),
    parameters: {'id': id},
  );

  Future<String> seedInvitation(String phantom) async {
    final rows = await _writer.executeWithOwnerScopes(
      [_owner],
      Sql.named('''
INSERT INTO public.invitation (user_id, phantom_id, addressee_name)
VALUES (@owner, @phantom, 'Anna K.') RETURNING id
'''),
      parameters: {'owner': _owner, 'phantom': phantom},
    );
    return rows.single.single! as String;
  }

  // Look up the original row by ID so clearing its phantom link would fail.
  Future<Result> invitations(String id) => _writer.execute(
    Sql.named('SELECT phantom_id FROM public.invitation WHERE id = @id'),
    parameters: {'id': id},
  );

  Future<void> seedInitMarker({required bool pending}) async {
    await _writer.execute(
      Sql.named('''
INSERT INTO public.person_field_first_seen_init (viewer_id, at, backfill_pending)
VALUES (@owner, '2026-01-02T00:00:00Z', @pending)
'''),
      parameters: {'owner': _owner, 'pending': pending},
    );
  }

  Future<int> phantomCount() async {
    final rows = await _writer.execute('SELECT count(*) FROM public.phantom');
    return rows.single.single! as int;
  }

  Future<int> activeCount(String owner) async {
    final rows = await _writer.execute(
      Sql.named('''
SELECT count(*) FROM public.phantom
WHERE owner_id = @owner AND merged_at IS NULL
'''),
      parameters: {'owner': owner},
    );
    return rows.single.single! as int;
  }

  Future<Map<String, Object?>?> phantom(String id) async {
    final rows = await _writer.execute(
      Sql.named('''
SELECT owner_id, display_name, emoji, merged_at, revision
FROM public.phantom WHERE id = @id
'''),
      parameters: {'id': id},
    );
    return rows.singleOrNull?.toColumnMap();
  }

  Future<List<Map<String, Object?>>> pins(String id) async {
    final rows = await _writer.execute(
      Sql.named('''
SELECT viewer_id, target_kind, phantom_id, x_units, y_units,
       coordinate_space_version, tombstone_at
FROM public.constellation_anchor WHERE target_id = @id OR phantom_id = @id
'''),
      parameters: {'id': id},
    );
    return [for (final row in rows) row.toColumnMap()];
  }

  Future<List<Map<String, Object?>>> initMarkers(String owner) async {
    final rows = await _writer.execute(
      Sql.named('''
SELECT at, backfill_pending
FROM public.person_field_first_seen_init WHERE viewer_id = @owner
'''),
      parameters: {'owner': owner},
    );
    return [for (final row in rows) row.toColumnMap()];
  }
}
