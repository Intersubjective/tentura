import 'package:shared_preferences/shared_preferences.dart';
import 'package:synchronized/synchronized.dart';

/// First-run disclosure, stored on this device separately for each account.
final class FollowDisclosurePreferences {
  static final _lock = Lock();
  final _preferences = SharedPreferencesAsync();

  /// Record the first presentation, whether or not the viewer presses Dismiss.
  /// Serialize the read/write so overlapping Request screens cannot both show it.
  Future<bool> claimFirstPresentation(String accountId) =>
      _lock.synchronized(() async {
        final key = 'requestFollow:disclosureSeen:$accountId';
        if (await _preferences.getBool(key) ?? false) return false;
        await _preferences.setBool(key, true);
        return true;
      });
}
