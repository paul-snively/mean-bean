# Part 446 census — P3.2.0-G renovation leg 1: level-`imax` false rejects closed by the 4.38 decision port

All official verdicts measured with the pinned toolchain via `batt_gt446.conf` +
`records/441/batt_run.sh` (carrier-only): `elan run leanprover/lean4:v4.38.0-rc1 leanchecker
--from-export <fixture>.ndjson`, 120 s each. bean runs via `batt446.conf` against the final
build; mean verdicts from `scripts/mean-corpus-sweep.sh`. Logs: `captures/official446.log`
(rc=0 ×11, rc=1 ×8), `captures/bean446.log` (rc=0 ×11, rc=1 ×8), `captures/b446/*` (bean
messages), `captures/off446/*` (official messages); surface controls `captures/leqctl446/k*.lean`
(+ `.out`); sweep/corpcheck logs `captures/meansweep446.log`, `captures/corpcheck446_run2.log`.

## Ground truth vs bean/mean (post-port)

| fixture | official | bean | mean | bean reject message (controls) |
|---|---|---|---|---|
| renovation/good/109_levelImaxAbsorbRight | rc=0 | rc=0 | rc=0 | — |
| renovation/good/110_levelImaxAbsorbLeft | rc=0 | rc=0 | rc=0 | — |
| renovation/good/111_levelImaxSameRight | rc=0 | rc=0 | rc=0 | — |
| renovation/good/112_levelImaxTwice | rc=0 | rc=0 | rc=0 | — |
| renovation/good/113_levelImaxDistribLeft | rc=0 | rc=0 | rc=0 | — |
| renovation/good/114_levelImaxDistribRight | rc=0 | rc=0 | rc=0 | — |
| renovation/good/115_levelImaxNested | rc=0 | rc=0 | rc=0 | — |
| renovation/good/116_levelImaxLeMax | rc=0 | rc=0 | rc=0 | — |
| renovation/good/123_levelImaxSuccSelfMaxOne | rc=0 | rc=0 | rc=0 | — |
| renovation/good/124_levelBasPair | rc=0 | rc=0 | rc=0 | — |
| renovation/good/125_levelBasPairLe | rc=0 | rc=0 | rc=0 | — |
| renovation/bad/117_levelImaxIsNotMax | rc=1 | rc=1 | rc=1 | body type mismatch (line 12) |
| renovation/bad/118_levelImaxNotComm | rc=1 | rc=1 | rc=1 | body type mismatch (line 12) |
| renovation/bad/119_levelImaxNotAssoc | rc=1 | rc=1 | rc=1 | body type mismatch (line 16) |
| renovation/bad/120_levelMaxImaxNotAbsorb | rc=1 | rc=1 | rc=1 | body type mismatch (line 13) |
| renovation/bad/121_levelImaxNotRight | rc=1 | rc=1 | rc=1 | body type mismatch (line 11) |
| renovation/bad/122_levelImaxNotGeLeft | rc=1 | rc=1 | rc=1 | constructor field universe level too big (line 11) |
| renovation/bad/126_levelImaxSuccSelfNot | rc=1 | rc=1 | rc=1 | body type mismatch (line 10) |
| renovation/bad/127_levelBasPairOffByOne | rc=1 | rc=1 | rc=1 | body type mismatch (line 12) |

The 11 target pins flip `reject gap-false-reject(PLAN-441)` → `accept` with closure tag
`level-normalization-438-canonical(P-446;official-measured-accept-2026-12-23)`; the 8 bad
controls keep their reject pins and stay rejected (no false accepts introduced). The wider
reject-pinned level sweep (bugs/level-imax-{as-max,leq,normalization},
bugs/def-undeclared-universe-imax, bugs/proj-of-imax-prop, bugs/closure-level-subst,
bugs/const-level-arity, bugs/constlevels, bugs/inductive-universe-offset,
other/inductive-undeclared-universe, other/nested-container-universe,
corner-cases/level-index-out-of-order, tutorial/bad/{048,052}) stayed bean=1 mean=1, and the
good controls (renovation/good/106–108, tutorial/good/015–016) stayed bean=0 mean=0.

## Census arithmetic (480 adjudicated rows, 441 §Q join)

bean exact **419/480** (408 + 11). mean exact **419/480**: the historical mean −1 row is CLOSED
as measured — `perf/magma-list-deep-n21` (441 table: official=accept, bean=0, mean=124 DIVERGE)
now measures bean accept 61.01 s and mean accept 80.32 s (`slow-ok`), both matching the official
accept; the shared-kernel linearization (trace446 §4 bug 3) is credited for the bean 185 s→61 s
improvement seen between corpcheck run1 and run2. Divergence classes: **20 false rejects** (was
31), 21 byte-array declines, 18 perf no-verdicts, 2 blessed no-verdicts — total 61 = 480 − 419.

## Remaining false-reject classes (20 rows, renovation roadmap order)

- unitLike 128–131 (4) and eta 136–138 (3); `perf/unit-like-eta-nested` (1)
- NTree/PTree/mutual: renovation/good/{011_ImpMutB, 030_LMutB, 100_NTreeSmall, 104_NPTree} (4)
- `other/{mutual-structure-member, names-same-spelling, nested-binder-index,
  nested-empty-container, nested-via-second-mutual}` (5)
- `perf/{magma-string-n4, magma-string-pair-n9}` (2) — bean rejects (`argument type mismatch`
  at deep lines) where official accepts; these are evaluator/defeq-depth cases, not level cases
- `renovation/good/163_stringToByteArraySize` (1)

## Honest gaps recorded

1. `Canonical` path ordering uses `Name.compare` on bean's fully-qualified interned names; the
   port is verdict-safe under that order (the canonical form only needs a total order consistent
   within one comparison, and all 11+8 fixtures measure exact). Pathological interning orders
   are not policed by any fixture.
2. Level metavariables (`Level.mvar`) do not exist in bean (exports carry no level mvars); the
   4.38 procedures' mvar branches are dead code in bean and were not ported (`ctor_to_nat`
   assigns no mvar case). If a future export format carries level mvars this is a real gap.
3. The bean unit-test `geq-kernel-spots` pins the k1–k7 4.38 ctor-universe battery verdicts;
   deeper `geq_go` shapes beyond the fixture set are trusted only via the Canonical branch
   (which 4.38 proves complete by Géran's construction, not re-proved here).
