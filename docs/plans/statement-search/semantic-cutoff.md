# Semantic candidates (#1710, second QA return)

The 7.95.0 calibration on short single-skill passages did not generalize.
With the pinned quantized model, `leaky tap` → an English sentence about
leaking faucets scored .765, but the Russian plumbing statement below
scored .675. Requiring **both** .71 cosine and .07 lift therefore lost a
real match even without truncation. Splitting alone doesn't fix this.

## What the server compares

* The native prefixes match the model card: `task: search result | query: `
  and `title: none | text: `. The bundled tokenizer adds special tokens;
  the 256-token limit includes the prefix. Compare L2-normalized 768-D
  `sentence_embedding` outputs. For each statement passage, lift is its
  query dot product **minus the mean of that passage's dot products**
  with the six `nl-en-ru-v1` background queries, not a population percentile
  or subtraction of a mean vector before normalization.
* Keep the whole statement. Also encode distinct nonblank lines, splitting
  lines over 320 code points at sentences and wrapping long runs. Group
  adjacent parts for at most 16 extra inferences. This is a work bound,
  not a guarantee against tokenizer truncation for arbitrary Unicode.
  Each passage gets its **own** mean. Keep the highest qualifying lift per
  person; quote its original visible revision. Repetition adds no votes.
* Put a bare pair of ASCII words in `Can you help me with a …?` inside
  the query prefix. This supplies context for ambiguous short phrases
  (`lekke band` in particular), not topic-specific synonyms. No extra model
  call. Field shares this query vector with Requests and Posts; they still
  use cosine ≥ .72 without lift. Literal matching uses the original query.
* Automatic Forward still returns and matches the combined title and
  description literally. Encode the title alone when it has at least four
  words; otherwise keep both. In the plumbing example adding timing and
  location raised the tax passage above the plumbing one **before** fusion.
  A typed query replaces both.
* Require statement cosine ≥ .66 and lift ≥ .05. Drop neighbours more than
  .05 lift below the best **eligible** hit unless they independently reach
  .10 (.16 for four or more distinct non-filler words, where a shared place
  alone can exceed .10). Only with a semantic people hit, ignore lexical
  votes from filler alone or, for these longer queries, less than one third
  of the non-filler words. Otherwise an `и` alone can win the quote on a
  rank tie. Preserve direct matches, exact phrases, literal subphrases of
  two or more meaningful words (multiple skills) and keyword-only fallback.

## Calibration, not a held-out accuracy estimate

Local ONNX Runtime, batch 1, reconstructed QA topics (not a dump of QA
accounts). Cosine / lift before fusion. The native regression in
`test/statement_search/v04_semantic_demo_pg_test.dart` exercises indexing,
Postgres, Field and Forward with the same model. Set `ORT_DYLIB_PATH`,
`TENTURA_ENCODER_LIBRARY` and `TENTURA_ENCODER_DIR` for that run.

| Query → statement | 7.95 whole | New |
|---|---:|---:|
| leaky tap → RU plumbing | .675 / .101 | .692 / .118 |
| flat tire → EN inner tubes | .706 / .094 | .736 / .124 |
| lekke band → NL fietsreparatie | .611 / .007 | .671 / .067 |
| солнечные панели → cargo bikes + inverters + tools | .635 / .043 | .732 / .162 |
| ремонт велосипеда и тормозов → EN inner tubes | .822 / .210 | .822 / .210 |
| Forward leaking faucet + description → RU plumbing | .654 / .080 | .666 / .092 |
| same Forward → unrelated tax in Delft | .686 / .093 | .549 / −.043 |
| quantum teleportation unicorn 9999 → solar card | .614 / .054 | .614 / .054 |
| walvissen spotten → unrelated NL fietsreparatie | .631 / .026 | .677 / .072 |

Across 48 EN/RU/NL queries × 10 statements, before merging by person or
adding literal hits: 28 → 65 of 67 related pairs, 0 → 8 of 413 unrelated.
Across the same queries × 5 Requests: 20 → 20 of 28 related, 2 → 3 of 212
unrelated. The last row beats the true `lekke band` on **both** axes;
there is no separating margin. Prefer recall, not rejection of every weak
match. Recheck with changes to the encoder or background.

## Rollout

Migration 0445 adds nullable arrays to the private vector row and queues
already indexed multiline or >320-character statements in non-retained
generations. No model or background switch. Existing whole vectors stay
readable while the normal worker runs. Replacement is atomic under the
source revision and worker lease checks; failed or stale writes leave the
prior result intact. Withdrawal/deletion removes passages with their row.
No content reindex, manual rebuild or wait for the queue before searching.

## Server regression map

| Path | Check under `test/statement_search/` |
|---|---|
| Field EN/RU/NL, four missed paraphrases, wrong Russian quote, nonsense across people/Requests/Posts | `v04_semantic_demo_pg_test.dart` (native encoder → PostgreSQL → GraphQL) |
| Forward automatic plumbing vs tax, and typed override | same native test, plus `l03_rank_fusion_test.dart` for weak words vs a second skill |
| Mixed skills, repeats, beyond 256 tokens | `v04_passages_test.dart` and the native test |
| Freshness: old row, failed replacement, new row, stale worker, withdrawal | `v04_passages_pg_test.dart` |
| Role, Request state | Existing visibility filters still run before ranking; `l04_field_api_pg_test.dart`, `l06_live_hybrid_pg_test.dart` |
| Input devices, network UI, phone/desktop layout | Not applicable: server ranking only, no client changes |
