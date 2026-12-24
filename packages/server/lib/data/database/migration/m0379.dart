part of '_migrations.dart';

// Post draft bodies are limited by the server's grapheme policy. PostgreSQL's
// char_length counts code points, so retain that constraint for Requests only.
final m0379 = Migration('0379', [
  '''
ALTER TABLE public.beacon
  DROP CONSTRAINT beacon__description_len,
  ADD CONSTRAINT beacon__description_len
    CHECK (kind = 1 OR char_length(description) <= 2048)
''',
]);
