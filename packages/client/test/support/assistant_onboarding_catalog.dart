import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'assistant_onboarding_copy.dart';

Map<String, Object?> decodeOnboardingCatalog(String json) =>
    jsonDecode(json) as Map<String, Object?>;

String localizedOnboardingMessage(
  Map<String, Object?> english,
  Map<String, Object?> local,
  bool Function(String) matches, {
  required String description,
  bool requireVisible = false,
  bool requireTranslation = false,
}) {
  final keys = [
    for (final entry in english.entries)
      if (!entry.key.startsWith('@') &&
          entry.value is String &&
          matches(entry.value! as String) &&
          (!requireVisible ||
              (local[entry.key] is String &&
                  find
                      .text(local[entry.key]! as String, findRichText: true)
                      .evaluate()
                      .isNotEmpty)))
        entry.key,
  ];
  expect(keys, hasLength(1), reason: 'English ARB supplies $description');
  final translated = local[keys.single];
  expect(
    translated,
    isA<String>().having((s) => s.trim(), 'copy', isNotEmpty),
    reason: 'locale ARB supplies $description',
  );
  if (requireTranslation) {
    expect(
      translated,
      isNot(english[keys.single]),
      reason: '$description is translated',
    );
  }
  return translated! as String;
}

String localizedOnboardingTitle(
  Map<String, Object?> english,
  Map<String, Object?> local,
) => localizedOnboardingMessage(
  english,
  local,
  (s) => s == onboardingTitleEn,
  description: 'the onboarding banner title',
);

String localizedOnboardingExplanation(
  Map<String, Object?> english,
  Map<String, Object?> local, {
  required bool translated,
}) => localizedOnboardingMessage(
  english,
  local,
  (s) =>
      RegExp(
        r'\b(?:assistant|AI)\b.*\b(?:people|invit\w*|network|group)\b|\b(?:people|invit\w*|network|group)\b.*\b(?:assistant|AI)\b',
        caseSensitive: false,
      ).hasMatch(s) &&
      RegExp(r'^[^.!?]+[.!?]$').hasMatch(s),
  description:
      'the visible one-sentence explanation of inviting people with an assistant',
  requireVisible: true,
  requireTranslation: translated,
);

String localizedOnboardingPrompt(
  Map<String, Object?> english,
  Map<String, Object?> local, {
  required bool ru,
}) {
  final prompt = localizedOnboardingMessage(
    english,
    local,
    (s) => s == onboardingPromptEn,
    description: 'the approved onboarding prompt',
  );
  expect(prompt, ru ? onboardingPromptRu : onboardingPromptEn);
  return prompt;
}
