import 'package:test/test.dart';

import '../../../client/test/support/forward_unanswered_contract.dart';
import 'quiet_forwards_harness.dart';

export '../../../client/test/support/forward_unanswered_contract.dart'
    show unansweredField;

extension ForwardUnansweredFixture on QuietForwardsHarness {
  /// These non-MR tests need only bond peers. Leave the real bond query in
  /// place without asking the shared MeritRank service for scored peers.
  Future<void> useBondPeersOnly() async {
    final function = (await db.execute('''
SELECT pg_get_functiondef(oid), pg_get_function_arguments(oid),
       pg_get_function_result(oid)
FROM pg_proc WHERE oid = 'public.person_visibility_peers(text,text)'::regprocedure
''')).single;
    await db.execute(
      'CREATE OR REPLACE FUNCTION public.person_visibility_peers(${function[1]}) '
      'RETURNS ${function[2]} LANGUAGE plpgsql STABLE AS '
      r'$$ BEGIN RETURN; END; $$',
    );
    addTearDown(() async {
      await db.execute(function[0]! as String);
    });
  }

  /// An independent bond keeps the candidate listed even with no live edges.
  Future<void> shareRequestWithViewer(String sender) async {
    final shared = await publish(author: sender);
    await db.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES ('$shared', '$quietViewer', 1, 3)
''');
    final result = await app.data(
      sender,
      '{ forwardCandidates(context: "") { id } }',
    );
    expect(
      result['forwardCandidates'],
      contains(containsPair('id', quietViewer)),
    );
  }

  Future<void> expectUnanswered(String sender, int? count) async {
    final data = await app.data(
      sender,
      '{ forwardCandidates(context: "") { id $unansweredField } }',
    );
    final row = (data['forwardCandidates'] as List)
        .cast<Map<String, dynamic>>()
        .singleWhere(
          (person) => person['id'] == quietViewer,
        );
    expect(row, containsPair(unansweredField, count));
  }
}
