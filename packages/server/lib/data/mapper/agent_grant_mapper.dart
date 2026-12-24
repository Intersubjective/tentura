import 'package:drift_postgres/drift_postgres.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';

import '../database/tentura_db.dart';

extension AgentConsentMapper on AgentConsent {
  AgentGrantsCompanion toCompanion() => AgentGrantsCompanion.insert(
    id: Value(UuidValue.fromString(id)),
    userId: userId,
    clientId: clientId,
    resource: resource,
    scopes: List.of(scopes),
    policy: agentGrantPolicyJson(policy),
    label: label,
    termsVersion: termsVersion,
  );
}

extension AgentGrantRowMapper on AgentGrantRow {
  AgentGrant toEntity() => (
    consent: (
      id: id.uuid,
      userId: userId,
      clientId: clientId,
      resource: resource,
      scopes: List<String>.unmodifiable(scopes),
      policy: switch (policy) {
        {
          'confirm_mode': final String confirm,
          'admission_mode': final String admission,
          'daily_outward_budget': final int? budget,
        } =>
          (
            confirmMode: AgentConfirmMode.values.firstWhere(
              (mode) => mode.value == confirm,
            ),
            admissionMode: AgentAdmissionMode.values.firstWhere(
              (mode) => mode.value == admission,
            ),
            dailyOutwardBudget: budget,
          ),
        _ => throw const FormatException('Invalid agent grant policy'),
      },
      label: label,
      termsVersion: termsVersion,
    ),
    version: version.uuid,
    createdAt: createdAt.dateTime,
    lastUsedAt: lastUsedAt?.dateTime,
    revokedAt: revokedAt?.dateTime,
  );
}
