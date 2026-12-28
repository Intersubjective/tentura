import 'package:mockito/mockito.dart';
import 'package:test/test.dart';

import 'package:tentura_server/domain/capability/capability_evidence_models.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/invite_seed_attestation_case.dart';

import '../../api/controllers/graphql/invite_seed_resolver_mocks.mocks.dart';
import '../../api/controllers/graphql/invite_seed_resolver_test_helper.dart';
import 'capability_projection_case_mocks.mocks.dart'
    show MockUserBlockRepositoryPort;

void main() {
  late MockInviteSeedPromptPort promptPort;
  late MockInviteGenealogyRepositoryPort genealogyPort;
  late MockUserBlockRepositoryPort blockPort;
  late MockMutatingUnitOfWorkPort unitOfWork;
  late InviteSeedAttestationCase case_;

  const actor = 'alice';
  const subject = 'carol';

  setUp(() {
    promptPort = MockInviteSeedPromptPort();
    genealogyPort = MockInviteGenealogyRepositoryPort();
    blockPort = MockUserBlockRepositoryPort();
    unitOfWork = MockMutatingUnitOfWorkPort();
    case_ = buildInviteSeedCase(
      promptPort: promptPort,
      genealogyPort: genealogyPort,
      blockPort: blockPort,
      unitOfWork: unitOfWork,
    );
  });

  for (final state in PromptStateValue.values) {
    test('returns $state without inferring any private labels', () async {
      stubAuthorizedInviter(
        genealogyPort: genealogyPort,
        promptPort: promptPort,
        blockPort: blockPort,
        actor: actor,
        subject: subject,
        promptState: state,
      );
      final view = await case_.promptStateFor(
        actorId: actor,
        subjectId: subject,
      );
      expect(view.state, state);
      expect(view.slugs, isEmpty);
    });
  }

  test('unauthorized inviter never reads the prompt', () async {
    when(
      blockPort.isBlockedPair(a: actor, b: subject),
    ).thenAnswer((_) async => false);
    when(genealogyPort.inviterOf(subject)).thenAnswer((_) async => 'bob');

    await expectLater(
      case_.promptStateFor(actorId: actor, subjectId: subject),
      throwsA(isA<UnauthorizedException>()),
    );
    verifyZeroInteractions(promptPort);
  });
}
