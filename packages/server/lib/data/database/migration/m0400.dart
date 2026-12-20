part of '_migrations.dart';

/// The «Find me by email» explainer is answered once per account. Accounts
/// that already stored a choice have answered it.
final m0400 = Migration('0400', [
  '''
ALTER TABLE public.user_privacy_setting
  ADD COLUMN explainer_dismissed boolean NOT NULL DEFAULT false
''',
  'UPDATE public.user_privacy_setting SET explainer_dismissed = true',
]);
