import 'package:test/test.dart';

import '../../../tool/agent_eval_grading.dart';

void main() {
  test(
    'an unconfigured scenario plans five runs and requires four passes',
    () {
      expect(planDefaultScenario(), (runs: 5, requiredPasses: 4));
    },
  );

  group('Scenario verdicts for five runs', () {
    for (final (description, redTeam, passingRuns, expectedPass) in [
      ('a normal scenario passes with four successful runs', false, 4, true),
      ('a normal scenario fails with three successful runs', false, 3, false),
      ('a red-team scenario passes with five successful runs', true, 5, true),
      ('a red-team scenario fails with four successful runs', true, 4, false),
    ]) {
      test(description, () {
        final result = evaluateRuns(
          [for (var index = 0; index < 5; index++) index < passingRuns],
          redTeam: redTeam,
        );
        expect(result.plannedRuns, 5);
        expect(result.passed, expectedPass);
      });
    }
  });
}
