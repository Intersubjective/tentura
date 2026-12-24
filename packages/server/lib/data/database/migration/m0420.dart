part of '_migrations.dart';

/// The same limit the server applies before writing; `char_length` counts code
/// points, as it does.
final m0420 = Migration('0420', [
  '''
ALTER TABLE public.statement_revision
  ADD CONSTRAINT statement_revision_body_length CHECK (char_length(body) <= 2048)
''',
]);
