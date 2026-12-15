@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';

import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import 'mcp_admission_pg_fixture.dart';

Future<void> main() => registerGrantTests('admission_policy', (fixture) {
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
