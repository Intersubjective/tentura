import 'package:drift/drift.dart'
    show DatabaseConnectionUser, TransactionExecutor;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/port/agent_auth_repository_port.dart';
import 'package:tentura_server/domain/port/dev_puppet_repository_port.dart';
import 'package:tentura_server/domain/use_case/agent_grants_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/disposable_pg_target.dart';
import '../client/agent_client_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';

const devOperatorClient = 'qa-dev-operator';

final class DevPuppetPgFixture {
  DevPuppetPgFixture(this.writer, {this.target});

  final Connection writer;

  /// The disposable database [register] provisioned; DI's `Env` points at it.
  final DisposablePgTarget? target;

  TenturaDb get db => getIt<TenturaDb>();
  DevPuppetRepositoryPort<DatabaseConnectionUser> get _repository =>
      getIt<DevPuppetRepositoryPort<DatabaseConnectionUser>>();
  AgentGrantsCase get grants =>
      AgentGrantsCase(getIt<AgentAuthRepositoryPort>());

  static Future<void> register(
    String name,
    void Function(DevPuppetPgFixture Function()) tests,
  ) async {
    final target = DisposablePgTarget.fromNamedEnvironment(
      envVarName: 'TENTURA_DEV_PUPPET_${name.toUpperCase()}_TEST_DB',
      defaultNamePrefix: 'tentura_test_dev_puppet_$name',
    );
    final skip = await pgSkipReason(target);
    if (skip != null) {
      test('Postgres unavailable', () {}, skip: skip);
      return;
    }
    late DevPuppetPgFixture fixture;
    setUpAll(() async {
      fixture = DevPuppetPgFixture(
        await setUpAgentClientDatabase(target, oauthPreloadEnabled: false),
        target: target,
      );
    });
    tests(() => fixture);
  }

  Future<Result> query(
    String sql, [
    Map<String, Object?> parameters = const {},
  ]) => writer.execute(Sql.named(sql), parameters: parameters);

  Future<String> createUser() async {
    final id = generateId('U');
    await query(
      'INSERT INTO public."user" (id, display_name, public_key) '
      'VALUES (@user, @user, @publicKey)',
      {'user': id, 'publicKey': tokenHash(id).substring(0, 44)},
    );
    return id;
  }

  Future<T> withTransaction<T>(
    Future<T> Function(DatabaseConnectionUser tx) action,
  ) => db.withTransaction(() {
    final tx = db.resolvedEngine;
    expect(tx.executor, isA<TransactionExecutor>());
    return action(tx);
  });

  Future<void> createPuppet(String user, String run, String key) =>
      withTransaction((tx) => createGrantAndPuppet(tx, user, run, key));

  Future<void> createGrantAndPuppet(
    DatabaseConnectionUser tx,
    String user,
    String run,
    String key,
  ) => _repository.createGrantAndPuppet(tx, userId: user, runId: run, key: key);

  Future<AgentPrincipal> resolvePrincipal(String user) =>
      _repository.resolvePrincipal(user);

  Future<Result> puppetRows(String user) => query(
    'SELECT grant_id::text, run_id, key FROM public.dev_puppet '
    'WHERE user_id = @user',
    {'user': user},
  );

  Future<Result> grantRows(String user) => query(
    'SELECT to_jsonb(g)::text FROM public.agent_grant AS g WHERE user_id = @user',
    {'user': user},
  );

  Future<String> grantId(String user) async =>
      (await puppetRows(user)).single[0]! as String;
}

Matcher get uniqueViolation => isA<ServerException>().having(
  (error) => error.code,
  'SQLSTATE',
  '23505',
);

Future<void> expectPrincipalRefusal(
  Future<AgentPrincipal> resolution,
  String name,
) => expectLater(
  resolution,
  throwsA(
    isA<DevPuppetPrincipalRefused>().having(
      (refusal) => refusal.kind.name,
      'refusal kind',
      name,
    ),
  ),
);
