# Dashboard friends preview: bounded work (V16)

2027-01-01, Linux x86-64, Intel Core i5-12600K (16 logical CPUs), local
`postgres-test` (`vbulavintsev/postgres-tentura:v0.9.1`), disposable database.
Reproduce from the root (the profile invokes `run_with_test_cleanup.sh`):

```sh
DASHBOARD_PLAN=1 nice -n 10 scripts/run_tests.sh server-files \
  test/data/repository/dashboard_friend_query_budget_pg_test.dart
```

The fixture freezes the source of the visible set at 1,000 people, not a
live graph calculation. It pins 400 non-discoverable Requests and forwards
120; the other 280 are inaccessible. Quiet has one accepted helper every
19th Request; dense has ten per Request. These are legacy admissions dated
by participant creation; V15 tests cover event dates and changes of admission.
The probe captures the actual three-person repository SELECT and parameters,
then runs `EXPLAIN (ANALYZE, BUFFERS)`. Cold means the visible-set cache was
cleared, **not** a PostgreSQL restart or a disk-cache flush. Hot p95 is the
19th of 20 sorted execution times, not planning, transport or HTTP time.

| Fixture | pairs | distinct IDs checked | readable IDs | permitted pairs | cold ms | hot p95 ms | target ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| single | 1 | 1 | 1 | 1 | 5.152 | 5.696 | — |
| quiet | 22 | 22 | 7 | 7 | 7.362 | 9.493 | 10 |
| dense | 4,000 | 400 | 120 | 1,200 | 29.920 | 30.799 | 50 |

Cold plan excerpts (actual rows, loops and shared buffers):

```text
quiet   Buffers: shared hit=1435
        CTE Scan on candidates (actual time=3.572..4.354 rows=22 loops=1)
        ProjectSet             (actual time=6.117..6.536 rows=7 loops=1)
        CTE Scan on permitted  (actual time=6.215..6.638 rows=7 loops=1)
dense   Buffers: shared hit=9304 dirtied=1 written=1
        CTE Scan on candidates (actual time=11.475..12.024 rows=400 loops=1)
        ProjectSet             (actual time=16.117..22.850 rows=120 loops=1)
        CTE Scan on permitted  (actual time=19.570..26.770 rows=1200 loops=1)
```

One SQL round trip, one materialized `beacon_readable_ids` invocation per
preview, no scalar `beacon_can_read_admitted_helpers` per pair. The initial
dense probe exceeded 200 ms hot p95. Instead of invoking visibility functions
inside the participation loop, the query anti-joins both directions of blocks,
materializes effective hides once and deduplicates before the content wall.
The admission log only dates currently permitted pairs. No message, reaction,
activity-event or replay scan, new index or change to `constellationField`.
Timing is diagnostic only; the PG tests assert work and output, not host speed.
