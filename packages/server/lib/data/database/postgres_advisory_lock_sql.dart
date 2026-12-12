const advisoryScopeKeySql = r'hashtextextended($1, 4242)';

const lockAdvisoryScopeSql =
    'SELECT pg_advisory_xact_lock($advisoryScopeKeySql)';
const lockAdvisorySessionScopeSql =
    'SELECT pg_advisory_lock($advisoryScopeKeySql)';
const unlockAdvisorySessionScopeSql =
    'SELECT pg_advisory_unlock($advisoryScopeKeySql)';

String ownerGraphScopeName(String ownerId) => 'owner_graph:$ownerId';
