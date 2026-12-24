@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/invite_genealogy/invite_genealogy_node_key.dart';
import 'package:tentura_server/env.dart';

import '../mcp/mcp_cooperation_fixture.dart';

Future<void> main() => controlTests('block_preview', (fixture) {
  test(
    'preview counts the app’s commitments and optional cascade without blocking, changing trust or notifying anyone',
    () async {
      final c = fixture();
      final id = await c.person('Neighbour');
      final child = await c.person('Invitee');
      String key(String user) =>
          InviteGenealogyNodeKey.derive(userId: user, env: getIt<Env>());
      await c.data.mcp.oauth.query(
        '''
INSERT INTO public.invite_genealogy (ancestor_node_key, descendant_node_key,
 ancestor_user_id, descendant_user_id, ancestor_user_created_at, descendant_user_created_at)
VALUES (@rootKey,@childKey,@root,@child,now()-interval '2 days',now()-interval '1 day')
''',
        {
          'rootKey': key(id),
          'childKey': key(child),
          'root': id,
          'child': child,
        },
      );
      final request = await c.data.seed(published: true);
      await c.data.mcp.oauth.query(
        '''
INSERT INTO public.beacon_help_offer (beacon_id,user_id,message,status)
VALUES (@request,@id,'I can help',0)
''',
        {'request': request, 'id': id},
      );
      await c.people.voteFor(c.owner, id);
      final before = await c.blockState();
      final notified = await c.notificationRows();
      for (final cascade in <bool?>[null, false, true]) {
        final mode = cascade == true ? 1 : 0;
        final app = requireJsonMap(
          await c.query(
            'blockPreview(objectId: "$id", cascadeMode: $mode) { cascadeCandidateCount cascadeCapped openCommitmentCount willWithdrawEdge }',
          ),
        );
        expect(app['openCommitmentCount'], 1);
        expect(app['cascadeCandidateCount'], mode);
        expect(
          await c.read(preview, {'person_id': id, 'cascade': ?cascade}),
          app,
        );
        expect(await c.blockState(), before);
        expect(await c.notificationRows(), notified);
      }
    },
  );

  test(
    'preview hides self and absent people behind the same refusal',
    () async {
      final c = fixture();
      final before = await c.blockState();
      for (final id in [c.owner, generateId('U')]) {
        expectMcpRefusal(
          await c.viewer.call(preview, {'person_id': id}),
          'person_unavailable',
        );
      }
      expect(await c.blockState(), before);
    },
  );

  test(
    'confirming with a different cascade blocks nobody, and a call without cascade blocks directly',
    () async {
      final c = fixture();
      final first = await c.person('Direct');
      final second = await c.person('Cascade');
      final before = await c.blockState();
      for (final shown in [false, true]) {
        final operation = 'changed-from-$shown';
        final args = {'person_id': first, 'cascade': shown};
        expectConfirmationRequired(
          await c.write(blockPerson, args, operation: operation),
        );
        expectMcpRefusal(
          await c.write(
            blockPerson,
            {...args, 'cascade': !shown},
            operation: operation,
            confirm: true,
          ),
          'operation_id_reused',
        );
        expect(await c.blockState(), before);
      }
      for (final (id, mode) in [(first, 0), (second, 1)]) {
        final args = {'person_id': id, if (mode == 1) 'cascade': true};
        final operation = 'approved-$mode';
        expect(
          expectConfirmationRequired(
            await c.write(blockPerson, args, operation: operation),
          ),
          operation,
        );
        expect(await c.trust.isBlocked(id), isFalse);
        expectApplied(
          await c.write(blockPerson, args, operation: operation, confirm: true),
        );
        expect(await c.trust.isBlocked(id), isTrue);
        expect(
          (await c.appBlocks()).singleWhere(
            (r) => r['id'] == id,
          )['cascadeMode'],
          mode,
        );
        expect(
          (await c.data.mcp.oauth.query(
            'SELECT cascade_mode FROM public.user_block_intent WHERE blocker_id=@owner AND blocked_id=@id',
            {'owner': c.owner, 'id': id},
          )).single.single,
          mode,
        );
      }
    },
  );
});
