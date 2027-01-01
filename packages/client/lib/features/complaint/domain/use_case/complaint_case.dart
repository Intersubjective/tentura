import 'package:get_it/get_it.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/domain/port/beacon_write_port.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura/features/credentials/domain/entity/credential_types.dart';
import 'package:tentura/features/credentials/domain/use_case/credentials_case.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/app/di/phantom_actions.dart';

import '../../data/repository/complaint_repository.dart';
import '../util/feedback_email.dart';

@injectable
final class ComplaintCase {
  ComplaintCase(
    this._complaintRepository,
    this._credentialsCase,
    this._beacons,
    this._profiles,
    this._field,
  );

  final ComplaintRepository _complaintRepository;
  final CredentialsCase _credentialsCase;
  final BeaconWritePort _beacons;
  final ProfileRepositoryPort _profiles;
  final ConstellationRepositoryPort _field;

  /// The app logger used by the complaint form for best-effort lookups.
  Logger get logger => Logger.root;

  /// The visible name and attribution for the target of a complaint.
  Future<({String title, String author})?> fetchReportedItem(String id) async {
    if (id.startsWith('B')) {
      final beacon = await _beacons.fetchBeaconById(id);
      return (title: beacon.title, author: beacon.author.shownName);
    }
    if (id.startsWith('U')) {
      final profile = await _profiles.fetchById(id);
      return (title: profile.shownName, author: '');
    }
    if (id.startsWith('PH')) {
      final person = await _field.findSharedPhantom(id);
      if (person != null) {
        return (title: person.displayName, author: person.owner.displayName);
      }
    }
    return null;
  }

  Future<void> create({
    required String id,
    required ComplaintType type,
    required String email,
    required String details,
  }) async {
    final hideReportedEntry = id.startsWith('B')
        ? GetIt.I
              .maybeGet<ConstellationFieldHideCase>()
              ?.prepareReportedEntryHide(id)
        : null;
    await _complaintRepository.create(
      id: id,
      type: type,
      email: email,
      details: details,
    );
    if (id.startsWith('PH')) {
      try {
        await PhantomActions().hideSharedEntry(id);
      } on Object catch (error) {
        logger.info('Hidden shared entry $id after report: $error');
      }
    } else {
      try {
        await hideReportedEntry?.call();
      } on Object catch (error) {
        // The report already succeeded. Eligibility may have changed since.
        logger.info('Could not hide reported entry $id: $error');
      }
    }
  }

  /// First linked email-OTP credential identifier, if it looks like an email.
  Future<String?> resolveDefaultFeedbackEmail() async {
    final methods = await _credentialsCase.fetch();
    for (final credential in methods.credentials) {
      if (credential.type != CredentialTypes.emailOtp) {
        continue;
      }
      final identifier = credential.identifier.trim();
      if (isValidFeedbackEmail(identifier)) {
        return identifier;
      }
    }
    return null;
  }
}
