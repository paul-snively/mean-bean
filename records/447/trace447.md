# Part 447 trace — P3.2.0-G renovation leg 2: the unitLike + eta false-reject class (4.38 defeq rules)

Date: 2026-12-23. Toolchain: `leanprover/lean4:v4.38.0-rc1` (pinned via elan). Scope: close the
unitLike/eta false-reject class — 8 of the 20 `gap-false-reject(PLAN-441)` rows:
renovation/good 128-131 (unit-like), 136-138 (eta), perf/unit-like-eta-nested.

## 1. Forensics (why bean rejected)

Bean's defeq fallback carried three 4.36-era rules (eta-struct total only, `unit_like` =
"whnf type is a `Unit`-named const") and no eta+iota for recursors. The 8 fixtures need the
4.38 rules:

- 128-131 (`128_unitLikePi`, `129_unitLikeStruct`, `130_unitLikeProofField`,
  `131_unitLikeNested`): two inhabitants of a UNIT-LIKE type (arrow peeling to a has_eta
  structure whose every ctor-telescope field domain is Prop or unit-like, recursively) must be
  defeq without comparing the terms. Bean's `Unit`-named rule only fires for `Unit` itself →
  `isDefEq failed` on `f x ≡ f y`-class bodies.
- 136 `136_etaCtor`: `CtorEtaT.mk (CtorEtaT.val (x True.intro)) ≡ x` — a PARTIALLY applied
  constructor compared to a non-ctor term. 4.38 `try_eta_struct_core` (type_checker.cpp:933-943)
  pads BOTH sides with fresh fvars from the ctor telescope before comparing; bean required
  equal spine lengths → reject.
- 137 `137_etaRecStruct`: `Prod.rec Bool Bool motive (λb c. a (Prod.mk b c))` applied at 4 args
  (arity via Lean's major_idx; the major is missing) — 4.38 `eta_expand_iota_reduce_recursor`
  (type_checker.cpp:876-902, the fix for issue 12520) eta-expands the partial application,
  iota-reduces over the ctor-saturated expansion, and compares the reduct with `Prod.mk p.0
  p.1 ≡ p`. Bean had no recursor eta at all.
- 138 `138_etaRuleK`: 5-arg partial `Eq.rec ... (a (Eq.refl Bool true)) Bool.true` →
  eta+iota opens a fresh major, the K-collapse of `Eq` reduces it to the motive applied to the
  refl proof, and proof irrelevance closes `h ≡ Eq.refl Bool true`.
- perf/unit-like-eta-nested: nested unit-like fields under eta — the composite stress row.

## 2. Ground truth (official battery, measured)

`records/447/batt_gt447.conf` + `records/441/batt_run.sh` (carrier-only), 120 s each:
`elan run leanprover/lean4:v4.38.0-rc1 leanchecker --from-export <fixture>.ndjson`.
`captures/official447.log`: all 9 rows **rc=0** (targets + `perf/unit-like-eta-nested` +
control `perf/unit-like-eta-fail`), messages in `captures/off447/`. Controls (the no-eta
twins 132/133/135/140/141 etc.) were already official-reject-pinned from Part 441 and keep
their pins (bean rejects them, §4).

Kernel ground truth for WHY: 4.38 `type_checker.cpp` —
`is_unit_like`@1185 / `is_unit_like_core`@1195-1233 (arrow peel with fresh fvars; final
codomain must be a has_eta Const applied to a spine; ctor type instantiated at spine levels +
params, telescope stripped by SPINE LENGTH@1220; each field domain `is_prop || is_unit_like`
recursively@1224-1231); `is_def_eq_unit_like`@1239-1244 (fires when LHS WHNF type is unit-like
AND the two types are defeq); `eta_expand_iota_reduce_recursor`@876-902; `try_eta_struct_core`
partial padding@933-943. Arity follows the `major_idx` rule (`inductive_reduce_rec`):
flat recursors (n_motives>1) use `n_params+n_motives+n_minors`, structural recursors `np+1+nctors+ni`
— both already enforced bean-side by `derive_flat` ("recursor arity mismatch").

## 3. Implementation (kernel/kernel.ml only; shared functor)

- `unit_like` — Lean `is_def_eq_unit_like` shape: infer+whnf l's type, `unit_like_core` it, and
  defeq the two types.
- `unit_like_core` — full `is_unit_like_core` port as described (was the `Unit`-named shortcut).
- `eta_rec` — `eta_expand_iota_reduce_recursor`: peel spine, saturate the recursor head's ctor
  cases with fresh fvars via `fill_tel`, compare `mk_apps t fs` against the iota reduct (both
  orientations in the fallback).
- `eta_struct` — extended with the 4.38 partial-ctor padding: shorter side padded from the ctor
  telescope with fresh fvars before pairwise comparison.
- `fill_tel` — shared telescope opener (fresh fvars, whnf-peel) used by both.
- `unit_like_core` params+fields walk merged into one raw-peel `walk` (Lean strips param binders
  with `binding_body`, no whnf/is_pi check; equivalent at canonical ctor telescope heads —
  substitution never turns a Pi binder head into an application).
- Fallback order: `eta_rec` (both orientations) → `eta_struct` (both) → `unit_like`.

## 4. Diagnosis and fix: the missing `m_unit_like` memo (found by the mean sweep)

Mean sweep run 1 (pre-fix binary): 528/529 pins reproduced; the sole divergence was
`perf/unit-like-eta-nested want=accept got=timeout` in the 30 s/2 GB lane (`wall=30.05
peak=1045296kB`), while bean accepted it in 18 s. An instrumented scratch copy of the kernel
(same rules, counters; `/tmp/opencode/inst447`, not the audited tree) measured a single
unit-like query as **`ul=1 ulc=12,582,911 eta_rec=2 eta_struct=2 whnf=37,750,077 fallback=1`**
(17 s): the recursive field walk re-walks shared field subterms exponentially. Lean memoizes
`is_unit_like` with BOTH verdicts (`m_unit_like`, `type_checker.h:43-45`); the port had omitted
the memo.

Fix: `memo_unit_like` — a persistent-map table `ulmap` keyed WK-style
`(memo_gen, ctx, term)` (closed terms at ctx 0), self-clearing at `memo_cap`, memoizing both
signs exactly like Lean. Post-fix measurements (same commands): bean
`unit-like-eta-nested` 18.0 s → **0.01 s**; mean 30 s timeout → **0.01 s** (`wall=0.01
peak=9280kB`); `perf/unit-like-eta-fail` bean 2 s / mean 3.0 s rc=0 unchanged.

## 5. Verdict battery and controls (bean, final binary)

`records/447/batt447.conf` → `captures/bean447.log`, stderr heads `captures/b447/`:
9 target rows rc=0 (128-131, 136-138, ule 0 s, ulefail 2 s). 19 controls held at their pins:
12 reject-pinned controls rc=1 (`bugs/eta-ctor-alias` "body type mismatch (at line 122)",
renovation/bad 025/073/090/094/103 (eta twins), 132/133/135 (not-unit-like, lines 122/106/115),
140/141 (no-eta eta-class, lines 141/175), tutorial/bad/100_ruleKbad line 121) and 7
accept-pinned eta/K controls rc=0 (134_UnitFieldNoEta, 139_CtorNoEtaT, 022_LTrueEta,
070_pPairEta, 071_pBoxEta, 091_andMajorEta, tutorial/good/099_ruleK). No false accepts.

## 6. Gates (bean side)

- corpcheck run 1 (pre-pin-flip): exactly 8 mismatches, precisely the 8 targets flipping
  reject→accept; zero collateral across 529 pins (scratch log `/tmp/opencode/corp447_run1.log`
  lost to a tmp-wipe before recording; the per-fixture rows are reproduced by run 2, where the
  same 8 fixtures carry the flipped `accept` pins and match).
- corpcheck run 2 (pins flipped, pre-memo binary): **all 529 pinned fixtures match**
  (`captures/corpcheck447_run2.log`).
- corpcheck run 3 (final binary, after the memo fix): **all 529 pinned fixtures match**
  (`captures/corpcheck447_run3.log`). Heavy-row walls run2→run3: beta-ladder 27.45→8.88 s,
  grind-ring-5 50.50→80.93 s, magma-list-deep-n21 58.52→90.98 s — load-noise candidates
  resolved by the solo perf legs (§6 perf rows), all rc unchanged.
- mean sweep run 1 (pre-memo): 529 fixtures, 1 divergence (`unit-like-eta-nested` timeout — the
  finding that led to §4). Mean sweep run 2 (final binary): **529 fixtures, 0 divergences from
  bean pins** (`captures/meansweep447_run2.log`); `unit-like-eta-nested` accept 0 s / 9 304 kB.
- runtest 65/65 [OK] rc=0 (`captures/runtest447.log`); purity-check report-mode rc=0 — 308
  audited occurrences = Part 446's 306 + the two new refs (`ulmap`, `ulmap_n`), kernel-side only;
  ocamlopt-check rc=0 (bare-ocamlopt bean build, 3 565 176 B).
- solo perf, unloaded, final binaries — bean: grind-ring-5 **32.36 s** accept (baseline 32.55),
  beta-ladder **7.01 s** accept (7.19), magma-string-n4 **10.74 s** reject (10.86),
  magma-string-pair-n9 **10.97 s** reject (11.06); mean: grind-ring-5 **43.18 s** (sweep446
  43.06), beta-ladder **10.59 s** (sweep446 10.68). No perf regression on either side from the
  4.38 defeq rules or the memo. (The sweep-run2 lane showed mean beta-ladder 18.44 s / grind
  47.46 s — lane variance, refuted by the unloaded re-measurements above.) The cslib-prefix leg
  is not re-measurable this part: the 48.1M-line export was scratch-only and lost to the tmp
  wipe; the `delta442-*`/`propirrel442-*` pmap controls carry the cslib defeq shape in-corpus
  and pass on both sides.

## 7. LOC

locgate (audited, `_build/default/locgate/locgate.exe`): bean tier 579/760, kernel **1288**/1550
(Part 446 landed at 1288 — the full 4.38 trio + memo net ZERO lines), bean footprint 1867/2000,
mean footprint **1999**/2000. Per-file census: `captures/loc447.txt` (tool
`records/447/tools/loc447.ml`, reproducing locgate's code-only rule). Packing: comments free;
the new rules sit in dense lines within kernel.ml's existing ≤416-char style.

## 8. Landed

`main` = `b441c0e70055…` (jj `b441c0e7`, git hash as pushed 2026-12-23): kernel/kernel.ml
(+52/−35 raw), tests/corpora/expected.tsv (8 pin flips), records/447/ (this trace, census447,
batt447/batt_gt447 confs, captures/, tools/loc447.ml), PLAN Part 447 section + header ledger row
(419 → 427/480). Record fixup on top fills this hash. CI on the two 447 pushes (51434461241,
51434302873) was red at the "Fetch pinned fixtures" infra leg — a corpus-transport defect
predating 447 (red on every push since Part 441), never a verdict failure; fixed same-day by
Part 448, after which CI 51437819889 ran every leg green, including corpcheck 529/529 on CI
hardware.
