import 'package:injectable/injectable.dart';
import 'package:shared_preferences/shared_preferences.dart';

@LazySingleton(env: [Environment.dev, Environment.prod])
final class JoinerReviewDismissals {
  final _preferences = SharedPreferencesAsync();

  /// Null means the account has never closed a review.
  Future<Set<String>?> read(String accountId) async {
    final ids = await _preferences.getStringList(_proposalKey(accountId));
    if (ids != null) return ids.toSet();

    // Older clients only recorded that the review was seen.
    final dismissed = await _preferences.getBool(
      'joinerReview:dismissed:$accountId',
    );
    return dismissed == true ? <String>{} : null;
  }

  Future<void> save(String accountId, Set<String> proposalIds) =>
      _preferences.setStringList(_proposalKey(accountId), proposalIds.toList());

  static String _proposalKey(String accountId) =>
      'joinerReview:shownProposals:$accountId';
}
