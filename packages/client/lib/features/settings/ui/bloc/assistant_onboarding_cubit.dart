import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:tentura/features/credentials/domain/use_case/credentials_case.dart';

/// How long after the account is created the offer still counts as "after
/// registration" when this session did not register it (an invite accepted
/// on the web landing registers outside the app).
const _kOfferWindow = Duration(hours: 1);

/// Whether the post-registration assistant offer applies: the account was
/// just registered and has no active assistant. False until known, and false
/// if that can't be read (the offer is optional, so it fails closed).
class AssistantOnboardingCubit extends Cubit<bool> {
  AssistantOnboardingCubit(
    this._credentials, {
    required this.registeredHere,
    required this.accountCreatedAt,
  }) : super(false) {
    unawaited(_check());
  }

  final CredentialsCase _credentials;

  /// This session created the account.
  final bool registeredHere;

  /// When the account was created, if it can be told.
  final Future<DateTime?> Function() accountCreatedAt;

  Future<void> _check() async {
    try {
      final grants = await _credentials.fetchAgentGrants();
      if (!grants.every((grant) => grant.revoked)) return;
      final created = registeredHere ? null : await accountCreatedAt();
      final offered =
          registeredHere ||
          (created != null &&
              DateTime.timestamp().difference(created) < _kOfferWindow);
      if (!isClosed) emit(offered);
    } on Object {
      // Stay hidden.
    }
  }
}
