@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../trust/mcp_trust_pg_fixture.dart';
import 'mcp_fact_copy_save_fixture.dart';
import 'mcp_request_closure_pg_fixture.dart';

Future<void> main() => lifecycleTests('saved_fact_access', (fixture) {
  for (final loss in [
    'removal',
    'visibility restriction',
    'membership loss',
    'block',
    'Request deletion',
  ]) {
    test(
      '$loss keeps only an unavailable pointer in place until the reader unsaves it',
      () async {
        final f = fixture();
        final room = await FactRoom.create(f.api, owner: f.author.id);
        final member = loss == 'membership loss' || loss == 'block';
        final reader = member
            ? (await f.data.admitCommitters(room.id, count: 1)).single
            : await room.invite(member: false);
        final caller = await FactSession.open(room, asUser: reader);
        final who = caller.who;
        final fact = await room.pin(
          'Private address',
          visibility: member ? 1 : 0,
          files: true,
        );
        final dest = await FactRoom.create(f.api, owner: reader);
        final older = await dest.pin('First local');
        final newer = await dest.pin('Second local');
        await who.appSave(dest.id, older);
        await who.appSave(room.id, fact);
        await who.appSave(dest.id, newer);
        final initial = await who.saved();
        expect(initial.map((r) => r['factCardId']), [newer, fact, older]);
        expect(initial[1]['available'], isTrue);
        expect(initial[1]['attachments'], hasLength(2));
        switch (loss) {
          case 'removal':
            await room.remove(fact);
          case 'visibility restriction':
            expect(
              await room.cards.setVisibility(
                factCardId: fact,
                beaconId: room.id,
                actorUserId: room.author,
                visibility: 1,
              ),
              isTrue,
            );
          case 'membership loss':
            await removeHelper(room, reader);
          case 'block':
            await TrustPeoplePgFixture(f.api, room.author).seedBlock(reader);
          case 'Request deletion':
            await f.api.oauth.query(
              'UPDATE public.beacon SET status=@status WHERE id=@id',
              {'id': room.id, 'status': BeaconStatus.deleted.smallintValue},
            );
        }
        final reply = await who.call(savedFacts);
        final remaining = [initial.first, initial.last];
        expect(readToolOutput(reply)['items'], [
          initial.first,
          {'factCardId': fact, 'available': false},
          initial.last,
        ]);
        absent(reply.body, [room.id, 'Private address', ...factFiles.keys]);
        final before = await caller.effects();
        final pointers = await who.rows('user_saved_fact');
        for (final tool in [saveFact, copyFact]) {
          expectUnavailable(
            await caller.attempt(
              tool,
              target(tool == copyFact ? dest.id : room.id, fact),
            ),
            [room.id, fact, 'Private address'],
          );
          expect(await caller.effects(), before);
          expect(await who.rows('user_saved_fact'), pointers);
        }
        expectApplied(await who.unsave(fact, 'forget-unavailable'));
        expect(await who.saved(), remaining);
        expect((await who.appSaved()).map((r) => r['factCardId']), [
          newer,
          older,
        ]);
      },
    );
  }
});
