import 'agent_redirect_uris.dart';

/// The protocol by which an OAuth client registered is stored as its kind.
typedef AgentClient = ({String id, String kind, bool verified});

typedef CimdClient = ({
  String id,
  String name,
  AgentRedirectUris redirectUris,
  Uri? logoUri,
  bool verified,
});

bool isValidAgentClientName(String name) =>
    name.isNotEmpty && name.length <= 100 && !name.contains('\u0000');

typedef OAuthResource = ({String uri, List<String> scopes});

enum AgentConfirmMode {
  negativeOnly('negative_only'),
  allOutward('all_outward'),
  none('none');

  const AgentConfirmMode(this.value);
  final String value;
}

enum AgentAdmissionMode {
  any('any'),
  knownOnly('known_only'),
  off('off');

  const AgentAdmissionMode(this.value);
  final String value;
}

typedef AgentGrantPolicy = ({
  AgentConfirmMode confirmMode,
  AgentAdmissionMode admissionMode,
  int? dailyOutwardBudget,
});

Map<String, Object?> agentGrantPolicyJson(AgentGrantPolicy policy) => {
  'confirm_mode': policy.confirmMode.value,
  'admission_mode': policy.admissionMode.value,
  'daily_outward_budget': policy.dailyOutwardBudget,
};

const kDefaultAgentDailyOutwardBudget = 200;

AgentGrantPolicy? parseAgentGrantPolicy({
  required String confirmMode,
  required String admissionMode,
  required int? dailyOutwardBudget,
}) {
  final confirm = AgentConfirmMode.values
      .where((mode) => mode.value == confirmMode)
      .firstOrNull;
  final admission = AgentAdmissionMode.values
      .where((mode) => mode.value == admissionMode)
      .firstOrNull;
  if (confirm == null ||
      admission == null ||
      (dailyOutwardBudget != null && dailyOutwardBudget < 0)) {
    return null;
  }
  return (
    confirmMode: confirm,
    admissionMode: admission,
    dailyOutwardBudget: dailyOutwardBudget,
  );
}

typedef AgentConsent = ({
  String id,
  String userId,
  String clientId,
  String resource,
  List<String> scopes,
  String label,
  String termsVersion,
  AgentGrantPolicy policy,
});

typedef AgentGrant = ({
  AgentConsent consent,
  String version,
  DateTime createdAt,
  DateTime? lastUsedAt,
  DateTime? revokedAt,
});

typedef AgentPrincipal = _AgentPrincipal<String?>;
typedef AgentBearerPrincipal = _AgentPrincipal<String>;

typedef _AgentPrincipal<FamilyId extends String?> = ({
  String userId,
  String grantId,
  FamilyId familyId,
  String clientId,
  List<String> effectiveScopes,
  AgentGrantPolicy policy,
});

const mcpDiscussionReadScope = 'discussions.read';

extension AgentPrincipalScopes on AgentPrincipal {
  bool get canReadDiscussion =>
      effectiveScopes.contains(mcpDiscussionReadScope);
}

typedef AgentTokenFamily = ({
  String id,
  String grantId,
  String resource,
  List<String> scopes,
});

enum AgentTokenKind { access, refresh }

typedef AgentToken = ({
  String hash,
  String familyId,
  AgentTokenKind kind,
  DateTime expiresAt,
  String? rotatedTo,
  DateTime? graceUntil,
  DateTime? spentAt,
});

typedef AgentAuthCode = ({
  String hash,
  String grantId,
  String clientId,
  String redirectUri,
  String codeChallenge,
  String resource,
  List<String> scopes,
  DateTime expiresAt,
  DateTime? usedAt,
});

typedef OAuthAuthorizeRequest = ({
  String id,
  String clientId,
  String redirectUri,
  String state,
  String codeChallenge,
  String resource,
  List<String> scopes,
  DateTime expiresAt,
});

typedef OAuthSessionBinding = ({
  String sessionId,
  String userId,
  String csrfHash,
});

typedef OAuthAuthorizeTransaction = ({
  OAuthAuthorizeRequest request,
  DateTime createdAt,
  OAuthSessionBinding? binding,
  String? profileSetupUserId,
});
