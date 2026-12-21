@Tags(['pg', 'repo-files'])
library;

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/port/phantom_merge_repository_port.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_refusal_fixture.dart';
import 'mcp_admission_pg_fixture.dart';
import 'mcp_participants_fixture.dart';
import 'mcp_request_pg_fixture.dart';

Future<void> main() async {
  await _decisions();
  await admissionDecisionTests();
}

Future<void> _decisions() => registerGrantTests('admission_policy', (fixture) {
  for (final tool in [acceptTool, declineTool, removeTool]) {
    group(tool, () {
      Future<AdmissionOffer> prepare({
        AgentAdmissionMode mode = AgentAdmissionMode.any,
        bool foreign = false,
      }) => AdmissionOffer.create(
        fixture(),
        mode: mode,
        foreign: foreign,
        admitted: tool == removeTool,
      );

      JsonObject arguments(AdmissionOffer offer) => {
        ...offer.args,
        if (tool != acceptTool) 'reason': 'timing',
      };

      test('admission off refuses the action before confirmation', () async {
        final offer = await prepare(mode: AgentAdmissionMode.off);
        final before = await offer.snapshot();
        expectAdmissionRefused(
          await offer.data.call(tool, 'disabled', arguments(offer)),
        );
        expect(await offer.snapshot(), before);
      });

      for (final steward in [false, true]) {
        final role = steward ? 'a steward' : 'another user';
        test('only the author can act, not $role', () async {
          final offer = await prepare(foreign: true);
          expect(offer.author, isNot(offer.data.owner));
          if (steward) {
            await fixture().oauth.query(
              '''
INSERT INTO public.beacon_steward (beacon_id, user_id) VALUES (@id, @owner)
''',
              {'id': offer.id, 'owner': offer.data.owner},
            );
          }
          final before = await offer.snapshot();
          expectAdmissionRefused(
            await offer.data.call(tool, 'not-author', arguments(offer)),
          );
          expect(await offer.snapshot(), before);
        });
      }

      test(
        'a read-only author grant is challenged for admission.write',
        () async {
          final offer = await prepare();
          final token = await PeopleReadPgFixture(
            fixture(),
          ).token(offer.author);
          final before = await offer.snapshot();
          final response = await fixture().probe.post(
            'tools/call',
            token: token,
            revision: '2025-11-25',
            params: {
              'name': tool,
              'arguments': {...arguments(offer), 'operation_id': 'read-only'},
            },
          );
          expect(response.statusCode, 403, reason: response.body);
          expect(
            response.headers['www-authenticate'],
            allOf(
              contains('error="insufficient_scope"'),
              contains('scope="admission.write"'),
            ),
          );
          expect(await offer.snapshot(), before);
        },
      );
    });
  }
});

Future<void>
admissionDecisionTests() => registerGrantTests('admission_decisions', (
  fixture,
) {
  for (final role in ['steward', 'candidate', 'admitted', 'outsider']) {
    test(
      'the $role cannot make author decisions or create an operation with admission scope',
      () async {
        final offer = await AdmissionOffer.create(fixture(), admitted: true);
        final pending = await offer.volunteer('Pending');
        final actor = switch (role) {
          'steward' => await offer.steward(),
          'candidate' => await offer.volunteer('Candidate'),
          'admitted' => await offer.volunteer('Another helper', admit: true),
          _ => await PeopleReadPgFixture(fixture()).createUser('Outsider'),
        };
        const label = 'Driver';
        await getIt<HelpOfferCase>().setRoleLabel(
          beaconId: offer.id,
          actorUserId: offer.author,
          offerUserId: offer.helper,
          roleLabel: label,
        );
        final viewer = await offer.viewer(actor);
        // Do not mistake a missing scope, disabled admission or unfamiliarity
        // for an author check. All actors have the same permissive policy.
        await fixture().expectMutationSuccess(
          viewer.jwt,
          updateGrant(
            viewer.grant,
            authorizeScopes,
            version: await fixture().grantVersion(viewer.jwt, viewer.grant),
            confirmMode: AgentConfirmMode.allOutward,
          ),
          'agentGrantUpdate',
        );
        final missing = generateId('B');
        final refusals = <http.Response>[];
        Future<void> denied(
          String tool,
          JsonObject args,
          String operation,
        ) async {
          final before = await offer.effects(operations: true);
          Future<List<int>> call(String id) async {
            final reply = await viewer.call(tool, {
              ...args,
              'operation_id': operation,
              'request_id': id,
            });
            final context = '$role: $tool ($operation)';
            final after = await offer.effects(operations: true);
            for (final table in const [
              'beacon_help_offer',
              'beacon_participant',
              'agent_operation',
              'agent_operation_effect',
            ]) {
              expect(before[table], isA<List<Object?>>(), reason: table);
              expect(after[table], before[table], reason: '$context: $table');
            }
            expect(after, before, reason: context);
            refusals.add(reply);
            return reply.bodyBytes;
          }

          final hidden = await call(offer.id);
          // prepareAuthoredWrite intentionally masks an author mismatch as
          // the same request_unavailable refusal as an unknown Request, even
          // when the app lets this principal (e.g. a steward) read the Request.
          expect(hidden, await call(missing), reason: '$role: $tool');
        }

        await denied(acceptTool, {'user_id': pending}, 'accept');
        await denied(declineTool, {
          'user_id': pending,
          'reason': 'Timing',
        }, 'decline');
        await denied(removeTool, {...offer.args, 'reason': 'Timing'}, 'remove');
        await denied(ParticipantAction.label.tool, {
          ...offer.args,
          'role_label': 'Replacement',
        }, 'label');
        expect((await offer.appOffer())['roleLabel'], label);
        await denied(ParticipantAction.respond.tool, {
          ...responseArgs(offer, invite: true),
          'user_id': pending,
        }, 'respond');
        await denied(ParticipantAction.release.tool, {
          ...offer.args,
          'reason': 'Timing',
        }, 'release');
        await offer.setStatus(BeaconStatus.enoughHelp);
        final backup = await offer.volunteer('Backup');
        await denied(acceptTool, {
          'user_id': backup,
          'standby': true,
        }, 'standby');
        await denied(ParticipantAction.declineRest.tool, {
          'reason': 'Enough',
        }, 'decline-rest');
        // Exercise every action even while some are absent from discovery.
        for (final reply in refusals) {
          expectMcpRefusal(reply, 'request_unavailable');
        }
      },
    );
  }

  for (final standby in [false, true]) {
    final decision = standby ? 'standby' : 'accept';
    test(
      'a grant seeded off refuses $decision without offering confirmation',
      () async {
        final offer = await AdmissionOffer.create(
          fixture(),
          mode: AgentAdmissionMode.off,
          backup: standby,
        );
        await offer.data.privacy.setMode(
          offer.data.grant,
          AgentConfirmMode.allOutward,
        );
        final before = await offer.effects(operations: true);
        expectMcpRefusal(
          await offer.data.call(acceptTool, 'disabled', {
            ...offer.args,
            if (standby) 'standby': true,
          }),
          'admission_not_allowed',
        );
        expect(await offer.effects(operations: true), before);
        final viewer = await offer.viewer(offer.author);
        expect(
          await readRows(viewer, ParticipantAction.roster, offer.id),
          isEmpty,
        );
      },
    );
    test(
      'turning admission off between preview and confirmation vetoes $decision',
      () async {
        final offer = await AdmissionOffer.create(fixture(), backup: standby);
        final args = {...offer.args, if (standby) 'standby': true};
        final before = await offer.effects();
        await offer.changePolicy(
          AgentAdmissionMode.any,
          confirmMode: AgentConfirmMode.allOutward,
        );
        final key = expectConfirmationRequired(
          await offer.data.call(acceptTool, 'preview', args),
        );
        expect(await offer.effects(), before);
        await offer.changePolicy(
          AgentAdmissionMode.off,
          confirmMode: AgentConfirmMode.allOutward,
        );
        expectMcpRefusal(
          await offer.data.call(acceptTool, key, args, confirm: true),
          'admission_not_allowed',
        );
        expectMcpRefusal(
          await offer.data.call(acceptTool, 'fresh', args),
          'admission_not_allowed',
        );
        expect(await offer.effects(), before);
        expect(await offer.isAdmitted(), isFalse);
        final viewer = await offer.viewer(offer.author);
        expect(
          await readRows(viewer, ParticipantAction.roster, offer.id),
          isEmpty,
        );
      },
    );
  }

  test(
    'known-only rejects an unfamiliar volunteer and admits a manually linked one',
    () async {
      final offer = await AdmissionOffer.create(fixture());
      await offer.changePolicy(AgentAdmissionMode.knownOnly);
      final before = await offer.effects();
      expectMcpRefusal(
        await offer.data.call(acceptTool, 'unknown', offer.args),
        'admission_not_allowed',
      );
      expect(await offer.effects(), before);
      final phantom = await PeopleReadPgFixture(
        fixture(),
      ).createPhantom(offer.author, 'Van driver');
      expect(
        await getIt<PhantomMergeCase>().merge(
          ownerId: offer.author,
          phantomId: phantom,
          userId: offer.helper,
          origin: PhantomMergeOrigin.manualLink.code,
        ),
        isA<PhantomMerged>(),
      );
      expectApplied(await offer.data.call(acceptTool, 'known', offer.args));
      expect((await offer.appOffer())['roomAccess'], RoomAccessBits.admitted);
      final viewer = await offer.viewer(offer.author);
      final roster = await readRows(viewer, ParticipantAction.roster, offer.id);
      expect(roster.map((row) => field(row, 'userId')), [offer.helper]);
    },
  );
});
