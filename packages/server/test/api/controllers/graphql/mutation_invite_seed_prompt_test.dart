import 'package:mockito/mockito.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/mutation/mutation_invite_seed_prompt.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/invite_seed_attestation_case.dart';

import '../../../domain/use_case/capability_projection_case_mocks.mocks.dart'
    show MockUserBlockRepositoryPort;
import '../../../domain/use_case/capability_routing_case_mocks.mocks.dart';
import 'invite_seed_resolver_mocks.mocks.dart';
import 'invite_seed_resolver_test_helper.dart';

void main() {
  late MockCapabilityEvidencePort capabilityEvidence;
  late MockInviteSeedPromptPort promptPort;
  late MockInviteGenealogyRepositoryPort genealogyPort;
  late MockUserBlockRepositoryPort blockPort;
  late MockMutatingUnitOfWorkPort unitOfWork;
  late InviteSeedAttestationCase inviteSeedCase;
  late MutationInviteSeedPrompt mutation;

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
    mutation = MutationInviteSeedPrompt(
      inviteSeedAttestationCase: inviteSeedCase,
    );
    stubAuthorizedInviter(
      genealogyPort: genealogyPort,
      promptPort: promptPort,
      blockPort: blockPort,
      actor: actor,
      subject: subject,
    );
  });

  Future<Object?> resolveInviteSeedPromptAnswer() async {
    final field = mutation.all.singleWhere(
      (f) => f.name == 'inviteSeedPromptAnswer',
    );
    return field.resolve!(null, {
      kGlobalInputQueryJwt: const JwtEntity(sub: actor),
      'subjectId': subject,
    });
  }

  Future<Object?> resolveInviteSeedPromptSkip() async {
    final field = mutation.all.singleWhere(
      (f) => f.name == 'inviteSeedPromptSkip',
    );
    return field.resolve!(null, {
      kGlobalInputQueryJwt: const JwtEntity(sub: actor),
      'subjectId': subject,
    });
  }

  group('invitation setup without labels', () {
    const name = 'inviteSeedPromptAnswer';
    test('$name accepts omission without withdrawing evidence', () async {
      when(
        promptPort.markAnswered(inviterId: actor, inviteeId: subject),
      ).thenAnswer((_) async {});
      final field = mutation.all.singleWhere((field) => field.name == name);
      expect(
        await field.resolve!(null, {
          kGlobalInputQueryJwt: const JwtEntity(sub: actor),
          'subjectId': subject,
        }),
        isTrue,
      );
      verifyNever(
        capabilityEvidence.upsertSeedAttestation(
          observerId: anyNamed('observerId'),
          subjectId: anyNamed('subjectId'),
          slugs: anyNamed('slugs'),
        ),
      );
      verify(
        promptPort.markAnswered(inviterId: actor, inviteeId: subject),
      ).called(1);
    });
  });
  group('inviteSeedPromptSkip', () {
    test('passes jwt.sub as actorId to skip', () async {
      when(
        promptPort.markSkipped(inviterId: actor, inviteeId: subject),
      ).thenAnswer((_) async {});

      final result = await resolveInviteSeedPromptSkip();

      expect(result, isTrue);
      verify(
        promptPort.markSkipped(inviterId: actor, inviteeId: subject),
      ).called(1);
    });
  });

  group('non-inviter cannot seed', () {
    test('inviteSeedPromptAnswer propagates UnauthorizedException', () async {
      when(genealogyPort.inviterOf(subject)).thenAnswer((_) async => 'bob');

      await expectLater(
        resolveInviteSeedPromptAnswer(),
        throwsA(isA<UnauthorizedException>()),
      );
    });
  });
}
