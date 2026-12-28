import 'dart:async';

import 'package:injectable/injectable.dart';
import 'package:rxdart/rxdart.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/port/trust_preference_repository_port.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/profile/domain/exception.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/settings/domain/use_case/quiet_forwards_case.dart';

/// An open question whether to show the sender's forwards more quietly.
typedef NamedQuietOffer = ({String id, Profile sender});

/// The questions about quiet forwards that Activity still has to ask. It
/// remembers which ones the signed-in viewer is done with for this session.
@lazySingleton
final class QuietOffersCase {
  QuietOffersCase(
    this._quiets,
    this._preferences,
    this._profiles,
    this._contacts,
    AuthCase auth,
  ) {
    _accounts = auth.currentAccountChanges().distinct().listen((accountId) {
      _accountId = accountId;
      _done.clear();
      _accountChanges.add(null);
    });
  }

  final QuietForwardsCase _quiets;
  final TrustPreferenceRepositoryPort _preferences;
  final ProfileRepositoryPort _profiles;
  final ContactsCase _contacts;

  final _accountChanges = StreamController<void>.broadcast();
  late final StreamSubscription<String> _accounts;
  String _accountId = '';

  /// Offers closed or answered since the viewer signed in.
  final _done = <String>{};

  /// Fires when what is shown belongs to somebody who has signed out.
  Stream<void> get accountChanges => _accountChanges.stream;

  /// Fires when [nextOffer] may have another answer.
  Stream<void> get changes => MergeStream([
    _quiets.changes,
    _contacts.changes,
  ]);

  @disposeMethod
  Future<void> dispose() async {
    await _accounts.cancel();
    await _accountChanges.close();
  }

  /// The first open offer in the server's order, or null. An offer whose
  /// sender cannot be named is passed over.
  Future<NamedQuietOffer?> nextOffer() async {
    final accountId = _accountId;
    if (await _preferences.fetchNoisyWallEnabled()) return null;
    for (final offer in await _quiets.openOffers()) {
      if (_done.contains(offer.id)) continue;
      final Profile sender;
      try {
        sender = await _profiles.fetchById(offer.senderId);
      } on ProfileFetchException {
        continue;
      }
      if (accountId != _accountId) return null;
      if (sender.shownName.trim().isEmpty) continue;
      return (id: offer.id, sender: sender);
    }
    return null;
  }

  Future<void> accept(String offerId) async {
    await _quiets.acceptOffer(offerId: offerId);
    _done.add(offerId);
  }

  Future<void> decline(String offerId) async {
    await _quiets.declineOffer(offerId: offerId);
    _done.add(offerId);
  }

  /// Puts the offer away until the viewer signs in again; it stays open.
  void close(String offerId) => _done.add(offerId);
}
