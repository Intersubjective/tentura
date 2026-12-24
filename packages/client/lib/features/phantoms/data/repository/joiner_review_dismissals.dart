import 'package:injectable/injectable.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What older clients recorded on the device after closing a joiner review.
/// The account's acknowledgement now lives on the server; this record is read
/// once per account to move it there, then cleared.
@LazySingleton(env: [Environment.dev, Environment.prod])
final class JoinerReviewDismissals {
  final _preferences = SharedPreferencesAsync();

  /// Null means the device holds no record for the account.
  Future<Set<String>?> read(String accountId) async {
    final ids = await _preferences.getStringList(_proposalKey(accountId));
    if (ids != null) return ids.toSet();

    // Even older clients only recorded that the review was seen.
    final dismissed = await _preferences.getBool(_dismissedKey(accountId));
    return dismissed == true ? <String>{} : null;
  }

  /// Writes the record in the format older clients used.
  Future<void> save(String accountId, Set<String> proposalIds) =>
      _preferences.setStringList(_proposalKey(accountId), proposalIds.toList());

  Future<void> clear(String accountId) async {
    await _preferences.remove(_proposalKey(accountId));
    await _preferences.remove(_dismissedKey(accountId));
  }

  static String _proposalKey(String accountId) =>
      'joinerReview:shownProposals:$accountId';

  static String _dismissedKey(String accountId) =>
      'joinerReview:dismissed:$accountId';
}
