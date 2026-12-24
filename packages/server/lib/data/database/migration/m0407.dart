part of '_migrations.dart';

/// Shared lexical analysis for statement text and queries, independent of
/// session search settings and of any stored documents.
final m0407 = Migration('0407', [
  r'''
CREATE OR REPLACE FUNCTION public.statement_search_tokens(body text)
RETURNS TABLE (
  term text, start_utf16 integer, end_utf16 integer,
  dutch text, english text, russian text
)
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
AS $$
-- Keep separators in the offset scan. Each supplementary code point takes
-- two Dart code units, and composition can change the length of a word.
WITH pieces AS (
  SELECT n, parts[1] AS original, coalesce(parts[1], parts[2]) AS chunk
  FROM regexp_matches(
    body COLLATE pg_catalog.pg_c_utf8,
    '(\.?[[:alnum:]_%][[:alnum:]_%\u0300-\u036f]*(?:\+\+|#)?)|([^[:alnum:]_%.]+|\.)',
    'g'
  ) WITH ORDINALITY AS t(parts, n)
), widths AS (
  SELECT n, original, char_length(chunk) + regexp_count(chunk, '[\U00010000-\U0010ffff]') AS width
  FROM pieces
), spans AS (
  SELECT normalize(lower(original), NFC) AS word, width,
         sum(width) OVER (ORDER BY n)::integer AS stop
  FROM widths
), words AS (
  SELECT word, width, stop,
         word ~ '[a-z\u00e0-\u00f6\u00f8-\u024f\u1e00-\u1eff]' AS latin
  FROM spans
  WHERE word IS NOT NULL
)
-- Give each dictionary the complete token. PostgreSQL's document parser
-- would first turn C++ and C# into c and .NET into net.
SELECT word, stop - width, stop,
       CASE WHEN latin THEN (ts_lexize('pg_catalog.dutch_stem', word))[1] END,
       CASE WHEN latin THEN (ts_lexize('pg_catalog.english_stem', word))[1] END,
       CASE WHEN word ~ '[а-яё]' THEN (ts_lexize('pg_catalog.russian_stem', word))[1] END
FROM words
ORDER BY stop
$$
''',
  r'''
CREATE OR REPLACE FUNCTION public.statement_search_match(query_text text, body text)
RETURNS TABLE (matched_terms integer, total_terms integer, highlights jsonb)
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
AS $$
WITH terms AS (
  SELECT DISTINCT term, dutch, english, russian
  FROM public.statement_search_tokens(query_text)
), hits AS (
  SELECT q.term, d.start_utf16, d.end_utf16, q.term = d.term AS exact
  FROM terms q
  JOIN public.statement_search_tokens(body) d
    ON q.term = d.term OR q.dutch = d.dutch
    OR q.english = d.english OR q.russian = d.russian
), occurrences AS (
  -- Credit distinct query terms, but display each original span only once.
  SELECT start_utf16, end_utf16, bool_or(exact) AS exact
  FROM hits
  GROUP BY start_utf16, end_utf16
)
SELECT (SELECT count(DISTINCT term)::integer FROM hits),
       (SELECT count(*)::integer FROM terms),
       coalesce(jsonb_agg(jsonb_build_object(
         'start', start_utf16, 'end', end_utf16,
         'kind', CASE WHEN exact THEN 'exact' ELSE 'inflected' END
       ) ORDER BY start_utf16), '[]'::jsonb)
FROM occurrences
$$
''',
]);
