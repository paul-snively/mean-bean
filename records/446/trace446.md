# Part 446 trace — P3.2.0-G renovation leg 1: universe-level decision procedures (4.38 port)

Date: 2026-12-23. Toolchain: `leanprover/lean4:v4.38.0-rc1` (pinned via elan). Scope: close the
level-`imax` false-reject class (11 fixtures: renovation/good 109-116, 123-125), the first of the
31 `gap-false-reject(PLAN-441)` rows.

## 1. Forensics (why bean rejected)

Bean's level machinery was a port of the 4.36 C++ kernel (`src/kernel/level.cpp`): atom-based
normalize (IMax as its own atom, offsets never distributed), `geq` as a hand-rolled decision
procedure with deliberate incompleteness on raw imax nodes (bounds an imax only via its RHS),
`is_equivalent` = raw-structural or normalize==normalize.

The 11 fixtures exercise the imax/max absorption, distribution, and `basPair` laws, e.g.
`imax (imax u v) 1 ≤ max 1 (imax u v)` and `imax u (succ v) ≤ succ (imax u v)`-class facts. Bean's
4.36-ported geq could not prove them → `body type mismatch` / `constructor field universe level
too big` at the ctor-field gate. Board stats + direct battery (below) confirm official ACCEPT on
all 11.

Ground truth for WHY: 4.38 moved the level decision procedures out of C++ into Lean
(`src/Lean/Level.lean`, the 4.37 rewrite after Géran, "A Canonical Form for Universe Levels"):

- `lean_level_geq u v = u == v || geq_go (normalize u) (normalize v) || Canonical.normalize v ≤ Canonical.normalize u`
  (`Level438.lean` geq@800; `k438_level.cpp` delegates to `lean_level_geq`).
- `lean_level_is_equiv u v = u == v || normalize u == normalize v || Canonical.normalize (normalize u) == Canonical.normalize (normalize v)`
  (`isEquiv@569`).
- The `Canonical` branch (Géran canonical form: path-conditioned sublevel maps, `C(const) + V(var,offset)`
  nodes, subsumption, `NormLevel.le` Theorem 39) is exactly where the imax absorption/distribution
  laws become provable (`Canonical@412-561`, `normalize@381`).
- Kernel call sites unchanged in shape: `is_geq` at the ctor-field level gate
  (`k438_inductive.cpp:468`), `is_equivalent` at Sort defeq (`k438_type_checker.cpp:815`),
  `is_prop` = level normalizes to zero (`k438_type_checker.cpp:373`),
  `is_def_eq(level) = is_equivalent` (`k438_type_checker.cpp:815`).
- Smart constructors stay RAW at mkLevelMax/mkLevelIMax (`k438_level.cpp`); the semantic rules
  (`mkLevelMaxCore`, `mkLevelIMaxCore`) run at construction sites like substParams; decisions are
  made exclusively by the procedures above. `mk_imax` absorbs to max only when the RHS is
  never-zero (`k438_level.cpp:108`), `is_not_zero` recurses Succ→true, Max→either, IMax→RHS only
  (`k438_level.cpp:151-160`).

## 2. Official measurements (battery, carrier `records/441/batt_run.sh`)

`records/446/captures/official446.log` (conf `batt_gt446.conf`, 120 s cap, rc read without pipes):
11× rc=0 on 109-116,123-125 (the false-reject targets — official accepts);
8× rc=1 on 117-122,126,127 (the adjacent bad controls — official rejects).

## 3. Surface controls for the unit-test flip (k1–k7)

The bean unit test `geq-kernel-spots` pinned 4.36-leanchecker verdicts (deliberate incompleteness).
Re-measured against pinned 4.38 (`records/446/captures/leqctl446/k*.lean` + `k*.out`, 2026-12-23):

- k1 `Type (imax (imax u v) 1)` / ctor `Type 0 → K1` — ACCEPT (rc=0).
- k2 same, ctor `Type 1` — REJECT (rc=1): field level 3 > `max 2 ((imax u v) + 1)`.
- k3–k5 ctor `Type (u+1)` / `Type (v+1)` / `Type (max (v+1) 1)` — REJECT (field level `v+3`/`u+3` too big).
- k6 `Type (imax u v + 1)` / ctor `Type v` — **ACCEPT** (rc=0). This is the law 4.36 rejected:
  `max 0 v = v ≤ succ (imax u v)` now provable via Canonical `le`.
- k7 `Type (imax u v)` / ctor `Type (v+1)` — REJECT (`v+3 > max 1 (imax u v)`).

The test was rewritten to the 4.38 verdicts (k6-class fact flips to `L.leq (max 0 v) (succ (imax u v))`
HOLDS), with the k1–k7 battery recorded as ground truth.

## 4. Implementation (shared kernel, `kernel/kernel.ml` Level functor)

Ported the 4.38 decision procedures verbatim:

- `norm438` = `Level.normalize` (isAlreadyNormalizedCheap short-circuit; max flattening + normLt
  ordering + explicit-universe subsumption + per-segment offset rebuild via accMax/mkMaxAux; imax
  via never_zero → max, else mkIMaxAux rules; offsets re-wrapped, never distributed into imax).
- `Canonical` sublevel maps: `c_aux` (normalizeAux: path-conditioned C/V nodes, imax splitting over
  succ/max/imax/param RHS, ordered_insert conditioning), `subsumption`/`minimize`/`subsume_by`,
  `c_le` (NormLevel.le), `c_eq`.
- `geq l1 l2 = eqv l1 l2 || geq_go (norm438 l1) (norm438 l2) || c_le (c_normalize l2) (c_normalize l1)`
  (memoized, `lv_tab3`). `geq_go` mirrors NormLevel.geqGo (LHS max → either side; RHS max → both;
  RHS imax → both conjuncts; LHS imax → its RHS).
- `eq a b = eqv a b || eqv (norm438 a) (norm438 b) || c_eq (c_normalize (norm438 a)) (c_normalize (norm438 b))`
  — this is what `level_eq` (Sort defeq) and `sort_is_type`/isProp now call.
- BUILD side switched to the 4.38 smart constructors: `max`/`imax` implement mkLevelMaxCore/
  mkLevelIMaxCore (absorb only when semantically justified: equal, zero, explicit-subsumption,
  equal level-offset; imax→max iff never-zero RHS, imax u 0 = 0, imax 0 u = imax 1 u = u, imax u u = u);
  `subst_param` mirrors substParams (view recursion re-running the smart rules). `succ` is raw.
- The 4.36 atom machinery (atomize/of_atoms/atom_cmp/atom_covers, memoized succ/max, the old
  geq_core, atom-based check_levels/is_not_zero) was deleted; `check_levels` walks the raw level
  tree via `B.level_view` (same law, cheaper); kernel-level `is_not_zero` = `Level.never_zero`
  (matches `k438_level.cpp:151-160` exactly).

Bugs found and fixed during the port:

1. `c_le` non-subset branch looped (`go cur m` instead of `go cur rest`) — a hung bean run; fixed.
2. `norm438` max-rebuild seed passed the raw level instead of `get_level_offset start` — double
   counted the outer offset; fixed.
3. `collect`/`flat` (max flattening) used `@` appends — quadratic on deep left-nested chains
   (unit test `levels-200k`-class 100k max nesting); linearized with a reversed accumulator
   (identical output sequence, `List.sort` follows).
4. `norm_cheap` recursed one frame per succ (200k+ from parser chains); routed through the
   iterative `peel_succ`.
5. `c_normalize` memoization was briefly dropped for LOC and reinstated via `memo1` over a
   dedicated `cv_tab` (type-annotated table; memo1 generalized to take its table argument) —
   Canonical caching is hot in defeq (`eq`/`geq` third branch).

## 5. Measurements on bean/mean (final binary)

- Target battery (`batt446.conf` → `captures/bean446.log`): 11× rc=0, 8× rc=1 — exact match with
  official per fixture.
- Sweep (this session, 38 fixtures, 30 s cap): 11 targets bean=0 mean=0; 22 reject-pinned
  level/imax fixtures (renovation/bad 117-122,126,127; bugs/level-imax-*, def-undeclared-universe-imax,
  proj-of-imax-prop, closure-level-subst, const-level-arity, constlevels, inductive-universe-offset;
  other/inductive-undeclared-universe, nested-container-universe; corner-cases/level-index-out-of-order;
  tutorial/bad 048, 052) bean=1 mean=1; 5 good controls (renovation/good 106-108, tutorial/good
  015-016) bean=0 mean=0. No false accepts introduced.
- magma-string-n4 solo: 11.15 s rc=1 (P445 baseline 10.95 s) — the transient magma timeouts in
  corpcheck run1 were the intermediate (pre-linearization) build machinery, not the final one.

## 6. Gates

Landed: main = 59bab049e1cfdc432d7d260b6eabd73b72c48951 (jj lunpsztr), pushed 2026-12-23.

- Corpcheck (final binary, run 2): `corpcheck: all 529 pinned fixtures match`, rc=0
  (`/tmp/opencode/corpcheck446_run2.log`). (Run 1 on an intermediate pre-linearization build
  showed 2 failures — magma-string timeouts from the quadratic `collect` machinery; superseded.)
- runtest: `dune runtest --force` rc=0, 65 tests (level_laws updated to the 4.38 verdicts).
- locgate GREEN (code-only): kernel 1288/1550, bean footprint 1867/2000, mean footprint 1999/2000,
  bean tier 579/760.
- purity GREEN (307→306 audited occurrences — the port deleted the ref-based succ/max memoizers).
- ocamlopt GREEN (bean.exe bare-ocamlopt, 3 556 848 B).
- Solo perf on the final bean binary vs Part 445 baselines: grind-ring-5 32.55 s @1 549 304 kB
  accept (baseline 32.88); beta-ladder 7.19 s accept (7.16); magma-string-n4 10.86 s reject
  (10.95); magma-string-pair-n9 11.06 s reject (11.17); cslib prefix bean 33.18 s @2 379 884 kB
  rc=0 (33.52).
- mean sweep: see census446.md.
