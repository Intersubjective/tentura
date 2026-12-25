@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'mcp_confirmation_pg_fixture.dart';

Future<void> main() => ConfirmationPgFixture.register('id', (fixture) {
  test(
    'legacy clients receive one JSON confirmation and no elicitation stream',
    () async {
      final harness = fixture();
      final grant = await harness.issue();
      final response = await harness.call(grant, id: null);
      final id = expectConfirmationRequired(response);
      expect(await harness.effects(), isEmpty);
      await harness.expectPending(grant, id, 'confirm_id');
      final stream = await harness.probe.client
          .get(
            harness.probe.baseUrl.resolve('/mcp'),
            headers: {
              'authorization': 'Bearer ${grant.token}',
              'accept': 'text/event-stream',
              'mcp-protocol-version': legacyMcp,
            },
          )
          .timeout(const Duration(seconds: 20));
      expect(
        stream.headers['content-type'],
        isNot(startsWith('text/event-stream')),
      );
      expect(stream.body, isNot(contains('elicitation/create')));
    },
  );

  test('changed business arguments leave a confirmation pending', () async {
    final harness = fixture();
    final grant = await harness.issue();
    final id = expectConfirmationRequired(await harness.call(grant));
    final hash = await harness.expectPending(grant, id, 'confirm_id');

    final mismatch = confirmationResult(
      await harness.call(grant, id: id, target: 'Morgan', confirm: true),
    );
    expect(mismatch['isError'], isTrue);
    expect(mismatch['structuredContent'], isNull);
    expect(toolErrorDetails(mismatch)['code'], 'operation_id_reused');
    expect(await harness.effects(), isEmpty);
    expect(await harness.expectPending(grant, id, 'confirm_id'), hash);
  });

  test('a confirmation expires after ten minutes', () async {
    final harness = fixture();
    final grant = await harness.issue();
    harness.now = DateTime.now();
    final id = expectConfirmationRequired(await harness.call(grant));
    final hash = await harness.expectPending(grant, id, 'confirm_id');
    harness.now = harness.now.add(const Duration(minutes: 10, seconds: 1));

    expectConfirmationRefused(await harness.call(grant, id: id, confirm: true));
    expect(await harness.effects(), isEmpty);
    expect(await harness.expectPending(grant, id, 'confirm_id'), hash);
  });

  test('another grant cannot confirm the original grant operation', () async {
    final harness = fixture();
    final owner = await harness.issue(state: 'owner-grant');
    final other = await harness.issue(state: 'other-grant');
    expect(other.id, isNot(owner.id));

    final id = expectConfirmationRequired(await harness.call(owner));
    final hash = await harness.expectPending(owner, id, 'confirm_id');
    expectConfirmationRefused(await harness.call(other, id: id, confirm: true));
    expect(await harness.effects(), isEmpty);
    expect(await harness.expectPending(owner, id, 'confirm_id'), hash);
  });

  test(
    'changed request metadata does not invalidate matching business arguments',
    () async {
      final harness = fixture();
      final grant = await harness.issue();
      harness.now = DateTime.now();
      final id = expectConfirmationRequired(
        await harness.call(grant, meta: {'test.example/trace': 'original'}),
      );
      harness.now = harness.now.add(const Duration(minutes: 9, seconds: 59));

      expectEffectResult(
        await harness.call(
          grant,
          id: id,
          confirm: true,
          meta: {'test.example/trace': 'retry'},
        ),
      );
      expect(await harness.effects(), [
        [negativeTool, contact],
      ]);
    },
  );

  for (final confirm in [null, false]) {
    test(
      'a ${confirm == null ? 'missing' : 'false'} confirmation does not run the tool',
      () async {
        final harness = fixture();
        final grant = await harness.issue();
        final id = expectConfirmationRequired(await harness.call(grant));
        final response = await harness.call(grant, id: id, confirm: confirm);
        final result = confirmationResult(response);
        expect(result['isError'], isTrue);
        expect(result['structuredContent'], isNull);
        expect(
          toolErrorDetails(result)['code'],
          'confirmation_required',
        );
        expect(await harness.effects(), isEmpty);
        await harness.expectPending(grant, id, 'confirm_id');
      },
    );
  }

  test('confirmation errors omit structuredContent', () async {
    final harness = fixture();
    final grant = await harness.issue();
    final required = confirmationResult(await harness.call(grant));
    expect(required['isError'], isTrue);
    expect(required['structuredContent'], isNull);
    expect(toolErrorDetails(required)['operation_id'], isNotEmpty);

    expectConfirmationRefused(
      await harness.call(grant, id: 'fresh-id', confirm: true),
    );
  });

  test('a confirmation cannot authorize a different registered tool', () async {
    final harness = fixture();
    final grant = await harness.issue();
    final id = expectConfirmationRequired(await harness.call(grant));
    expectConfirmationRefused(
      await harness.call(
        grant,
        tool: otherNegativeTool,
        id: id,
        confirm: true,
      ),
    );
    expect(await harness.effects(), isEmpty);
    await harness.expectPending(grant, id, 'confirm_id');
  });
});
