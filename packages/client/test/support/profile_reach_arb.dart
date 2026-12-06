import 'dart:convert';
import 'dart:io';

Map<String, dynamic> profileAppMessages(String language) =>
    jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
        as Map<String, dynamic>;

/// Expected compact rating labels from the localization source. Looking up
/// the keys in the ARB lets the tests compile before l10n is regenerated.
({String open, String closed}) profileReachBadgeLabels(String language) {
  final messages = profileAppMessages(language);
  final open = messages['profileReachOpen'];
  final closed = messages['profileReachClosed'];
  if (open is! String || closed is! String) {
    throw StateError('Missing compact reach labels in the $language ARB');
  }
  return (open: open, closed: closed);
}
