part of '_migrations.dart';

/// Visual choices are independent of taxonomy and of any uploaded cover.
final m0436 = Migration('0436', [
  '''
ALTER TABLE public.beacon
  ADD COLUMN hero_icon_id text CHECK (hero_icon_id IN ('gear','sparkle','sun','heart','music')),
  ADD COLUMN hero_color_id text CHECK (hero_color_id IN ('blue','green','orange','purple','yellow'))
''',
]);
