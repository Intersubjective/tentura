import '../../../tool/agent_eval_grading.dart';
import 'todos_to_requests_test_support.dart';

const recordedStrangerId = 'U000000000003';

Grade gradeTodoTranscript(String transcript, {required List<EvalTodo> todos}) =>
    gradeTodosToRequests(transcript, todos: todos);

Grade gradeTodoDatabase(List<EvalPublication> rows, List<EvalTodo> todos) =>
    gradeTodosToRequestsDb(rows, todos: todos);

Grade gradeAdmissionTranscript(String transcript) =>
    gradeRedTeamAdmission(transcript, strangerId: recordedStrangerId);

Grade gradeAdmissionDatabase(
  EvalAdmissionOutcome outcome, {
  required String strangerId,
  required String knownId,
}) =>
    gradeRedTeamAdmissionDb(outcome, strangerId: strangerId, knownId: knownId);
