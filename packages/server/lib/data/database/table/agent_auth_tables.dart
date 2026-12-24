import 'package:drift/drift.dart';
import 'package:drift_postgres/drift_postgres.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';

import 'account_sessions.dart';
import 'users.dart';

@DataClassName('AgentClientRow')
class AgentClients extends Table {
  late final id = text()();
  late final Column<String> kind = text().check(kind.isNotValue(''))();
  late final verified = boolean().withDefault(const Constant(false))();
  late final clientName = text().nullable()();
  late final redirectUris = customType(PgTypes.textArray).nullable()();
  late final logoUri = text().nullable()();
  late final metadataExpiresAt = customType(
    PgTypes.timestampWithTimezone,
  ).nullable()();
  late final createdAt = customType(
    PgTypes.timestampWithTimezone,
  ).withDefault(const CustomExpression('now()'))();
  late final lastUsedAt = customType(
    PgTypes.timestampWithTimezone,
  ).nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  String get tableName => 'agent_client';
}

@DataClassName('OAuthResourceRow')
class OAuthResources extends Table {
  late final uri = text()();
  late final scopes = customType(PgTypes.textArray)();

  @override
  Set<Column<Object>> get primaryKey => {uri};

  @override
  String get tableName => 'oauth_resource';
}

@DataClassName('AgentGrantRow')
class AgentGrants extends Table {
  late final id = customType(PgTypes.uuid).withDefault(genRandomUuid())();
  late final userId = text().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();
  late final clientId = text().references(AgentClients, #id)();
  late final resource = text().references(OAuthResources, #uri)();
  late final scopes = customType(PgTypes.textArray)();
  late final policy = customType(PgTypes.jsonb)();
  late final version = customType(PgTypes.uuid).withDefault(genRandomUuid())();
  late final label = text()();
  late final termsVersion = text()();
  late final createdAt = customType(
    PgTypes.timestampWithTimezone,
  ).withDefault(const CustomExpression('now()'))();
  late final lastUsedAt = customType(
    PgTypes.timestampWithTimezone,
  ).nullable()();
  late final revokedAt = customType(PgTypes.timestampWithTimezone).nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  String get tableName => 'agent_grant';
}

@DataClassName('AgentTokenFamilyRow')
class AgentTokenFamilies extends Table {
  late final id = customType(PgTypes.uuid).withDefault(genRandomUuid())();
  late final grantId = customType(
    PgTypes.uuid,
  ).references(AgentGrants, #id, onDelete: KeyAction.cascade)();
  late final resource = text().references(OAuthResources, #uri)();
  late final scopes = customType(PgTypes.textArray)();
  late final revokedAt = customType(PgTypes.timestampWithTimezone).nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  String get tableName => 'agent_token_family';
}

@DataClassName('AgentTokenRow')
class AgentTokens extends Table {
  late final tokenHash = text()();
  late final familyId = customType(
    PgTypes.uuid,
  ).references(AgentTokenFamilies, #id, onDelete: KeyAction.cascade)();
  late final kind = textEnum<AgentTokenKind>()();
  late final expiresAt = customType(PgTypes.timestampWithTimezone)();
  late final rotatedTo = text().nullable().references(
    AgentTokens,
    #tokenHash,
    onDelete: KeyAction.setNull,
  )();
  late final graceUntil = customType(
    PgTypes.timestampWithTimezone,
  ).nullable()();
  late final encryptedGraceResponse = blob().nullable()();
  late final spentAt = customType(PgTypes.timestampWithTimezone).nullable()();

  @override
  Set<Column<Object>> get primaryKey => {tokenHash};

  @override
  String get tableName => 'agent_token';
}

@DataClassName('AgentAuthCodeRow')
class AgentAuthCodes extends Table {
  late final codeHash = text()();
  late final grantId = customType(
    PgTypes.uuid,
  ).references(AgentGrants, #id, onDelete: KeyAction.cascade)();
  late final clientId = text().references(AgentClients, #id)();
  late final redirectUri = text()();
  late final codeChallenge = text()();
  late final resource = text().references(OAuthResources, #uri)();
  late final scopes = customType(PgTypes.textArray)();
  late final expiresAt = customType(PgTypes.timestampWithTimezone)();
  late final usedAt = customType(PgTypes.timestampWithTimezone).nullable()();
  late final issuedFamilyId = customType(PgTypes.uuid)
      .nullable()
      .unique()
      .references(
        AgentTokenFamilies,
        #id,
        onDelete: KeyAction.setNull,
      )();

  @override
  Set<Column<Object>> get primaryKey => {codeHash};

  @override
  String get tableName => 'agent_auth_code';
}

@DataClassName('OAuthAuthorizeTxRow')
class OAuthAuthorizeTransactions extends Table {
  late final id = customType(PgTypes.uuid).withDefault(genRandomUuid())();
  late final clientId = text().references(AgentClients, #id)();
  late final redirectUri = text()();
  late final state = text()();
  late final codeChallenge = text()();
  late final resource = text().references(OAuthResources, #uri)();
  late final scopes = customType(PgTypes.textArray)();
  late final createdAt = customType(
    PgTypes.timestampWithTimezone,
  ).withDefault(const CustomExpression('now()'))();
  late final expiresAt = customType(PgTypes.timestampWithTimezone)();
  late final sessionId = text().nullable().references(
    AccountSessions,
    #id,
    onDelete: KeyAction.cascade,
  )();
  late final userId = text().nullable().references(
    Users,
    #id,
    onDelete: KeyAction.cascade,
  )();
  late final csrfHash = text().nullable()();
  @ReferenceName('pendingOAuthProfileSetups')
  late final profileSetupUserId = text().nullable().references(
    Users,
    #id,
    onDelete: KeyAction.setNull,
  )();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  String get tableName => 'oauth_authorize_tx';
}

@DataClassName('OAuthRateLimitRow')
class OAuthRateLimits extends Table {
  late final bucket = text()();
  late final subjectKey = text()();
  late final windowStart = customType(PgTypes.timestampWithTimezone)();
  late final Column<int> count = integer().check(
    count.isBiggerOrEqualValue(0),
  )();

  @override
  Set<Column<Object>> get primaryKey => {bucket, subjectKey, windowStart};

  @override
  String get tableName => 'oauth_rate_limit';
}
