@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/invite_acceptance.dart';
import 'package:tentura_server/domain/entity/invite_preview_result.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/env.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/forward_preapproval_pg_fixture.dart';
import '../budget/agent_budget_pg_fixture.dart' show AgentBudgetPgFixture;
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import '../people/mcp_invites_prepare_pg_test.dart' as invites;
import '../requests/mcp_request_draft_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import '../requests/mcp_request_share_pg_test.dart' as shares;

const _prepare = 'tentura_invites_prepare';
const _share = 'tentura_request_share';

Future<void> main() async {
  await invites.main();
  await shares.main();
  await registerGrantTests('personal_invitations', (fixture) {
    late ForwardShare request;
    late RequestPgFixture writer;
    late PeopleReadPgFixture people;
    late String person;

    setUp(() async {
      final api = fixture();
      request = await ForwardShare.create(api);
      people = PeopleReadPgFixture(api);
      person = await request.phantom();
      final tokens = await api.issueGrant(
        scopes: [...requestScopes, 'people.write'],
      );
      final grant = (id: await api.grantId(tokens), token: tokens.access);
      final privacy = ConfirmationPgFixture(api.oauth);
      await privacy.setMode(grant, AgentConfirmMode.negativeOnly);
      writer = RequestPgFixture(privacy, grant, grantOwner);
    });

    Future<JsonObject> prepare(
      String key,
      List<String> ids, {
      String? forRequest,
    }) async {
      final result = expectApplied(
        await writer.call(_prepare, key, {
          'person_ids': ids,
          'request_id': ?forRequest,
        }),
      );
      final batch = requireJsonMap(result['structuredContent']);
      expect(
        jsonRows(batch['results']).map((item) => item['person_id']),
        unorderedEquals(ids),
      );
      return batch;
    }

    Future<void> expectUnavailable(String id, List<String> recipients) async {
      final result = requireResult(
        await writer.call(_share, 'refused-share', {
          'request_id': id,
          'recipients': recipients,
        }),
      );
      expect(result['isError'], isTrue);
      expect(
        toolErrorDetails(result),
        containsPair('code', 'request_unavailable'),
      );
    }

    Future<List<String>> codes(String id) async => [
      for (final row in await fixture().oauth.query(
        'SELECT id FROM public.invitation WHERE phantom_id = @id',
        {'id': id},
      ))
        row.single! as String,
    ];

    String link(String code, {String? id}) =>
        '${fixture().oauth.origin}/invite/$code${id == null ? '' : '?r=$id'}';

    Future<String> plainCode(
      JsonObject batch,
      String id, {
      required bool created,
    }) async {
      final item = jsonRows(
        batch['results'],
      ).singleWhere((r) => r['person_id'] == id);
      final code = (await codes(id)).single;
      expect(item['link'], link(code));
      expect(item, isNot(contains('request_title')));
      expect(item['created'], created);
      return code;
    }

    Future<void> age(String code) => people.ownerWrite(
      grantOwner,
      '''
UPDATE public.invitation SET created_at = now() - make_interval(secs => @age)
WHERE id = @code AND invited_id IS NULL
''',
      {'code': code, 'age': getIt<Env>().invitationTTL.inSeconds + 60},
    );

    Future<String> rotate(String code) async {
      // PhantomInviteEnsure has no rotate argument: the client's "new link"
      // action sends PhantomInviteRotate, which is saveInvite(rotate: true).
      final rotated = await fixture().graphqlSuccess(
        request.authorJwt,
        'mutation { phantomInviteRotate(id: "$person") }',
        'phantomInviteRotate',
      );
      expect(rotated, isNot(code));
      expect(await codes(person), [rotated]);
      return rotated! as String;
    }

    Future<void> cancel(String code) async => expect(
      await fixture().graphqlSuccess(
        request.authorJwt,
        'mutation { invitationDelete(id: "$code") }',
        'invitationDelete',
      ),
      isTrue,
    );

    // The organizer's pending-forward list, read the way the client reads it.
    Future<List<JsonObject>> pendingList(String id) async => jsonRows(
      await fixture().graphqlSuccess(
        request.authorJwt,
        'query { beaconPendingForwards(beaconId: "$id") { id phantomId state } }',
        'beaconPendingForwards',
      ),
    );

    Future<int> count(String table, String id) async =>
        (await fixture().oauth.query(
              'SELECT count(*) FROM public.$table WHERE phantom_id = @id',
              {'id': id},
            )).single.single!
            as int;

    Future<Map<String, int>> usage() =>
        AgentBudgetPgFixture(fixture().oauth).usage(writer.grant);

    Future<List<String>> recipients(String id) async => [
      for (final row in await fixture().oauth.query(
        'SELECT recipient_id FROM public.beacon_forward_edge WHERE beacon_id = @id',
        {'id': id},
      ))
        row.single! as String,
    ];

    Future<List<String>> forwards(String id) async => [
      for (final row in await fixture().oauth.query(
        'SELECT id FROM public.phantom_pending_forward WHERE beacon_id = @id',
        {'id': id},
      ))
        row.single! as String,
    ];

    Future<int> notifications() async =>
        (await fixture().oauth.query(
              'SELECT count(*) FROM public.notification_outbox',
            )).single.single!
            as int;

    Future<String> redeem(String code) async {
      final joiner = await people.createUser('New member');
      expect(
        await getIt<InvitationCase>().accept(
          invitationId: code,
          userId: joiner,
        ),
        InviteAcceptance.accepted,
      );
      return joiner;
    }

    Future<void> merge() => getIt<PhantomMergeCase>().runDue(
      leaseOwner: 'invite-acceptance',
      clock: DateTime.timestamp,
    );

    group('Personal invitation delivery', () {
      test(
        'plain links survive retries, age past the invitation TTL and follow rotation, but cancellation requires a fresh code',
        () async {
          final first = await prepare('new-link', [person]);
          final original = await plainCode(first, person, created: true);
          expect(first['performed_count'], 1);
          final paid = await usage();
          expect(paid.values, [1]);
          final reuse = await prepare('resume-link', [person]);
          expect(await plainCode(reuse, person, created: false), original);
          expect(reuse['performed_count'], 0);
          expect(await codes(person), [original]);

          final rotated = await rotate(original);
          final replay = await prepare('new-link', [person]);
          expect(await plainCode(replay, person, created: true), rotated);
          expect(replay['performed_count'], first['performed_count']);
          expect(await usage(), paid);
          expect(await codes(person), [rotated]);

          await cancel(rotated);
          expect(await codes(person), isEmpty);
          final dead = await getIt<InvitationCase>().preview(code: rotated);
          // A deleted invitation reads back as invalid: the code is not found.
          expect(dead.codeStatus, InviteCodeStatus.invalid);
          expect(dead.phantomInvite, isFalse);
          expect(dead.inviter, isNull);
          final replacement = await plainCode(
            await prepare('replace', [person]),
            person,
            created: true,
          );
          expect(replacement, isNot(rotated));
          // Person-linked invitations do not expire: an aged link is still
          // the person's live, redeemable link and is returned unchanged.
          await age(replacement);
          final aged = await prepare('after-ttl', [person]);
          expect(await plainCode(aged, person, created: false), replacement);
          expect(aged['performed_count'], 0);
          expect(
            (await getIt<InvitationCase>().preview(
              code: replacement,
            )).codeStatus,
            InviteCodeStatus.available,
          );
        },
      );

      test(
        'mixed shares bind each link to its recipient through rotation, replay and redemption',
        () async {
          final account = await request.recipient();
          final other = await request.phantom();
          Future<JsonObject> share() async => requireJsonMap(
            expectApplied(
              await writer.call(_share, 'move-desk', {
                'request_id': request.id,
                'recipients': [account, person],
              }),
            )['structuredContent'],
          );
          final first = await share();
          final code = (await codes(person)).single;
          final pending = jsonRows(first['pending']).single;
          expect(first['delivered'], [account]);
          expect(first['skipped'], isEmpty);
          expect(pending, {
            'phantom_id': person,
            'invite_link': link(code, id: request.id),
          });
          expect(await recipients(request.id), [account]);
          final effects = await fixture().oauth.query(
            '''
SELECT entity_kind, entity_id, outcome FROM public.agent_operation_effect
WHERE grant_id = @grant::uuid AND tool = @tool AND operation_id = 'move-desk'
''',
            {'grant': writer.grant.id, 'tool': _share},
          );
          expect(
            effects.map((row) => row.toList()),
            unorderedEquals([
              ['user', account, 'created'],
              ['phantom', person, 'queued'],
            ]),
          );
          final before = (await pendingList(request.id)).single;
          expect(before['phantomId'], person);
          expect(before['state'], 'pending');
          final batch = await prepare('draft-both', [person, other]);
          final shared = jsonRows(
            batch['results'],
          ).singleWhere((r) => r['person_id'] == person);
          expect(shared['link'], pending['invite_link']);
          expect(shared['request_title'], readText('Move a desk'));
          expect(shared['created'], isFalse);
          expect(await plainCode(batch, other, created: true), isNot(code));

          final rotated = await rotate(code);
          final sent = await notifications();
          final paid = await usage();
          final replay = await share();
          expect(replay['pending'], [
            {
              'phantom_id': person,
              'invite_link': link(rotated, id: request.id),
            },
          ]);
          expect(replay['delivered'], first['delivered']);
          expect(await forwards(request.id), [before['id']]);
          expect(await recipients(request.id), [account]);
          expect(await notifications(), sent);
          expect(await usage(), paid);
          expect(await codes(person), [rotated]);

          final joiner = await redeem(rotated);
          for (final reason in ['joining', 'merged']) {
            if (reason == 'merged') await merge();
            final result = await prepare('check-$reason', [person]);
            final item = jsonRows(result['results']).single;
            expect(item['reason'], reason);
            expect(item['created'], isFalse);
            expect(item, isNot(contains('link')));
            expect(await codes(person), [rotated]);
          }
          expect(
            await recipients(request.id),
            unorderedEquals([account, joiner]),
          );
          // The client's list carries only unresolved forwards (pending,
          // offered, lapsed), so the redeemed one leaves it; the stored
          // forward records the hand-over as claimed or delivered.
          expect(
            (await pendingList(
              request.id,
            )).where((row) => row['phantomId'] == person),
            isEmpty,
          );
          final settled = await fixture().oauth.query(
            'SELECT state::text FROM public.phantom_pending_forward '
            'WHERE id = @id',
            {'id': before['id']},
          );
          expect(settled.map((row) => row.single), [
            isIn(['claimed', 'delivered']),
          ]);
        },
      );

      test(
        'resuming skips foreign people without disclosing or replacing their links or queuing a share',
        () async {
          final owner = await people.createUser('Another organizer');
          final foreign = await people.createPhantom(owner, 'Desk mover');
          final privateCode = await getIt<PhantomCase>().saveInvite(
            ownerId: owner,
            id: foreign,
            rotate: false,
          );
          await expectUnavailable(request.id, [foreign]);
          expect(await forwards(request.id), isEmpty);
          expect(await count('phantom_pending_forward', foreign), 0);
          expect(await count('invitation', foreign), 1);
          expect(await codes(foreign), [privateCode]);
          final old = await plainCode(
            await prepare('initial', [person]),
            person,
            created: true,
          );
          await age(old);
          final batch = await prepare('resume', [foreign, person]);
          final skipped = jsonRows(
            batch['results'],
          ).singleWhere((r) => r['person_id'] == foreign);
          expect(skipped['reason'], 'not_found');
          expect(skipped, isNot(contains('link')));
          expect(batch.toString(), isNot(contains(privateCode)));
          expect(await count('invitation', foreign), 1);
          expect(await codes(foreign), [privateCode]);
          expect(await plainCode(batch, person, created: false), old);
        },
      );

      test(
        'resuming a draft returns only the plain invitation and never delivers the Request after publication',
        () async {
          final draft = await saveDraft(
            writer,
            'draft',
            fullDraft(timing: const {}),
          );
          final account = await request.recipient();
          await expectUnavailable(draft, [person, account]);
          expect(await codes(person), isEmpty);
          expect(await forwards(draft), isEmpty);
          expect(await recipients(draft), isEmpty);
          final batch = await prepare('for-draft', [person], forRequest: draft);
          final code = await plainCode(batch, person, created: true);
          expect(await forwards(draft), isEmpty);
          await age(code);
          final resumed = await prepare('return-to-draft', [
            person,
          ], forRequest: draft);
          final item = jsonRows(resumed['results']).single;
          expect(item, isNot(contains('request_title')));
          final current = (await codes(person)).single;
          // The aged person-linked code stays live and is not replaced.
          expect(current, code);
          expect(item['link'], link(current));
          expect(item['created'], isFalse);
          expect(await forwards(draft), isEmpty);
          expectApplied(
            await writer.call('tentura_request_publish', 'publish', {
              'request_id': draft,
            }),
          );
          expect((await writer.row(draft))['published_at'], isNotNull);
          expect(await pendingList(draft), isEmpty);
          await redeem(current);
          await merge();
          final status = await prepare('after-join', [person]);
          expect(jsonRows(status['results']).single['reason'], 'merged');
          expect(await forwards(draft), isEmpty);
          expect(await recipients(draft), isEmpty);
        },
      );
    });
  });
}
