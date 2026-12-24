# PART 450 — closing the false-reject gap rows (bean/mean kernel semantics vs pinned Lean 4.38)

Governing law: every pin/gate decision below is DERIVED from pinned-toolchain measurements
(`/home/psnively/.elan/bin/elan run leanprover/lean4:v4.38.0-rc1 leanchecker --from-export <fixture>`),
never from guesswork. Carrier law honored: shell only launches/captures rc; probe, mutation, and
diff logic live in OCaml tools (records/450/tools/insp450.ml, records/450/tools/mut450.exe).

## Ground truth (captured before any Part-450 kernel change)

All 12 `gap-false-reject(PLAN-441)` rows measured official rc=0 (captures/official450.log), and the
then-current bean/mean verdicts were rc=1 rejections with the message+line captured
(captures/bean_mean_current.log).

## Rule sources adjudicated

- Lean 4.38 `src/kernel/inductive.cpp` (v4.38.0-rc1, full text in the session tool store):
  `add_inductive_fn` operator() order: check_inductive_types -> init_projs_eta -> init_K_target ->
  check_large_elim -> init_elim_level -> check_constructors -> declare_* -> mk_rec_infos ->
  declare_recursors -> check_recursors. declare_recursors stores `m_nindices[d_idx]` for the primary
  recursor (:807). `check_uniform_ind_occs` (:118-146) is the preamble guard in
  `environment::add_inductive`.
- **`Lean/Replay.lean` (pinned toolchain @ v4.38.0-rc1, src/lean/Lean/Replay.lean)** — the export
  replay checker: `checkPostponedRecursors` rebuilds every recursor from the inductive declaration
  and requires the stored ConstantInfo to EQUAL the built one ("Invalid recursor X"); same for
  constructors ("Invalid constructor X") and inductives ("Invalid inductive type X"). This is the
  authoritative 4.38 semantics the Part-388-era bean recursor gates must match.

## Families landed (bean+mean scanners + shared kernel)

Family A — recursor names (bean_scanner.ml, mean/mean_scanner.ml): per-member flat recursors
`X.rec` / `X.rec_<digits>` accepted for covered members X; numMotives=1 admits primary names only.
Family B — derive_flat: removed the blanket `rules:[]` reject (4.38 derived-flat form carries empty
rules); flags_aglue compares only imp/isK/hasLargeElim (structural flags are per-declaration).
Family C — derive_flat opens the recursor telescope once (`open_go`) and runs motive distinctness +
major peel on the SUBSTITUTED doms (the raw pi_chain doms are open; dangling bvars caused a false
"unbound de Bruijn index" reject on parametric recursors).
Family D — add_block universe gate: per-member result levels via ind_telescope + level_eq + tag
check; Lean's two distinct messages preserved.
Family E — imp × projections / K × aux gates threaded through positivity descent (`imp` flag):
"impredicative types cannot have projections", "auxiliary nested type cannot be K-like"
(inductive.cpp init_projs_eta:595, init_K_target, elim_nested_inductive_fn:1122).
Family F — PART-450 supersedes the Part-388 blanket "flat recursor over an indexed inductive"
rejection. Measurements on other/nested-binder-index (official rc=0): the block exports
Reach.rec numIndices=1 numMotives=2 numMinors=3 rules=[] AND the nested-elimination auxiliary
recursor Reach.rec_1 numIndices=0 numMotives=2 numMinors=3 rules=[]; both are kernel-generated 4.38
shapes. Mutations, all official rc=1 with message "Invalid recursor ..." (captures/m1..m4.out):
  m1 aux numIndices 0->1; m2 main numIndices 1->2; m3 main numMotives 2->3; m4 main numMinors 3->2.
bean's mirror gate (kernel derive_flat): the exported layout fields must partition the recursor
type's binder count exactly (params+motives+minors+indices+major), the primary-name recursor must
carry the member's own index count, and the auxiliary recursor must be index-free. bean verdicts on
m1-m4: rc=1 all four (exact match). bean now accepts nested-binder-index (rc=0) with scanner
numIndices/numMinors parsing added to both scanners (Decl.rec_ gained the n_indices field).
Family G — name-table injectivity (bean_scanner, mean_scanner, kernel Name.esc): a single-component
name carrying a literal '.' (serialized as one str entry, displayed «a.b») and the two-component
chain a+b are DISTINCT constants in Lean (probe5: both coexist, official rc=0; probe6: re-declaring
the same shape throws "Duplicate declaration: «a.b»"). bean's flat dotted-string name model stays
injective by escaping literal '.' and '\\\\' inside component text at scan time. names-same-spelling
now bean rc=0.
Uniformity guard — kernel `check_uniform` (add_block preamble, mirroring check_uniform_ind_occs
byte-for-byte in semantics: syntactic walk, exact application spine checked and its children
skipped, over-applied spine descends, bvar offset-1-i parameter test, levels equality against the
block lparams). Measured: corner-cases/nested-nonuniform-param official rc=1 "invalid occurrence of
datatype 'E'..." — bean reproduces the exact message at the same line 142. This guard was REQUIRED
for Part 450: bean had rejected that fixture only accidentally via the Part-388 gate; with families
B/C/F in place, without the uniformity guard bean false-accepted an official-rc=1 fixture
(corpcheck run4 caught it: expected=reject got=accept). The failing occurrence in E.mk's type is
`E (25 5)` — E applied to a compound term in a binder domain (the `E w` occurrence at binder-
position offset-1 is uniform and correctly passes).

## Verdict ledger (bean.exe, final Part-450 kernel; captures/battery_target_final.log)

| fixture | official | bean | pin |
|---|---|---|---|
| other/mutual-structure-member | rc=0 | rc=0 | accept gap-closed(PART-450) |
| other/names-same-spelling | rc=0 | rc=0 | accept gap-closed(PART-450) |
| other/nested-binder-index | rc=0 | rc=0 | accept gap-closed(PART-450) |
| other/nested-empty-container | rc=0 | rc=0 | accept gap-closed(PART-450) |
| other/nested-via-second-mutual | rc=0 | rc=0 | accept gap-closed(PART-450) |
| renovation/good/011_ImpMutB | rc=0 | rc=0 | accept gap-closed(PART-450) |
| renovation/good/030_LMutB | rc=0 | rc=0 | accept gap-closed(PART-450) |
| renovation/good/100_NTreeSmall | rc=0 | rc=0 | accept gap-closed(PART-450) |
| renovation/good/104_NPTree | rc=0 | rc=0 | accept gap-closed(PART-450) |
| corner-cases/nested-nonuniform-param | rc=1 | rc=1 exact msg | reject (unchanged pin) |
| other/nested-container-universe (ncu) | rc=1 | rc=1 (E-gate line 122) | reject |
| renovation/bad/105_NPImpTree | rc=1 | rc=1 exact msg (line 87) | reject |
| mutations m1/m2/m3/m4 | rc=1 | rc=1 | probes (not corpus) |

## Family H — remaining 3 gap rows (kept `reject`, cause identified by measurement)

163_stringToByteArraySize (bean "body type mismatch" @10448), magma-string-n4 ("argument type
mismatch" @161393), magma-string-pair-n9 (@161414): official rc=0. These are NOT declaration-rule
semantics gaps; they need kernel reduction of String/byte-array/Nat literals (the same capability
class as the 21-row gap-byteArrayVal ledger). Retagged
`gap-false-reject(PART-450;official-rc0;defeq-literal-eval-gap)` pending that capability project.

## Gates (filled at landing)

- locgate: kernel 1289/1550, bean tier 579/760, bean footprint 1868/2000, mean footprint 1998/2000.
  Part-450 code additions were offset by pure-format line merges (esc one-liner, check_uniform
  compaction, raise-message joins, nat/string canonical chains).
- corpcheck 529 pins: **all 529 pinned fixtures match** (captures/corpcheck_final.log; bean in-lane
  perf consistent with Part-449 baselines: grind-ring-5 32.54 s peak 1.56 GB, beta-ladder 13.03 s,
  magma-list-deep-n21 60.36 s — no perf regression from the check_uniform walk).
- official battery re-confirm on the final tree: all 12 fixtures official rc=0
  (captures/official450_final.log).
- mutation probes bean-vs-official (word-identical messages): m1 "Invalid recursor Reach.rec_1",
  m2/m3/m4 "Invalid recursor Reach.rec" (captures/bean_other_nbi_m*.err + m*.out).
- dune runtest: rc=0 (incl. differential/fuzz_campaign rebuilt for the n_indices field).
- purity: total audited occurrences 290; Domainslib visibility mean=5 kernel+bean=0 ✓.
- mean corpus sweep k1: **529 fixtures, 0 divergences from bean pins** (rc=0; 529 stderr captures;
  timeout-class rows matched, e.g. nat-lit-open-op 30.04 s, gf3 crash-class 2.45 s).
- mean corpus sweep k2 (2 GB x 2 lanes): 528/529 pins reproduced; the single divergence is
  perf/gf3-matrix-product want=timeout got=accept 4.65 s peak 3.51 GB — the documented envelope
  artifact (PART-449 sweep k4 had the identical single row; the widened 2 GB x K lane lets gf3
  finish). k1 stays the gate path and the pin.
- stddiff k1-vs-k2 (records/449/tools/stddiff.exe): **528/529 byte-identical**, sole diff gf3
  (k1 "out of memory (crash class, not a verdict)" vs k2 empty-stderr accept) — identical shape to
  the PART-449 ladder result.
- in-sweep perf ladder (mean walls, k1/k2): grind-ring-5 43.00/41.82 s (PART-449 baselines
  42.74/42.49), beta-ladder 10.02/9.53 s (10.37/10.44), magma-string-n4 14.24/14.02 s (15.2/14.0),
  magma-string-pair-n9 14.24/14.24 s (15.7/14.3), magma-list-deep-n21 80.59/78.65 s — verdicts
  identical at every K; no perf regression from the Part-450 kernel additions.
- mean corpus sweep k4 (2 GB x 4 lanes): 528/529 pins reproduced; sole divergence again
  perf/gf3-matrix-product got=accept 4.74 s peak 3.52 GB (PART-449 k4: accept, 3.52 GB — same peak);
  k4 walls grind 33.03 s (449: 32.98), beta 10.38 (10.55), magma-string-n4 10.31 (10.3).
- stddiff k1-vs-k4: **528/529 byte-identical** (sole diff gf3 crash message vs empty).
- ocamlopt-check: bean builds with bare ocamlopt (no -I/findlib), rc=0.
- CI 51586475259 on landed main `410c0f6d061b`: **GREEN** (15m51s; asset fetch, runtest, corpcheck
  529/529 on CI hardware, ocamlopt, locgate). captures/ci450_watch.log.
- CI 51589137233 on record fixup `61cf7db21d8d`: **GREEN** (full gate chain re-passed on the
  record-only change). captures/ci450_fixup_watch2.log.

## Captures (records/450/captures)

official450.log (pre-change ground truth, 12x rc=0) - official450_final.log (re-confirm on landed
tree) - official_nonuniform_reject.out - bean_mean_current.log (pre-change rejections) -
battery_target_final.log (final bean battery) - bean_other_nbi_m1..m4.err, bean_other_nonuniform.err,
bean_gt_105.err, bean_gt_ncu.err (bean messages) - m1..m4.out (official mutation verdicts) -
corpcheck_final.log (all 529 match) - meansweep_k1.log (0 divergences) - meansweep_k2.log,
meansweep_k4.log (528/529, gf3 envelope artifact) - ci450_watch.log.
