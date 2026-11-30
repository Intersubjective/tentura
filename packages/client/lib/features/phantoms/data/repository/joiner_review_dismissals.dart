import 'package:injectable/injectable.dart';
import 'package:shared_preferences/shared_preferences.dart';

@LazySingleton(env: [Environment.dev, Environment.prod])
final class JoinerReviewDismissals {
  final _preferences = SharedPreferencesAsync();

  Future<bool> wasDismissed(String accountId) async =>
      await _preferences.getBool(_key(accountId)) ?? false;

  Future<void> dismiss(String accountId) =>
      _preferences.setBool(_key(accountId), true);

  static String _key(String accountId) => 'joinerReview:dismissed:$accountId';
}
