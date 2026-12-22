# records/443/captures — raw artifacts, Part 443 (P-441v prelude canonicality guard)

Carrier-law note: every verdict here is an exit code read without pipes; walls via
`/usr/bin/time -f 'wall=%e s peak=%M kB'`; all census logic is OCaml (`../tools/canon443.ml`).

## Official (pinned `elan run leanprover/lean4:v4.38.0-rc1 leanchecker --from-export`)

- `census443_official.txt` (one level up): rc per `bad-prelude/*` fixture — 20 accepts / 6 rejects,
  identical to part 441 §Q. `off443_*.err` = stderr per run (empty on accepts; 4.38 leanchecker
  writes its verdict line to stdout). `off443_*.out` = combined output for the 6 rejects
  (verdict messages captured).
- `controls443_official.txt`: official rc for the four `nat-add-*` controls (all 1) and
  `nat-add-lie-accepted` re-measured.

## bean/mean on this build

- `census443_beanmean.txt` (one level up): bean+mean rc and bean rejection message per fixture
  (26/26 reject, final build).
- `controls443.txt`: bean+mean on `nat-add-*`, `nat-log2-*`, `init-prelude` controls (final build).
- `corpcheck443_run1.log` + `corpcheck443_run1_ledger.tsv`: run 1 against the OLD table — 24
  failures, including the soundness finding `nat-add-lie-consistent got=accept` (§4a) and the
  contention-induced `magma-string-n4` timeout.
- `corpcheck443_run2.log` + `corpcheck443_run2_ledger.tsv`: run 2, final build + flipped table —
  all 529 match, rc=0, wall 832.44 s.
- `mean443_sweep.log`: `scripts/mean-corpus-sweep.sh` vs the flipped table — 529 fixtures, 0
  divergences, rc=0, wall 827.87 s.
- `expected_pre443.tsv`: the ledger as it stood BEFORE the 21 pin flips (post-flip table lives at
  `tests/corpora/expected.tsv`).

## Perf (solo re-runs, slow-ok envelope)

- `grind_i1.txt`, `grind_i2.txt`, `beta_i1.txt`: bean solo walls/peaks (grind-ring-5 33.38 / 33.32 s,
  beta-ladder 7.15 s) vs Part 442 solo baselines.
- `prefix_bean.err`, `prefix_mean.err`: cslib prefix `cslib_trunc442b` (`/tmp/opencode/probe442/`)
  bean rc=0 33.61 s / 2 343 400 kB; mean rc=0 47.10 s / 1 809 264 kB.

## Forensics

- `canon443_init.txt`: canonical declaration dump of `tests/corpora/arena/init-prelude.ndjson`
  (Nat/Bool/String + op bodies) produced by `../tools/canon443.ml`.
