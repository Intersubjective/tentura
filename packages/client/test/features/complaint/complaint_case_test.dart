import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/features/complaint/data/repository/complaint_repository.dart';
import 'package:tentura/features/complaint/domain/use_case/complaint_case.dart';
import 'package:tentura/features/credentials/domain/entity/credential_entity.dart';
import 'package:tentura/features/credentials/domain/entity/credential_types.dart';
import 'package:tentura/features/credentials/domain/use_case/credentials_case.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';

import '../credentials/credentials_case_test.dart'
    show FakeCredentialsRepository, TrackingAuthLocal;
import 'recording_complaint_case.dart'
    show
        EmptyComplaintFieldRepository,
        FakeComplaintBeacons,
        FakeComplaintProfiles;

class _FakeComplaintRepository extends Fake implements ComplaintRepository {}

class _RecordingComplaintRepository extends Fake
    implements ComplaintRepository {
  final created = <String>[];

  @override
  Future<void> create({
    required String id,
    required String email,
    required String details,
    required ComplaintType type,
  }) async {
    created.add(id);
  }
}

class _RecordingPhantomRepository extends Fake implements PhantomRepositoryPort {
  _RecordingPhantomRepository(this.hiddenIds);

  final List<String> hiddenIds;

  @override
  Future<void> hideSharedEntry({required String id}) async {
    hiddenIds.add(id);
  }
}

void main() {
  late FakeCredentialsRepository credentialsRepo;
  late CredentialsCase credentialsCase;
  late ComplaintCase case_;

  setUp(() {
    credentialsRepo = FakeCredentialsRepository();
    credentialsCase = CredentialsCase(
      credentialsRepo,
      TrackingAuthLocal(),
    );
    case_ = ComplaintCase(
      _FakeComplaintRepository(),
      credentialsCase,
      FakeComplaintBeacons(),
      FakeComplaintProfiles(),
      EmptyComplaintFieldRepository(),
    );
  });

  group('create', () {
    test('reports on a shared entry hide it for the viewer', () async {
      const entryId = 'PH0123456789ab';
      final hiddenIds = <String>[];
      final complaintRepo = _RecordingComplaintRepository();
      final getIt = GetIt.I
        ..pushNewScope(
          init: (scope) {
            scope
              ..registerSingleton<PhantomRepositoryPort>(
                _RecordingPhantomRepository(hiddenIds),
              )
              ..registerSingleton<Logger>(Logger.detached('complaint-case'));
          },
        );
      addTearDown(getIt.popScope);
      final subject = ComplaintCase(
        complaintRepo,
        credentialsCase,
        FakeComplaintBeacons(),
        FakeComplaintProfiles(),
        EmptyComplaintFieldRepository(),
      );
      await subject.create(
        id: entryId,
        type: ComplaintType.violatesPlatformRules,
        email: '',
        details: 'Misleading attribution on the Field.',
      );
      expect(complaintRepo.created, [entryId]);
      expect(hiddenIds, [entryId]);
    });
  });

  group('resolveDefaultFeedbackEmail', () {
    test('returns first valid email_otp identifier', () async {
      credentialsRepo.credentials = [
        const CredentialEntity(
          id: 'c1',
          type: CredentialTypes.ed25519Device,
          identifier: 'pubkey',
        ),
        const CredentialEntity(
          id: 'c2',
          type: CredentialTypes.emailOtp,
          identifier: 'user@example.com',
        ),
      ];

      expect(await case_.resolveDefaultFeedbackEmail(), 'user@example.com');
    });

    test('returns null when no email_otp credential', () async {
      credentialsRepo.credentials = [
        const CredentialEntity(
          id: 'c1',
          type: CredentialTypes.ed25519Device,
          identifier: 'pubkey',
        ),
      ];

      expect(await case_.resolveDefaultFeedbackEmail(), isNull);
    });

    test('returns null when email_otp identifier is not an email', () async {
      credentialsRepo.credentials = [
        const CredentialEntity(
          id: 'c1',
          type: CredentialTypes.emailOtp,
          identifier: 'not-an-email',
        ),
      ];

      expect(await case_.resolveDefaultFeedbackEmail(), isNull);
    });
  });
}
