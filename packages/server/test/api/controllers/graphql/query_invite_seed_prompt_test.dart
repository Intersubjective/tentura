import 'package:mockito/mockito.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/query/query_invite_seed_prompt.dart';
import 'package:tentura_server/domain/capability/capability_evidence_models.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/use_case/invite_seed_attestation_case.dart';

import '../../../domain/use_case/capability_projection_case_mocks.mocks.dart';
import '../../../domain/use_case/capability_routing_case_mocks.mocks.dart'
    hide MockRoutingMutePort;
import 'invite_seed_resolver_mocks.mocks.dart';
import 'invite_seed_resolver_test_helper.dart';

void main() {
  late MockCapabilityEvidencePort capabilityEvidence;
  late MockInviteSeedPromptPort promptPort;
  late MockInviteGenealogyRepositoryPort genealogyPort;
  late MockUserBlockRepositoryPort blockPort;
  late MockMutatingUnitOfWorkPort unitOfWork;
  late InviteSeedAttestationCase inviteSeedCase;
  late QueryInviteSeedPrompt inviteSeedQuery;

  const actor = 'alice';
  const subject = 'carol';

  setUp(() {
    capabilityEvidence = MockCapabilityEvidencePort();
    promptPort = MockInviteSeedPromptPort();
    genealogyPort = MockInviteGenealogyRepositoryPort();
    blockPort = MockUserBlockRepositoryPort();
    unitOfWork = MockMutatingUnitOfWorkPort();
    inviteSeedCase = buildInviteSeedCase(
      promptPort: promptPort,
      genealogyPort: genealogyPort,
      evidencePort: capabilityEvidence,
      blockPort: blockPort,
      unitOfWork: unitOfWork,
    );
    inviteSeedQuery = QueryInviteSeedPrompt(
      inviteSeedAttestationCase: inviteSeedCase,
    );
    stubAuthorizedInviter(
      genealogyPort: genealogyPort,
      promptPort: promptPort,
      blockPort: blockPort,
      actor: actor,
      subject: subject,
      evidencePort: capabilityEvidence,
    );
  });

  group('inviteSeedPromptState', () {
    test('passes jwt.sub as actorId to promptStateFor', () async {
      final field = inviteSeedQuery.all.singleWhere(
        (f) => f.name == 'inviteSeedPromptState',
      );

      final result = await field.resolve!(null, {
        kGlobalInputQueryJwt: const JwtEntity(sub: actor),
        'subjectId': subject,
      });

      verify(
        promptPort.stateFor(inviterId: actor, inviteeId: subject),
      ).called(1);
      verify(
        capabilityEvidence.activeSeedSlugs(
          observerId: actor,
          subjectId: subject,
        ),
      ).called(1);
      expect(result, {
        'inviterUserId': actor,
        'inviteeUserId': subject,
        'state': PromptStateValue.pending.name,
      });
    });

    test('never includes historical ledger slugs', () async {
      stubAuthorizedInviter(
        genealogyPort: genealogyPort,
        promptPort: promptPort,
        blockPort: blockPort,
        actor: actor,
        subject: subject,
        evidencePort: capabilityEvidence,
        seedSlugs: {'pets', 'transport'},
      );
      final field = inviteSeedQuery.all.singleWhere(
        (f) => f.name == 'inviteSeedPromptState',
      );

      final result = await field.resolve!(null, {
        kGlobalInputQueryJwt: const JwtEntity(sub: actor),
        'subjectId': subject,
      });

      expect(result, {
        'inviterUserId': actor,
        'inviteeUserId': subject,
        'state': PromptStateValue.pending.name,
      });
    });
  });
}
