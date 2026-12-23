@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart'
    show expectConfirmationRequired;
import '../mcp/mcp_people_read_pg_fixture.dart' show PeopleReadPgFixture;
import '../mcp/mcp_pg_fixture.dart' show expectMcpScopeDenial;
import 'mcp_post_create_request_fixture.dart';

Future<void> main() => lifecycleTests('post_create_policy', (fixture) {
  late Lifecycle f;
  late PostCircle circle;
  late KnowledgeViewer mover;
  late KnowledgeViewer driver;
  late List<JsonObject> both;

  setUp(() async {
    f = fixture();
    circle = await PostCircle.create(f);
    mover = await circle.join('Mover');
    driver = await circle.join('Driver');
    both = [invitee(mover, 'Bring the straps'), invitee(driver)];
  });

  void expectBothInvited(Grown grown) {
    expect(grown.outcomes, [(mover.id, 'invited'), (driver.id, 'invited')]);
  }

  test(
    'with confirmation for every outward action nothing happens until the same call is confirmed',
    () async {
      final caller = circle.caller;
      await caller.policy(
        scopes: growScopes,
        confirm: AgentConfirmMode.allOutward,
      );
      final before = await workEffects(f);
      final input = growInput(circle.id, invitees: both);
      expect(
        expectConfirmationRequired(
          await caller.call(createFromPostTool, input),
        ),
        input['operation_id'],
      );
      expect(await workEffects(f), before);
      expect(await caller.usage(), 0);
      expectMcpRefusal(
        await caller.call(createFromPostTool, {
          ...input,
          'title': 'Move two pianos',
          'confirm': true,
        }),
        'operation_id_reused',
      );
      expect(await workEffects(f), before);
      final grown = await caller.grow(
        circle.id,
        invitees: both,
        extra: {'confirm': true},
      );
      expectBothInvited(grown);
      expect(await circle.children(), [grown.id]);
    },
  );

  test(
    'a repeat after the Post closed returns the first result for one charge',
    () async {
      final caller = circle.caller;
      final first = await caller.grow(circle.id, invitees: both);
      expectBothInvited(first);
      expect(await caller.usage(), 2);
      await circle.closeInApp();
      final saved = await workEffects(f);
      final repeat = await caller.grow(circle.id, invitees: both);
      expect(repeat.id, first.id);
      expect(repeat.outcomes, first.outcomes);
      for (final change in <JsonObject>[
        {'title': 'Move two pianos'},
        {
          'invitees': [invitee(mover, 'Another note'), invitee(driver)],
        },
        {'close_post': true},
      ]) {
        expectMcpRefusal(
          await caller.call(
            createFromPostTool,
            growInput(circle.id, invitees: both, extra: change),
          ),
          'operation_id_reused',
        );
      }
      expect(await workEffects(f), saved);
      expect(await caller.usage(), 2);
      expect(await circle.children(), [first.id]);
      expect(await circle.invitations(first.id), hasLength(2));
    },
  );

  test(
    'inviting needs admission.write, but growing without invitees does not and costs one unit',
    () async {
      final plain = await writer(
        f.api,
        circle.caller.id,
        scopes: ['requests.write'],
      );
      final before = await workEffects(f);
      expectMcpScopeDenial(
        await plain.call(
          createFromPostTool,
          growInput(circle.id, invitees: both),
        ),
        'admission.write',
      );
      expect(await workEffects(f), before);
      expect(await plain.usage(), 0);
      final grown = await plain.grow(circle.id);
      expect(await circle.children(), [grown.id]);
      expect(await plain.usage(), 1);
    },
  );

  test(
    'admission off refuses any invitee; known-only refuses an unfamiliar one and allows a trusted one',
    () async {
      final caller = circle.caller;
      final people = PeopleReadPgFixture(f.api);
      await people.voteFor(caller.id, mover.id);
      await people.voteFor(mover.id, caller.id);
      final before = await workEffects(f);
      for (final (mode, selected) in [
        (AgentAdmissionMode.off, [invitee(mover)]),
        (AgentAdmissionMode.knownOnly, both),
      ]) {
        await caller.policy(scopes: growScopes, admission: mode);
        expectMcpRefusal(
          await caller.call(
            createFromPostTool,
            growInput(
              circle.id,
              operation: 'grow-${mode.name}',
              invitees: selected,
            ),
          ),
          'admission_not_allowed',
        );
        expect(await workEffects(f), before);
        expect(await caller.usage(), 0);
      }
      final grown = await caller.grow(circle.id, invitees: [invitee(mover)]);
      expect(grown.outcomes, [(mover.id, 'invited')]);
    },
  );

  test(
    'two invitees do not fit into one remaining daily unit, and a single one does',
    () async {
      final caller = circle.caller;
      await f.api.oauth.query(
        '''
INSERT INTO public.agent_budget_usage (grant_id, utc_day, units)
VALUES (@grant::uuid, (now() AT TIME ZONE 'UTC')::date, 199)
''',
        {'grant': caller.grant},
      );
      final before = await workEffects(f);
      expectMcpRefusal(
        await caller.call(
          createFromPostTool,
          growInput(circle.id, invitees: both),
        ),
        'rate_limited',
      );
      expect(await workEffects(f), before);
      expect(await caller.usage(), 199);
      await caller.grow(
        circle.id,
        operation: 'grow-smaller',
        invitees: [invitee(mover)],
      );
      expect(await caller.usage(), 200);
    },
  );
}, admission: true);
