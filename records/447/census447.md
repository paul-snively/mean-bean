# Part 447 census — P3.2.0-G renovation leg 2: unitLike + eta false rejects closed by the 4.38 defeq rules

All official verdicts measured with the pinned toolchain via `batt_gt447.conf` +
`records/441/batt_run.sh` (carrier-only): `elan run leanprover/lean4:v4.38.0-rc1 leanchecker
--from-export <fixture>.ndjson`, 120 s each. bean runs via `batt447.conf` against the final
build; mean verdicts from `scripts/mean-corpus-sweep.sh`; full-corpus legs
`scripts/corpora-check.sh` runs 1-3 and the mean sweep. Logs: `captures/official447.log`
(rc=0 ×9), `captures/bean447.log` (rc=0 ×9, controls rc=1 ×12 / rc=0 ×7), `captures/b447/*`,
`captures/off447/*`, `captures/corpcheck447_run*.log`, `captures/meansweep447.log`,
`captures/loc447.txt`.

## Ground truth vs bean/mean (post-port)

| fixture | official | bean | mean |
|---|---|---|---|
| renovation/good/128_unitLikePi | rc=0 | rc=0 | rc=0 |
| renovation/good/129_unitLikeStruct | rc=0 | rc=0 | rc=0 |
| renovation/good/130_unitLikeProofField | rc=0 | rc=0 | rc=0 |
| renovation/good/131_unitLikeNested | rc=0 | rc=0 | rc=0 |
| renovation/good/136_etaCtor | rc=0 | rc=0 | rc=0 |
| renovation/good/137_etaRecStruct | rc=0 | rc=0 | rc=0 |
| renovation/good/138_etaRuleK | rc=0 | rc=0 | rc=0 |
| perf/unit-like-eta-nested | rc=0 | rc=0 (0.01 s) | rc=0 (0.01 s) |
| perf/unit-like-eta-fail (control) | rc=0 | rc=0 (2 s) | rc=0 (3.0 s) |

The 8 target pins flip `reject gap-false-reject(PLAN-441)` → `accept` with closure tags
`unit-like-438(P-447;official-measured-accept-2026-12-23)` (128-131, ule) and
`eta-438(P-447;official-measured-accept-2026-12-23)` (136-138). Controls stay pinned and
bean-true: 12 reject controls (eta-ctor-alias; renovation/bad 025, 073, 090, 094, 103, 132,
133, 135, 140, 141; tutorial/bad/100_ruleKbad) measure bean rc=1 mean rc=1; 7 accept controls
(renovation/good 134, 139, 022, 070, 071, 091; tutorial/good/099_ruleK) measure rc=0 — the new
rules introduce no false accepts. corpcheck run 1 (pre-flip) localized the change to exactly
the 8 pins; run 2 (flipped pins) 529/529; run 3 (memo-fixed binary) — `captures/corpcheck447_run3.log`.

## Census arithmetic (480 adjudicated rows, 441 §Q join)

bean exact **427/480** (419 + 8). mean exact **427/480**: the run-1 mean divergence
(`perf/unit-like-eta-nested` timeout at 30 s / 1.04 GB, lane wall) was a missing-memo perf
defect (trace447 §4), not a verdict divergence; the `memo_unit_like` port (Lean
`m_unit_like`, type_checker.h:43-45) makes it accept in 0.01 s and the sweep reproduces every
pin. Divergence classes: **12 false rejects** (was 20), 21 byte-array declines, 18 perf
no-verdicts, 2 blessed no-verdicts — total 53 = 480 − 427.

## Remaining false-reject classes (12 rows, renovation roadmap order)

- NTree/PTree/mutual: renovation/good/{011_ImpMutB, 030_LMutB, 100_NTreeSmall, 104_NPTree} (4)
- `other/{mutual-structure-member, names-same-spelling, nested-binder-index,
  nested-empty-container, nested-via-second-mutual}` (5)
- `perf/{magma-string-n4, magma-string-pair-n9}` (2) — evaluator/defeq-depth cases
- `renovation/good/163_stringToByteArraySize` (1)

## Honest gaps recorded

1. `unit_like_core` shares `fill_tel`'s whnf-ing peel with the eta rules while Lean peels the
   ctor telescope with `binding_body` (no whnf). The equivalence holds for canonical ctor/
   recursor telescope heads (substitution never turns a Pi binder head into an application);
   no fixture polices a counterexample shape, and all 8 targets + 19 controls measure exact.
2. The `unit_like` fallback fires only after `eta_rec`/`eta_struct` fail, mirroring Lean's
   `is_def_eq` fallback ordering (default 4.38 config: eta struct, unit-like last before the
   structural check); a fixture combining a unit-like LHS with an eta-solvable spine has no
   independent adjudication beyond the measured corpus.
3. `memo_unit_like` caches both verdicts keyed (env-gen, ctx, term). Stale-entry semantics ride
   on the same `memo_gen`-bump argument as the whnf/defeq tables (Env.add is the only env
   mutation); no fixture forces a cross-generation reuse pattern.
