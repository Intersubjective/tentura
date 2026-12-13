part of '_migrations.dart';

/// Separate live image ownership from the immutable prefix of its object URL.
/// Erasure can detach a referenced image without moving the original object.
final m0385 = Migration('0385', [
  '''
ALTER TABLE public.image
  ADD COLUMN retained_after_erasure boolean NOT NULL DEFAULT false,
  ADD COLUMN owner_id text GENERATED ALWAYS AS (
    CASE WHEN NOT retained_after_erasure THEN author_id END
  ) STORED,
  ADD CONSTRAINT image_owner_id_fkey FOREIGN KEY (owner_id)
    REFERENCES public."user"(id) ON UPDATE RESTRICT ON DELETE CASCADE,
  DROP CONSTRAINT image__author_id__fkey
''',
  'CREATE INDEX image_owner_id_idx ON public.image (owner_id)',
]);
