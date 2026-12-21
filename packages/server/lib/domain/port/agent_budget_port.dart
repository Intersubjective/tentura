import '../entity/agent_auth.dart';

typedef AgentBudgetEffect<T> = ({T value, int performed});
typedef AgentBudgetOutcome<T> = ({T value, int? forwardAlertCount});

abstract interface class AgentBudgetPort {
  Future<void> checkBurst(String grantId, DateTime now);

  /// Reserves before dispatch. The tool's database writes and operation
  /// completion must join this transaction so they commit with the refund.
  Future<AgentBudgetOutcome<T>> runOutward<T>({
    required AgentPrincipal principal,
    required DateTime now,
    required int units,
    required bool forward,
    required Future<AgentBudgetEffect<T>> Function() perform,
    required Future<T> Function(int retryAfterSeconds) refuse,
    bool anonymous = false,
  });
}
