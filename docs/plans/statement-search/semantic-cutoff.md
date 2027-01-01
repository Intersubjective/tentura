# Semantic candidate floor (#1710)

Measured locally with `capsearch.embed.Embedder('gemma-mini20-int8a4')`,
`encode_uncached` in query and passage roles, batch size 1. Dot products
of unit vectors, before fusion. The queries come from QA; the passages
below reconstruct the topics, **not** the original accounts or exact wording.
This is a small calibration set, not a held-out accuracy estimate. Recheck
when `kEncoderVersion` or `kBackgroundVersion` changes.

| Query | Intended statement cosine | Above `nl-en-ru-v1` mean | Related Request cosine |
|---|---:|---:|---:|
| leaky tap | .765 | .187 | .853 |
| починить кран | .766 | .187 | .796 |
| сантехнека | .744 | .166 | .688 |
| belastingaangifte | .857 | .256 | .885 |
| Belastngdienst | .755 | .154 | .758 |
| zuurdesembrood | .825 | .172 | .721 |
| печь хлеб | .725 | .072 | .862 |
| off-grid power | .852 | .283 | — |
| солнечные панели | .732 | .162 | — |
| lekke band | .611 | .007 | .592 |
| ремонт велосипеда и тормозов | .815 | .210 | .745 |

Negative controls: `quantum teleportation unicorn 9999` (max .596 statement,
.594 Request), `astrophotography`, `orchid pollination`, `квантовая телепортация единорога 9999`,
`перевод с японского`, `археологические раскопки`, `kwantumteleportatie eenhoorn 9999`,
`walvissen spotten`, `schaken voor kinderen`, `xqzwplkj 48291`.

* Statements: require ≥ .71 (negative maximum .707) and ≥ .07 above
  the passage's mean against `kBackgroundQueries` (weakest of the seven
  good QA hits: .072). Lift alone admits astrophotography → solar (.090).
* Requests and Posts have no background. Require ≥ .72: above both the
  controls (max .671) and bread → piano (.705), just under the Dutch →
  Russian bread hit. The plumbing typo misses the example Request but
  keeps the person. The bike statement lacks a flat tyre reference and
  `lekke band` scores near background; don't promote it by relative rank.
* Apply to vector candidates before reciprocal rank fusion, including the
  people path used by Forward. Direct and keyword candidates still enter
  independently. No query-specific boosts: the solar and bike repair examples
  already lead on adjusted similarity in this sample. That doesn't establish
  the order with the original wording or other keyword candidates.

## Passages (one per line)

Statements:

```text
I fix leaking faucets, plumbing and broken water pipes.
I install off-grid solar inverters and batteries.
Ik help met de Nederlandse belastingaangifte en de Belastingdienst.
Помогаю с юридическими вопросами и договорами аренды.
Ik bak zuurdesembrood en geef workshops.
Fietsreparatie: ik repareer bakfietsen en remmen.
```

Requests:

```text
Help needed fixing a leaking kitchen tap
Hulp met belastingaangifte gezocht
Нужен настройщик пианино
Wie kan mijn bakfiets repareren?
Научите печь хлеб на закваске
```
