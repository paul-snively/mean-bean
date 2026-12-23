# records/445/captures — Part 445 measurement artifacts

- `official45.log` + `off45/*.out` — pinned-toolchain battery (`batt_gt45.conf` via
  `records/441/batt_run.sh`): official rc=1 on all three corner-cases; rejection messages on
  stdout ("unknown constant 'T.base'", "unknown constant 'T'", "Invalid inductive type MdNest").
- `beanmean45.log` + `bm45/*.err` — bean and mean on the three fixtures, final binary: rc=1 each,
  identical line numbers and law-specific messages.
- `corpcheck445_run1.log` — first corpus pass, rc=1: `1 failure(s)` —
  `corner-cases/vanishing-occurrence expected=accept got=reject` (the positivity-guard regression,
  see census §Design iteration).
- `corpcheck445_run2.log` — corpus pass after the fix: `all 529 pinned fixtures match`, rc=0.
- `mean445_sweep.log` — mean-side ledger: `529 fixtures, 0 divergences from bean pins`, rc=0.
- `runtest445.log` (rc=0, 65 tests), `purity445.log` (rc=0, 307 audited occurrences).
