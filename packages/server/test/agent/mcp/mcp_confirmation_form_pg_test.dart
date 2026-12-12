@Tags(['pg'])
library;

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/domain/util/agent_operation_digest.dart';

import 'mcp_confirmation_pg_fixture.dart';

Future<void> main() => ConfirmationPgFixture.register('form', (fixture) {
  test(
    'a form is embedded in a single result and can be confirmed once after restart',
    () async {
      final harness = fixture();
      final grant = await harness.issue();
      harness.now = DateTime.now();
      final form = await _requestForm(harness, grant);
      final hash = await harness.expectPending(grant, operationId, 'form');
      expect(hash, agentOperationArgumentHash({'contact': contact}));

      // The restarted router has fresh dependencies and uses the same durable
      // database and key configuration as the router that issued the challenge.
      await harness.restartApi();
      harness.now = harness.now.add(const Duration(minutes: 9, seconds: 59));
      const retryId = 'form-confirmation';
      expectEffectResult(
        await _answer(harness, grant, form, rpcId: retryId),
        rpcId: retryId,
      );
      expect(await harness.effects(), [
        [negativeTool, contact],
      ]);
      expect(harness.toolInvocations, 1);

      final replay = await _answer(
        harness,
        grant,
        form,
        rpcId: 'form-replay',
      );
      confirmationResult(replay, rpcId: 'form-replay');
      expect(
        harness.toolInvocations,
        1,
        reason: 'Replaying a form answer must not invoke the action again',
      );
      expect(await harness.effects(), [
        [negativeTool, contact],
      ]);
      final rows = await harness.operations(grant, negativeTool);
      expect(rows.single[1], 'done');
      expect(rows.single[2], 'form');
      expect(rows.single[3], hash);
    },
  );

  test(
    'a current request without form capability gets an operation ID',
    () async {
      final harness = fixture();
      final grant = await harness.issue();
      final response = await harness.call(
        grant,
        revision: currentMcp,
        capabilities: {
          'elicitation': {'url': <String, Object?>{}},
        },
      );
      expect(expectConfirmationRequired(response), operationId);
      expect(await harness.effects(), isEmpty);
      await harness.expectPending(grant, operationId, 'confirm_id');
    },
  );

  for (final (revision, description) in [
    (currentMcp, 'confirm true cannot consume a form challenge'),
    (legacyMcp, 'a legacy request cannot downgrade a form challenge'),
  ]) {
    test(description, () async {
      final harness = fixture();
      final grant = await harness.issue();
      final form = await _requestForm(harness, grant);
      final before = await harness.expectPending(grant, operationId, 'form');
      expectConfirmationRefused(
        await harness.call(
          grant,
          revision: revision,
          capabilities: formElicitation,
          confirm: true,
        ),
      );
      expect(await harness.effects(), isEmpty);
      expect(await harness.expectPending(grant, operationId, 'form'), before);

      // The refusal did not burn the original challenge.
      expectEffectResult(await _answer(harness, grant, form));
      expect(await harness.effects(), [
        [negativeTool, contact],
      ]);
    });
  }

  for (final (description, answer) in [
    ('a cancel answer', <String, Object?>{'action': 'cancel'}),
    ('a decline answer', <String, Object?>{'action': 'decline'}),
    ('a missing answer', null),
    (
      'a malformed answer',
      <String, Object?>{
        'action': 'accept',
        'content': {'confirm': 'yes'},
      },
    ),
  ]) {
    test('$description leaves the action unperformed and pending', () async {
      final harness = fixture();
      final grant = await harness.issue();
      final form = await _requestForm(harness, grant);
      final before = await harness.expectPending(grant, operationId, 'form');
      expectConfirmationRefused(
        await harness.call(
          grant,
          revision: currentMcp,
          capabilities: formElicitation,
          requestState: form.state,
          inputResponses: answer == null ? null : {form.challenge: answer},
        ),
      );
      expect(await harness.effects(), isEmpty);
      expect(await harness.expectPending(grant, operationId, 'form'), before);
    });
  }

  test('a tampered request state leaves the form challenge pending', () async {
    final harness = fixture();
    final grant = await harness.issue();
    final form = await _requestForm(harness, grant);
    final before = await harness.expectPending(grant, operationId, 'form');
    final state = form.state;
    final index = (state.length + state.lastIndexOf('.')) ~/ 2;
    final wrongState = state.replaceRange(
      index,
      index + 1,
      state[index] == 'A' ? 'B' : 'A',
    );
    expectConfirmationRefused(
      await _answer(
        harness,
        grant,
        (challenge: form.challenge, state: wrongState),
      ),
    );
    expect(await harness.effects(), isEmpty);
    expect(await harness.expectPending(grant, operationId, 'form'), before);
    expectEffectResult(await _answer(harness, grant, form));
    expect(await harness.effects(), [
      [negativeTool, contact],
    ]);
  });

  test(
    'an expired request state leaves the action unperformed and pending',
    () async {
      final harness = fixture();
      final grant = await harness.issue();
      harness.now = DateTime.now();
      final form = await _requestForm(harness, grant);
      final before = await harness.expectPending(grant, operationId, 'form');
      harness.now = harness.now.add(const Duration(minutes: 10, seconds: 1));
      expectConfirmationRefused(await _answer(harness, grant, form));
      expect(await harness.effects(), isEmpty);
      expect(await harness.expectPending(grant, operationId, 'form'), before);
    },
  );

  test(
    'a valid form answer cannot confirm different business arguments',
    () async {
      final harness = fixture();
      final grant = await harness.issue();
      final form = await _requestForm(harness, grant);
      final before = await harness.expectPending(grant, operationId, 'form');
      expectConfirmationRefused(
        await _answer(harness, grant, form, target: 'Morgan'),
      );
      expect(await harness.effects(), isEmpty);
      expect(await harness.expectPending(grant, operationId, 'form'), before);
      expectEffectResult(await _answer(harness, grant, form));
      expect(await harness.effects(), [
        [negativeTool, contact],
      ]);
    },
  );
});

typedef _Form = ({String challenge, String state});

Future<_Form> _requestForm(
  ConfirmationPgFixture harness,
  ConfirmationGrant grant,
) async {
  final response = await harness.call(
    grant,
    revision: currentMcp,
    capabilities: formElicitation,
  );
  final result = confirmationResult(response);
  expect(result, containsPair('resultType', 'input_required'));
  expect(result['structuredContent'], isNot(equals(performed)));
  final requests = requireJsonMap(result['inputRequests']);
  expect(requests, hasLength(1));
  final challenge = requests.entries.single;
  final embedded = requireJsonMap(challenge.value);
  expect(embedded['method'], 'elicitation/create');
  final params = requireJsonMap(embedded['params']);
  expect(params['mode'], 'form');
  expect(params['message'], humanSummary);
  final schema = requireJsonMap(params['requestedSchema']);
  expect(schema['type'], 'object');
  expect(
    requireJsonMap(schema['properties'])['confirm'],
    containsPair('type', 'boolean'),
  );
  expect(
    result['requestState'],
    isA<String>().having((s) => s, 'state', isNotEmpty),
  );
  expect(await harness.effects(), isEmpty);
  return (challenge: challenge.key, state: result['requestState']! as String);
}

Future<http.Response> _answer(
  ConfirmationPgFixture harness,
  ConfirmationGrant grant,
  _Form form, {
  String target = contact,
  String rpcId = 'mcp-probe',
}) => harness.call(
  grant,
  revision: currentMcp,
  target: target,
  capabilities: formElicitation,
  meta: {'test.example/trace': 'answered'},
  requestState: form.state,
  inputResponses: {
    form.challenge: {
      'action': 'accept',
      'content': {'confirm': true},
    },
  },
  rpcId: rpcId,
);
